import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:floorpaper/main.dart';

void main() {
  testWidgets('FloorpaperApp renders home screen title',
      (WidgetTester tester) async {
    await tester.pumpWidget(const FloorpaperApp());
    expect(find.text('Floorpaper'), findsOneWidget);
    expect(find.byIcon(Icons.cloud_download_outlined), findsOneWidget);
  });
}
