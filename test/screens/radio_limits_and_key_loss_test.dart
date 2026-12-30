import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/mesh_links.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/identity_key_screen.dart';
import 'package:notoryx_core/screens/manage_actions.dart';
import 'package:notoryx_core/screens/ota_update_screen.dart';
import 'package:notoryx_core/screens/radio_console_screen.dart';
import 'package:notoryx_core/screens/radio_settings_screen.dart';
import 'package:notoryx_core/screens/route_screen.dart';
import 'package:notoryx_core/screens/trusted_console_screen.dart';

import '../support/fake_radio_link.dart';
import '../support/scripted_radio.dart';

class _Connection extends ConnectionController {
  _Connection(this.connected);

  final Connected connected;

  @override
  RadioConnectionState build() => connected;
}

final class _Zip extends PlatformFile {
  @override
  String get name => 'update.zip';
  @override
  Uri get uri => Uri.file('/tmp/update.zip');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Picker extends FilePickerPlatform {
  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => _Zip();
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  const accept = ValueKey('key-loss-accept');
  const proceed = ValueKey('key-loss-proceed');
  const backUp = ValueKey('key-loss-back-up');
  final newKeyHex = 'cd' * 64;

  late ScriptedRadio radio;
  late FakeRadioLink link;
  late MeshDatabase db;
  late MeshSync sync;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> open(
    WidgetTester tester,
    Widget Function(Contact alice) home, {
    void Function(ScriptedRadio radio)? setUp,
  }) async {
    late ConnectedRadio started;
    late Contact alice;
    // Made in here so the radio's replies don't wait for the test clock.
    await tester.runAsync(() async {
      link = FakeRadioLink();
      radio = ScriptedRadio(link);
      setUp?.call(radio);
      db = MeshDatabase.inMemory();
      final store = MeshStore(db);
      sync = MeshSync(RadioSession(link), store);
      started = await sync.start(now: DateTime.utc(2026, 11, 6));
      alice = (await store.watchContacts(started.key).first).first;
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          connectionProvider.overrideWith(
            () => _Connection(
              Connected(
                radio: started,
                sync: sync,
                target: const BleTarget(deviceId: 'aa', label: 'Base'),
              ),
            ),
          ),
        ],
        child: MaterialApp(home: home(alice)),
      ),
    );
    await settle(tester);
  }

  Future<void> cleanUp(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    await tester.runAsync(() async {
      await sync.stop();
      await db.close().timeout(const Duration(seconds: 2), onTimeout: () {});
    });
    await tester.pump(const Duration(seconds: 5));
  }

  /// Commands of [code] the radio got.
  Iterable<List<int>> sent(int code) => link.sent.where((f) => f[0] == code);

  bool canProceed(WidgetTester tester) =>
      tester.widget<TextButton>(find.byKey(proceed)).onPressed != null;

  group('limits', () {
    testWidgets('settings show how much of the reported room is used', (
      tester,
    ) async {
      await open(
        tester,
        (_) => const RadioSettingsScreen(),
        setUp: (r) => r.contactLimit = 150,
      );
      await tester.scrollUntilVisible(find.text('Capacity'), 200);
      expect(find.text('1 of 150 contacts\n2 of 3 channels'), findsOneWidget);
      await cleanUp(tester);
    });

    testWidgets('a refused channel names the reported number of slots', (
      tester,
    ) async {
      await open(
        tester,
        (_) => Scaffold(
          body: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => joinHashtag(context, ref, '#two'),
              child: const Text('join'),
            ),
          ),
        ),
        setUp: (r) => r.channels[2] = ('#one', hashtagSecret('#one')),
      );
      await tester.tap(find.text('join'));
      await settle(tester);
      expect(
        find.text(
          'All 3 of this radio’s channel slots are in use. '
          'Leave a channel first.',
        ),
        findsOneWidget,
      );
      await cleanUp(tester);
    });

    testWidgets('a new route uses the hash size the radio reports', (
      tester,
    ) async {
      for (final (mode, room) in [(0, 63), (1, 32), (2, 21)]) {
        await open(
          tester,
          (alice) => RouteScreen(contact: alice),
          setUp: (r) => r.pathHashMode = mode,
        );
        await tester.scrollUntilVisible(find.text('Build your own route'), 200);
        await tester.pump();
        await tester.tap(find.text('Build your own route'));
        await tester.pumpAndSettle();
        expect(find.text('0 of $room repeaters'), findsOneWidget);
        await cleanUp(tester);
      }
    });

    testWidgets('signing stops at the size the radio reports', (tester) async {
      await open(tester, (_) => const SizedBox());
      await tester.runAsync(() async {
        // The scripted radio signs up to 8 KB.
        await expectLater(sync.sign(List.filled(8193, 0)), throwsArgumentError);
        expect(sent(CommandCode.signData), isEmpty);
        expect(await sync.sign(List.filled(200, 0)), hasLength(64));
      });
      await cleanUp(tester);
    });
  });

  group('key loss', () {
    Future<void> askToReplace(WidgetTester tester) async {
      await tester.enterText(
        find.byKey(const ValueKey('key-paste')),
        newKeyHex,
      );
      await tester.pump();
      final button = find.byKey(const ValueKey('key-replace'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    testWidgets('replacing the identity warns and needs a tick', (
      tester,
    ) async {
      await open(tester, (_) => const IdentityKeyScreen());
      await askToReplace(tester);
      expect(
        find.textContaining('Direct messages will stop working for everyone'),
        findsOneWidget,
      );
      expect(canProceed(tester), isFalse);
      await tester.tap(find.byKey(proceed), warnIfMissed: false);
      await settle(tester);
      expect(sent(CommandCode.importPrivateKey), isEmpty);

      await tester.tap(find.byKey(accept));
      await tester.pump();
      expect(canProceed(tester), isTrue);
      await tester.tap(find.byKey(proceed));
      await settle(tester);
      expect(radio.privateKey, List.filled(64, 0xCD));
      await cleanUp(tester);
    });

    testWidgets('backing up first shows the key and replaces nothing', (
      tester,
    ) async {
      await open(tester, (_) => const IdentityKeyScreen());
      await askToReplace(tester);
      await tester.tap(find.byKey(backUp));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show'));
      await settle(tester);
      expect(find.text('ab' * 64), findsOneWidget);
      expect(sent(CommandCode.importPrivateKey), isEmpty);
      await cleanUp(tester);
    });

    testWidgets('an erase command offers the backup, then asks again', (
      tester,
    ) async {
      await open(tester, (_) => const RadioConsoleScreen());
      await tester.enterText(find.byType(TextField), 'erase');
      await tester.tap(find.byTooltip('Run command'));
      await tester.pumpAndSettle();
      expect(find.textContaining('until they add you again'), findsOneWidget);
      await tester.tap(find.byKey(backUp));
      await tester.pumpAndSettle();
      expect(find.byType(IdentityKeyScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(canProceed(tester), isFalse);
      expect(sent(CommandCode.runCliCommand), isEmpty);

      await tester.tap(find.byKey(accept));
      await tester.pump();
      await tester.tap(find.byKey(proceed));
      await settle(tester);
      expect(sent(CommandCode.runCliCommand), hasLength(1));
      await cleanUp(tester);
    });

    testWidgets("another node's key can't be backed up, so none is offered", (
      tester,
    ) async {
      await open(tester, (alice) => TrustedConsoleScreen(contact: alice));
      await tester.enterText(find.byType(TextField), 'set prv.key $newKeyHex');
      await tester.tap(find.byTooltip('Send command'));
      await tester.pumpAndSettle();
      expect(find.textContaining('the private key of Alice'), findsOneWidget);
      expect(find.byKey(backUp), findsNothing);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(sent(CommandCode.sendTextMessage), isEmpty);
      await cleanUp(tester);
    });

    testWidgets('a firmware update waits for the tick', (tester) async {
      final picker = FilePickerPlatform.instance;
      FilePickerPlatform.instance = _Picker();
      const channel = MethodChannel('dev.steenbakker.nordic_dfu/method');
      const events = MethodChannel('dev.steenbakker.nordic_dfu/event');
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        events,
        (_) async => null,
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(() {
        FilePickerPlatform.instance = picker;
        for (final c in [channel, events]) {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            c,
            null,
          );
        }
      });
      await open(
        tester,
        (_) => const OtaUpdateScreen(
          deviceId: 'aa',
          deviceName: 'Base',
          firmwareVersionCode: 14,
        ),
      );
      await tester.tap(find.text('Pick a .zip file'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Flash firmware'));
      await tester.pumpAndSettle();
      expect(find.textContaining('write update.zip'), findsOneWidget);
      expect(find.textContaining('a failed update'), findsOneWidget);
      expect(find.byKey(backUp), findsOneWidget);
      expect(canProceed(tester), isFalse);
      expect(calls, isEmpty);

      await tester.tap(find.byKey(accept));
      await tester.pump();
      await tester.tap(find.byKey(proceed));
      await settle(tester);
      expect(calls, ['startDfu']);
      await cleanUp(tester);
    });
  });
}
