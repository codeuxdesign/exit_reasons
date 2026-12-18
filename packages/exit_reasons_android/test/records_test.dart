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
      final raw = RawExit(
        timestamp: 1,
        pid: 2,
        reason: AndroidReason.userRequested,
      );
      final on33 = toRecord(Death([raw]), sdk: 33, lowMemoryKillReported: true);
      final on34 = toRecord(Death([raw]), sdk: 34, lowMemoryKillReported: true);
      expect(on33.reason, ExitReason.user);
      expect(on33.userIncludesUpdate, isTrue);
      expect(on34.reason, ExitReason.user);
      expect(on34.userIncludesUpdate, isFalse);
    });

    test(
      'a signal carries its number and whether memory kills are reported',
      () {
        final raw = RawExit(
          timestamp: 1,
          pid: 2,
          reason: AndroidReason.signaled,
          status: 9,
        );
        final record = toRecord(
          Death([raw]),
          sdk: 31,
          lowMemoryKillReported: false,
        );
        expect(record.reason, ExitReason.signaled);
        expect(record.signal, 9);
        expect(record.lowMemoryKillReported, isFalse);
      },
    );

    test('a non-signal exit carries no signal, whatever its status', () {
      final raw = RawExit(
        timestamp: 1,
        pid: 2,
        reason: AndroidReason.exitSelf,
        status: 9,
      );
      expect(
        toRecord(Death([raw]), sdk: 31, lowMemoryKillReported: true).signal,
        isNull,
      );
    });

    test(
      'carries the raw values, the time in UTC, the build and the phase',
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
        final record = toRecord(
          Death([raw]),
          sdk: 37,
          lowMemoryKillReported: true,
        );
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
      },
    );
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

    test('the key is the timestamp and the pid', () {
      expect(history.map((e) => e.key), ['300/30', '200/20', '100/10']);
    });

    test('with nothing acknowledged every exit is pending', () {
      expect(pids(unacknowledged(history, {})), [30, 20, 10]);
    });

    test('only the acknowledged exits are left out, whatever their order', () {
      expect(pids(unacknowledged(history, {'300/30'})), [20, 10]);
      expect(pids(unacknowledged(history, {'200/20'})), [30, 10]);
      expect(unacknowledged(history, all), isEmpty);
    });

    test('an exit stamped before the clock moved back is still reported', () {
      // Recorded after the wall clock was set back, so Android sorts it
      // below exits already acknowledged.
      final moved = [...history, RawExit(timestamp: 150, pid: 40, reason: 4)]
        ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
      expect(pids(unacknowledged(moved, all)), [40]);
    });

    test('the same time with another pid is another exit', () {
      final twin = [RawExit(timestamp: 300, pid: 31, reason: 4), ...history];
      expect(pids(unacknowledged(twin, all)), [31]);
    });
  });

  group('deaths', () {
    // What a Galaxy S24 Ultra on Android 17 records for one Kotlin crash,
    // newest first: the same pid twice, 21 ms apart, the later one with an
    // empty state summary.
    final crashedTwice = [
      RawExit(timestamp: 1797609853835, pid: 12784, reason: 4),
      RawExit(
        timestamp: 1797609853814,
        pid: 12784,
        reason: 4,
        importance: 100,
        description: 'crash',
        summary: _bytes(StateSummary.encode('1.0.0+1', 'export')),
      ),
      RawExit(timestamp: 1797609831154, pid: 11979, reason: 1, status: 3),
    ];

    test('two records of one pid moments apart are one death', () {
      final d = deaths(crashedTwice);
      expect(d.map((e) => e.lead.timestamp), [1797609853814, 1797609831154]);
      expect(d.first.keys, ['1797609853814/12784', '1797609853835/12784']);
    });

    test('the record is the first one, with its build and phase', () {
      final record = toRecord(
        deaths(crashedTwice).first,
        sdk: 37,
        lowMemoryKillReported: true,
      );
      expect(record.timestamp.millisecondsSinceEpoch, 1797609853814);
      expect(record.reason, ExitReason.crash);
      expect(record.count, 1);
      expect(record.build, '1.0.0+1');
      expect(record.phase, 'export');
    });

    test('a summary only a later record kept still reaches the record', () {
      final d = Death([
        RawExit(timestamp: 1, pid: 2, reason: 4),
        RawExit(
          timestamp: 9,
          pid: 2,
          reason: 4,
          summary: _bytes(StateSummary.encode('2.0+7', null)),
        ),
      ]);
      final record = toRecord(d, sdk: 37, lowMemoryKillReported: true);
      expect(record.timestamp.millisecondsSinceEpoch, 1);
      expect(record.build, '2.0+7');
    });

    test('acknowledging either record acknowledges the death', () {
      expect(pids(unacknowledged(crashedTwice, {'1797609853835/12784'})), [
        11979,
      ]);
      expect(pids(unacknowledged(crashedTwice, {'1797609853814/12784'})), [
        11979,
      ]);
    });

    test('the same pid past the window is another process', () {
      final reused = [
        RawExit(timestamp: 1 + sameDeathMs + 1, pid: 7, reason: 4),
        RawExit(timestamp: 1 + sameDeathMs, pid: 7, reason: 4),
        RawExit(timestamp: 1, pid: 7, reason: 4),
      ];
      expect(
        deaths(reused).map((d) => d.records.map((r) => r.timestamp).toList()),
        [
          [1 + sameDeathMs + 1],
          [1, 1 + sameDeathMs],
        ],
      );
    });
  });
}

Uint8List _bytes(String s) => Uint8List.fromList(utf8.encode(s));

List<int> pids(List<Death> deaths) => [
  for (final d in deaths) ...[d.lead.pid],
];
