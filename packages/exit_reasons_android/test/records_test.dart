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
        processName: 'design.codeux.example',
        description: 'too much memory',
        summary: _bytes(StateSummary.encode('2.4.0+512', 'export')),
      );
      final record = toRecord(raw, sdk: 37, lowMemoryKillReported: true);
      expect(record.reason, ExitReason.memory);
      expect(record.side, ExitSide.foreground);
      expect(record.timestamp.isUtc, isTrue);
      expect(record.timestamp.millisecondsSinceEpoch, 1734500000123);
      expect(record.pid, 4242);
      expect(record.processName, 'design.codeux.example');
      expect(record.count, 1);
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

    test('a phase of the longest length fits with the separators', () {
      // The Kotlin side shortens the build into whatever is left.
      final head = utf8.encode(StateSummary.encode('', 'p' * maxPhaseBytes));
      expect(head.length, lessThan(128 - 16), reason: 'room for a build');
    });
  });

  group('acknowledgements', () {
    // Newest first, as Android returns them: sorted by timestamp.
    final history = [
      RawExit(timestamp: 300, pid: 30, reason: 4),
      RawExit(timestamp: 200, pid: 20, reason: 2),
      RawExit(timestamp: 100, pid: 10, reason: 10),
    ];
    final all = {'300/30', '200/20', '100/10'};

    Set<String> ack(
      String upTo, {
      Set<String> acknowledged = const {},
      Set<String>? handedOut,
      List<RawExit>? from,
    }) =>
        acknowledgeUpTo(
          history: from ?? history,
          acknowledged: acknowledged,
          handedOut: handedOut ?? all,
          upTo: upTo,
        );

    test('with nothing acknowledged every exit is pending', () {
      expect(unacknowledged(history, {}), history);
    });

    test('acknowledging the newest covers every exit handed out', () {
      final keys = ack('300/30');
      expect(keys, all);
      expect(unacknowledged(history, keys), isEmpty);
    });

    test('acknowledging the middle one leaves the newer pending', () {
      final keys = ack('200/20');
      expect(keys, {'200/20', '100/10'});
      expect(unacknowledged(history, keys).map((e) => e.pid), [30]);
    });

    test('acknowledging newest first, one by one, never takes one back', () {
      var keys = <String>{};
      for (final e in history) {
        keys = ack(e.key, acknowledged: keys);
        expect(unacknowledged(history, keys), isEmpty);
      }
    });

    test('acknowledging oldest first, one by one, ends with all', () {
      var keys = <String>{};
      for (final e in history.reversed) {
        keys = ack(e.key, acknowledged: keys);
      }
      expect(keys, all);
    });

    test('an exit stamped before the clock moved back is still reported', () {
      // Recorded after the wall clock was set back, so Android sorts it
      // below exits already acknowledged.
      final moved = [...history, RawExit(timestamp: 150, pid: 40, reason: 4)]
        ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
      expect(
        unacknowledged(moved, all).map((e) => e.pid),
        [40],
      );
    });

    test('covering never acknowledges an exit the app was not handed', () {
      final moved = [...history, RawExit(timestamp: 150, pid: 40, reason: 4)]
        ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
      final keys = ack('300/30', from: moved);
      expect(keys, all, reason: '150/40 sorts after 300/30 but was not seen');
      expect(unacknowledged(moved, keys).map((e) => e.pid), [40]);
    });

    test('the same time with another pid is another exit', () {
      final twin = [RawExit(timestamp: 300, pid: 31, reason: 4), ...history];
      expect(unacknowledged(twin, all).map((e) => e.pid), [31]);
    });

    test('exits gone from Android\'s buffer are dropped from the set', () {
      final keys = ack(
        '300/30',
        acknowledged: {'50/5', '200/20'},
        handedOut: {'300/30'},
      );
      expect(keys, {'300/30', '200/20'});
    });

    test('acknowledging an exit gone from the buffer adds nothing', () {
      expect(ack('50/5', acknowledged: {'200/20'}), {'200/20'});
    });
  });
}

Uint8List _bytes(String s) => Uint8List.fromList(utf8.encode(s));
