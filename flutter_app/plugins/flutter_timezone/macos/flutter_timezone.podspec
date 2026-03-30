Pod::Spec.new do |s|
  s.name             = 'flutter_timezone'
  s.version          = '1.0.8'
  s.summary          = 'A patched local copy of flutter_timezone.'
  s.description      = 'Get the native timezone from macOS.'
  s.homepage         = 'https://github.com/tjarvstrand/flutter_timezone'
  s.license          = { :type => 'BSD' }
  s.author           = { 'Thomas Järvstrand' => 'tjarvstrand@gmail.com' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.dependency 'FlutterMacOS'
  s.platform = :osx, '10.11'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.swift_version = '5.0'
end
