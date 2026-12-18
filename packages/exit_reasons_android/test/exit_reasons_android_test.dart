import 'dart:convert';

import 'package:exit_reasons_android/exit_reasons_android.dart';
import 'package:exit_reasons_android/src/records.dart';
import 'package:exit_reasons_platform_interface/exit_reasons_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(ExitReasonsAndroid.channelName);
  late List<MethodCall> calls;
  late Map<String, Object?> history;
  late Map<String, Uint8List?> traces;

  Map<String, Object?> exit(
    int timestamp,
    int pid,
    int reason, {
    int importance = 400,
    String? summary,
  }) => {
    'timestamp': timestamp,
    'pid': pid,
    'reason': reason,
    'status': 0,
    'importance': importance,
    'description': null,
    'summary': summary == null
        ? null
        : Uint8List.fromList(utf8.encode(summary)),
  };

  setUp(() {
    calls = [];
    traces = {};
    history = {
      'sdk': 34,
      'lowMemoryKillReportSupported': true,
      'acknowledged': <Object?>[],
      'records': <Object?>[],
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'history':
              return history;
            case 'trace':
              final args = call.arguments as Map<Object?, Object?>;
              final key = '${args['timestamp']}/${args['pid']}';
              if (traces[key]?.isEmpty ?? false) {
                // What a truncated, gzipped ANR trace does in Kotlin.
                throw PlatformException(code: 'EOFException');
              }
              return traces[key];
            case 'acknowledge':
              // A stand-in for Kotlin's mergeAcknowledged, which
              // MergeAcknowledgedTest covers: add the keys, keep only what
              // Android still holds.
              final args = call.arguments as Map<Object?, Object?>;
              final held = {
                for (final r
                    in (history['records']! as List<Object?>)
                        .cast<Map<String, Object?>>()) ...[
                  '${r['timestamp']}/${r['pid']}',
                ],
              };
              history['acknowledged'] = {
                ...history['acknowledged']! as List<Object?>,
                ...args['keys']! as List<Object?>,
              }.where(held.contains).toList();
              return null;
            default:
              return null;
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('registers itself as the platform instance', () {
    ExitReasonsAndroid.registerWith();
    expect(ExitReasonsPlatform.instance, isA<ExitReasonsAndroid>());
  });

  test('below API 30 there is nothing', () async {
    history = {'sdk': 29, 'records': <Object?>[]};
    expect(await ExitReasonsAndroid().pending(), isEmpty);
  });

  test('returns the exits not acknowledged, newest first', () async {
    history['acknowledged'] = ['100/10'];
    history['records'] = [
      exit(
        300,
        30,
        AndroidReason.memoryLimiter,
        importance: 100,
        summary: StateSummary.encode('2.4.0+512', 'export'),
      ),
      exit(200, 20, AndroidReason.userRequested),
      exit(100, 10, AndroidReason.crash),
    ];
    final records = await ExitReasonsAndroid().pending();
    expect(records.map((r) => (r.pid, r.reason, r.side)), [
      (30, ExitReason.memory, ExitSide.foreground),
      (20, ExitReason.user, ExitSide.background),
    ]);
    expect(records.first.build, '2.4.0+512');
    expect(records.first.phase, 'export');
    expect(calls.map((c) => c.method), [
      'history',
    ], reason: 'no trace is read for these reasons');
  });

  test('reads a trace for a native crash and an ANR only', () async {
    history['records'] = [
      exit(300, 30, AndroidReason.anr),
      exit(200, 20, AndroidReason.crashNative),
      exit(100, 10, AndroidReason.crash),
    ];
    traces['300/30'] = Uint8List.fromList(
      utf8.encode('"main" prio=5 tid=1 Native\n  at a.B.c(B.java:1)\n\n'),
    );
    traces['200/20'] = null; // overwritten in Android's shared buffer
    final records = await ExitReasonsAndroid().pending();
    expect(calls.where((c) => c.method == 'trace').map((c) => c.arguments), [
      {'timestamp': 300, 'pid': 30},
      {'timestamp': 200, 'pid': 20},
    ]);
    expect(records[0].trace!.frames.single.symbol, 'a.B.c');
    expect(records[1].trace, isNull);
    expect(records[2].trace, isNull);
  });

  test('on API 30 a native crash is a count only', () async {
    history['sdk'] = 30;
    history['records'] = [exit(200, 20, AndroidReason.crashNative)];
    final records = await ExitReasonsAndroid().pending();
    expect(records.single.reason, ExitReason.crashNative);
    expect(calls.map((c) => c.method), ['history']);
  });

  test('an unreadable tombstone still counts the exit', () async {
    history['records'] = [exit(200, 20, AndroidReason.crashNative)];
    traces['200/20'] = Uint8List.fromList([0x07]); // field 0: malformed
    final records = await ExitReasonsAndroid().pending();
    expect(records.single.reason, ExitReason.crashNative);
    expect(records.single.trace, isNull);
  });

  test('a trace that fails to read still reports the exit', () async {
    history['records'] = [exit(300, 30, AndroidReason.anr)];
    traces['300/30'] = Uint8List(0); // the mock throws for this one
    final records = await ExitReasonsAndroid().pending();
    expect(records.single.reason, ExitReason.hang);
    expect(records.single.trace, isNull);
  });

  test(
    'acknowledged exits do not come back, in this run or the next',
    () async {
      history['records'] = [
        exit(1734500000123, 77, AndroidReason.crash),
        exit(1734400000000, 66, AndroidReason.signaled),
      ];
      final android = ExitReasonsAndroid();
      final records = await android.pending();
      await android.acknowledge(records);
      expect(calls.last.method, 'acknowledge');
      expect((calls.last.arguments as Map<Object?, Object?>)['keys'], [
        '1734500000123/77',
        '1734400000000/66',
      ]);
      expect(await android.pending(), isEmpty);
      expect(await ExitReasonsAndroid().pending(), isEmpty, reason: 'next run');
    },
  );

  test(
    'a crash Android records twice is one record, acknowledged whole',
    () async {
      // Android 17 on a Galaxy S24 Ultra, for one Kotlin crash.
      history['records'] = [
        exit(1797609853835, 12784, AndroidReason.crash, importance: 100),
        exit(
          1797609853814,
          12784,
          AndroidReason.crash,
          importance: 100,
          summary: StateSummary.encode('1.0.0+1', 'export'),
        ),
      ];
      final android = ExitReasonsAndroid();
      final records = await android.pending();
      expect(records, hasLength(1));
      expect(records.single.phase, 'export');
      await android.acknowledge(records);
      expect((calls.last.arguments as Map<Object?, Object?>)['keys'], [
        '1797609853814/12784',
        '1797609853835/12784',
      ]);
      expect(await ExitReasonsAndroid().pending(), isEmpty);
    },
  );

  test(
    'a doubled crash stays acknowledged when its first record ages out',
    () async {
      history['records'] = [
        exit(1797609853835, 12784, AndroidReason.crash, importance: 100),
        exit(1797609853814, 12784, AndroidReason.crash, importance: 100),
      ];
      final android = ExitReasonsAndroid();
      final records = await android.pending();
      // Another exit pushes the oldest record out of Android's buffer before
      // the app gets round to acknowledging.
      history['records'] = [
        exit(1797609900000, 13000, AndroidReason.crash),
        exit(1797609853835, 12784, AndroidReason.crash, importance: 100),
      ];
      await android.acknowledge(records);
      expect((await android.pending()).map((r) => r.pid), [13000]);
    },
  );

  test('acknowledging one record leaves every other one pending', () async {
    history['records'] = [
      exit(300, 30, AndroidReason.crash),
      exit(200, 20, AndroidReason.crash),
      exit(100, 10, AndroidReason.crash),
    ];
    final android = ExitReasonsAndroid();
    final records = await android.pending();
    // A newest-first loop that dies after the first record: the two it never
    // reached must come back.
    await android.acknowledge([records.first]);
    expect((await android.pending()).map((r) => r.pid), [20, 10]);
  });

  test(
    'acknowledgements in any order add up and are never taken back',
    () async {
      history['records'] = [
        exit(300, 30, AndroidReason.crash),
        exit(200, 20, AndroidReason.crash),
        exit(100, 10, AndroidReason.crash),
      ];
      final android = ExitReasonsAndroid();
      final records = await android.pending();
      for (final r in [records[1], records[0], records[2]]) {
        await android.acknowledge([r]);
      }
      expect(await ExitReasonsAndroid().pending(), isEmpty);
    },
  );

  test('acknowledging nothing sends nothing', () async {
    await ExitReasonsAndroid().acknowledge(const []);
    expect(calls, isEmpty);
  });

  test(
    'sets a phase, and refuses one it cannot write before calling',
    () async {
      final android = ExitReasonsAndroid();
      await android.setPhase('export');
      await android.setPhase(null);
      expect(calls.map((c) => c.arguments), [
        {'phase': 'export'},
        {'phase': null},
      ]);
      await expectLater(android.setPhase('x' * 65), throwsArgumentError);
      expect(calls, hasLength(2));
    },
  );
}
