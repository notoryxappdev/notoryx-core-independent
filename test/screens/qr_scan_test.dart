import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/mesh_links.dart';
import 'package:notoryx_core/l10n/generated/app_localizations.dart';
import 'package:notoryx_core/screens/qr_widgets.dart';

void main() {
  late void Function(String text) scan;

  Future<MeshLink?> openScanner(WidgetTester tester) async {
    MeshLink? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await Navigator.of(context).push<MeshLink>(
                MaterialPageRoute(
                  builder: (_) => QrScanScreen(
                    scanner: (onText) {
                      scan = onText;
                      return const ColoredBox(color: Colors.black);
                    },
                  ),
                ),
              );
            },
            child: const Text('scan'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('scan'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('a MeshCore link closes the scanner with that link', (
    tester,
  ) async {
    MeshLink? got;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              got = await Navigator.of(context).push<MeshLink>(
                MaterialPageRoute(
                  builder: (_) => QrScanScreen(
                    scanner: (onText) {
                      scan = onText;
                      return const SizedBox();
                    },
                  ),
                ),
              );
            },
            child: const Text('scan'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('scan'));
    await tester.pumpAndSettle();
    scan(
      'meshcore://channel/add?name=Public&secret=8b3387e9c5cdea6ac9e5edbaa115cd72',
    );
    await tester.pumpAndSettle();
    expect((got! as ChannelLink).name, 'Public');
  });

  testWidgets('the hint is translated and clear of the navigation bar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 48);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: QrScanScreen(scanner: (_) => const SizedBox()),
      ),
    );
    await tester.pumpAndSettle();
    final hint = find.textContaining('Richte die Kamera');
    expect(hint, findsOneWidget);
    expect(tester.getBottomLeft(hint).dy, lessThan(800 - 48 - 32));
  });

  testWidgets('other QR codes show a hint and keep scanning', (tester) async {
    await openScanner(tester);
    scan('https://example.com');
    await tester.pump();
    expect(find.text('That QR code isn’t a MeshCore link.'), findsOneWidget);
    expect(find.text('Scan a QR code'), findsOneWidget, reason: 'still open');
  });

  testWidgets(
    'a photo is read for a MeshCore link, and says when it has none',
    (tester) async {
      MeshLink? got;
      List<String>? codes = const [];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                got = await Navigator.of(context).push<MeshLink>(
                  MaterialPageRoute(
                    builder: (_) => QrScanScreen(
                      scanner: (_) => const SizedBox(),
                      photoReader: () async => codes,
                    ),
                  ),
                );
              },
              child: const Text('scan'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('scan'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Photo library'));
      await tester.pumpAndSettle();
      expect(find.text('No QR code found in that photo.'), findsOneWidget);

      codes = const [
        'https://example.com',
        'meshcore://channel/add?name=Public&secret=8b3387e9c5cdea6ac9e5edbaa115cd72',
      ];
      await tester.tap(find.byTooltip('Photo library'));
      await tester.pumpAndSettle();
      expect((got! as ChannelLink).name, 'Public');
    },
  );

  testWidgets('the share sheet shows a QR code and the link', (tester) async {
    final link = ChannelLink(name: '#trail', secret: List.filled(16, 1));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showLinkSheet(context, title: '#trail', link: link),
              child: const Text('share'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('share'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('QR code for #trail'), findsOneWidget);
    expect(find.text(link.url), findsOneWidget);
  });
}
