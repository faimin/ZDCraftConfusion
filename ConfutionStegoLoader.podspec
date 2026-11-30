Pod::Spec.new do |s|
  s.name = 'ConfutionStegoLoader'
  s.version = '1.0.0'
  s.summary = 'Authenticated PNG/JPEG resource loader for the Confution-owned v1 format.'
  s.description = 'AES-256-GCM resource extraction. No embedded keys, source execution, downloads or original Confution format compatibility.'
  s.homepage = 'https://example.invalid/confution-native'
  s.author = 'Confution Native contributors'
  s.license = { :type => 'Proprietary', :text => 'Local development integration only; no redistribution license is granted by this specification.' }
  s.source = { :git => 'https://example.invalid/confution-native.git', :tag => s.version.to_s }
  s.ios.deployment_target = '15.0'
  s.osx.deployment_target = '15.0'
  s.swift_version = '6.0'
  s.source_files = 'Sources/ConfutionCore/Steganography/*.swift'
  s.frameworks = 'Foundation', 'CryptoKit', 'Compression'
end
