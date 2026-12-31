// The support file: what it holds, what it must never hold, and that it can
// be read before it goes anywhere.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/about.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/support_file.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/pin_pad.dart';
import 'package:notoryx_core/screens/support_file_screen.dart';

import '../support/connected_app.dart';

final en = lookupAppLocalizations(const Locale('en'));

void main() {
  late List<(String, String)> saved;
  late Future<bool> Function() save;

  setUp(() {
    saved = [];
    save = () async => true;
  });

  Future<ConnectedApp> open(WidgetTester tester) => ConnectedApp.open(
    tester,
    clock: () => DateTime(2026, 12, 31, 12),
    prepare: (radio) => radio
      ..latitude = 35.2271
      ..longitude = -80.8431,
    before: (app) async {
      await app.store.saveSetting(
        'some_people',
        '[{"name": "Sam", "note": "x"}]',
      );
      await app.store.saveSetting('some_server', '{"host": "basecamp"}');
    },
    overrides: [
      appVersionProvider.overrideWith(
        (ref) => (name: 'App', version: '0.1.0-test.59', build: '59'),
      ),
      platformDescriptionProvider.overrideWithValue('android 16'),
      supportFileSaverProvider.overrideWithValue((name, text) async {
        final done = await save();
        if (done) saved.add((name, text));
        return done;
      }),
    ],
    home: (_) => const Scaffold(body: Text('start')),
  );

  Future<String> show(WidgetTester tester, ConnectedApp app) async {
    final context = tester.element(find.text('start'));
    final container = ProviderScope.containerOf(context);
    container.read(connectionLogProvider)
      ..add('state: connected to Ridge Relay')
      ..add('waiting message to Alice: "see you at dawn"')
      ..add('sam said hello, same as Samuel')
      ..add('could not reach basecamp, 192.168.4.1:5000')
      ..add('at 35.2271, -80.8431')
      ..add('PIN 2580')
      ..add('BLE MTU 247');
    await tester.pump(const Duration(seconds: 2));
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const SupportFileScreen()));
    await app.settle(16);
    return container.read(supportFileProvider).value!;
  }

  testWidgets('says what helps and hides what is private', (tester) async {
    final app = await open(tester);
    final text = await show(tester, app);
    for (final wanted in [
      '0.1.0-test.59 (build 59)',
      'android 16',
      'Connected over: Bluetooth',
      'Connection: connected',
      'Channels: 2',
      'Position: set',
      'Battery: 4012 mV',
      'Score: ',
      'GPS: not supported',
      'Command line: not supported',
      'BLE MTU 247',
      'same as Samuel',
    ]) {
      expect(text, contains(wanted), reason: text);
    }
    for (final secret in [
      'Ridge',
      'Alice',
      'dawn',
      'sam said',
      'basecamp',
      '192.168',
      '35.22',
      '80.84',
      '2580',
      app.radioKey.substring(0, 8),
    ]) {
      expect(text, isNot(contains(secret)), reason: secret);
    }
    // It can be read before anything is done with it.
    expect(find.text(en.diagFileIntro), findsOneWidget);
    expect(find.text('NOTORYX Independent support file'), findsOneWidget);
    expect(saved, isEmpty);
    await app.close();
  });

  testWidgets('saves exactly what was shown', (tester) async {
    final app = await open(tester);
    final text = await show(tester, app);
    await app.tap(find.byKey(const ValueKey('support-save')));
    expect(saved, [('notoryx-support-2026-12-31.txt', text)]);
    expect(find.text(en.teamSaved), findsOneWidget);
    await app.close();
  });

  testWidgets('says when saving failed, but not when it was called off', (
    tester,
  ) async {
    final app = await open(tester);
    await show(tester, app);
    save = () async => false;
    await app.tap(find.byKey(const ValueKey('support-save')));
    expect(find.text(en.diagFileFailed), findsNothing);
    expect(find.text(en.teamSaved), findsNothing);
    save = () async => throw Exception('no room');
    await app.tap(find.byKey(const ValueKey('support-save')));
    expect(find.text(en.diagFileFailed), findsOneWidget);
    save = () async => true;
    await app.tap(find.byKey(const ValueKey('support-save')));
    expect(find.text(en.diagFileFailed), findsNothing);
    expect(saved, hasLength(1));
    await app.close();
  });

  testWidgets('can be copied instead', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    final app = await open(tester);
    final text = await show(tester, app);
    await app.tap(find.byKey(const ValueKey('support-copy')));
    expect(copied, text);
    await app.close();
  });

  testWidgets('the cover asks for the PIN', (tester) async {
    final app = await open(tester);
    await show(tester, app);
    ProviderScope.containerOf(tester.element(find.byType(SupportFileScreen)))
        .read(coverModeProvider.notifier)
        .raise();
    await app.settle();
    expect(find.byType(CoverGate), findsOneWidget);
    expect(find.text('NOTORYX Independent support file'), findsNothing);
    await app.close();
  });
}
