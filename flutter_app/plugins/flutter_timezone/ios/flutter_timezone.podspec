Pod::Spec.new do |s|
  s.name             = 'flutter_timezone'
  s.version          = '1.0.8'
  s.summary          = 'Get the native timezone from iOS.'
  s.description      = 'A patched local copy of flutter_timezone.'
  s.homepage         = 'https://github.com/tjarvstrand/flutter_timezone'
  s.license          = { :type => 'BSD' }
  s.author           = { 'Thomas Järvstrand' => 'tjarvstrand@gmail.com' }
  s.source           = { :path => '.' }
  s.source_files = 'Classes/**/*'
  s.public_header_files = 'Classes/**/*.h'
  s.dependency 'Flutter'
  s.ios.deployment_target = '11.0'
end
