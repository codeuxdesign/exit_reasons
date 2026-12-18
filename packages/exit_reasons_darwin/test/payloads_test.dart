import 'dart:convert';
import 'dart:io';

import 'package:exit_reasons_darwin/src/payloads.dart';
import 'package:exit_reasons_platform_interface/exit_reasons_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

/// The fixtures were written by MetricKit's own `jsonRepresentation()`: two
/// from values built by hand, as the Swift files beside them say, and
/// `xr_crash_payload.json` by an iPhone after a crash.
String fixture(String name) => File('test/fixtures/$name').readAsStringSync();

final end = DateTime.utc(2025, 12, 18, 23, 59);

StoredPayload payload(PayloadKind kind, String json) => StoredPayload(
  id: 'p',
  kind: kind,
  begin: end.subtract(const Duration(days: 1)),
  end: end,
  json: json,
);

/// [fixture] decoded, changed by [edit], and encoded again.
String edited(String name, void Function(Map<String, Object?> json) edit) {
  final json = jsonDecode(fixture(name)) as Map<String, Object?>;
  edit(json);
  return jsonEncode(json);
}

void main() {
  group('exit counts', () {
    test('one record per reason and side with a count, from the fixture', () {
      final records = recordsOf(
        payload(PayloadKind.metric, fixture('metric_payload.json')),
      );
      expect(
        [
          for (final r in records) ...[
            '${r.record.side.name} ${r.record.reason.wireName} '
                '${r.record.count} ${r.keys.join(',')}',
          ],
        ],
        [
          'foreground normal 3 '
              'exit/foreground/cumulativeNormalAppExitCount',
          'foreground hang 2 '
              'exit/foreground/cumulativeAppWatchdogExitCount',
          'foreground bad-access 1 '
              'exit/foreground/cumulativeBadAccessExitCount',
          'background memory-pressure 5 '
              'exit/background/cumulativeMemoryPressureExitCount',
          'background cpu 4 '
              'exit/background/cumulativeCPUResourceLimitExitCount',
          'background background-time 1 '
              'exit/background/cumulativeBackgroundTaskAssertionTimeoutExitCount',
          'background locked-file 1 '
              'exit/background/cumulativeSuspendedWithLockedFileExitCount',
        ],
      );
      final first = records.first.record;
      expect(first.side, ExitSide.foreground);
      expect(first.timestamp, end);
      expect(first.build, '2.4.0+512');
      expect(first.description, 'cumulativeNormalAppExitCount');
      expect(first.trace, isNull);
      expect(first.pid, isNull);
      expect(records[3].record.side, ExitSide.background);
    });

    test('every key MetricKit documents maps to its own reason', () {
      expect(exitCountReasons.values.toSet(), hasLength(10));
      expect(exitCountReasons.values, isNot(contains(ExitReason.other)));
    });

    test('keys it does not know are summed into one other record', () {
      final json = edited('metric_payload.json', (j) {
        final exits = j['applicationExitMetrics']! as Map<String, Object?>;
        final fg = exits['foregroundExitData']! as Map<String, Object?>;
        fg['cumulativeSomethingNewExitCount'] = 2;
        fg['cumulativeSomethingElseExitCount'] = 3;
        fg['cumulativeZeroExitCount'] = 0;
      });
      final other = recordsOf(
        payload(PayloadKind.metric, json),
      ).where((r) => r.record.reason == ExitReason.other).single;
      expect(other.keys, [
        'exit/foreground/cumulativeSomethingElseExitCount',
        'exit/foreground/cumulativeSomethingNewExitCount',
      ]);
      expect(other.record.count, 5);
      expect(
        other.record.description,
        'cumulativeSomethingElseExitCount, cumulativeSomethingNewExitCount',
      );
    });

    test('a day that ran more than one version has no build', () {
      final json = edited('metric_payload.json', (j) {
        j['multipleAppVersions'] = '1';
      });
      final records = recordsOf(payload(PayloadKind.metric, json));
      expect(records.map((r) => r.record.build), everyElement(isNull));
    });

    test('a payload without exit metrics has no records', () {
      final json = edited('metric_payload.json', (j) {
        j.remove('applicationExitMetrics');
      });
      expect(recordsOf(payload(PayloadKind.metric, json)), isEmpty);
    });

    test('reads the same payload the same way every time', () {
      final p = payload(PayloadKind.metric, fixture('metric_payload.json'));
      expect(
        recordsOf(p).expand((r) => r.keys),
        orderedEquals(recordsOf(p).expand((r) => r.keys)),
      );
    });
  });

  group('diagnostics', () {
    late List<KeyedRecord> records;

    setUp(() {
      records = recordsOf(
        payload(PayloadKind.diagnostic, fixture('diagnostic_payload.json')),
      );
    });

    test('one record per crash and per hang, counting 0', () {
      expect(records.map((r) => r.keys), [
        ['crash/0'],
        ['hang/0'],
      ]);
      expect(records.map((r) => r.record.count), [0, 0]);
    });

    test('a crash carries its reason, signal, pid, build and trace', () {
      final crash = records.first.record;
      expect(crash.reason, ExitReason.badAccess);
      expect(crash.side, ExitSide.foreground);
      expect(crash.timestamp, end);
      expect(crash.pid, 4242);
      expect(crash.build, '2.4.0+512');
      expect(crash.rawReason, 1);
      expect(crash.rawStatus, 11);
      expect(
        crash.description,
        'Namespace SIGNAL, Code 11 Segmentation fault: 11',
      );
      final trace = crash.trace!;
      expect(trace.signalName, 'SIGSEGV');
      expect(trace.frames.map((f) => f.toString()), [
        'pc 0000000000000cd4  libsystem_kernel.dylib '
            '(BuildId: A11BF433-17AB-3F01-88BC-54C467CE6287)',
        'pc 0000000000100000  App '
            '(BuildId: 9E1F23A4-0B5C-36D7-8E9F-A0B1C2D3E4F5)',
        'pc 0000000000229b78  Runner '
            '(BuildId: 4C4C4417-5555-3144-A1B2-C3D4E5F60718)',
        'pc 0000000000004c1c  dyld '
            '(BuildId: 0BA28CE2-8718-3CB3-BEF4-6DD44464EBE2)',
      ]);
      expect(trace.frames.first.moduleName, 'libsystem_kernel.dylib');
    });

    test('only the attributed thread is read', () {
      final frames = records.first.record.trace!.frames;
      expect(frames.map((f) => f.relativePc), isNot(contains(4000)));
    });

    test('a hang carries its duration and main-thread frames', () {
      final hang = records.last.record;
      expect(hang.reason, ExitReason.hang);
      expect(hang.side, ExitSide.foreground);
      expect(hang.description, '2.5 sec');
      expect(hang.trace!.signalName, isNull);
      expect(hang.trace!.frames.map((f) => f.moduleName), [
        'libsystem_kernel.dylib',
        'Runner',
        'dyld',
      ]);
    });

    test('an abort is crash-native, named by its signal', () {
      final json = edited('diagnostic_payload.json', (j) {
        final meta = _crashMeta(j);
        meta['exceptionType'] = 10;
        meta['signal'] = 6;
      });
      final crash = recordsOf(payload(PayloadKind.diagnostic, json)).first;
      expect(crash.record.reason, ExitReason.crashNative);
      expect(crash.record.trace!.signalName, 'SIGABRT');
    });

    test('without a signal the exception type names it', () {
      final json = edited('diagnostic_payload.json', (j) {
        final meta = _crashMeta(j);
        meta['exceptionType'] = 2;
        meta.remove('signal');
      });
      final crash = recordsOf(payload(PayloadKind.diagnostic, json)).first;
      expect(crash.record.reason, ExitReason.illegalInstruction);
      expect(crash.record.trace!.signalName, 'EXC_BAD_INSTRUCTION');
      expect(crash.record.rawStatus, isNull);
    });

    test(
      'without an attributed thread the trace has a signal and no frames',
      () {
        final json = edited('diagnostic_payload.json', (j) {
          for (final t in _crashStacks(j)) {
            (t! as Map<String, Object?>)['threadAttributed'] = false;
          }
        });
        final crash = recordsOf(payload(PayloadKind.diagnostic, json)).first;
        expect(crash.record.trace!.frames, isEmpty);
        expect(crash.record.trace!.signalName, 'SIGSEGV');
        expect(crash.record.reason, ExitReason.badAccess);
      },
    );

    test(
      'an attributed thread without frames gives a trace without frames',
      () {
        final json = edited('diagnostic_payload.json', (j) {
          (_crashStacks(j).first!
                  as Map<String, Object?>)['callStackRootFrames'] =
              <Object?>[];
        });
        final crash = recordsOf(payload(PayloadKind.diagnostic, json)).first;
        expect(crash.record.trace!.frames, isEmpty);
        expect(crash.record.trace!.signalName, 'SIGSEGV');
      },
    );

    test('a tree aggregated across threads is not read as a backtrace', () {
      final json = edited('diagnostic_payload.json', (j) {
        _crashTree(j)['callStackPerThread'] = false;
      });
      final crash = recordsOf(payload(PayloadKind.diagnostic, json)).first;
      expect(crash.record.trace!.frames, isEmpty);
    });

    test('a hang without a call stack still has a trace', () {
      final json = edited('diagnostic_payload.json', (j) {
        ((j['hangDiagnostics']! as List<Object?>).first!
                as Map<String, Object?>)
            .remove('callStackTree');
      });
      final hang = recordsOf(payload(PayloadKind.diagnostic, json)).last;
      expect(hang.record.trace!.frames, isEmpty);
      expect(hang.record.trace!.signalName, isNull);
    });

    test('every diagnostic has a trace and no exit count does', () {
      final all = [
        ...recordsOf(
          payload(PayloadKind.diagnostic, fixture('diagnostic_payload.json')),
        ),
        ...recordsOf(
          payload(PayloadKind.metric, fixture('metric_payload.json')),
        ),
      ];
      for (final r in all) {
        expect(r.record.trace != null, r.record.count == 0);
      }
    });

    group('an offset field that holds a load address', () {
      // The values of a payload posted to Apple's developer forums in 2021
      // (thread 681967), from a release that sent the binary's load address
      // in offsetIntoBinaryTextSegment.
      test('gives address minus load address', () {
        expect(
          relativePc({
            'offsetIntoBinaryTextSegment': 4329963520,
            'address': 4333717704,
          }),
          0x3948c8,
        );
      });

      test('gives no offset without an address beyond it', () {
        expect(relativePc({'offsetIntoBinaryTextSegment': 4329963520}), isNull);
        expect(
          relativePc({
            'offsetIntoBinaryTextSegment': 4329963520,
            'address': 4329963519,
          }),
          isNull,
        );
      });

      test('is read in a frame of the attributed thread', () {
        final frames = crashingThread({
          'callStackPerThread': true,
          'callStacks': [
            {
              'threadAttributed': true,
              'callStackRootFrames': [
                {
                  'binaryName': 'Runner',
                  'binaryUUID': 'U',
                  'offsetIntoBinaryTextSegment': 4329963520,
                  'address': 4333717704,
                },
              ],
            },
          ],
        });
        expect(frames.single.relativePc, 0x3948c8);
      });
    });

    test('an offset below the floor is taken as it is', () {
      expect(
        relativePc({
          'offsetIntoBinaryTextSegment': loadAddressFloor - 1,
          'address': 0x1ec0041dc,
        }),
        loadAddressFloor - 1,
      );
    });

    test('a value at the floor is a load address', () {
      expect(
        relativePc({
          'offsetIntoBinaryTextSegment': loadAddressFloor,
          'address': loadAddressFloor + 0x42bc,
        }),
        0x42bc,
      );
      expect(
        relativePc({
          'offsetIntoBinaryTextSegment': loadAddressFloor,
          'address': loadAddressFloor,
        }),
        0,
      );
    });

    test('every frame of the iPhone payload keeps the offset it was sent', () {
      final json = fixture('xr_crash_payload.json');
      final records = recordsOf(payload(PayloadKind.diagnostic, json));
      final frames = records.single.record.trace!.frames;

      // The attributed thread's frames as the payload holds them, read here
      // without the parser.
      final decoded = jsonDecode(json) as Map<String, Object?>;
      final diagnostic =
          (decoded['crashDiagnostics']! as List<Object?>).single!
              as Map<String, Object?>;
      final tree = diagnostic['callStackTree']! as Map<String, Object?>;
      final thread = (tree['callStacks']! as List<Object?>)
          .cast<Map<String, Object?>>()
          .singleWhere((t) => t['threadAttributed'] == true);
      final sent = <int>[];
      var level = thread['callStackRootFrames'] as List<Object?>?;
      while (level != null && level.isNotEmpty) {
        final f = level.first! as Map<String, Object?>;
        sent.add(f['offsetIntoBinaryTextSegment']! as int);
        level = f['subFrames'] as List<Object?>?;
      }

      expect(sent, hasLength(55));
      expect(sent.every((o) => o < loadAddressFloor), isTrue);
      expect(frames.map((f) => f.relativePc).toList(), sent);
      expect(frames[4].relativePc, 0x12d840);
    });

    test('a runaway stack is cut at maxFrames', () {
      Map<String, Object?> chain(int depth) {
        Map<String, Object?> f = {'binaryName': 'Runner', 'binaryUUID': 'U'};
        for (var i = 0; i < depth; i++) {
          f = {
            'binaryName': 'Runner',
            'binaryUUID': 'U',
            'offsetIntoBinaryTextSegment': i,
            'subFrames': [f],
          };
        }
        return f;
      }

      final frames = crashingThread({
        'callStackPerThread': true,
        'callStacks': [
          {
            'threadAttributed': true,
            'callStackRootFrames': [chain(2000)],
          },
        ],
      });
      expect(frames, hasLength(maxFrames));
    });

    test('a text field that is not text is left out, and the record kept', () {
      final json = edited('diagnostic_payload.json', (j) {
        _crashMeta(j)['terminationReason'] = 11;
        final root =
            (_crashStacks(j).first!
                    as Map<String, Object?>)['callStackRootFrames']!
                as List<Object?>;
        (root.first! as Map<String, Object?>)['binaryName'] = 7;
        final hang =
            (j['hangDiagnostics']! as List<Object?>).first!
                as Map<String, Object?>;
        (hang['diagnosticMetaData']! as Map<String, Object?>)['hangDuration'] =
            2.5;
      });
      final records = recordsOf(payload(PayloadKind.diagnostic, json));
      expect(records, hasLength(2));
      final crash = records.first.record;
      expect(crash.description, isNull);
      expect(crash.trace!.frames, hasLength(4));
      expect(crash.trace!.frames.first.module, isNull);
      expect(
        crash.trace!.frames.first.buildId,
        'A11BF433-17AB-3F01-88BC-54C467CE6287',
      );
      expect(records.last.record.description, isNull);
    });

    test('no build without both the version and the build number', () {
      final json = edited('diagnostic_payload.json', (j) {
        _crashMeta(j).remove('appVersion');
      });
      final crash = recordsOf(payload(PayloadKind.diagnostic, json)).first;
      expect(crash.record.build, isNull);
    });
  });

  group('a payload an iPhone delivered', () {
    // xr_crash_payload.json is the payload MetricKit delivered on an iPhone
    // XR (iOS 18.7.12) after the example app's abort() button, taken off the
    // phone as the plugin stored it. Its frames were checked against the
    // build's dSYMs: frames 4 to 6 are ExitsPageState._crashNative.
    late ExitRecord crash;

    setUp(() {
      final records = recordsOf(
        StoredPayload(
          id: 'xr',
          kind: PayloadKind.diagnostic,
          begin: DateTime.utc(2026, 12, 18, 21, 32),
          end: DateTime.utc(2026, 12, 18, 21, 32),
          json: fixture('xr_crash_payload.json'),
        ),
      );
      expect(records, hasLength(1));
      expect(records.single.keys, ['crash/0']);
      crash = records.single.record;
    });

    test('is one crash-native abort that counts 0', () {
      expect(crash.reason, ExitReason.crashNative);
      expect(crash.count, 0);
      expect(crash.pid, 5766);
      expect(crash.build, '1.0.0+1');
      expect(crash.rawReason, 10);
      expect(crash.rawStatus, 6);
      expect(crash.description, isNull);
      expect(crash.trace!.signalName, 'SIGABRT');
    });

    test('carries the attributed thread of twelve, innermost first', () {
      final json =
          jsonDecode(fixture('xr_crash_payload.json')) as Map<String, Object?>;
      final diagnostic =
          (json['crashDiagnostics']! as List<Object?>).single!
              as Map<String, Object?>;
      final tree = diagnostic['callStackTree']! as Map<String, Object?>;
      final threads = (tree['callStacks']! as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(threads, hasLength(12));
      expect(threads.where((t) => t['threadAttributed'] == true), hasLength(1));

      final frames = crash.trace!.frames;
      expect(frames, hasLength(55));
      expect(frames.map((f) => f.moduleName).take(4), [
        'libsystem_kernel.dylib',
        'libsystem_pthread.dylib',
        'libsystem_c.dylib',
        'App',
      ]);
      expect(frames.last.moduleName, 'dyld');
      expect(frames[frames.length - 2].moduleName, 'Runner');
      expect(
        frames[4].toString(),
        'pc 000000000012d840  App '
        '(BuildId: C38CB470-AA2F-667C-7C12-6C895572ACC8)',
      );
    });
  });

  group('malformed payloads', () {
    test('JSON that is not JSON', () {
      expect(
        () => recordsOf(payload(PayloadKind.diagnostic, '{')),
        throwsFormatException,
      );
    });

    test('JSON that is not an object', () {
      expect(
        () => recordsOf(payload(PayloadKind.metric, '[]')),
        throwsFormatException,
      );
    });

    test('a count that is not a number', () {
      final json = edited('metric_payload.json', (j) {
        final exits = j['applicationExitMetrics']! as Map<String, Object?>;
        (exits['foregroundExitData']!
                as Map<String, Object?>)['cumulativeBadAccessExitCount'] =
            'one';
      });
      expect(
        () => recordsOf(payload(PayloadKind.metric, json)),
        throwsFormatException,
      );
    });

    test('a diagnostic list that is not a list', () {
      expect(
        () => recordsOf(
          payload(PayloadKind.diagnostic, '{"crashDiagnostics": {}}'),
        ),
        throwsFormatException,
      );
    });
  });
}

Map<String, Object?> _crash(Map<String, Object?> j) =>
    (j['crashDiagnostics']! as List<Object?>).first! as Map<String, Object?>;

Map<String, Object?> _crashMeta(Map<String, Object?> j) =>
    _crash(j)['diagnosticMetaData']! as Map<String, Object?>;

Map<String, Object?> _crashTree(Map<String, Object?> j) =>
    _crash(j)['callStackTree']! as Map<String, Object?>;

List<Object?> _crashStacks(Map<String, Object?> j) =>
    _crashTree(j)['callStacks']! as List<Object?>;
