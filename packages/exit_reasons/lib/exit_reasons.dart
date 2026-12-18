/// How an app's earlier runs ended: crashes, memory kills, hangs, the person
/// swiping the app away, updates.
///
/// **Experimental, and Android only so far.** On Android 11 (API 30) and
/// later the records come from `ApplicationExitInfo`. iOS and macOS return an
/// empty list until the MetricKit implementation exists, and so does every
/// other platform and every Android release before 11.
///
/// ```dart
/// final exits = await ExitReasons.pending();
/// for (final exit in exits) {
///   count(exit.reason.wireName, side: exit.side, build: exit.build);
/// }
/// // Only once the counts are safely stored:
/// if (exits.isNotEmpty) {
///   await ExitReasons.acknowledge(exits.first);
/// }
/// ```
library;

import 'package:exit_reasons_platform_interface/exit_reasons_platform_interface.dart';

export 'package:exit_reasons_platform_interface/exit_reasons_platform_interface.dart'
    show ExitFrame, ExitReason, ExitRecord, ExitSide, ExitTrace;

/// How earlier runs of this app ended.
abstract final class ExitReasons {
  /// The ends of earlier runs that have not been acknowledged, newest first.
  ///
  /// The same records come back on every call, and at every launch, until
  /// [acknowledge] covers them. That is deliberate: acknowledge only after
  /// whatever you made of the records is safely stored, so a run that dies in
  /// between reports them again rather than losing them.
  ///
  /// Empty where the platform reports nothing (see the library docs).
  static Future<List<ExitRecord>> pending() =>
      ExitReasonsPlatform.instance.pending();

  /// Acknowledges [upTo] and every record older than it. Pass the first
  /// (newest) record from [pending] to acknowledge them all.
  static Future<void> acknowledge(ExitRecord upTo) =>
      ExitReasonsPlatform.instance.acknowledge(upTo);

  /// Records what this run is doing, such as `export`, so that if it ends
  /// now its record carries it as [ExitRecord.phase]. Null clears it.
  ///
  /// At most 64 bytes in UTF-8, and not empty; anything else throws an
  /// [ArgumentError]. On Android it is written with the build into the
  /// process state summary (`ActivityManager.setProcessStateSummary`), which
  /// this plugin then owns: an app that writes its own summary as well will
  /// overwrite it. Write a phase name, never anything the person typed: the
  /// platform keeps it with the exit record.
  static Future<void> setPhase(String? phase) =>
      ExitReasonsPlatform.instance.setPhase(phase);
}
