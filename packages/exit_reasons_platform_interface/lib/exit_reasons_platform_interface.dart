/// The contract each platform implementation of `exit_reasons` implements.
///
/// Apps depend on `exit_reasons`, not on this package. A platform package
/// extends [ExitReasonsPlatform] and sets [ExitReasonsPlatform.instance] when
/// it registers.
library;

import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'src/exit_record.dart';

export 'src/exit_record.dart';
export 'src/phase.dart';

/// What a platform implementation of `exit_reasons` provides.
abstract class ExitReasonsPlatform extends PlatformInterface {
  /// Constructs a platform implementation. Subclasses pass nothing.
  ExitReasonsPlatform() : super(token: _token);

  static final Object _token = Object();

  static ExitReasonsPlatform _instance = NoExitReasons();

  /// The implementation in use. On a platform with no implementation package
  /// this is [NoExitReasons], which reports nothing rather than throwing.
  static ExitReasonsPlatform get instance => _instance;

  /// Sets the implementation. Platform packages call this when they register.
  static set instance(ExitReasonsPlatform instance) {
    PlatformInterface.verify(instance, _token);
    _instance = instance;
  }

  /// The ends of earlier runs that have not been acknowledged, newest first.
  ///
  /// Calling this twice without [acknowledge] in between returns the same
  /// records.
  Future<List<ExitRecord>> pending();

  /// Acknowledges [upTo] and every older record that [pending] returned in
  /// this run, so [pending] does not return them again. Acknowledging an older
  /// record after a newer one never takes the newer one back.
  Future<void> acknowledge(ExitRecord upTo);

  /// Records [phase] as what this run is doing, so that if it ends now the
  /// record of its end carries [ExitRecord.phase]. Null clears it.
  ///
  /// The app-facing package has already passed [phase] through [checkPhase].
  Future<void> setPhase(String? phase);
}

/// The implementation for a platform with no `exit_reasons` package: it has
/// no records and remembers nothing.
class NoExitReasons extends ExitReasonsPlatform {
  @override
  Future<List<ExitRecord>> pending() async => const [];

  @override
  Future<void> acknowledge(ExitRecord upTo) async {}

  @override
  Future<void> setPhase(String? phase) async {}
}
