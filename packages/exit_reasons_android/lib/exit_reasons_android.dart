/// The Android implementation of `exit_reasons`, from
/// `ActivityManager.getHistoricalProcessExitReasons` (Android 11, API 30).
///
/// Apps depend on `exit_reasons`, which endorses this package; they do not
/// need to name it.
library;

import 'dart:convert';

import 'package:exit_reasons_platform_interface/exit_reasons_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'src/anr_trace.dart';
import 'src/records.dart';
import 'src/tombstone.dart';

/// The Android implementation of [ExitReasonsPlatform].
class ExitReasonsAndroid extends ExitReasonsPlatform {
  /// Creates the implementation. [channel] is for tests.
  ExitReasonsAndroid({@visibleForTesting MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName);

  /// The method channel's name.
  static const channelName = 'design.codeux.exit_reasons/android';

  final MethodChannel _channel;

  /// Registers this as [ExitReasonsPlatform.instance]. Called by Flutter's
  /// plugin registrant.
  static void registerWith() {
    ExitReasonsPlatform.instance = ExitReasonsAndroid();
  }

  /// The keys of every exit [pending] has returned in this run, which are the
  /// only ones [acknowledge] may cover without being named.
  final _handedOut = <String>{};

  /// Acknowledgements run one at a time, because each rewrites the stored
  /// set from what the previous one left.
  Future<void> _acknowledging = Future.value();

  @override
  Future<List<ExitRecord>> pending() async {
    final h = await _history();
    final fresh = unacknowledged(h.history, h.acknowledged);
    final records = [
      for (final raw in fresh)
        toRecord(
          raw,
          sdk: h.sdk,
          lowMemoryKillReported: h.lowMemoryKillReported,
          trace: await _trace(raw, h.sdk),
        ),
    ];
    _handedOut.addAll(fresh.map((e) => e.key));
    return records;
  }

  Future<
      ({
        int sdk,
        bool lowMemoryKillReported,
        List<RawExit> history,
        Set<String> acknowledged,
      })> _history() async {
    final h = await _channel.invokeMapMethod<String, Object?>('history');
    return (
      sdk: h?['sdk'] as int? ?? 0,
      lowMemoryKillReported:
          h?['lowMemoryKillReportSupported'] as bool? ?? false,
      history: [
        for (final m in (h?['records'] as List<Object?>? ?? const []))
          RawExit.fromMap(m! as Map<Object?, Object?>),
      ],
      acknowledged: {
        for (final k in (h?['acknowledged'] as List<Object?>? ?? const []))
          k! as String,
      },
    );
  }

  /// The trace for a native crash (from API 31) or an ANR, or null when there
  /// is none, Android has overwritten it, or it cannot be read.
  ///
  /// A trace that cannot be read never fails [pending]: the exit is still
  /// reported, without it, so the app can count it and acknowledge it.
  Future<ExitTrace?> _trace(RawExit raw, int sdk) async {
    final native = raw.reason == AndroidReason.crashNative && sdk >= 31;
    final anr = raw.reason == AndroidReason.anr;
    if (!native && !anr) {
      return null;
    }
    try {
      final bytes = await _channel.invokeMethod<Uint8List>(
        'trace',
        {'timestamp': raw.timestamp, 'pid': raw.pid},
      );
      if (bytes == null) {
        return null;
      }
      return native
          ? crashingThreadOfTombstone(bytes)
          : mainThreadOfAnrTrace(utf8.decode(bytes, allowMalformed: true));
    } on FormatException catch (e) {
      debugPrint('exit_reasons: unreadable trace for pid ${raw.pid}: $e');
      return null;
    } on PlatformException catch (e) {
      debugPrint('exit_reasons: could not read trace for pid ${raw.pid}: $e');
      return null;
    }
  }

  @override
  Future<void> acknowledge(ExitRecord upTo) {
    final pid = upTo.pid;
    if (pid == null) {
      throw ArgumentError.value(upTo, 'upTo', 'is not an Android record');
    }
    final key = exitKey(upTo.timestamp.millisecondsSinceEpoch, pid);
    final done = _acknowledging.then((_) async {
      final h = await _history();
      final keys = acknowledgeUpTo(
        history: h.history,
        acknowledged: h.acknowledged,
        handedOut: _handedOut,
        upTo: key,
      );
      await _channel.invokeMethod<void>('acknowledge', {
        'keys': keys.toList(),
      });
    });
    // A failed acknowledgement fails its own caller, not the next one.
    _acknowledging = done.catchError((Object _) {});
    return done;
  }

  @override
  Future<void> setPhase(String? phase) async {
    checkPhase(phase);
    await _channel.invokeMethod<void>('setPhase', {'phase': phase});
  }
}
