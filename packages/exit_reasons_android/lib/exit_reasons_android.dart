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

  @override
  Future<List<ExitRecord>> pending() async {
    final h = await _history();
    return [
      for (final death in unacknowledged(h.history, h.acknowledged)) ...[
        toRecord(
          death,
          sdk: h.sdk,
          lowMemoryKillReported: h.lowMemoryKillReported,
          trace: await _trace(death.lead, h.sdk),
        ),
      ],
    ];
  }

  Future<
    ({
      int sdk,
      bool lowMemoryKillReported,
      List<RawExit> history,
      Set<String> acknowledged,
    })
  >
  _history() async {
    final h = await _channel.invokeMapMethod<String, Object?>('history');
    return (
      sdk: h?['sdk'] as int? ?? 0,
      lowMemoryKillReported:
          h?['lowMemoryKillReportSupported'] as bool? ?? false,
      history: [
        for (final m in (h?['records'] as List<Object?>? ?? const [])) ...[
          RawExit.fromMap(m! as Map<Object?, Object?>),
        ],
      ],
      acknowledged: {
        for (final k in (h?['acknowledged'] as List<Object?>? ?? const [])) ...[
          k! as String,
        ],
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
      final bytes = await _channel.invokeMethod<Uint8List>('trace', {
        'timestamp': raw.timestamp,
        'pid': raw.pid,
      });
      if (bytes == null) {
        return null;
      }
      return native
          ? crashingThreadOfTombstone(bytes)
          : mainThreadOfAnrTrace(utf8.decode(bytes, allowMalformed: true));
    } catch (e) {
      // Anything at all: a trace is a bonus, and a bad one must not keep the
      // exit, and every one after it, from being reported at every launch
      // until Android drops it.
      debugPrint('exit_reasons: no trace for pid ${raw.pid}: $e');
      return null;
    }
  }

  /// Sends the keys of exactly [records], each with every record of the same
  /// pid up to [sameDeathMs] after it, read again from the history: the other
  /// records Android keeps of the same death. The Kotlin side adds them to the
  /// stored set on its one worker thread, so acknowledgements from two engines
  /// cannot overwrite each other, and a [pending] called once this one has
  /// completed reads the set it left.
  @override
  Future<void> acknowledge(Iterable<ExitRecord> records) async {
    final leads = [
      for (final r in records) ...[
        (timestamp: r.timestamp.millisecondsSinceEpoch, pid: _pid(r)),
      ],
    ];
    if (leads.isEmpty) {
      return;
    }
    final h = await _history();
    final keys = {
      for (final lead in leads) ...[
        exitKey(lead.timestamp, lead.pid),
        // Matched by time from the lead rather than by regrouping the new
        // history, so a lead that has aged out of Android's buffer since
        // [pending] still takes the records after it along.
        for (final r in h.history) ...[
          if (sameDeath(lead.timestamp, lead.pid, r)) ...[r.key],
        ],
      ],
    };
    await _channel.invokeMethod<void>('acknowledge', {'keys': keys.toList()});
  }

  static int _pid(ExitRecord r) =>
      r.pid ??
      (throw ArgumentError.value(r, 'records', 'holds a non-Android record'));

  @override
  Future<void> setPhase(String? phase) async {
    checkPhase(phase);
    await _channel.invokeMethod<void>('setPhase', {'phase': phase});
  }
}
