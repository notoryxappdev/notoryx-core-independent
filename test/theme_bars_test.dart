import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/appearance.dart';
import 'package:notoryx_core/theme/core_palette.dart';
import 'package:notoryx_core/widgets/system_bars.dart';

void main() {
  for (final choice in AppThemeChoice.values) {
    testWidgets('the phone’s bars can be read on ${choice.name}', (
      tester,
    ) async {
      final themes = appThemes((
        theme: choice,
        chatScale: 1,
        darkOn: false,
        darkTheme: choice,
      ));
      for (final appBar in [null, AppBar(title: const Text('Title'))]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: themes.light,
            darkTheme: themes.dark,
            themeMode: themes.mode,
            builder: (_, child) => SystemBars(child: child!),
            home: Scaffold(appBar: appBar, body: const SizedBox.expand()),
          ),
        );
        await tester.pumpAndSettle();
        final palette = CorePalette.of(tester.element(find.byType(Scaffold)));
        final icons = palette.page.computeLuminance() > 0.5
            ? Brightness.dark
            : Brightness.light;
        final style = SystemChrome.latestStyle!;
        expect(style.statusBarIconBrightness, icons);
        expect(style.systemNavigationBarIconBrightness, icons);
        expect(style.statusBarBrightness, isNot(icons));
      }
    });
  }
}
