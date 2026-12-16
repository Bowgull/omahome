#!/usr/bin/env ruby
# Wires OmaHome's own Swift files and the OmaHomeActivity lock-screen widget into App.xcodeproj (adapted from Waymark's
# add_widget_target.rb). Safe to run twice. Run from ios/App: ruby tools/wire_project.rb
require 'xcodeproj'
project = Xcodeproj::Project.open(File.expand_path('../App.xcodeproj', __dir__))
app = project.targets.find { |t| t.name == 'App' } or raise 'no App target'
group = project.main_group.find_subpath('App', false) or raise 'no App group'

APP_FILES = %w[AppViewController.swift OmaHomeStore.swift OmaHomeAttributes.swift OmaHomeIntents.swift
               OmaSpeechPlugin.swift OmaSpeechAnalyzer.swift OmaTake.swift OmaMousePlugin.swift OmaMousePacket.swift OmaAppPlugin.swift OmaAlerts.swift OmaCard.swift]
SHARED = %w[OmaHomeStore.swift OmaHomeAttributes.swift OmaHomeIntents.swift]
GONE = %w[OmaHomeLive.swift TalkTestController.swift]   # the spike's files, removed 2026-12-01
GONE.each do |f|
  next unless (r = group.files.find { |x| x.path == f })
  project.targets.each { |t| t.source_build_phase.remove_file_reference(r) }
  r.remove_from_project
end
refs = APP_FILES.to_h { |f| [f, group.files.find { |r| r.path == f } || group.new_reference(f)] }
refs.each_value { |r| app.add_file_references([r]) unless app.source_build_phase.files_references.include?(r) }

app.build_configurations.each { |c| c.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '17.0'; c.build_settings['INFOPLIST_KEY_CFBundleDisplayName'] = 'OmaHome' }

widget = project.targets.find { |t| t.name == 'OmaHomeActivity' }
unless widget
  widget = project.new_target(:app_extension, 'OmaHomeActivity', :ios, '17.0', nil, :swift)
  app_id = app.build_configurations.first.build_settings['PRODUCT_BUNDLE_IDENTIFIER']
  widget.build_configurations.each do |c|
    b = c.build_settings
    b['PRODUCT_BUNDLE_IDENTIFIER'] = "#{app_id}.OmaHomeActivity"
    b['INFOPLIST_FILE'] = 'OmaHomeActivity/Info.plist'
    b["PRODUCT_NAME"] = "$(TARGET_NAME)"
    b['IPHONEOS_DEPLOYMENT_TARGET'] = '17.0'
    b['SWIFT_VERSION'] = '5.0'
    b['TARGETED_DEVICE_FAMILY'] = '1'
    b['CODE_SIGN_STYLE'] = 'Automatic'
    b['GENERATE_INFOPLIST_FILE'] = 'NO'
    b['SKIP_INSTALL'] = 'YES'
    b['ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME'] = ''
    b['LD_RUNPATH_SEARCH_PATHS'] = ['$(inherited)', '@executable_path/Frameworks', '@executable_path/../../Frameworks']
    b['CURRENT_PROJECT_VERSION'] = '1'
    b['MARKETING_VERSION'] = '1.0'
  end
  wg = project.main_group.find_subpath('OmaHomeActivity', true)
  wg.set_source_tree('<group>'); wg.set_path('OmaHomeActivity')
  srcs = %w[OmaHomeActivityBundle.swift OmaHomeActivityWidget.swift].map { |f| wg.new_reference(f) }
  wg.new_reference('Info.plist')
  assets = wg.new_reference('Assets.xcassets')
  widget.add_file_references(srcs)
  widget.add_resources([assets])
  app.add_dependency(widget)
  embed = app.new_copy_files_build_phase('Embed Foundation Extensions')
  embed.symbol_dst_subfolder_spec = :plug_ins
  embed.run_only_for_deployment_postprocessing = '0'
  bf = embed.add_file_reference(widget.product_reference)
  bf.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
end
SHARED.each { |f| r = refs[f]; widget.add_file_references([r]) unless widget.source_build_phase.files_references.include?(r) }
wg = project.main_group.find_subpath('OmaHomeActivity', false)
%w[OmaHomeControls.swift].each do |f|
  r = wg.files.find { |x| x.path == f } || wg.new_reference(f)
  widget.add_file_references([r]) unless widget.source_build_phase.files_references.include?(r)
end
# the chime, and the held whisper's own look (2026-12-14)
chime = group.files.find { |r| r.path == 'Sounds/oma-chime.wav' } || group.new_reference('Sounds/oma-chime.wav')
app.add_resources([chime]) unless app.resources_build_phase.files_references.include?(chime)
look = project.targets.find { |t| t.name == 'OmaHomeWhisper' }
unless look
  look = project.new_target(:app_extension, 'OmaHomeWhisper', :ios, '17.0', nil, :swift)
  app_id = app.build_configurations.first.build_settings['PRODUCT_BUNDLE_IDENTIFIER']
  like = widget.build_configurations.to_h { |c| [c.name, c.build_settings] }
  look.build_configurations.each do |c|
    c.build_settings.merge!(like[c.name] || {})
    c.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] = "#{app_id}.OmaHomeWhisper"
    c.build_settings['INFOPLIST_FILE'] = 'OmaHomeWhisper/Info.plist'
  end
  lg = project.main_group.find_subpath('OmaHomeWhisper', true)
  lg.set_source_tree('<group>'); lg.set_path('OmaHomeWhisper')
  look.add_file_references([lg.new_reference('WhisperViewController.swift')])
  lg.new_reference('Info.plist')
  look.add_resources([lg.new_reference('Assets.xcassets')])
  app.add_dependency(look)
  embed = app.copy_files_build_phases.find { |e| e.name == 'Embed Foundation Extensions' }
  embed.add_file_reference(look.product_reference).settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
end
# iOS opens the held look through a class in UserNotificationsUI. Swift only uses a protocol from it, so the linker leaves
# the framework out unless it is named, and the held look crashes and stays white (found in the Simulator, 2026-12-16).
look.build_configurations.each { |c| c.build_settings['OTHER_LDFLAGS'] = ['$(inherited)', '-framework', 'UserNotificationsUI'] }
project.targets.each { |t| t.build_configurations.each { |c| c.build_settings['MARKETING_VERSION'] = '1.2'; c.build_settings['CURRENT_PROJECT_VERSION'] = '4' } }
project.save
puts "wired: App has #{app.source_build_phase.files.count} sources, OmaHomeActivity has #{widget.source_build_phase.files.count}"
