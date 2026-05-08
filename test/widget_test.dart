import 'package:flutter_test/flutter_test.dart';

import 'package:logdict_viewer/main.dart';

void main() {
  testWidgets('App boots and shows toolbar', (WidgetTester tester) async {
    await tester.pumpWidget(const LogDictApp());
    await tester.pump();
    expect(find.text('Pick dictionary JSON…'), findsOneWidget);
  });
}
