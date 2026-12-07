Pod::Spec.new do |s|
  s.name = 'dtv_catpaw_node'
  s.version = '0.1.0'
  s.summary = 'Embedded Node.js runtime for DTV CatPaw sources'
  s.homepage = 'https://github.com/nodejs-mobile/nodejs-mobile'
  s.license = { :type => 'MIT' }
  s.author = 'DTV'
  s.source = { :path => '.' }
  s.platform = :ios, '15.0'
  s.static_framework = true
  s.dependency 'Flutter'
  s.source_files = 'DtvCatPawNode.{h,mm}'
  s.public_header_files = 'DtvCatPawNode.h'
  s.vendored_frameworks = 'ios-sdk/NodeMobile.xcframework'
  s.pod_target_xcconfig = { 'CLANG_CXX_LANGUAGE_STANDARD' => 'c++17' }
end
