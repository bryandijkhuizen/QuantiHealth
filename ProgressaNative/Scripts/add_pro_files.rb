#!/usr/bin/env ruby
# frozen_string_literal: true

# Adds the Progressa Pro files to the project and the local App Store products to the tests and to
# running from Xcode. Can be run again; it only adds what is missing.
require 'xcodeproj'

path = File.expand_path('../ProgressaNative.xcodeproj', __dir__)
project = Xcodeproj::Project.open(path)
target = ->(name) { project.targets.find { |item| item.name == name } }
group = ->(name) { project.main_group.children.find { |item| item.display_name == name } }

add = lambda do |group_name, file, phase|
  parent = group.call(group_name)
  reference = parent.files.find { |item| item.path == file } || parent.new_file(file)
  phase.add_file_reference(reference, true)
end

sources = target.call('ProgressaNative').source_build_phase
%w[
  App/ProPreview.swift Models/StrengthPlateauMath.swift Models/SubscriptionModels.swift Services/ProStore.swift
  Services/SubscriptionService.swift ViewModels/SubscriptionModel.swift Views/ProViews.swift
].each { |file| add.call('ProgressaNative', file, sources) }
tests = target.call('ProgressaNativeTests')
%w[ProStoreTests.swift StrengthPlateauTests.swift SubscriptionTests.swift].each { |file| add.call('ProgressaNativeTests', file, tests.source_build_phase) }
add.call('Configuration', 'ProgressaPro.storekit', tests.resources_build_phase)
project.save

scheme = File.join(path, 'xcshareddata/xcschemes/ProgressaNative.xcscheme')
text = File.read(scheme)
unless text.include?('StoreKitConfigurationFileReference')
  reference = <<~XML.gsub(/^/, '      ')
    <StoreKitConfigurationFileReference
       identifier = "../../Configuration/ProgressaPro.storekit">
    </StoreKitConfigurationFileReference>
  XML
  File.write(scheme, text.sub("   </LaunchAction>\n", "#{reference}   </LaunchAction>\n"))
end
