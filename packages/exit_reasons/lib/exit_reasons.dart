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
///   add(exit.reason.wireName, exit.count, side: exit.side, build: exit.build);
/// }
/// // Only once the counts are safely stored:
/// await ExitReasons.acknowledge(exits);
/// ```
library;

import 'package:exit_reasons_platform_interface/exit_reasons_platform_interface.dart';

export 'package:exit_reasons_platform_interface/exit_reasons_platform_interface.dart'
    show ExitFrame, ExitReason, ExitRecord, ExitSide, ExitTrace, maxPhaseBytes;

/// How earlier runs of this app ended.
abstract final class ExitReasons {
  /// The ends of earlier runs that have not been acknowledged, newest first.
  ///
  /// The same records come back on every call, and at every launch, until
  /// they are passed to [acknowledge]. That is deliberate: acknowledge only
  /// after whatever you made of the records is safely stored, so a run that
  /// dies in between reports them again rather than losing them.
  ///
  /// Empty where the platform reports nothing (see the library docs).
  static Future<List<ExitRecord>> pending() =>
      ExitReasonsPlatform.instance.pending();

  /// Acknowledges exactly [records], so [pending] does not return them again
  /// in this run or any later one, once the returned future completes.
  ///
  /// Pass the whole list from [pending] once everything made of it is
  /// stored, or one record at a time as each is: only the records named are
  /// acknowledged, in any order, and an acknowledgement is never taken back.
  static Future<void> acknowledge(Iterable<ExitRecord> records) =>
      ExitReasonsPlatform.instance.acknowledge(records);

  /// Records what this run is doing, such as `export`, so that if it ends
  /// now its record carries it as [ExitRecord.phase]. Null clears it.
  ///
  /// Not empty, at most [maxPhaseBytes] in UTF-8, and no control
  /// characters; anything else throws an [ArgumentError] on every platform.
  /// On Android it is written with the build into the process state summary
  /// (`ActivityManager.setProcessStateSummary`), which this plugin then owns:
  /// an app that writes its own summary as well will overwrite it. Write a
  /// phase name, never anything the person typed: the platform keeps it with
  /// the exit record.
  static Future<void> setPhase(String? phase) async {
    checkPhase(phase);
    await ExitReasonsPlatform.instance.setPhase(phase);
  }
}
