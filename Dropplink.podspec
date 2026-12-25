Pod::Spec.new do |s|
  s.name             = 'Dropplink'
  s.version          = '0.2.1'
  s.summary          = 'Install attribution, deferred deep links and in-app events for apps using Dropplink links.'
  s.description      = <<-DESC
    Dropplink attributes app installs to the Dropplink link that drove them, delivers deferred deep links
    after a fresh install, resolves Universal Link opens and sends in-app events and user identify
    through an offline-safe queue. No third-party dependencies.
  DESC
  s.homepage         = 'https://ondropp.app'
  s.license          = { :type => 'Proprietary', :text => 'Copyright Dropp Services Private Limited. All rights reserved.' }
  s.author           = { 'Dropplink' => 'sdk@ondropp.app' }
  # The tag is the shared release tag (docs/releasing.md).
  s.source           = { :git => 'https://github.com/ondropp/dropplink-sdks.git', :tag => "v#{s.version}" }

  s.ios.deployment_target = '13.0'
  s.swift_versions   = ['5.9', '6.0']
  s.frameworks       = 'Foundation', 'CryptoKit', 'UIKit'

  # CocoaPods trunk resolves paths from the repository root; ios/Dropplink.podspec is for `:path =>` installs.
  s.default_subspec  = 'Core'

  s.subspec 'Core' do |core|
    core.source_files     = 'ios/Sources/Dropplink/**/*.swift'
    core.resource_bundles = { 'Dropplink_Privacy' => ['ios/Sources/Dropplink/PrivacyInfo.xcprivacy'] }
  end

  # For the app's Notification Service Extension target: pod 'Dropplink/NotificationService'.
  s.subspec 'NotificationService' do |ext|
    ext.source_files = 'ios/Sources/DropplinkNotificationService/**/*.swift'
    ext.frameworks   = 'Foundation', 'UserNotifications'
  end
end
