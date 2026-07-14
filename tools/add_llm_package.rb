#!/usr/bin/env ruby
# Adds the LocalLLMClient Swift package (exact-version pin) to the SkillTree
# app target: one remote package reference plus product dependencies and
# frameworks-phase linkage for LocalLLMClient and LocalLLMClientLlama.
# Also enables Swift/C++ interop on the app and test targets, which the
# package's llama backend requires.
# Idempotent: exits cleanly if the package reference already exists.
#
# Usage: ruby tools/add_llm_package.rb <version>   e.g. ruby tools/add_llm_package.rb 0.5.0

require 'xcodeproj'

version = (ARGV[0] || '').sub(/\Av/, '')
abort 'Usage: ruby tools/add_llm_package.rb <exact-version, e.g. 0.5.0>' unless version =~ /\A\d+\.\d+\.\d+\z/

PROJECT_PATH = File.expand_path('../SkillTree.xcodeproj', __dir__)
PACKAGE_URL = 'https://github.com/tattn/LocalLLMClient'
PRODUCTS = %w[LocalLLMClient LocalLLMClientLlama].freeze

project = Xcodeproj::Project.open(PROJECT_PATH)

if project.root_object.package_references.any? { |r| r.repositoryURL == PACKAGE_URL }
  puts 'LocalLLMClient package reference already exists - nothing to do.'
  exit 0
end

app_target = project.targets.find { |t| t.name == 'SkillTree' }
abort 'ERROR: SkillTree app target not found' unless app_target

# LocalLLMClientLlama is built with Swift/C++ interop
# (.interoperabilityMode(.Cxx) in its Package.swift), so every target that
# imports it — the app, and the hosted test target via @testable — must
# enable C++ interop too. Same setting the package's own example app uses.
project.targets.select { |t| %w[SkillTree SkillTreeTests].include?(t.name) }.each do |target|
  target.build_configurations.each do |config|
    config.build_settings['SWIFT_OBJC_INTEROP_MODE'] = 'objcxx'
  end
end

ref = project.new(Xcodeproj::Project::Object::XCRemoteSwiftPackageReference)
ref.repositoryURL = PACKAGE_URL
ref.requirement = { 'kind' => 'exactVersion', 'version' => version }
project.root_object.package_references << ref

PRODUCTS.each do |product|
  dep = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
  dep.package = ref
  dep.product_name = product
  app_target.package_product_dependencies << dep

  # Link the product the same way Xcode does: a build file in the
  # frameworks phase whose productRef points at the product dependency.
  build_file = project.new(Xcodeproj::Project::Object::PBXBuildFile)
  build_file.product_ref = dep
  app_target.frameworks_build_phase.files << build_file
end

project.save
puts "Pinned LocalLLMClient #{version} (products: #{PRODUCTS.join(', ')}) to the SkillTree target."
