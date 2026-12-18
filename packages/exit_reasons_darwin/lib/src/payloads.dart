import 'dart:convert';

import 'package:exit_reasons_platform_interface/exit_reasons_platform_interface.dart';

/// Which kind of MetricKit payload a [StoredPayload] holds.
enum PayloadKind {
  /// An `MXMetricPayload`: a day's metrics, of which this package reads the
  /// exit counts (`MXAppExitMetric`).
  metric,

  /// An `MXDiagnosticPayload`: crash and hang diagnostics.
  diagnostic,
}

/// One MetricKit payload as the Swift side stored it: Apple's own JSON, and
/// the payload's period read from its dates.
///
/// The period travels beside the JSON because the JSON writes
/// `timeStampBegin` and `timeStampEnd` in the device's time zone without an
/// offset, so the strings alone do not name an instant.
class StoredPayload {
  /// Reads the map the Swift side sends.
  StoredPayload.fromMap(Map<Object?, Object?> m)
    : id = m['id']! as String,
      kind = PayloadKind.values.byName(m['kind']! as String),
      begin = _utc(m['begin']! as int),
      end = _utc(m['end']! as int),
      json = m['json']! as String;

  /// Creates a payload, for tests.
  StoredPayload({
    required this.id,
    required this.kind,
    required this.begin,
    required this.end,
    required this.json,
  });

  static DateTime _utc(int ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);

  /// The name the Swift side stores the payload under.
  final String id;

  /// What the payload is.
  final PayloadKind kind;

  /// `timeStampBegin`, in UTC.
  final DateTime begin;

  /// `timeStampEnd`, in UTC.
  final DateTime end;

  /// `jsonRepresentation()`, as MetricKit delivered it.
  final String json;
}

/// An [ExitRecord] read from a payload, with the names an acknowledgement
/// stores it under: unique within its payload, the same at every read, and
/// named after what MetricKit wrote rather than after how this package maps
/// it, so a later version that maps a key differently still finds it
/// acknowledged.
///
/// An exit count has one key per MetricKit field it counts, such as
/// `exit/foreground/cumulativeBadAccessExitCount`; a diagnostic has one,
/// `crash/<index>` or `hang/<index>`.
typedef KeyedRecord = ({List<String> keys, ExitRecord record});

/// The records in [payload], in the order the payload holds them.
///
/// Throws a [FormatException] when the JSON is malformed or not shaped as
/// MetricKit writes it.
List<KeyedRecord> recordsOf(StoredPayload payload) {
  final json = jsonDecode(payload.json);
  if (json is! Map<String, Object?>) {
    throw const FormatException('a payload is not a JSON object');
  }
  return switch (payload.kind) {
    PayloadKind.metric => exitCounts(json, payload.end),
    PayloadKind.diagnostic => diagnostics(json, payload.end),
  };
}

/// The `MXAppExitMetric` keys this package maps to something other than
/// [ExitReason.other], with what they map to. A key MetricKit adds later is
/// [ExitReason.other].
const exitCountReasons = {
  'cumulativeNormalAppExitCount': ExitReason.normal,
  'cumulativeMemoryResourceLimitExitCount': ExitReason.memory,
  'cumulativeMemoryPressureExitCount': ExitReason.memoryPressure,
  'cumulativeCPUResourceLimitExitCount': ExitReason.cpu,
  'cumulativeBadAccessExitCount': ExitReason.badAccess,
  'cumulativeIllegalInstructionExitCount': ExitReason.illegalInstruction,
  'cumulativeAbnormalExitCount': ExitReason.abnormal,
  'cumulativeAppWatchdogExitCount': ExitReason.hang,
  'cumulativeSuspendedWithLockedFileExitCount': ExitReason.lockedFile,
  'cumulativeBackgroundTaskAssertionTimeoutExitCount':
      ExitReason.backgroundTime,
};

/// One record per reason and side with a count above zero, from a metric
/// payload's `applicationExitMetrics`, each stamped with the payload's [end].
///
/// MetricKit leaves a count of zero out of the JSON. Keys that map to the
/// same reason (only ever unknown ones, as [ExitReason.other]) are summed into
/// one record, and [ExitRecord.description] names the keys it counts. The
/// build is the payload's, unless the day ran more than one version.
List<KeyedRecord> exitCounts(Map<String, Object?> payload, DateTime end) {
  final exits = payload['applicationExitMetrics'];
  if (exits == null) {
    return const [];
  }
  if (exits is! Map<String, Object?>) {
    throw const FormatException('applicationExitMetrics is not an object');
  }
  final build = _multipleVersions(payload['multipleAppVersions'])
      ? null
      : _build(
          payload['appVersion'],
          _map(payload['metaData'])?['appBuildVersion'],
        );
  return [
    for (final (side, field) in const [
      (ExitSide.foreground, 'foregroundExitData'),
      (ExitSide.background, 'backgroundExitData'),
    ]) ...[..._countsOfSide(_map(exits[field]) ?? const {}, side, end, build)],
  ];
}

List<KeyedRecord> _countsOfSide(
  Map<String, Object?> data,
  ExitSide side,
  DateTime end,
  String? build,
) {
  final counts = <ExitReason, int>{};
  final keys = <ExitReason, List<String>>{};
  for (final MapEntry(:key, :value) in data.entries) {
    final count = switch (value) {
      final int n => n,
      final num n => n.toInt(),
      _ => throw FormatException('$key is not a number'),
    };
    if (count <= 0) {
      continue;
    }
    final reason = exitCountReasons[key] ?? ExitReason.other;
    counts[reason] = (counts[reason] ?? 0) + count;
    (keys[reason] ??= []).add(key);
  }
  return [
    // In the enum's order, so the same payload reads the same every time.
    for (final reason in ExitReason.values) ...[
      if (counts[reason] case final count?) ...[
        (
          keys: [
            for (final k in keys[reason]!..sort()) ...['exit/${side.name}/$k'],
          ],
          record: ExitRecord(
            reason: reason,
            side: side,
            timestamp: end,
            count: count,
            build: build,
            description: keys[reason]!.join(', '),
          ),
        ),
      ],
    ],
  ];
}

/// One record per crash diagnostic and per hang diagnostic in a diagnostic
/// payload, each stamped with the payload's [end] and with a count of 0.
///
/// The count is 0 because a diagnostic is the detail of an exit, not one more
/// exit: a crash it describes is also in that day's exit counts, and a hang it
/// describes may have passed without ending the app. Summing
/// [ExitRecord.count] therefore counts each exit once.
List<KeyedRecord> diagnostics(Map<String, Object?> payload, DateTime end) => [
  for (final (i, d) in _list(payload['crashDiagnostics']).indexed) ...[
    (
      keys: ['crash/$i'],
      record: crashRecord(_object(d, 'a crash diagnostic'), end),
    ),
  ],
  for (final (i, d) in _list(payload['hangDiagnostics']).indexed) ...[
    (
      keys: ['hang/$i'],
      record: hangRecord(_object(d, 'a hang diagnostic'), end),
    ),
  ],
];

/// The record of one `MXCrashDiagnostic`.
///
/// `EXC_BAD_ACCESS` is [ExitReason.badAccess] and `EXC_BAD_INSTRUCTION` is
/// [ExitReason.illegalInstruction], as in the exit counts; every other crash
/// is [ExitReason.crashNative]. MetricKit does not say whether the app was in
/// the foreground, so the side is [ExitSide.foreground].
///
/// The record always has a trace, with no frames when MetricKit attributed
/// the crash to no thread, so that every diagnostic is told from an exit
/// count by its trace and keeps its signal's name.
ExitRecord crashRecord(Map<String, Object?> d, DateTime end) {
  final meta = _map(d['diagnosticMetaData']) ?? const {};
  final exceptionType = _int(meta['exceptionType']);
  final signal = _int(meta['signal']);
  final signalName = signalNames[signal] ?? exceptionNames[exceptionType];
  return ExitRecord(
    reason: switch (exceptionType) {
      1 => ExitReason.badAccess,
      2 => ExitReason.illegalInstruction,
      _ => ExitReason.crashNative,
    },
    side: ExitSide.foreground,
    timestamp: end,
    count: 0,
    pid: _int(meta['pid']),
    build: _build(meta['appVersion'], meta['appBuildVersion']),
    trace: ExitTrace(
      frames: crashingThread(_map(d['callStackTree'])),
      signalName: signalName,
    ),
    rawReason: exceptionType,
    rawStatus: signal,
    description: _string(meta['terminationReason']),
  );
}

/// The record of one `MXHangDiagnostic`: [ExitReason.hang] in the
/// foreground, with the hang's duration as MetricKit wrote it (`2.5 sec`) as
/// the description. Like a crash's, its trace is there even with no frames.
ExitRecord hangRecord(Map<String, Object?> d, DateTime end) {
  final meta = _map(d['diagnosticMetaData']) ?? const {};
  return ExitRecord(
    reason: ExitReason.hang,
    side: ExitSide.foreground,
    timestamp: end,
    count: 0,
    pid: _int(meta['pid']),
    build: _build(meta['appVersion'], meta['appBuildVersion']),
    trace: ExitTrace(frames: crashingThread(_map(d['callStackTree']))),
    description: _string(meta['hangDuration']),
  );
}

/// The most frames read from one thread. A crash in a runaway recursion can
/// hold thousands, and the innermost are the ones that say where it was.
const maxFrames = 512;

/// The frames of the thread MetricKit attributes the diagnostic to, innermost
/// first, or none when the tree has no such thread or holds no frames for it.
/// Real payloads have been reported with no thread attributed
/// (FB12739927).
///
/// Only a tree with `callStackPerThread` is read: in one without, the stacks
/// are samples aggregated across threads, not one thread's backtrace. In a
/// per-thread tree each thread's root frame is the innermost frame, and each
/// frame's one sub-frame is its caller. Every other thread is skipped without
/// being read.
List<ExitFrame> crashingThread(Map<String, Object?>? tree) {
  if (tree == null || tree['callStackPerThread'] != true) {
    return const [];
  }
  final threads = _list(tree['callStacks']);
  final attributed = threads
      .map((t) => _object(t, 'a call stack'))
      .where((t) => t['threadAttributed'] == true)
      .firstOrNull;
  if (attributed == null) {
    return const [];
  }
  final frames = <ExitFrame>[];
  var level = _list(attributed['callStackRootFrames']);
  while (level.isNotEmpty && frames.length < maxFrames) {
    final f = _object(level.first, 'a frame');
    frames.add(
      ExitFrame(
        module: _string(f['binaryName']),
        buildId: _string(f['binaryUUID']),
        relativePc: relativePc(f),
      ),
    );
    level = _list(f['subFrames']);
  }
  return frames;
}

/// The smallest value `offsetIntoBinaryTextSegment` can take when it is a
/// load address rather than an offset. A 64-bit Darwin process keeps its
/// first 4 GiB unmapped as the zero page, on arm64 always and on x86_64
/// unless an executable is linked with a smaller one, so no image loads
/// below it; and no text segment reaches that size, so a true offset is
/// always smaller.
const loadAddressFloor = 0x100000000;

/// A frame's program counter relative to its binary's text segment.
///
/// Current iOS sends that as `offsetIntoBinaryTextSegment`; on an iPhone XR
/// with iOS 18.7, `address` minus it was the same page-aligned load address
/// for every frame of a binary. Payloads from older releases have instead
/// held the binary's load address in that field, so a value at or above
/// [loadAddressFloor] is read as one, and the offset is `address` minus it.
/// Without an `address` at or above it, the frame has no offset.
int? relativePc(Map<String, Object?> frame) {
  final offset = _int(frame['offsetIntoBinaryTextSegment']);
  if (offset == null || offset < loadAddressFloor) {
    return offset;
  }
  final address = _int(frame['address']);
  if (address == null || address < offset) {
    return null;
  }
  return address - offset;
}

/// Darwin's signal numbers and their names.
const signalNames = {
  1: 'SIGHUP',
  2: 'SIGINT',
  3: 'SIGQUIT',
  4: 'SIGILL',
  5: 'SIGTRAP',
  6: 'SIGABRT',
  7: 'SIGEMT',
  8: 'SIGFPE',
  9: 'SIGKILL',
  10: 'SIGBUS',
  11: 'SIGSEGV',
  12: 'SIGSYS',
  13: 'SIGPIPE',
  14: 'SIGALRM',
  15: 'SIGTERM',
  24: 'SIGXCPU',
  25: 'SIGXFSZ',
  30: 'SIGUSR1',
  31: 'SIGUSR2',
};

/// Mach exception types and their names, for a crash diagnostic with no
/// signal.
const exceptionNames = {
  1: 'EXC_BAD_ACCESS',
  2: 'EXC_BAD_INSTRUCTION',
  3: 'EXC_ARITHMETIC',
  4: 'EXC_EMULATION',
  5: 'EXC_SOFTWARE',
  6: 'EXC_BREAKPOINT',
  7: 'EXC_SYSCALL',
  8: 'EXC_MACH_SYSCALL',
  9: 'EXC_RPC_ALERT',
  10: 'EXC_CRASH',
  11: 'EXC_RESOURCE',
  12: 'EXC_GUARD',
  13: 'EXC_CORPSE_NOTIFY',
};

/// `appVersion+appBuildVersion`, as Android's records carry the build, or
/// null unless both are there.
String? _build(Object? version, Object? build) =>
    version is String &&
        version.isNotEmpty &&
        build is String &&
        build.isNotEmpty
    ? '$version+$build'
    : null;

/// MetricKit writes `multipleAppVersions` as `"1"` when a day ran more than
/// one version, and leaves it out otherwise.
bool _multipleVersions(Object? v) => switch (v) {
  null || false || 0 || '0' || '' => false,
  _ => true,
};

int? _int(Object? v) => switch (v) {
  final int n => n,
  final num n => n.toInt(),
  _ => null,
};

/// [v] when it is a string, and null for anything else, as [_int] reads a
/// number: one field of a surprising type costs that field, not every record
/// in the payload.
String? _string(Object? v) => switch (v) {
  final String s => s,
  _ => null,
};

Map<String, Object?>? _map(Object? v) => switch (v) {
  null => null,
  final Map<String, Object?> m => m,
  _ => throw const FormatException('expected a JSON object'),
};

Map<String, Object?> _object(Object? v, String what) => switch (v) {
  final Map<String, Object?> m => m,
  _ => throw FormatException('$what is not a JSON object'),
};

List<Object?> _list(Object? v) => switch (v) {
  null => const [],
  final List<Object?> l => l,
  _ => throw const FormatException('expected a JSON array'),
};
