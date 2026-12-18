import 'package:exit_reasons_platform_interface/exit_reasons_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

class _Implements implements ExitReasonsPlatform {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('the default answers an empty list rather than throwing', () async {
    expect(ExitReasonsPlatform.instance, isA<NoExitReasons>());
    expect(await ExitReasonsPlatform.instance.pending(), isEmpty);
  });

  test('an implementation must extend the interface, not implement it', () {
    expect(
      () => ExitReasonsPlatform.instance = _Implements(),
      throwsA(isA<AssertionError>()),
    );
  });

  test('a native frame names its module file and prints like Android', () {
    const frame = ExitFrame(
      module: '/data/app/~~r4nd==/a.b-x==/lib/arm64/libapp.so',
      relativePc: 0x1234,
      symbol: 'f',
      symbolOffset: 8,
      buildId: 'beef',
    );
    expect(frame.moduleName, 'libapp.so');
    expect(
      frame.toString(),
      'pc 0000000000001234  /data/app/~~r4nd==/a.b-x==/lib/arm64/libapp.so '
      '(f+8) (BuildId: beef)',
    );
  });

  test('a library inside an APK is named by its own file', () {
    const frame = ExitFrame(
      module: '/data/app/~~r==/a.b-x==/base.apk!libflutter.so',
      relativePc: 1,
    );
    expect(frame.moduleName, 'libflutter.so');
  });

  test('checkPhase refuses what setPhase cannot write anywhere', () {
    expect(() => checkPhase(''), throwsArgumentError);
    expect(() => checkPhase('a\u001fb'), throwsArgumentError);
    expect(() => checkPhase('a\nb'), throwsArgumentError);
    expect(() => checkPhase('ü' * 33), throwsArgumentError); // 66 bytes
    checkPhase(null);
    checkPhase('export');
    checkPhase('p' * maxPhaseBytes);
  });

  test('a record stands for one exit unless it says otherwise', () {
    final record = ExitRecord(
      reason: ExitReason.memory,
      side: ExitSide.background,
      timestamp: DateTime.utc(2026),
    );
    expect(record.count, 1);
  });

  test('a managed frame prints its method and source', () {
    const frame = ExitFrame(symbol: 'a.B.c', source: 'B.java:1');
    expect(frame.moduleName, isNull);
    expect(frame.toString(), 'at a.B.c(B.java:1)');
  });
}
