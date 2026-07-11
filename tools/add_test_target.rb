#!/usr/bin/env ruby
# Adds the SkillTreeTests unit-test target (Swift Testing, hosted in the app)
# to SkillTree.xcodeproj, plus a shared "SkillTree" scheme that runs it.
# Idempotent: exits cleanly if the target already exists.
#
# Usage: ruby tools/add_test_target.rb

require 'xcodeproj'

PROJECT_PATH = File.expand_path('../SkillTree.xcodeproj', __dir__)
project = Xcodeproj::Project.open(PROJECT_PATH)

if project.targets.any? { |t| t.name == 'SkillTreeTests' }
  puts 'SkillTreeTests target already exists - nothing to do.'
  exit 0
end

app_target = project.targets.find { |t| t.name == 'SkillTree' }
abort 'ERROR: SkillTree app target not found' unless app_target

test_target = project.new_target(:unit_test_bundle, 'SkillTreeTests', :ios, '17.0')
test_target.add_dependency(app_target)

# Reference sources the same way the app target does: a folder-synchronized
# group pointing at SkillTreeTests/ (Xcode 16+ project format, objectVersion 77).
sync_group = project.new(Xcodeproj::Project::Object::PBXFileSystemSynchronizedRootGroup)
sync_group.path = 'SkillTreeTests'
sync_group.source_tree = '<group>'
project.main_group.children << sync_group
test_target.file_system_synchronized_groups << sync_group

test_target.build_configurations.each do |config|
  s = config.build_settings
  s['PRODUCT_NAME'] = '$(TARGET_NAME)'
  s['BUNDLE_LOADER'] = '$(TEST_HOST)'
  s['TEST_HOST'] = '$(BUILT_PRODUCTS_DIR)/SkillTree.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/SkillTree'
  s['PRODUCT_BUNDLE_IDENTIFIER'] = 'com.skilltree.SkillTreeTests'
  s['GENERATE_INFOPLIST_FILE'] = 'YES'
  s['SWIFT_VERSION'] = '5.0'
  s['IPHONEOS_DEPLOYMENT_TARGET'] = '17.0'
  s['CODE_SIGN_STYLE'] = 'Automatic'
  s['SWIFT_EMIT_LOC_STRINGS'] = 'NO'
end

# Mirror what Xcode records for hosted test targets.
attributes = project.root_object.attributes
attributes['TargetAttributes'] ||= {}
attributes['TargetAttributes'][test_target.uuid] = { 'TestTargetID' => app_target.uuid }

project.save

# Shared scheme so `xcodebuild test -scheme SkillTree` picks up the test target.
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(app_target)
scheme.set_launch_target(app_target)
scheme.add_test_target(test_target)
scheme.save_as(PROJECT_PATH, 'SkillTree', true)

puts 'Added SkillTreeTests target and shared SkillTree scheme.'
