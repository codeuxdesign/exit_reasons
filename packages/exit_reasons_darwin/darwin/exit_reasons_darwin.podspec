Pod::Spec.new do |s|
  s.name             = 'exit_reasons_darwin'
  s.version          = '0.1.0'
  s.summary          = 'The iOS and macOS package of exit_reasons. It does not report anything yet.'
  s.description      = <<-DESC
The iOS and macOS package of the exit_reasons Flutter plugin. It does not report
anything yet; the MetricKit implementation is planned.
                       DESC
  s.homepage         = 'https://github.com/codeuxdesign/exit_reasons'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'codeux.design' => 'https://github.com/codeuxdesign' }
  s.source           = { :path => '.' }
  s.source_files     = 'exit_reasons_darwin/Sources/exit_reasons_darwin/**/*.swift'
  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'
  s.ios.deployment_target = '13.0'
  s.osx.deployment_target = '10.15'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.swift_version = '5.0'
end
