Pod::Spec.new do |s|
  s.name             = 'kgatewaylib'
  s.version          = '1.0.0'
  s.summary          = 'iOS BLE library for configuring KGateway devices'
  s.description      = <<-DESC
  kgatewaylib scans and configures KGateway devices over BLE using encrypted LocalSec (AES-128-GCM).
  Supports Wi-Fi / Ethernet provisioning, MQTT/HTTP parameters, certificates, reboot, and OTA URL.
                       DESC

  s.homepage         = 'https://github.com/kkmhogen/ios_kgatewaylib'
  s.license          = { :type => 'MIT', :file => 'LICENSE' }
  s.author           = { 'hogen' => 'hogen@kkmcn.com' }
  s.source           = { :git => 'https://github.com/kkmhogen/ios_kgatewaylib.git', :tag => s.version.to_s }

  s.ios.deployment_target = '15.0'
  s.swift_version = '5.0'
  s.source_files = 'kgatewaylib/Classes/**/*'
  s.frameworks = 'CoreBluetooth', 'CryptoKit'
end
