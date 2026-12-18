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
    final h = await _channel.invokeMapMethod<String, Object?>('history');
    if (h == null) {
      return const [];
    }
    final sdk = h['sdk']! as int;
    final lowMemoryKillReported = h['lowMemoryKillReportSupported'] as bool?;
    final history = [
      for (final m in (h['records'] as List<Object?>? ?? const []))
        RawExit.fromMap(m! as Map<Object?, Object?>),
    ];
    final watermark = h['watermark'] as Map<Object?, Object?>?;
    final fresh = newerThan(
      history,
      watermarkTimestamp: watermark?['timestamp'] as int?,
      watermarkPid: watermark?['pid'] as int?,
    );
    return [
      for (final raw in fresh)
        toRecord(
          raw,
          sdk: sdk,
          lowMemoryKillReported: lowMemoryKillReported ?? false,
          trace: await _trace(raw, sdk),
        ),
    ];
  }

  /// The trace for a native crash (from API 31) or an ANR, or null when there
  /// is none, Android has overwritten it, or it cannot be read.
  Future<ExitTrace?> _trace(RawExit raw, int sdk) async {
    final native = raw.reason == AndroidReason.crashNative && sdk >= 31;
    final anr = raw.reason == AndroidReason.anr;
    if (!native && !anr) {
      return null;
    }
    final bytes = await _channel.invokeMethod<Uint8List>(
      'trace',
      {'timestamp': raw.timestamp, 'pid': raw.pid},
    );
    if (bytes == null) {
      return null;
    }
    try {
      return native
          ? crashingThreadOfTombstone(bytes)
          : mainThreadOfAnrTrace(utf8.decode(bytes, allowMalformed: true));
    } on FormatException catch (e) {
      debugPrint('exit_reasons: unreadable trace for pid ${raw.pid}: $e');
      return null;
    }
  }

  @override
  Future<void> acknowledge(ExitRecord upTo) async {
    final pid = upTo.pid;
    if (pid == null) {
      throw ArgumentError.value(upTo, 'upTo', 'is not an Android record');
    }
    await _channel.invokeMethod<void>('acknowledge', {
      'timestamp': upTo.timestamp.millisecondsSinceEpoch,
      'pid': pid,
    });
  }

  @override
  Future<void> setPhase(String? phase) async {
    StateSummary.checkPhase(phase);
    await _channel.invokeMethod<void>('setPhase', {'phase': phase});
  }
}
