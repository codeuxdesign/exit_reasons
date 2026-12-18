import 'dart:io';

import 'package:exit_reasons_darwin/exit_reasons_darwin.dart';
import 'package:exit_reasons_platform_interface/exit_reasons_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Swift side's store, as the channel sees it: payloads by id, and the
/// keys acknowledged in each, merged as `PayloadStore.acknowledge` merges
/// them.
class FakeStore {
  final payloads = <String, Map<String, Object?>>{};
  final acknowledged = <String, Set<String>>{};
  final calls = <MethodCall>[];

  void add(String id, String kind, DateTime end, String json) {
    payloads[id] = {
      'kind': kind,
      'begin': end.millisecondsSinceEpoch - 1000,
      'end': end.millisecondsSinceEpoch,
      'json': json,
    };
  }

  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    switch (call.method) {
      case 'payloads':
        return {
          'payloads': [
            for (final MapEntry(:key, :value) in payloads.entries) ...[
              {...value, 'id': key},
            ],
          ],
          'acknowledged': {
            for (final MapEntry(:key, :value) in acknowledged.entries) ...{
              key: value.toList(),
            },
          },
        };
      case 'acknowledge':
        final args = call.arguments as Map<Object?, Object?>;
        acknowledged.removeWhere((id, _) => !payloads.containsKey(id));
        final done = <String>[];
        for (final p in args['payloads']! as List<Object?>) {
          final m = p! as Map<Object?, Object?>;
          final id = m['id']! as String;
          if (!payloads.containsKey(id)) {
            continue;
          }
          final keys = acknowledged[id] = {
            ...?acknowledged[id],
            for (final k in m['keys']! as List<Object?>) ...[k! as String],
          };
          final all = {
            for (final k in m['all']! as List<Object?>) ...[k! as String],
          };
          if (keys.containsAll(all)) {
            done.add(id);
          }
        }
        // As the Swift side: the sets are kept, and pruned at the next
        // acknowledgement once their payload is gone.
        done.forEach(payloads.remove);
        return null;
    }
    throw MissingPluginException(call.method);
  }
}

String fixture(String name) => File('test/fixtures/$name').readAsStringSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeStore store;
  late ExitReasonsDarwin darwin;
  const channel = MethodChannel(ExitReasonsDarwin.channelName);
  final day = DateTime.utc(2025, 12, 18, 23, 59);
  final crashTime = DateTime.utc(2025, 12, 19, 8);

  setUp(() {
    store = FakeStore();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, store.handle);
    darwin = ExitReasonsDarwin();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('registers itself', () {
    ExitReasonsDarwin.registerWith();
    expect(ExitReasonsPlatform.instance, isA<ExitReasonsDarwin>());
  });

  test('nothing stored, nothing pending', () async {
    expect(await darwin.pending(), isEmpty);
  });

  test('reads every payload, newest first, with UTC times', () async {
    store
      ..add('a', 'metric', day, fixture('metric_payload.json'))
      ..add('b', 'diagnostic', crashTime, fixture('diagnostic_payload.json'));
    final records = await darwin.pending();
    expect(records.map((r) => r.reason.wireName).take(3), [
      'bad-access',
      'hang',
      'normal',
    ]);
    expect(records.first.timestamp, crashTime);
    expect(records.first.timestamp.isUtc, isTrue);
    expect(records.last.timestamp, day);
    expect(records, hasLength(9));
    expect(records.fold<int>(0, (n, r) => n + r.count), 17);
  });

  test('returns the same records until they are acknowledged', () async {
    store.add('a', 'metric', day, fixture('metric_payload.json'));
    final first = await darwin.pending();
    final second = await darwin.pending();
    expect(second.map((r) => r.toString()), first.map((r) => r.toString()));
  });

  test('acknowledges exactly the records given', () async {
    store
      ..add('a', 'metric', day, fixture('metric_payload.json'))
      ..add('b', 'diagnostic', crashTime, fixture('diagnostic_payload.json'));
    final records = await darwin.pending();
    final crash = records.first;
    final normal = records.firstWhere((r) => r.reason == ExitReason.normal);
    await darwin.acknowledge([crash, normal]);

    final ack = store.calls.last;
    expect(ack.method, 'acknowledge');
    final sent = {
      for (final p in (ack.arguments as Map)['payloads'] as List) ...{
        (p as Map)['id']: (p['keys'] as List, p['all'] as List),
      },
    };
    expect(sent['b']!.$1, ['crash/0']);
    expect(sent['b']!.$2, ['crash/0', 'hang/0']);
    expect(sent['a']!.$1, ['exit/foreground/cumulativeNormalAppExitCount']);
    expect(sent['a']!.$2, hasLength(7));

    final left = await darwin.pending();
    expect(left, hasLength(records.length - 2));
    expect(left.map((r) => r.reason), isNot(contains(ExitReason.normal)));
    expect(left.where((r) => r.reason == ExitReason.badAccess), hasLength(1));
  });

  test(
    'a payload is deleted once every record in it is acknowledged',
    () async {
      store
        ..add('a', 'metric', day, fixture('metric_payload.json'))
        ..add('b', 'diagnostic', crashTime, fixture('diagnostic_payload.json'));
      final records = await darwin.pending();
      // One at a time, in any order.
      for (final r in records.reversed) {
        await darwin.acknowledge([r]);
      }
      expect(store.payloads, isEmpty);
      expect(await darwin.pending(), isEmpty);
    },
  );

  test('a record acknowledged by only some of its keys stays acknowledged, '
      'and its payload still goes', () async {
    // As if an earlier version had counted the first unknown key on its own
    // and it was acknowledged then.
    final json = fixture('metric_payload.json').replaceFirst(
      '"foregroundExitData" : {',
      '"foregroundExitData" : {"cumulativeNewAExitCount": 1, '
          '"cumulativeNewBExitCount": 2, ',
    );
    store
      ..add('a', 'metric', day, json)
      ..acknowledged['a'] = {'exit/foreground/cumulativeNewAExitCount'};
    final records = await darwin.pending();
    expect(records.map((r) => r.reason), isNot(contains(ExitReason.other)));
    expect(records, hasLength(7));
    for (final r in records) {
      await darwin.acknowledge([r]);
    }
    expect(store.payloads, isEmpty);
  });

  test('a payload that cannot be read is skipped, and dropped on the next '
      'acknowledgement', () async {
    store
      ..add('a', 'metric', day, fixture('metric_payload.json'))
      ..add('bad', 'diagnostic', crashTime, '{"crashDiagnostics": 3}');
    final records = await darwin.pending();
    expect(records, hasLength(7));
    await darwin.acknowledge([records.first]);
    expect(store.payloads.keys, ['a']);
  });

  test('a payload stored in a shape this version does not know is skipped '
      'and kept', () async {
    store
      ..add('a', 'metric', day, fixture('metric_payload.json'))
      ..add('later', 'signpost', crashTime, '{}')
      ..payloads['bare'] = {'kind': 'metric'};
    final records = await darwin.pending();
    expect(records, hasLength(7));
    await darwin.acknowledge(records);
    expect(store.payloads.keys, ['later', 'bare']);
  });

  test('refuses a record that pending did not return', () async {
    final stranger = ExitRecord(
      reason: ExitReason.crash,
      side: ExitSide.foreground,
      timestamp: DateTime.utc(2026),
    );
    await expectLater(
      darwin.acknowledge([stranger]),
      throwsA(isA<ArgumentError>()),
    );
    expect(store.calls, isEmpty);
  });

  test('acknowledging nothing sends nothing', () async {
    await darwin.acknowledge(const []);
    expect(store.calls, isEmpty);
  });

  test('a record acknowledged through a second engine stays gone', () async {
    store.add('b', 'diagnostic', crashTime, fixture('diagnostic_payload.json'));
    final other = ExitReasonsDarwin();
    final mine = await darwin.pending();
    final theirs = await other.pending();
    await other.acknowledge([theirs.first]);
    await darwin.acknowledge([mine.last]);
    expect(await darwin.pending(), isEmpty);
    expect(store.payloads, isEmpty);
  });

  test('setPhase checks the phase and stores nothing', () async {
    await darwin.setPhase('export');
    await darwin.setPhase(null);
    expect(() => darwin.setPhase(''), throwsArgumentError);
    expect(store.calls, isEmpty);
  });
}
