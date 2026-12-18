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
/// [maxPhaseBytes] by [checkPhase], and the Kotlin side shortens the version
/// name, never the build number, when it would overflow what is left.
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

/// How far after a process's first exit record another record of the same pid
/// still describes the same death, in milliseconds.
///
/// A Galaxy S24 Ultra on Android 17 records a Java crash twice for one pid,
/// 13 to 21 ms apart, the second with an empty state summary. Linux does not
/// hand a pid out again within seconds, so ten seconds joins those records
/// and practically never two processes: only a pid handed out again within
/// seconds, or a clock set back between two deaths of a reused pid, could
/// bring them that close.
const sameDeathMs = 10 * 1000;

/// Whether [r] records the same death as a record of [pid] at [timestamp]
/// that came first: the same pid, at most [sameDeathMs] later.
bool sameDeath(int timestamp, int pid, RawExit r) =>
    r.pid == pid &&
    r.timestamp >= timestamp &&
    r.timestamp - timestamp <= sameDeathMs;

/// One process's death: every record Android keeps of it, earliest first.
class Death {
  /// A death recorded by [records], earliest first; never empty.
  Death(this.records) : assert(records.isNotEmpty);

  /// Android's records of this death, earliest first.
  final List<RawExit> records;

  /// The first record, which names the cause and the death.
  RawExit get lead => records.first;

  /// The keys of every record, all acknowledged together.
  Iterable<String> get keys => records.map((r) => r.key);
}

/// The deaths [history] records, newest first: records of one pid within
/// [sameDeathMs] of that pid's first record are one death.
List<Death> deaths(List<RawExit> history) {
  final byTime = [...history]
    ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
  final groups = <List<RawExit>>[];
  final latest = <int, List<RawExit>>{};
  for (final r in byTime) {
    final group = latest[r.pid];
    if (group != null && sameDeath(group.first.timestamp, group.first.pid, r)) {
      group.add(r);
    } else {
      final started = [r];
      groups.add(started);
      latest[r.pid] = started;
    }
  }
  return [for (final g in groups.reversed) Death(g)];
}

/// The deaths in [history] that are not [acknowledged], newest first.
///
/// Acknowledgements are a set of exits rather than a watermark, because
/// Android sorts its history by timestamp: an exit recorded after the wall
/// clock was set back sorts below ones already acknowledged, and a watermark
/// would never report it. A death is acknowledged when any of its records is.
List<Death> unacknowledged(List<RawExit> history, Set<String> acknowledged) => [
      for (final d in deaths(history))
        if (!d.keys.any(acknowledged.contains)) d,
    ];

/// The [ExitRecord] for [death], read on a device at API level [sdk].
///
/// The cause, time and pid are the first record's. The build and phase come
/// from the first record that carries a summary, because a record Android
/// writes after the first can have lost it.
ExitRecord toRecord(
  Death death, {
  required int sdk,
  required bool lowMemoryKillReported,
  ExitTrace? trace,
}) {
  final raw = death.lead;
  final reason = mapReason(raw.reason);
  final state = death.records
      .map((r) => StateSummary.decode(r.summary))
      .firstWhere((s) => s.build != null,
          orElse: () => (build: null, phase: null));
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
