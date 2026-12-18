import 'package:exit_reasons_example/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows the empty list where nothing is reported', (tester) async {
    await tester.pumpWidget(const ExampleApp());
    await tester.pumpAndSettle();
    expect(find.text('No unacknowledged exits.'), findsOneWidget);
  });
}
