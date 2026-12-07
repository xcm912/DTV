Pod::Spec.new do |s|
  s.name = 'dtv_hiker_js'
  s.version = '0.1.0'
  s.summary = 'QuickJS-NG runtime for DTV mini-program rules'
  s.homepage = 'https://github.com/xcm912/DTV'
  s.license = { :type => 'MIT', :file => 'quickjs-0.12.1/LICENSE' }
  s.author = 'DTV'
  s.source = { :path => '.' }
  s.platform = :ios, '15.0'
  s.static_framework = true
  s.source_files = 'hiker_js.c', 'quickjs-0.12.1/*.{c,h}'
  s.private_header_files = 'quickjs-0.12.1/*.h'
  s.pod_target_xcconfig = {
    'GCC_C_LANGUAGE_STANDARD' => 'gnu11',
    'HEADER_SEARCH_PATHS' => '"$(PODS_TARGET_SRCROOT)/quickjs-0.12.1"',
  }
  s.user_target_xcconfig = {
    'OTHER_LDFLAGS' => '$(inherited) -Wl,-u,_dtv_hiker_eval,-u,_dtv_hiker_free',
  }
end
