#!/usr/bin/env ruby
# Adds the PowerCoreWatchApp watchOS target to PowerCore.xcodeproj.
# Idempotent -- safe to re-run; no-ops if the target already exists.
#
# Usage: cd IOS-APP-CODE && ruby scripts/add_watch_target.rb

require 'xcodeproj'

PROJECT_PATH = File.expand_path('../PowerCore.xcodeproj', __dir__)
WATCH_TARGET_NAME = 'PowerCoreWatchApp'
WATCH_BUNDLE_ID = 'com.powercore.toys.app.watchkitapp'
WATCHOS_DEPLOYMENT_TARGET = '10.0'

project = Xcodeproj::Project.open(PROJECT_PATH)

if project.targets.any? { |t| t.name == WATCH_TARGET_NAME }
  puts "#{WATCH_TARGET_NAME} already exists -- nothing to do."
  exit 0
end

ios_target = project.targets.find { |t| t.name == 'PowerCore' } \
  or abort "Couldn't find the PowerCore iOS target"

ios_group = project.main_group['PowerCoreApp'] \
  or abort "Couldn't find the PowerCoreApp group"

# --- 1. Native target -------------------------------------------------
watch_target = project.new_target(:application, WATCH_TARGET_NAME, :watchos, WATCHOS_DEPLOYMENT_TARGET, nil, :swift)

watch_group = project.main_group.new_group(WATCH_TARGET_NAME, WATCH_TARGET_NAME)

# --- 2. Watch-only file references + Sources membership ---------------
watch_only_swift_files = %w[
  PowerCoreWatchApp.swift
  WatchRootView.swift
  WatchConnectivitySession.swift
]
watch_swift_refs = watch_only_swift_files.map { |name| watch_group.new_reference(name) }
watch_target.add_file_references(watch_swift_refs)

# Info.plist is referenced via INFOPLIST_FILE below, not a Sources/Resources
# build phase member -- just needs a file reference for Xcode's navigator.
watch_group.new_reference('Info.plist')

# --- 3. New iOS-only file (phone-side relay) ---------------------------
# Same flat-group-with-folder-prefixed-path convention this project
# already uses (e.g. "Bluetooth/BLEManager.swift") -- not a nested subgroup.
phone_conn_ref = ios_group.new_reference('Connectivity/PhoneConnectivitySession.swift')
ios_target.add_file_references([phone_conn_ref])

# --- 4. Multi-target membership for shared files -----------------------
# Add the SAME existing PBXFileReference (found under PowerCoreApp/) to the
# watch target's Sources phase too -- no file duplication on disk.
shared_paths = %w[
  Bluetooth/BLEConstants.swift
  Bluetooth/BLEManager.swift
  Services/GameState.swift
  Models/CoreProfile.swift
  Models/Mission.swift
  Models/Encounter.swift
  Models/KnownDevice.swift
  Models/SoundPack.swift
  Models/GuardianSettings.swift
  Views/Components/PowerCoreTheme.swift
]

all_ios_file_refs = ios_target.source_build_phase.files.map(&:file_ref)
shared_refs = shared_paths.map do |rel_path|
  all_ios_file_refs.find { |f| f.path == rel_path } \
    or abort "Couldn't find shared file reference for #{rel_path}"
end
watch_target.add_file_references(shared_refs)

# --- 5. Build settings ---------------------------------------------------
watch_target.build_configurations.each do |config|
  config.build_settings.merge!(
    'PRODUCT_BUNDLE_IDENTIFIER'     => WATCH_BUNDLE_ID,
    'PRODUCT_NAME'                  => WATCH_TARGET_NAME,
    'SWIFT_VERSION'                 => '5.0',
    'CODE_SIGN_STYLE'               => 'Automatic',
    'GENERATE_INFOPLIST_FILE'       => 'NO',
    'INFOPLIST_FILE'                => "#{WATCH_TARGET_NAME}/Info.plist",
    'MARKETING_VERSION'             => '1.0',
    'CURRENT_PROJECT_VERSION'       => '1',
  )
  # No asset catalog exists yet for the watch target (deferred per plan's
  # scope cuts) -- new_target's :application defaults reference AppIcon /
  # AccentColor asset names that don't exist, which would otherwise warn.
  config.build_settings.delete('ASSETCATALOG_COMPILER_APPICON_NAME')
  config.build_settings.delete('ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME')
end

# --- 6. Wire watch app as a dependency + Embed Watch Content phase ------
ios_target.add_dependency(watch_target)

embed_phase = ios_target.new_copy_files_build_phase('Embed Watch Content')
embed_phase.symbol_dst_subfolder_spec = :products_directory
embed_phase.dst_path = '$(CONTENTS_FOLDER_PATH)/Watch'
build_file = embed_phase.add_file_reference(watch_target.product_reference)
build_file.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }

project.save
puts "Added #{WATCH_TARGET_NAME} target."
