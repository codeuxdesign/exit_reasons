import 'package:meta/meta.dart';

/// Why a process ended, as one of a closed set shared across platforms.
///
/// A platform reason with no matching meaning here is [other], never its raw
/// code: the raw values travel separately on [ExitRecord] so they can be
/// logged, but anything counted from [ExitReason] stays a closed set.
enum ExitReason {
  /// The app ended itself, for example by calling `exit`.
  normal('normal'),

  /// An uncaught exception in managed code (Java or Kotlin on Android).
  crash('crash'),

  /// A crash in native code.
  crashNative('crash-native'),

  /// The system ended the app for using too much memory.
  memory('memory'),

  /// The system ended the app to free memory for something else.
  memoryPressure('memory-pressure'),

  /// The app stopped responding: an ANR on Android, a watchdog on Apple.
  hang('hang'),

  /// The system ended the app for using too much CPU.
  cpu('cpu'),

  /// The app ran out of background execution time.
  backgroundTime('background-time'),

  /// The app was ended for holding a file lock while suspended.
  lockedFile('locked-file'),

  /// The app was ended for an invalid memory access.
  badAccess('bad-access'),

  /// The app was ended for an illegal instruction.
  illegalInstruction('illegal-instruction'),

  /// The process received a signal. On Android a memory kill arrives as
  /// this, with [ExitRecord.signal] 9, on devices that do not report
  /// low-memory kills; see [ExitRecord.lowMemoryKillReported].
  signaled('signaled'),

  /// The person ended the app: swiped it away, or force-stopped it.
  ///
  /// When [ExitRecord.userIncludesUpdate] is true the platform used the same
  /// reason for an app update, and the two cannot be told apart.
  user('user'),

  /// The app was ended because it was updated.
  update('update'),

  /// The platform counted the exit as abnormal without saying more.
  abnormal('abnormal'),

  /// Any reason without a meaning above.
  other('other');

  const ExitReason(this.wireName);

  /// A stable, lower-case name for the reason, such as `crash-native`, for
  /// use as a key in counts or logs.
  final String wireName;
}

/// Whether the process was in front of the person when it ended.
enum ExitSide {
  /// In the foreground, or running a foreground service.
  foreground,

  /// Anything else: visible behind something, a service, or cached.
  background,
}

/// One earlier run of the app that has ended, as the platform reported it.
@immutable
class ExitRecord {
  /// Creates a record. Platform implementations build these; an app reads
  /// them.
  const ExitRecord({
    required this.reason,
    required this.side,
    required this.timestamp,
    this.pid,
    this.build,
    this.phase,
    this.userIncludesUpdate = false,
    this.lowMemoryKillReported,
    this.signal,
    this.trace,
    this.rawReason,
    this.rawStatus,
    this.rawImportance,
    this.description,
  });

  /// Why the process ended.
  final ExitReason reason;

  /// Whether it was in the foreground when it ended.
  final ExitSide side;

  /// When it ended, in UTC.
  final DateTime timestamp;

  /// The process id, where the platform reports one.
  final int? pid;

  /// The app's build as the ended process recorded it, the version name, a
  /// plus and the build number (for example `2.4.0+512`), or null when the
  /// process recorded none. It is the build that ended, which may not be the one running now.
  final String? build;

  /// The phase the ended process last set with `ExitReasons.setPhase`, or
  /// null when it set none.
  final String? phase;

  /// True when the platform reports an app update under the same reason as
  /// the person ending the app, so [ExitReason.user] may be either (Android 11
  /// to 13).
  final bool userIncludesUpdate;

  /// Android: whether this device reports memory kills as
  /// [ExitReason.memory]. Where it is false, a memory kill arrives as
  /// [ExitReason.signaled] with [signal] 9. Null on other platforms.
  final bool? lowMemoryKillReported;

  /// The signal number, when [reason] is [ExitReason.signaled].
  final int? signal;

  /// The crashing thread's backtrace for a native crash, or the main
  /// thread's for a hang, when the platform kept one.
  final ExitTrace? trace;

  /// The platform's own reason code, for logging. Android:
  /// `ApplicationExitInfo.getReason()`.
  final int? rawReason;

  /// The platform's exit status, for logging. Android:
  /// `ApplicationExitInfo.getStatus()`, an exit code or a signal number.
  final int? rawStatus;

  /// The platform's importance code, for logging. Android:
  /// `ApplicationExitInfo.getImportance()`.
  final int? rawImportance;

  /// The platform's free-text description of the exit.
  ///
  /// Written by the system and not by the app, but free text: log it locally
  /// rather than sending it anywhere.
  final String? description;

  @override
  String toString() =>
      'ExitRecord(${reason.wireName}, ${side.name}, $timestamp, pid=$pid, '
      'build=$build, phase=$phase, raw=$rawReason/$rawStatus/$rawImportance)';
}

/// The backtrace of one thread at the moment a process ended.
@immutable
class ExitTrace {
  /// Creates a trace.
  const ExitTrace({required this.frames, this.threadName, this.signalName});

  /// The thread's name, such as `main`, when known.
  final String? threadName;

  /// The signal's name for a native crash, such as `SIGSEGV`.
  final String? signalName;

  /// The frames, innermost first.
  final List<ExitFrame> frames;
}

/// One frame of an [ExitTrace].
///
/// A native frame carries [module], [relativePc] and, where the platform had
/// them, [buildId], [symbol] and [symbolOffset]. A managed (Java or Kotlin)
/// frame carries [symbol] and [source].
@immutable
class ExitFrame {
  /// Creates a frame.
  const ExitFrame({
    this.module,
    this.buildId,
    this.relativePc,
    this.symbol,
    this.symbolOffset,
    this.source,
  });

  /// The full path of the binary the frame is in, as the platform reported
  /// it. On Android an app's own libraries sit under a path that is random
  /// per install; see [moduleName].
  final String? module;

  /// The binary's build id, which identifies the symbols that match it.
  final String? buildId;

  /// The program counter relative to the start of [module].
  final int? relativePc;

  /// The function, or for a managed frame the fully qualified method.
  final String? symbol;

  /// The offset into [symbol], for a native frame.
  final int? symbolOffset;

  /// The source location of a managed frame, such as `Foo.java:12`.
  final String? source;

  /// The file name of [module], without its directory.
  String? get moduleName {
    final m = module;
    if (m == null) {
      return null;
    }
    final slash = m.lastIndexOf('/');
    return slash < 0 ? m : m.substring(slash + 1);
  }

  @override
  String toString() {
    if (module == null) {
      return 'at $symbol${source == null ? '' : '($source)'}';
    }
    final pc = relativePc?.toRadixString(16).padLeft(16, '0') ?? '?';
    final sym = symbol == null ? '' : ' ($symbol+${symbolOffset ?? 0})';
    final id = buildId == null ? '' : ' (BuildId: $buildId)';
    return 'pc $pc  $module$sym$id';
  }
}
