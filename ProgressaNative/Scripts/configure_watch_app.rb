# frozen_string_literal: true

# The Apple Watch app, embedded in the iPhone app. Safe to run again:
#   ruby Scripts/configure_watch_app.rb
def configure_watch_app(project, app)
  watch = project.targets.find { |target| target.name == 'ProgressaWatch' } ||
    project.new_target(:application, 'ProgressaWatch', :watchos, '10.0')
  file = lambda do |path|
    project.files.find { |reference| reference.real_path == project.project_dir + path } ||
      begin
        group = project.main_group.find_subpath(File.dirname(path), true)
        group.path ||= File.basename(File.dirname(path))
        group.set_source_tree('<group>')
        group.new_file(File.basename(path))
      end
  end
  root = project.project_dir
  sources = ->(pattern) { Dir.glob(root + pattern).sort.map { |path| Pathname(path).relative_path_from(root).to_s } }

  # Shared with the iPhone app, so both sides have the same rules for sets, rests and Apple Health.
  shared = sources.call('Shared/WatchLink/*.swift')
  reused = %w[Models/ProgressaModels Models/HealthModels Workout/SetEntry Workout/RestTimer Workout/OutdoorTrack Workout/StrengthHealthPlan]
           .map { |name| "ProgressaNative/#{name}.swift" }
  phone = %w[Workout/StrengthHealthPlan Workout/PhoneWatchLink].map { |name| "ProgressaNative/#{name}.swift" }
  (shared + phone).each { |path| app.source_build_phase.add_file_reference(file.call(path), true) }
  (shared + reused + sources.call('ProgressaWatch/*.swift')).each { |path| watch.source_build_phase.add_file_reference(file.call(path), true) }

  font = 'ProgressaNative/Resources/Assets.xcassets/SpaceGrotesk.dataset/SpaceGrotesk.ttf'
  license = 'ProgressaNative/Resources/Assets.xcassets/SpaceGroteskLicense.dataset/OFL.txt'
  resources = project.main_group.find_subpath('ProgressaWatch', true)
  [font, license].each do |path|
    reference = resources.files.find { |item| item.real_path == root + path } || resources.new_file((root + path).to_s)
    watch.resources_build_phase.add_file_reference(reference, true)
  end
  watch.resources_build_phase.add_file_reference(file.call('ProgressaWatch/Resources/Assets.xcassets'), true)

  watch.build_configurations.each do |config|
    config.build_settings.merge!(
      'PRODUCT_BUNDLE_IDENTIFIER' => 'com.bryandijkh.progressa.watchkitapp',
      'INFOPLIST_FILE' => 'ProgressaWatch/Resources/Info.plist',
      'CODE_SIGN_ENTITLEMENTS' => 'ProgressaWatch/Resources/ProgressaWatch.entitlements',
      'CODE_SIGN_STYLE' => 'Automatic', 'DEVELOPMENT_TEAM' => '85RT3VH5D8',
      'SDKROOT' => 'watchos', 'SUPPORTED_PLATFORMS' => 'watchsimulator watchos', 'TARGETED_DEVICE_FAMILY' => '4',
      'WATCHOS_DEPLOYMENT_TARGET' => '10.0', 'SWIFT_VERSION' => '5.9', 'SKIP_INSTALL' => 'YES',
      'ASSETCATALOG_COMPILER_APPICON_NAME' => 'AppIcon'
    )
  end

  app.add_dependency(watch) unless app.dependencies.any? { |dependency| dependency.target == watch }
  embed = app.copy_files_build_phases.find { |phase| phase.name == 'Embed Watch Content' } || app.new_copy_files_build_phase('Embed Watch Content')
  embed.dst_subfolder_spec = '16'
  embed.dst_path = '$(CONTENTS_FOLDER_PATH)/Watch'
  embed.add_file_reference(watch.product_reference, true).settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
end

if $PROGRAM_NAME == __FILE__
  require 'xcodeproj'
  path = File.expand_path('../ProgressaNative.xcodeproj', __dir__)
  project = Xcodeproj::Project.open(path)
  configure_watch_app(project, project.targets.find { |target| target.name == 'ProgressaNative' })
  project.save
  # A scheme for the watch alone; the existing ones stay as they are.
  scheme = Xcodeproj::XCScheme.new
  scheme.configure_with_targets(project.targets.find { |target| target.name == 'ProgressaWatch' }, nil)
  scheme.save_as(path, 'ProgressaWatch', true)
end
