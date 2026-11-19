import 'package:flutter_test/flutter_test.dart';

import 'package:farmacia_monitor/main.dart';

void main() {
  testWidgets('FarmaciaApp se construye sin errores', (WidgetTester tester) async {
    await tester.pumpWidget(const FarmaciaApp());
    await tester.pump();

    expect(find.byType(FarmaciaApp), findsOneWidget);
  });
}
