#!/usr/bin/env ruby
# Adds the QuantivitaMac app target and its QuantivitaMacTests target to QuantivitaNative.xcodeproj.
# Run once from QuantivitaNative/. Running it again only adds files that are not in the targets yet.
require 'xcodeproj'

project = Xcodeproj::Project.open('QuantivitaNative.xcodeproj')
TEAM = '85RT3VH5D8'
MACOS = '26.0'

def group_for(project, path)
  path.split('/').inject(project.main_group) { |g, name| g[name] || g.new_group(name, name) }
end

def files(glob) = Dir.glob(glob).sort

app = project.targets.find { |t| t.name == 'QuantivitaMac' } ||
      project.new_target(:application, 'QuantivitaMac', :osx, MACOS, nil, :swift)
tests = project.targets.find { |t| t.name == 'QuantivitaMacTests' } ||
        project.new_target(:unit_test_bundle, 'QuantivitaMacTests', :osx, MACOS, nil, :swift)

app.build_configurations.each do |c|
  c.build_settings.merge!(
    'PRODUCT_BUNDLE_IDENTIFIER' => 'com.bryandijkh.quantivita.mac',
    'PRODUCT_NAME' => 'Quantivita',
    'MARKETING_VERSION' => '0.1.0',
    'CURRENT_PROJECT_VERSION' => '1',
    'DEVELOPMENT_TEAM' => TEAM,
    'CODE_SIGN_STYLE' => 'Automatic',
    'CODE_SIGN_ENTITLEMENTS' => 'QuantivitaMac/QuantivitaMac.entitlements',
    'ENABLE_HARDENED_RUNTIME' => 'YES',
    'GENERATE_INFOPLIST_FILE' => 'YES',
    'INFOPLIST_KEY_CFBundleDisplayName' => 'Quantivita',
    'INFOPLIST_KEY_LSApplicationCategoryType' => 'public.app-category.healthcare-fitness',
    'INFOPLIST_KEY_NSHumanReadableCopyright' => '',
    # Asked for by App Store Connect: an icon, and that the app only uses the system's encryption.
    'ASSETCATALOG_COMPILER_APPICON_NAME' => 'AppIcon',
    'INFOPLIST_KEY_ITSAppUsesNonExemptEncryption' => 'NO',
    'MACOSX_DEPLOYMENT_TARGET' => MACOS,
    'SDKROOT' => 'macosx',
    'SWIFT_VERSION' => '5.0',
    'SWIFT_EMIT_LOC_STRINGS' => 'YES',
    'ENABLE_PREVIEWS' => 'YES'
  )
end

# The tests compile the UI-free core themselves, so they run without launching the app.
tests.build_configurations.each do |c|
  c.build_settings.merge!(
    'PRODUCT_BUNDLE_IDENTIFIER' => 'com.bryandijkh.quantivita.mac.tests',
    'DEVELOPMENT_TEAM' => TEAM,
    'CODE_SIGN_STYLE' => 'Automatic',
    'GENERATE_INFOPLIST_FILE' => 'YES',
    'MACOSX_DEPLOYMENT_TARGET' => MACOS,
    'SDKROOT' => 'macosx',
    'SWIFT_VERSION' => '5.0'
  )
end

def add(project, target, path, resource: false)
  group = group_for(project, File.dirname(path))
  ref = group.files.find { |f| f.path == File.basename(path) } || group.new_file(File.basename(path))
  phase = resource ? target.resources_build_phase : target.source_build_phase
  phase.add_file_reference(ref) unless phase.files_references.include?(ref)
  ref
end

files('QuantivitaMac/{App,Core,UI}/**/*.swift').each { |f| add(project, app, f) }
(files('QuantivitaMac/Resources/*.json') + files('QuantivitaMac/Resources/Fonts/*.{otf,ttf,txt}')).each { |f| add(project, app, f, resource: true) }
add(project, app, 'QuantivitaMac/Resources/Assets.xcassets', resource: true)
ent = 'QuantivitaMac/QuantivitaMac.entitlements'
g = group_for(project, 'QuantivitaMac')
g.new_file(File.basename(ent)) unless g.files.any? { |f| f.path == File.basename(ent) }

files('QuantivitaMac/Core/*.swift').each { |f| add(project, tests, f) }
files('QuantivitaMacTests/*.swift').each { |f| add(project, tests, f) }
files('QuantivitaMacTests/Fixtures/*.json').each { |f| add(project, tests, f, resource: true) }
add(project, tests, 'QuantivitaMac/Resources/SampleTraining.json', resource: true)

project.save

scheme_path = Xcodeproj::XCScheme.shared_data_dir(project.path) + 'QuantivitaMac.xcscheme'
unless File.exist?(scheme_path)
  scheme = Xcodeproj::XCScheme.new
  scheme.add_build_target(app)
  scheme.add_test_target(tests)
  scheme.set_launch_target(app)
  scheme.save_as(project.path, 'QuantivitaMac', true)
end
puts "targets: #{project.targets.map(&:name).join(', ')}"
