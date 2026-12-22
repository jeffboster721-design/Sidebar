# Rebuilds Sidebar.xcodeproj from the folders. Needed only if you want to recreate the project:
#   gem install xcodeproj && ruby Tools/generate_project.rb
require "xcodeproj"

Dir.chdir(File.expand_path("..", __dir__))
project = Xcodeproj::Project.new("Sidebar.xcodeproj")
target = project.new_target(:application, "Sidebar", :ios, "17.0")
target.frameworks_build_phase.clear

sources = lambda do |folder, group|
  Dir.children(folder).sort.each do |name|
    path = File.join(folder, name)
    if name.end_with?(".xcassets")
      target.resources_build_phase.add_file_reference(group.new_reference(name))
    elsif File.directory?(path)
      sources.call(path, group.new_group(name, name))
    elsif name.end_with?(".swift")
      target.source_build_phase.add_file_reference(group.new_reference(name))
    end
  end
end
sources.call("App", project.main_group.new_group("App", "App"))
sources.call("Core/Sources/CouncilCore", project.main_group.new_group("Core", "Core/Sources/CouncilCore"))

settings = project.main_group.new_reference("Config.xcconfig")
target.build_configurations.each do |config|
  config.base_configuration_reference = settings
  config.build_settings.merge!(
    "PRODUCT_NAME" => "$(TARGET_NAME)",
    "GENERATE_INFOPLIST_FILE" => "YES",
    "INFOPLIST_FILE" => "App/Info.plist",
    "INFOPLIST_KEY_CFBundleDisplayName" => "Sidebar",
    "INFOPLIST_KEY_UILaunchScreen_Generation" => "YES",
    "INFOPLIST_KEY_UIApplicationSceneManifest_Generation" => "YES",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone" => "UIInterfaceOrientationPortrait",
    "INFOPLIST_KEY_ITSAppUsesNonExemptEncryption" => "NO",
    "MARKETING_VERSION" => "1.0",
    "CURRENT_PROJECT_VERSION" => "1",
    "CODE_SIGN_STYLE" => "Automatic",
    "SWIFT_VERSION" => "5.0",
    "TARGETED_DEVICE_FAMILY" => "1",
    "ASSETCATALOG_COMPILER_APPICON_NAME" => "AppIcon",
    "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME" => "AccentColor",
    "ENABLE_PREVIEWS" => "YES"
  )
end
project.save
Xcodeproj::XCScheme.new.tap do |scheme|
  scheme.add_build_target(target)
  scheme.set_launch_target(target)
  scheme.save_as(project.path, "Sidebar")
end
