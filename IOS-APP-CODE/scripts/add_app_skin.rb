#!/usr/bin/env ruby
# Registers Services/AppSkin.swift with both the PowerCore iOS target and the
# PowerCoreWatchApp target -- PowerCoreTheme.swift (which AppSkin.swift's
# `activeSkin` property backs) is itself shared/compiled into both targets,
# so both need the new type in scope.
# Idempotent -- safe to re-run; no-ops for any target where the reference
# already exists.
#
# Usage: cd IOS-APP-CODE && ruby scripts/add_app_skin.rb

require 'xcodeproj'

PROJECT_PATH = File.expand_path('../PowerCore.xcodeproj', __dir__)
REL_PATH = 'Services/AppSkin.swift'

project = Xcodeproj::Project.open(PROJECT_PATH)

ios_group = project.main_group['PowerCoreApp'] \
  or abort "Couldn't find the PowerCoreApp group"

ref = ios_group.files.find { |f| f.path == REL_PATH } || ios_group.new_reference(REL_PATH)

%w[PowerCore PowerCoreWatchApp].each do |target_name|
  target = project.targets.find { |t| t.name == target_name } \
    or abort "Couldn't find the #{target_name} target"

  if target.source_build_phase.files.any? { |f| f.file_ref&.path == REL_PATH }
    puts "#{REL_PATH} already registered with #{target_name} -- nothing to do."
    next
  end

  target.add_file_references([ref])
  puts "Registered #{REL_PATH} with the #{target_name} target."
end

project.save
