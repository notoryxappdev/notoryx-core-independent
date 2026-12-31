import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/screens/settings_screen.dart';

/// From Home to the long page with every setting: the Settings button, then
/// All settings.
Future<void> openAllSettings(
  WidgetTester tester,
  Future<void> Function(WidgetTester) settle,
) async {
  await tester.tap(find.byTooltip('Settings'));
  await settle(tester);
  final all = find.byKey(const ValueKey('settings-all'));
  await tester.scrollUntilVisible(
    all,
    200,
    // The page itself: the search field scrolls too.
    scrollable: find
        .descendant(
          of: find.byType(SettingsScreen),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pump();
  await tester.ensureVisible(all);
  await tester.pump();
  await tester.tap(all);
  await settle(tester);
}
