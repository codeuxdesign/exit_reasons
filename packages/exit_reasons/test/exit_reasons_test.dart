import 'package:exit_reasons/exit_reasons.dart';
import 'package:exit_reasons_platform_interface/exit_reasons_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePlatform extends ExitReasonsPlatform
    with MockPlatformInterfaceMixin {
  final records = [
    ExitRecord(
      reason: ExitReason.crash,
      side: ExitSide.foreground,
      timestamp: DateTime.utc(2026, 12, 18),
      pid: 1,
    ),
  ];
  final acknowledged = <ExitRecord>[];
  final phases = <String?>[];

  @override
  Future<List<ExitRecord>> pending() async => records;

  @override
  Future<void> acknowledge(Iterable<ExitRecord> records) async =>
      acknowledged.addAll(records);

  @override
  Future<void> setPhase(String? phase) async => phases.add(phase);
}

void main() {
  test(
    'a platform with no implementation reports nothing and does not throw',
    () async {
      expect(ExitReasonsPlatform.instance, isA<NoExitReasons>());
      final exits = await ExitReasons.pending();
      expect(exits, isEmpty);
      await ExitReasons.setPhase('export');
      await ExitReasons.acknowledge([
        ExitRecord(
          reason: ExitReason.other,
          side: ExitSide.background,
          timestamp: DateTime.utc(2026),
        ),
      ]);
    },
  );

  test('passes every call to the platform implementation', () async {
    final fake = _FakePlatform();
    ExitReasonsPlatform.instance = fake;
    final exits = await ExitReasons.pending();
    expect(exits, fake.records);
    await ExitReasons.acknowledge(exits);
    expect(fake.acknowledged, exits);
    await ExitReasons.setPhase('import');
    await ExitReasons.setPhase(null);
    expect(fake.phases, ['import', null]);
  });

  test(
    'refuses a phase on every platform, before the platform sees it',
    () async {
      final fake = _FakePlatform();
      ExitReasonsPlatform.instance = fake;
      await expectLater(ExitReasons.setPhase(''), throwsArgumentError);
      await expectLater(
        ExitReasons.setPhase('x' * (maxPhaseBytes + 1)),
        throwsArgumentError,
      );
      expect(fake.phases, isEmpty);
    },
  );

  test('every reason has a distinct wire name', () {
    final names = ExitReason.values.map((r) => r.wireName).toSet();
    expect(names, hasLength(ExitReason.values.length));
    expect(ExitReason.crashNative.wireName, 'crash-native');
    expect(ExitReason.memoryPressure.wireName, 'memory-pressure');
  });
}
