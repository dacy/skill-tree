#!/usr/bin/env ruby
# Phase E project surgery (never hand-edit project.pbxproj):
#  1. Points the app target at Config/SkillTree-Info.plist while KEEPING
#     GENERATE_INFOPLIST_FILE = YES — Xcode merges the file's keys (the
#     custom SYNTHESIS_ENDPOINT) into the generated Info.plist.
#  2. Adds a "Config" group with the plist + the .storekit configuration so
#     both are visible in the navigator (no target membership — the
#     .storekit file must NOT ship in the bundle).
#  3. References Config/SkillTree.storekit from the shared SkillTree
#     scheme's LaunchAction, so RUNNING the app uses local StoreKit testing.
#     The TestAction is deliberately left untouched: unit tests never
#     require the StoreKit runtime.
# Idempotent: safe to re-run.
#
# Usage: ruby tools/add_phase_e_config.rb

require 'xcodeproj'
require 'rexml/document'

PROJECT_PATH = File.expand_path('../SkillTree.xcodeproj', __dir__)
project = Xcodeproj::Project.open(PROJECT_PATH)

app_target = project.targets.find { |t| t.name == 'SkillTree' }
raise 'SkillTree target not found' unless app_target

# 1. Info.plist merge: INFOPLIST_FILE alongside GENERATE_INFOPLIST_FILE=YES.
app_target.build_configurations.each do |config|
  config.build_settings['INFOPLIST_FILE'] = 'Config/SkillTree-Info.plist'
  config.build_settings['GENERATE_INFOPLIST_FILE'] = 'YES'
end

# 2. Navigator group (idempotent), no target membership.
config_group = project.main_group['Config'] ||
               project.main_group.new_group('Config', 'Config')
['SkillTree-Info.plist', 'SkillTree.storekit'].each do |name|
  unless config_group.files.any? { |f| f.path == name }
    config_group.new_reference(name)
  end
end

project.save
puts 'pbxproj: INFOPLIST_FILE set + Config group added.'

# 3. Scheme: StoreKit configuration for the Run action only.
scheme_path = File.join(
  PROJECT_PATH, 'xcshareddata', 'xcschemes', 'SkillTree.xcscheme')
doc = REXML::Document.new(File.read(scheme_path))
launch = doc.elements['Scheme/LaunchAction']
raise 'LaunchAction not found in SkillTree.xcscheme' unless launch

if launch.elements['StoreKitConfigurationFileReference']
  puts 'Scheme already references the StoreKit configuration.'
else
  ref = launch.add_element('StoreKitConfigurationFileReference')
  # Relative to the scheme file's directory (…/xcshareddata/xcschemes/).
  ref.add_attribute('identifier', '../../../Config/SkillTree.storekit')
  File.write(scheme_path, doc.to_s)
  puts 'Scheme: LaunchAction now uses Config/SkillTree.storekit.'
end
