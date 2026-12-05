import 'package:age_of_realms/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('HomeScreen renders all 3 game modes in landscape',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const AgeOfRealmsApp());
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('AGE OF REALMS'), findsOneWidget);
    expect(find.text('ESCARAMUZA SOLO'), findsOneWidget);
    expect(find.text('WIFI LOCAL (LAN)'), findsOneWidget);
    expect(find.text('ONLINE (CÓDIGO)'), findsOneWidget);
  });
}
