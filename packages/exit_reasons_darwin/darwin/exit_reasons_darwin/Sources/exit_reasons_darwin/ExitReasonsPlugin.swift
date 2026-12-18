#if os(iOS)
import Flutter
#elseif os(macOS)
import FlutterMacOS
#endif

/// The native half of `exit_reasons` on iOS and macOS.
///
/// It does not read anything yet: the Dart side answers every call itself
/// with an empty list. MetricKit will be subscribed here.
public class ExitReasonsPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {}
}
