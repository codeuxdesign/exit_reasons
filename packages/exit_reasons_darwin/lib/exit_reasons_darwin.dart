/// The iOS and macOS package of `exit_reasons`. **It does not report
/// anything yet**: [ExitReasonsDarwin.pending] always returns an empty list.
///
/// The MetricKit implementation is planned and not written. Until it is, an
/// empty list on iOS or macOS means "not implemented", not "no exits".
library;

import 'package:exit_reasons_platform_interface/exit_reasons_platform_interface.dart';

/// The iOS and macOS implementation of [ExitReasonsPlatform], which does not
/// report anything yet.
class ExitReasonsDarwin extends ExitReasonsPlatform {
  /// Registers this as [ExitReasonsPlatform.instance]. Called by Flutter's
  /// plugin registrant.
  static void registerWith() {
    ExitReasonsPlatform.instance = ExitReasonsDarwin();
  }

  /// Always empty: MetricKit is not read yet.
  @override
  Future<List<ExitRecord>> pending() async => const [];

  /// Does nothing, because [pending] returns nothing.
  @override
  Future<void> acknowledge(Iterable<ExitRecord> records) async {}

  /// Does nothing yet.
  @override
  Future<void> setPhase(String? phase) async {}
}
