#!/usr/bin/env ruby
# frozen_string_literal: true

# Adds the ads files and Google's two Swift packages, at a fixed version, to the project. The consent
# package is part of Google Mobile Ads; naming it pins its version too. Can be run again.
require 'xcodeproj'

project = Xcodeproj::Project.open(File.expand_path('../ProgressaNative.xcodeproj', __dir__))
target = ->(name) { project.targets.find { |item| item.name == name } }

add = lambda do |group_name, file, phase|
  parent = project.main_group.children.find { |item| item.display_name == group_name }
  reference = parent.files.find { |item| item.path == file } || parent.new_file(file)
  phase.add_file_reference(reference, true)
end

app = target.call('ProgressaNative')
%w[App/AdPreview.swift Models/AdModels.swift Services/AdService.swift ViewModels/AdModel.swift Views/AdViews.swift]
  .each { |file| add.call('ProgressaNative', file, app.source_build_phase) }
add.call('ProgressaNativeTests', 'AdTests.swift', target.call('ProgressaNativeTests').source_build_phase)

{
  'GoogleMobileAds' => ['https://github.com/googleads/swift-package-manager-google-mobile-ads.git', '13.13.0'],
  'GoogleUserMessagingPlatform' => ['https://github.com/googleads/swift-package-manager-google-user-messaging-platform.git', '3.1.0']
}.each do |product, (url, version)|
  package = project.root_object.package_references.find { |item| item.repositoryURL == url }
  unless package
    package = project.new(Xcodeproj::Project::Object::XCRemoteSwiftPackageReference)
    package.repositoryURL = url
    project.root_object.package_references << package
  end
  package.requirement = { 'kind' => 'exactVersion', 'version' => version }
  next if app.package_product_dependencies.any? { |item| item.product_name == product }

  dependency = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
  dependency.package = package
  dependency.product_name = product
  app.package_product_dependencies << dependency
  build_file = project.new(Xcodeproj::Project::Object::PBXBuildFile)
  build_file.product_ref = dependency
  app.frameworks_build_phase.files << build_file
end
project.save
