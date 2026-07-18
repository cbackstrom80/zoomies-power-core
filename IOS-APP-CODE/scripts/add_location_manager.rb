#!/usr/bin/env ruby
# Registers Services/LocationManager.swift with the PowerCore iOS target.
# Idempotent -- safe to re-run; no-ops if the reference already exists.
#
# Usage: cd IOS-APP-CODE && ruby scripts/add_location_manager.rb

require 'xcodeproj'

PROJECT_PATH = File.expand_path('../PowerCore.xcodeproj', __dir__)
REL_PATH = 'Services/LocationManager.swift'

project = Xcodeproj::Project.open(PROJECT_PATH)

ios_target = project.targets.find { |t| t.name == 'PowerCore' } \
  or abort "Couldn't find the PowerCore iOS target"

already_present = ios_target.source_build_phase.files.any? { |f| f.file_ref&.path == REL_PATH }
if already_present
  puts "#{REL_PATH} already registered -- nothing to do."
  exit 0
end

ios_group = project.main_group['PowerCoreApp'] \
  or abort "Couldn't find the PowerCoreApp group"

ref = ios_group.new_reference(REL_PATH)
ios_target.add_file_references([ref])

project.save
puts "Registered #{REL_PATH} with the PowerCore target."
