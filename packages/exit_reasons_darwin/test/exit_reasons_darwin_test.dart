import 'package:exit_reasons_darwin/exit_reasons_darwin.dart';
import 'package:exit_reasons_platform_interface/exit_reasons_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('registers itself and reports nothing yet', () async {
    ExitReasonsDarwin.registerWith();
    expect(ExitReasonsPlatform.instance, isA<ExitReasonsDarwin>());
    expect(await ExitReasonsPlatform.instance.pending(), isEmpty);
    await ExitReasonsPlatform.instance.setPhase('export');
  });
}
