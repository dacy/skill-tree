#!/usr/bin/env ruby
# Adds the SkillTreeUITests UI-test target (XCTest/XCUIApplication) to
# SkillTree.xcodeproj, with its OWN shared "SkillTreeUITests" scheme so the
# existing "SkillTree" scheme (unit tests only) is untouched — plain
# `xcodebuild test -scheme SkillTree` never runs the slow on-device eval.
# Idempotent: exits cleanly if the target already exists.
#
# Usage: ruby tools/add_ui_test_target.rb

require 'xcodeproj'

PROJECT_PATH = File.expand_path('../SkillTree.xcodeproj', __dir__)
project = Xcodeproj::Project.open(PROJECT_PATH)

if project.targets.any? { |t| t.name == 'SkillTreeUITests' }
  puts 'SkillTreeUITests target already exists - nothing to do.'
  exit 0
end

app_target = project.targets.find { |t| t.name == 'SkillTree' }
abort 'ERROR: SkillTree app target not found' unless app_target

test_target = project.new_target(:ui_test_bundle, 'SkillTreeUITests', :ios, '17.0')
test_target.add_dependency(app_target)

# Folder-synchronized group, same pattern as the app and unit-test targets
# (Xcode 16+ project format, objectVersion 77).
sync_group = project.new(Xcodeproj::Project::Object::PBXFileSystemSynchronizedRootGroup)
sync_group.path = 'SkillTreeUITests'
sync_group.source_tree = '<group>'
project.main_group.children << sync_group
test_target.file_system_synchronized_groups << sync_group

test_target.build_configurations.each do |config|
  s = config.build_settings
  s['PRODUCT_NAME'] = '$(TARGET_NAME)'
  s['TEST_TARGET_NAME'] = 'SkillTree'   # what XCUIApplication() launches
  s['PRODUCT_BUNDLE_IDENTIFIER'] = 'com.skilltree.SkillTreeUITests'
  s['GENERATE_INFOPLIST_FILE'] = 'YES'
  s['SWIFT_VERSION'] = '5.0'
  s['IPHONEOS_DEPLOYMENT_TARGET'] = '17.0'
  s['CODE_SIGN_STYLE'] = 'Automatic'
  s['SWIFT_EMIT_LOC_STRINGS'] = 'NO'
end

attributes = project.root_object.attributes
attributes['TargetAttributes'] ||= {}
attributes['TargetAttributes'][test_target.uuid] = { 'TestTargetID' => app_target.uuid }

project.save

# Dedicated shared scheme: builds the app, tests only the UI bundle.
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(app_target)
scheme.set_launch_target(app_target)
scheme.add_test_target(test_target)
scheme.save_as(PROJECT_PATH, 'SkillTreeUITests', true)

puts 'Added SkillTreeUITests target and shared SkillTreeUITests scheme.'
