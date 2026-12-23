#!/usr/bin/env ruby
# frozen_string_literal: true

require 'xcodeproj'
require 'fileutils'

root = File.expand_path('..', __dir__)
project_path = File.join(root, 'VitaplateNative.xcodeproj')
FileUtils.rm_rf(project_path)
project = Xcodeproj::Project.new(project_path)

app = project.new_target(:application, 'VitaplateNative', :ios, '17.0')
tests = project.new_target(:unit_test_bundle, 'VitaplateNativeTests', :ios, '17.0')
tests.add_dependency(app)

app_group = project.main_group.new_group('VitaplateNative', 'VitaplateNative')
Dir.glob(File.join(root, 'VitaplateNative/**/*.swift')).sort.each do |file|
  ref = app_group.new_file(file.delete_prefix("#{root}/VitaplateNative/"))
  app.source_build_phase.add_file_reference(ref)
end
resources_group = app_group.new_group('Resources', 'Resources')
%w[Assets.xcassets PrivacyInfo.xcprivacy Localizable.xcstrings].each do |name|
  ref = resources_group.new_file(name)
  app.resources_build_phase.add_file_reference(ref)
end
# Font files and their licences live in Resources/Fonts; Info.plist lists them under UIAppFonts.
fonts_group = resources_group.new_group('Fonts', 'Fonts')
Dir.glob(File.join(root, 'VitaplateNative/Resources/Fonts/*.{ttf,otf,txt}')).sort.each do |file|
  ref = fonts_group.new_file(File.basename(file))
  app.resources_build_phase.add_file_reference(ref)
end

test_group = project.main_group.new_group('VitaplateNativeTests', 'VitaplateNativeTests')
Dir.glob(File.join(root, 'VitaplateNativeTests/**/*.swift')).sort.each do |file|
  ref = test_group.new_file(file.delete_prefix("#{root}/VitaplateNativeTests/"))
  tests.source_build_phase.add_file_reference(ref)
end

app.build_configurations.each do |config|
  config.build_settings.merge!(
    # Provisional until the bundle ID is confirmed; follows com.bryandijkh.<app> like the other apps.
    'PRODUCT_BUNDLE_IDENTIFIER' => 'com.bryandijkh.vitaplate',
    'INFOPLIST_FILE' => 'VitaplateNative/Resources/Info.plist',
    'CODE_SIGN_STYLE' => 'Automatic',
    'CODE_SIGN_ENTITLEMENTS' => 'VitaplateNative/Resources/VitaplateNative.entitlements',
    'DEVELOPMENT_TEAM' => '85RT3VH5D8',
    'SWIFT_VERSION' => '5.9',
    'MARKETING_VERSION' => '0.3.0',
    'VP_CONTACT_EMAIL' => '',
    'CURRENT_PROJECT_VERSION' => '1',
    'ASSETCATALOG_COMPILER_APPICON_NAME' => 'AppIcon',
    'ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME' => 'AccentColor',
    'TARGETED_DEVICE_FAMILY' => '1',
    'SWIFT_EMIT_LOC_STRINGS' => 'YES',
    'LOCALIZATION_PREFERS_STRING_CATALOGS' => 'YES',
    'ENABLE_PREVIEWS' => 'YES'
  )
end
tests.build_configurations.each do |config|
  config.build_settings.merge!(
    'PRODUCT_BUNDLE_IDENTIFIER' => 'com.bryandijkh.vitaplate.native-tests',
    'GENERATE_INFOPLIST_FILE' => 'YES',
    'SWIFT_VERSION' => '5.9',
    'TEST_HOST' => '$(BUILT_PRODUCTS_DIR)/VitaplateNative.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/VitaplateNative',
    'BUNDLE_LOADER' => '$(TEST_HOST)',
    'CODE_SIGNING_ALLOWED' => 'NO'
  )
end

project.recreate_user_schemes
project.save
Xcodeproj::XCScheme.share_scheme(project_path, 'VitaplateNative')
Xcodeproj::XCScheme.share_scheme(project_path, 'VitaplateNativeTests')
puts project_path
