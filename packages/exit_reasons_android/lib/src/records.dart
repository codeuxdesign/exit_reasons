import 'dart:convert';
import 'dart:typed_data';

import 'package:exit_reasons_platform_interface/exit_reasons_platform_interface.dart';

/// The `ApplicationExitInfo.REASON_*` codes this package maps to something
/// other than [ExitReason.other].
abstract final class AndroidReason {
  /// `REASON_EXIT_SELF`: the process called `exit`.
  static const exitSelf = 1;

  /// `REASON_SIGNALED`: the process received a signal.
  static const signaled = 2;

  /// `REASON_LOW_MEMORY`: killed by the low-memory killer, on devices that
  /// report it.
  static const lowMemory = 3;

  /// `REASON_CRASH`: an uncaught Java or Kotlin exception.
  static const crash = 4;

  /// `REASON_CRASH_NATIVE`: a native crash.
  static const crashNative = 5;

  /// `REASON_ANR`: the app stopped responding.
  static const anr = 6;

  /// `REASON_USER_REQUESTED`: the person ended the app; before API 34 also an
  /// update.
  static const userRequested = 10;

  /// `REASON_USER_STOPPED`: the person force-stopped the app.
  static const userStopped = 11;

  /// `REASON_PACKAGE_UPDATED` (API 34): the app was updated.
  static const packageUpdated = 16;

  /// `REASON_MEMORY_LIMITER` (37.2): the app exceeded the system's memory
  /// limits.
  static const memoryLimiter = 17;
}

/// `Build.VERSION_CODES.UPSIDE_DOWN_CAKE`, Android 14, the first release that
/// reports an update as `REASON_PACKAGE_UPDATED` rather than under
/// `REASON_USER_REQUESTED`.
const sdkPackageUpdated = 34;

/// Maps an `ApplicationExitInfo` reason code to the closed set.
///
/// `REASON_EXCESSIVE_RESOURCE_USAGE` is [ExitReason.other] because the
/// subreason that would say whether it was the CPU is not public API.
ExitReason mapReason(int code) => switch (code) {
      AndroidReason.exitSelf => ExitReason.normal,
      AndroidReason.signaled => ExitReason.signaled,
      AndroidReason.lowMemory => ExitReason.memory,
      AndroidReason.memoryLimiter => ExitReason.memory,
      AndroidReason.crash => ExitReason.crash,
      AndroidReason.crashNative => ExitReason.crashNative,
      AndroidReason.anr => ExitReason.hang,
      AndroidReason.userRequested => ExitReason.user,
      AndroidReason.userStopped => ExitReason.user,
      AndroidReason.packageUpdated => ExitReason.update,
      _ => ExitReason.other,
    };

/// `RunningAppProcessInfo.IMPORTANCE_FOREGROUND` and
/// `IMPORTANCE_FOREGROUND_SERVICE` are the foreground; everything else is
/// the background.
ExitSide mapImportance(int importance) => importance == 100 || importance == 125
    ? ExitSide.foreground
    : ExitSide.background;

/// The process state summary this package writes, and reads back from a
/// record: a version marker, the build and the phase, separated by U+001F.
///
/// Android caps the summary at 128 bytes. The phase is capped at
/// [maxPhaseBytes] by [checkPhase], and the Kotlin side shortens the build
/// when a long version name would overflow what is left.
abstract final class StateSummary {
  /// The first field, naming this format.
  static const marker = 'er1';

  /// Between the fields: U+001F, the unit separator, which [checkPhase]
  /// refuses in a phase.
  static const separator = '\u001f';

  /// The summary for [build] and [phase].
  static String encode(String build, String? phase) =>
      '$marker$separator$build$separator${phase ?? ''}';

  /// The build and phase in [bytes], or nulls when [bytes] is absent or was
  /// not written by this package.
  static ({String? build, String? phase}) decode(Uint8List? bytes) {
    if (bytes == null) {
      return (build: null, phase: null);
    }
    final parts = utf8.decode(bytes, allowMalformed: true).split(separator);
    if (parts.length != 3 || parts[0] != marker) {
      return (build: null, phase: null);
    }
    return (
      build: parts[1].isEmpty ? null : parts[1],
      phase: parts[2].isEmpty ? null : parts[2],
    );
  }
}

/// One `ApplicationExitInfo` as the Kotlin side sends it.
class RawExit {
  /// Reads the map the Kotlin side sends.
  RawExit.fromMap(Map<Object?, Object?> m)
      : timestamp = m['timestamp']! as int,
        pid = m['pid']! as int,
        reason = m['reason']! as int,
        status = m['status']! as int,
        importance = m['importance']! as int,
        processName = m['processName'] as String?,
        description = m['description'] as String?,
        summary = m['summary'] as Uint8List?;

  /// Creates a raw exit, for tests.
  RawExit({
    required this.timestamp,
    required this.pid,
    required this.reason,
    this.status = 0,
    this.importance = 400,
    this.processName,
    this.description,
    this.summary,
  });

  /// `getTimestamp()`, milliseconds since the epoch.
  final int timestamp;

  /// `getPid()`.
  final int pid;

  /// `getReason()`.
  final int reason;

  /// `getStatus()`.
  final int status;

  /// `getImportance()`.
  final int importance;

  /// `getProcessName()`.
  final String? processName;

  /// `getDescription()`.
  final String? description;

  /// `getProcessStateSummary()`.
  final Uint8List? summary;

  /// The name an acknowledgement stores this exit under.
  String get key => exitKey(timestamp, pid);
}

/// The name an acknowledgement stores an exit under: its timestamp and pid
/// together, because neither alone is unique.
String exitKey(int timestamp, int pid) => '$timestamp/$pid';

/// The exits in [history] that are not [acknowledged].
///
/// Acknowledgements are a set of exits rather than a watermark, because
/// Android sorts its history by timestamp: an exit recorded after the wall
/// clock was set back sorts below ones already acknowledged, and a watermark
/// would never report it.
List<RawExit> unacknowledged(List<RawExit> history, Set<String> acknowledged) =>
    [
      for (final e in history)
        if (!acknowledged.contains(e.key)) e,
    ];

/// The acknowledged set after acknowledging [upTo]: what was already
/// acknowledged, [upTo], and every exit Android lists after [upTo] (older) that
/// was [handedOut] to the app in this run.
///
/// Only exits still in [history] are kept, so the set never outgrows
/// Android's buffer. An exit the app was never handed is never acknowledged,
/// even when it sorts after [upTo]; that is the exit recorded after the clock
/// went back, or one from another process of the app that ended while this
/// one ran.
Set<String> acknowledgeUpTo({
  required List<RawExit> history,
  required Set<String> acknowledged,
  required Set<String> handedOut,
  required String upTo,
}) {
  final keys = [for (final e in history) e.key];
  final result = {
    for (final k in keys)
      if (acknowledged.contains(k)) k,
  };
  final at = keys.indexOf(upTo);
  if (at >= 0) {
    result.add(upTo);
    for (final k in keys.skip(at + 1)) {
      if (handedOut.contains(k)) {
        result.add(k);
      }
    }
  }
  return result;
}

/// The [ExitRecord] for [raw], read on a device at API level [sdk].
ExitRecord toRecord(
  RawExit raw, {
  required int sdk,
  required bool lowMemoryKillReported,
  ExitTrace? trace,
}) {
  final reason = mapReason(raw.reason);
  final state = StateSummary.decode(raw.summary);
  return ExitRecord(
    reason: reason,
    side: mapImportance(raw.importance),
    timestamp: DateTime.fromMillisecondsSinceEpoch(raw.timestamp, isUtc: true),
    pid: raw.pid,
    processName: raw.processName,
    build: state.build,
    phase: state.phase,
    userIncludesUpdate: sdk < sdkPackageUpdated,
    lowMemoryKillReported: lowMemoryKillReported,
    signal: reason == ExitReason.signaled ? raw.status : null,
    trace: trace,
    rawReason: raw.reason,
    rawStatus: raw.status,
    rawImportance: raw.importance,
    description: raw.description,
  );
}
