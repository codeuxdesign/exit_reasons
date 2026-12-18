import 'dart:convert';
import 'dart:typed_data';

import 'package:exit_reasons_android/src/records.dart';
import 'package:exit_reasons_platform_interface/exit_reasons_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('mapReason', () {
    const expected = {
      0: ExitReason.other, // UNKNOWN
      1: ExitReason.normal, // EXIT_SELF
      2: ExitReason.signaled, // SIGNALED
      3: ExitReason.memory, // LOW_MEMORY
      4: ExitReason.crash, // CRASH
      5: ExitReason.crashNative, // CRASH_NATIVE
      6: ExitReason.hang, // ANR
      7: ExitReason.other, // INITIALIZATION_FAILURE
      8: ExitReason.other, // PERMISSION_CHANGE
      9: ExitReason.other, // EXCESSIVE_RESOURCE_USAGE
      10: ExitReason.user, // USER_REQUESTED
      11: ExitReason.user, // USER_STOPPED
      12: ExitReason.other, // DEPENDENCY_DIED
      13: ExitReason.other, // OTHER
      14: ExitReason.other, // FREEZER
      15: ExitReason.other, // PACKAGE_STATE_CHANGE
      16: ExitReason.update, // PACKAGE_UPDATED
      17: ExitReason.memory, // MEMORY_LIMITER
      18: ExitReason.other, // ANOMALY
      99: ExitReason.other, // a reason this release does not know
    };
    for (final MapEntry(key: code, value: reason) in expected.entries) {
      test('$code is ${reason.wireName}', () {
        expect(mapReason(code), reason);
      });
    }
  });

  test('only the foreground and a foreground service are the foreground', () {
    const importances = {
      100: ExitSide.foreground, // FOREGROUND
      125: ExitSide.foreground, // FOREGROUND_SERVICE
      200: ExitSide.background, // VISIBLE
      230: ExitSide.background, // PERCEPTIBLE
      300: ExitSide.background, // SERVICE
      325: ExitSide.background, // TOP_SLEEPING
      350: ExitSide.background, // CANT_SAVE_STATE
      400: ExitSide.background, // CACHED
      1000: ExitSide.background, // GONE
    };
    for (final MapEntry(key: importance, value: side) in importances.entries) {
      expect(mapImportance(importance), side, reason: '$importance');
    }
  });

  group('toRecord', () {
    test('before API 34 user and update are one reason', () {
      final raw =
          RawExit(timestamp: 1, pid: 2, reason: AndroidReason.userRequested);
      final on33 = toRecord(raw, sdk: 33, lowMemoryKillReported: true);
      final on34 = toRecord(raw, sdk: 34, lowMemoryKillReported: true);
      expect(on33.reason, ExitReason.user);
      expect(on33.userIncludesUpdate, isTrue);
      expect(on34.reason, ExitReason.user);
      expect(on34.userIncludesUpdate, isFalse);
    });

    test('a signal carries its number and whether memory kills are reported',
        () {
      final raw = RawExit(
        timestamp: 1,
        pid: 2,
        reason: AndroidReason.signaled,
        status: 9,
      );
      final record = toRecord(raw, sdk: 31, lowMemoryKillReported: false);
      expect(record.reason, ExitReason.signaled);
      expect(record.signal, 9);
      expect(record.lowMemoryKillReported, isFalse);
    });

    test('a non-signal exit carries no signal, whatever its status', () {
      final raw = RawExit(
        timestamp: 1,
        pid: 2,
        reason: AndroidReason.exitSelf,
        status: 9,
      );
      expect(
          toRecord(raw, sdk: 31, lowMemoryKillReported: true).signal, isNull);
    });

    test('carries the raw values, the time in UTC, the build and the phase',
        () {
      final raw = RawExit(
        timestamp: 1734500000123,
        pid: 4242,
        reason: AndroidReason.memoryLimiter,
        status: 0,
        importance: 100,
        description: 'too much memory',
        summary: _bytes(StateSummary.encode('2.4.0+512', 'export')),
      );
      final record = toRecord(raw, sdk: 37, lowMemoryKillReported: true);
      expect(record.reason, ExitReason.memory);
      expect(record.side, ExitSide.foreground);
      expect(record.timestamp.isUtc, isTrue);
      expect(record.timestamp.millisecondsSinceEpoch, 1734500000123);
      expect(record.pid, 4242);
      expect(record.build, '2.4.0+512');
      expect(record.phase, 'export');
      expect(record.rawReason, 17);
      expect(record.rawStatus, 0);
      expect(record.rawImportance, 100);
      expect(record.description, 'too much memory');
    });
  });

  group('StateSummary', () {
    test('reads back what it writes', () {
      final s = StateSummary.decode(
        _bytes(StateSummary.encode('2.4.0+512', 'import')),
      );
      expect(s.build, '2.4.0+512');
      expect(s.phase, 'import');
    });

    test('no phase reads as null', () {
      final s = StateSummary.decode(_bytes(StateSummary.encode('1.0+1', null)));
      expect(s.build, '1.0+1');
      expect(s.phase, isNull);
    });

    test('a summary written by someone else reads as nothing', () {
      for (final foreign in ['export', 'er2\u001fa\u001fb', 'er1\u001fa']) {
        final s = StateSummary.decode(_bytes(foreign));
        expect((s.build, s.phase), (null, null), reason: foreign);
      }
      final none = StateSummary.decode(null);
      expect((none.build, none.phase), (null, null));
    });

    test('the longest phase allowed fits in 128 bytes with a long build', () {
      final phase = 'p' * StateSummary.maxPhaseBytes;
      StateSummary.checkPhase(phase);
      final summary = StateSummary.encode('12.345.678+2147483647', phase);
      expect(utf8.encode(summary).length, lessThanOrEqualTo(128));
    });

    test('refuses a phase it cannot write', () {
      expect(() => StateSummary.checkPhase(''), throwsArgumentError);
      expect(() => StateSummary.checkPhase('a\u001fb'), throwsArgumentError);
      expect(
        () => StateSummary.checkPhase('ü' * 33), // 66 bytes in UTF-8
        throwsArgumentError,
      );
      StateSummary.checkPhase(null);
      StateSummary.checkPhase('export');
    });
  });

  group('newerThan', () {
    // Newest first, as Android returns them.
    final history = [
      RawExit(timestamp: 300, pid: 30, reason: 4),
      RawExit(timestamp: 200, pid: 20, reason: 2),
      RawExit(timestamp: 100, pid: 10, reason: 10),
    ];

    test('with no watermark every exit is new', () {
      expect(
        newerThan(history, watermarkTimestamp: null, watermarkPid: null),
        history,
      );
    });

    test('takes the exits before the acknowledged one', () {
      final fresh =
          newerThan(history, watermarkTimestamp: 200, watermarkPid: 20);
      expect(fresh.map((e) => e.pid), [30]);
    });

    test('the newest acknowledged leaves nothing', () {
      expect(
        newerThan(history, watermarkTimestamp: 300, watermarkPid: 30),
        isEmpty,
      );
    });

    test('matches by position, not by time, when the clock moved back', () {
      // The newest exit happened after the clock was set back, so its time
      // is earlier than the acknowledged one's.
      final moved = [
        RawExit(timestamp: 150, pid: 40, reason: 4),
        ...history,
      ];
      final fresh = newerThan(moved, watermarkTimestamp: 300, watermarkPid: 30);
      expect(fresh.map((e) => e.pid), [40]);
    });

    test('the same time with another pid is not the acknowledged exit', () {
      final fresh =
          newerThan(history, watermarkTimestamp: 300, watermarkPid: 99);
      expect(fresh, isEmpty, reason: 'falls back to later than 300');
      final fresh2 =
          newerThan(history, watermarkTimestamp: 250, watermarkPid: 99);
      expect(fresh2.map((e) => e.pid), [30]);
    });

    test('when the acknowledged exit left the buffer, later ones are new', () {
      final fresh =
          newerThan(history, watermarkTimestamp: 150, watermarkPid: 15);
      expect(fresh.map((e) => e.pid), [30, 20]);
    });
  });
}

Uint8List _bytes(String s) => Uint8List.fromList(utf8.encode(s));
