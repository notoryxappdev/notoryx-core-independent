import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/widgets/core_nav_bar.dart';

/// The entry called [label] in the bar along the bottom.
Finder tab(String label) =>
    find.descendant(of: find.byType(CoreNavBar), matching: find.text(label));

/// Opens the tab called [label], if the bar is on screen.
Future<void> goTo(
  WidgetTester tester,
  String label,
  Future<void> Function(WidgetTester tester) settle,
) async {
  if (tab(label).evaluate().isEmpty) return;
  await tester.tap(tab(label));
  await settle(tester);
}

/// Opens the Safety screen from the Home tab.
Future<void> openSafetyScreen(
  WidgetTester tester,
  Future<void> Function(WidgetTester tester) settle,
) async {
  await goTo(tester, 'Home', settle);
  final row = find.byKey(const ValueKey('home-safety'));
  await tester.scrollUntilVisible(
    row,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.ensureVisible(row);
  await settle(tester);
  await tester.tap(row);
  await settle(tester);
}
