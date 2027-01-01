// The second PIN that calls for help, on screen: that the covered app looks
// the same with and without it, and what the real PIN shows afterwards.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/app_lock.dart';
import 'package:notoryx_core/app/app_pin.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/deep_link_handler.dart';
import 'package:notoryx_core/app/demo_mode.dart';
import 'package:notoryx_core/app/notifications.dart';
import 'package:notoryx_core/app/position.dart';
import 'package:notoryx_core/app/quiet_call.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/app/safety_chats.dart';
import 'package:notoryx_core/app/safety_radios.dart';
import 'package:notoryx_core/app/stay_awake.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/main.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/app_lock_screen.dart';
import 'package:notoryx_core/screens/demo_gate.dart';
import 'package:notoryx_core/screens/pin_pad.dart';
import 'package:notoryx_core/screens/quiet_call_screen.dart';
import 'package:notoryx_core/screens/safety_screen.dart';

import '../support/connected_app.dart';
import '../support/fake_notifier.dart';
import '../support/fake_radio_link.dart';
import '../support/open_connect.dart';
import '../support/pin_fakes.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';
import '../support/tabs.dart';

class _Connector implements RadioConnector {
  _Connector(this.link);

  final FakeRadioLink link;

  @override
  bool get supportsUsb => false;

  @override
  Stream<BleTarget> scanBluetooth({bool all = false}) => Stream.value(
    const BleTarget(deviceId: 'aa', label: 'MeshCore-Base', rssi: -60),
  );

  @override
  Future<List<UsbTarget>> listUsb() async => const [];

  @override
  Future<RadioLink> open(RadioTarget target) async => link;
}

/// A phone that may be late with its alarms, until [late] is off.
class _LateAlarms implements StayAwake {
  bool late = true;
  int asked = 0;

  @override
  Future<bool?> onTime() async => !late;

  @override
  Future<void> askOnTime() async => asked++;

  @override
  void hold(Duration limit) {}

  @override
  void wakeAt(DateTime? at) {}

  @override
  void onDue(void Function()? due) {}
}

const _real = '2580';
const _second = '1379';
const _pinLock = '{"enabled":true,"seconds":60,"method":"pin"}';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MemoryPinVault vault;
  setUp(() => vault = MemoryPinVault());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> havePins({String second = _second}) async {
    final c = ProviderContainer(overrides: pinTestOverrides(vault));
    await c.read(appPinProvider.notifier).setPin(_real);
    await c.read(appPinProvider.notifier).setDuress(second);
    c.dispose();
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));

  Finder k(String name) => find.byKey(ValueKey(name));

  Future<void> enter(WidgetTester tester, String digits) async {
    for (final d in digits.split('')) {
      await tester.ensureVisible(k('pin-key-$d').last);
      await tester.tap(k('pin-key-$d').last);
      await tester.pump();
    }
    await tester.ensureVisible(k('pin-submit').last);
    await tester.tap(k('pin-submit').last);
    await settle(tester);
  }

  /// Every text and icon that is on screen, in order.
  List<String> onScreen(WidgetTester tester) => [
    for (final e in find.byWidgetPredicate((w) => true).evaluate())
      if (e.widget case Text(:final data?))
        data
      else if (e.widget case Icon(:final icon?))
        '$icon',
  ];

  /// The picture of the whole app, as a screenshot would have it.
  Future<Uint8List> picture(WidgetTester tester) async {
    RenderObject box = tester.renderObject(find.byType(NotoryxApp));
    while (!box.isRepaintBoundary) {
      box = box.parent!;
    }
    // ignore: invalid_use_of_protected_member
    final layer = box.layer! as OffsetLayer;
    final bytes = await tester.runAsync(() async {
      final image = await layer.toImage(box.paintBounds);
      final data = await image.toByteData();
      image.dispose();
      return data!.buffer.asUint8List();
    });
    return bytes!;
  }

  group('the whole app', () {
    late MeshDatabase db;
    late FakeRadioLink link;
    late ScriptedRadio radio;
    late FakeNotifier notifier;
    late DateTime now;

    Future<void> open(WidgetTester tester) async {
      db = MeshDatabase.inMemory();
      notifier = FakeNotifier();
      link = FakeRadioLink();
      radio = ScriptedRadio(link);
      now = DateTime(2026, 12, 30, 9);
      await tester.runAsync(() async {
        await havePins();
        await MeshStore(db).saveSetting(appLockSetting, _pinLock);
        await MeshStore(db).saveSetting(safetyTargetSetting, 'c:1');
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...pinTestOverrides(vault),
            databaseProvider.overrideWithValue(db),
            radioConnectorProvider.overrideWithValue(_Connector(link)),
            phoneNotifierProvider.overrideWithValue(notifier),
            foregroundCheckProvider.overrideWithValue(() => true),
            phonePositionProvider.overrideWithValue(
              () async => const LatLng(46.5, -121.25),
            ),
            allowedPhonePositionProvider.overrideWithValue(
              () async => const LatLng(46.5, -121.25),
            ),
            safetyClockProvider.overrideWithValue(() => now),
            appLockClockProvider.overrideWithValue(() => now),
            deepLinkProvider.overrideWith((ref) => Stream.empty()),
          ],
          child: const NotoryxApp(),
        ),
      );
      await settle(tester);
      await enter(tester, _real);
      await openConnect(tester);
      await tester.tap(find.text('MeshCore-Base'));
      await settle(tester);
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
      await tester.runAsync(
        () => db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
      );
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> lock(WidgetTester tester) async {
      containerOf(tester).read(appLockProvider.notifier).lockNow();
      await settle(tester);
    }

    Future<void> after(WidgetTester tester, Duration time) async {
      for (var t = Duration.zero; t < time; t += const Duration(seconds: 1)) {
        now = now.add(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      await settle(tester);
    }

    Future<void> hear(WidgetTester tester, String text) async {
      radio.queue.add(channelMessageFrame(text, channel: 1));
      link.emit([PushCode.messagesWaiting]);
      await settle(tester);
    }

    testWidgets('covered, it looks the same to the last dot with and without '
        'a call for help', (tester) async {
      await open(tester);

      Future<(List<String>, Uint8List, List<String>, Uint8List, bool)>
      look() async {
        await lock(tester);
        await enter(tester, _second);
        await after(tester, const Duration(seconds: 17));
        await hear(tester, 'Sam: @[Base] on my way');
        // Home keeps the place it was scrolled to.
        await tester.drag(find.byType(Scrollable).first, const Offset(0, 5000));
        await tester.pump(const Duration(seconds: 2));
        final home = onScreen(tester), homePicture = await picture(tester);
        await openSafetyScreen(tester, settle);
        await tester.pump(const Duration(seconds: 2));
        final safety = onScreen(tester), picture2 = await picture(tester);
        await tester.pageBack();
        await settle(tester);
        // Pulling a list down reads it again, also during a call.
        await goTo(tester, 'Chats', settle);
        final list = find.byType(RefreshIndicator);
        final turns = tester
            .widget<RefreshIndicator>(list)
            .notificationPredicate(
              ScrollStartNotification(
                context: tester.element(list),
                metrics: FixedScrollMetrics(
                  minScrollExtent: 0,
                  maxScrollExtent: 0,
                  pixels: 0,
                  viewportDimension: 600,
                  axisDirection: AxisDirection.down,
                  devicePixelRatio: 1,
                ),
              ),
            );
        await goTo(tester, 'Home', settle);
        return (home, homePicture, safety, picture2, turns);
      }

      final without = await look();
      expect(radio.sentTexts, isEmpty);
      await lock(tester);
      await enter(tester, _real);
      await tester.runAsync(
        () =>
            containerOf(tester)
                .read(quietCallProvider.notifier)
                .setChoice(SecondPinUse.sos),
      );
      final shown = notifier.shown.length;
      final with0 = await look();
      expect(radio.sentTexts, hasLength(1));
      expect(radio.sentTexts.single, startsWith('SOS - I need help.'));
      expect(with0.$1, without.$1);
      expect(with0.$3, without.$3);
      expect(listEqualsBytes(with0.$2, without.$2), isTrue, reason: 'Home');
      expect(listEqualsBytes(with0.$4, without.$4), isTrue, reason: 'Safety');
      expect(without.$5, isTrue);
      expect(with0.$5, isTrue, reason: 'pulling a list down');
      // And nothing was announced.
      expect(notifier.shown.length, shown);

      // The lock screen's way to Safety shows none of it either.
      await lock(tester);
      await tester.tap(find.text('SOS and check-ins'));
      await settle(tester);
      expect(find.byType(SafetyScreen), findsOneWidget);
      expect(find.textContaining('SOS is'), findsNothing);
      expect(k('hpin-report'), findsNothing);
      await close(tester);
    });

    testWidgets('the real PIN opens on what was sent, and it can be ended', (
      tester,
    ) async {
      await open(tester);
      await tester.runAsync(
        () =>
            containerOf(tester)
                .read(quietCallProvider.notifier)
                .setChoice(SecondPinUse.sos),
      );
      await lock(tester);
      await enter(tester, _second);
      await after(tester, const Duration(seconds: 17));
      await lock(tester);
      await enter(tester, _real);
      expect(find.byType(SafetyScreen), findsOneWidget);
      expect(find.text('The duress PIN called for help'), findsOneWidget);
      expect(
        find.textContaining('SOS - I need help. Position 46.50000,-121.25000'),
        findsWidgets,
      );
      expect(find.textContaining('#trail: '), findsOneWidget);
      // It is on Home too until it was read.
      await tester.pageBack();
      await settle(tester);
      expect(k('hpin-banner'), findsOneWidget);
      await tester.tap(k('hpin-banner'));
      await settle(tester);
      await tester.ensureVisible(k('hpin-dismiss'));
      await tester.tap(k('hpin-dismiss'));
      await settle(tester);
      expect(k('hpin-report'), findsNothing);
      // The SOS itself goes on until it is ended.
      expect(containerOf(tester).read(shownSafetyProvider).sosActive, isTrue);
      await close(tester);
    });

    testWidgets('an SOS whose list is empty now can still be ended with “I’m '
        'safe”, and the page says when nobody is left', (tester) async {
      await open(tester);
      final c = containerOf(tester);
      unawaited(c.read(openedSosProvider.notifier).send());
      await settle(tester);
      expect(c.read(shownSafetyProvider).sosActive, isTrue);
      unawaited(c.read(safetyProvider.notifier).setTarget(null));
      await settle(tester);
      await openSafetyScreen(tester, settle);
      final safe = find.widgetWithText(FilledButton, "I'm safe");
      bool canEnd() => tester.widget<FilledButton>(safe).onPressed != null;
      expect(canEnd(), isTrue);
      final nobody = find.textContaining('This radio has none of the people');
      expect(nobody, findsNothing);
      // Nobody it went to is known any more.
      await tester.runAsync(
        () => MeshStore(db).removeSetting(sosCarriersSetting),
      );
      await settle(tester);
      expect(canEnd(), isFalse);
      expect(nobody, findsOneWidget);
      await close(tester);
    });

    testWidgets('the real PIN in time shows nothing', (tester) async {
      await open(tester);
      await tester.runAsync(
        () =>
            containerOf(tester)
                .read(quietCallProvider.notifier)
                .setChoice(SecondPinUse.sos),
      );
      await lock(tester);
      await enter(tester, _second);
      await lock(tester);
      await enter(tester, _real);
      await after(tester, const Duration(seconds: 20));
      expect(find.byType(SafetyScreen), findsNothing);
      expect(k('hpin-banner'), findsNothing);
      expect(radio.sentTexts, isEmpty);
      await close(tester);
    });

    testWidgets('a practice says so, and what would have gone out', (
      tester,
    ) async {
      await open(tester);
      await tester.runAsync(() async {
        final quiet = containerOf(tester).read(quietCallProvider.notifier);
        await quiet.setChoice(SecondPinUse.sos);
        await quiet.startPractice();
      });
      await lock(tester);
      await enter(tester, _second);
      await after(tester, const Duration(seconds: 17));
      await lock(tester);
      await enter(tester, _real);
      expect(find.text('Practice: nothing was sent'), findsOneWidget);
      expect(
        find.text('This would have gone out after 15 seconds:'),
        findsOneWidget,
      );
      expect(find.text('#trail'), findsWidgets);
      expect(radio.sentTexts, isEmpty);
      await close(tester);
    });
  });

  group('the settings', () {
    Future<ConnectedApp> open(
      WidgetTester tester, {
      Widget home = const AppLockSettingsScreen(),
      String second = _second,
      bool people = true,
      bool demo = false,
      StayAwake? awake,
      NamedChannel? main,
      Locale locale = const Locale('en'),
      double textScale = 1,
      Size size = const Size(800, 9000),
    }) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      return ConnectedApp.open(
        tester,
        home: (_) => home,
        locale: locale,
        textScale: textScale,
        before: (app) async {
          await havePins(second: second);
          await app.store.saveSetting(appLockSetting, _pinLock);
          if (people) {
            await app.store.saveSetting(safetyTargetSetting, 'c:1');
            if (main != null) {
              await app.store.saveSetting(
                safetyTargetChannelSetting,
                jsonEncode({
                  'thread': 'c:1',
                  'key': main.key,
                  'name': main.name,
                }),
              );
            }
            await app.store.saveSetting(
              tripContactsSetting,
              jsonEncode(['01' * 32]),
            );
          }
        },
        overrides: [
          ...pinTestOverrides(vault),
          messageNotifierProvider.overrideWithValue(FakeNotifier()),
          if (awake != null) stayAwakeProvider.overrideWithValue(awake),
          if (demo) demoModeProvider.overrideWithValue(true),
        ],
      );
    }

    QuietState state(WidgetTester tester) =>
        containerOf(tester).read(quietCallProvider);

    testWidgets('it is off, and goes on only after the page was read and '
        'both PINs were entered', (tester) async {
      final app = await open(tester);
      expect(
        find.textContaining('unless you choose that below'),
        findsOneWidget,
      );
      await app.tap(k('hpin-tile'));
      await app.tap(k('hpin-sos'));
      // Exactly who, and the warnings.
      expect(find.text('#trail'), findsOneWidget);
      expect(find.text('Alice'), findsOneWidget);
      expect(find.textContaining('never tried in a real'), findsOneWidget);
      expect(find.textContaining('false alarm'), findsOneWidget);
      expect(find.textContaining('connected radio'), findsOneWidget);
      expect(find.textContaining('for 15 seconds'), findsOneWidget);
      expect(state(tester).on, isFalse);
      await app.tap(k('hpin-start'));
      await enter(tester, _real);
      expect(state(tester).on, isFalse);
      await enter(tester, _second);
      expect(state(tester).choice.use, SecondPinUse.sos);
      await app.close();
    });

    testWidgets('PINs that are too alike need a new second one first', (
      tester,
    ) async {
      final app = await open(
        tester,
        home: const QuietCallScreen(),
        second: '2508',
      );
      await app.tap(k('hpin-message'));
      await tester.enterText(k('hpin-text'), 'Call Sam');
      await app.settle();
      expect(find.textContaining('Call Sam. Position'), findsOneWidget);
      await app.tap(k('hpin-start'));
      await enter(tester, _real);
      await enter(tester, '2508');
      expect(find.text('The two PINs are too alike'), findsOneWidget);
      await app.tap(k('hpin-new-second'));
      // Still one slip away.
      await enter(tester, '2581');
      if (k('pin-submit').evaluate().isNotEmpty) await enter(tester, '2581');
      expect(state(tester).on, isFalse);
      expect(find.textContaining('Too close to the other PIN'), findsOneWidget);
      await enter(tester, '1470');
      await enter(tester, '1470');
      expect(state(tester).choice, (
        use: SecondPinUse.message,
        text: 'Call Sam',
      ));
      final pins = containerOf(tester).read(appPinProvider.notifier);
      final answer = await tester.runAsync(() => pins.check('1470'));
      expect(answer!.match, PinMatch.duress);
      await app.close();
    });

    testWidgets('a wrong PIN doesn’t switch it on', (tester) async {
      final app = await open(tester, home: const QuietCallScreen());
      await app.tap(k('hpin-sos'));
      await app.tap(k('hpin-start'));
      await enter(tester, _second); // the other one
      await enter(tester, '4444');
      expect(state(tester).on, isFalse);
      await enter(tester, _real);
      await enter(tester, _real); // and here the real one is wrong
      expect(state(tester).on, isFalse);
      await app.close();
    });

    testWidgets('with nobody to get it, it can’t be chosen', (tester) async {
      final app = await open(
        tester,
        home: const QuietCallScreen(),
        people: false,
      );
      expect(find.text('First choose who gets your SOS.'), findsOneWidget);
      await tester.tap(k('hpin-sos'));
      await app.settle();
      expect(find.byType(QuietCallStartScreen), findsNothing);
      await app.close();
    });

    testWidgets('the report says when it is being sent, and who is left', (
      tester,
    ) async {
      final app = await open(
        tester,
        home: const Card(child: QuietReportCard()),
      );
      final quiet = containerOf(tester).read(quietCallProvider.notifier);
      Future<void> show(
        QuietSending sending, {
        QuietPhase phase = QuietPhase.waiting,
        List<String>? left,
        List<String> givenUp = const [],
      }) async {
        quiet.state = QuietState(
          loaded: true,
          sending: sending,
          call: QuietCall(
            use: SecondPinUse.message,
            at: DateTime(2026, 12, 30, 9),
            openedAt: DateTime(2026, 12, 30, 9),
            phase: phase,
            left: left,
            givenUp: givenUp,
            people: const [
              (name: '#trail', chat: 'c:1'),
              (name: 'Sam', chat: 'd:01'),
            ],
          ),
        );
        await app.settle();
      }

      bool canStop() =>
          tester.widget<OutlinedButton>(k('hpin-dismiss')).onPressed != null;

      await show(QuietSending.no);
      expect(find.text('It is being sent now.'), findsNothing);
      await show(QuietSending.preparing);
      expect(find.text('It is being sent now.'), findsOneWidget);
      expect(canStop(), isTrue);
      await show(QuietSending.out);
      expect(find.text('It is being sent now.'), findsOneWidget);
      expect(canStop(), isFalse);
      await show(QuietSending.no, phase: QuietPhase.sent, left: ['d:01']);
      expect(find.textContaining('Not sent yet to: Sam.'), findsOneWidget);
      expect(canStop(), isTrue);
      await show(QuietSending.no, phase: QuietPhase.sent, left: []);
      expect(find.textContaining('Not sent yet to'), findsNothing);
      await show(
        QuietSending.no,
        phase: QuietPhase.sent,
        left: ['d:01'],
        givenUp: ['d:01'],
      );
      expect(find.textContaining('Not sent yet to'), findsNothing);
      expect(find.textContaining('Not sent to: Sam.'), findsOneWidget);
      await app.close();
    });

    testWidgets('a list changed under the cover is asked about, also without '
        'a call', (tester) async {
      final app = await open(
        tester,
        home: const Column(children: [QuietReportBanner(), QuietReportCard()]),
      );
      final c = containerOf(tester);
      await app.run(() async => c.read(quietCallProvider.notifier).opened());
      expect(k('hpin-list'), findsNothing);
      expect(k('hpin-banner'), findsNothing);
      c.read(coverModeProvider.notifier).raise();
      await app.run(() => c.read(safetyProvider.notifier).setTarget('c:0'));
      await app.settle();
      // Not while it hides.
      expect(k('hpin-list'), findsNothing);
      expect(k('hpin-banner'), findsNothing);
      c.read(coverModeProvider.notifier).drop();
      await app.run(() async => c.read(quietCallProvider.notifier).opened());
      expect(k('hpin-list'), findsOneWidget);
      expect(k('hpin-banner'), findsOneWidget);
      expect(find.textContaining('Public, Alice'), findsOneWidget);
      expect(c.read(safetyProvider).value!.target, 'c:1');
      await app.tap(k('hpin-list-use'));
      expect(k('hpin-list'), findsNothing);
      expect(c.read(safetyProvider).value!.target, 'c:0');
      await app.close();
    });

    testWidgets('both pages say when Android may be late, with the way to '
        'allow it', (tester) async {
      for (final page in const [
        QuietCallScreen(),
        QuietCallStartScreen(use: SecondPinUse.sos),
      ]) {
        final awake = _LateAlarms();
        final app = await open(tester, home: page, awake: awake);
        if (page is QuietCallScreen) {
          // Nothing to be late with before it is on.
          expect(k('hpin-on-time'), findsNothing);
          await app.run(
            () =>
                containerOf(tester)
                    .read(quietCallProvider.notifier)
                    .setChoice(SecondPinUse.sos),
          );
        }
        expect(find.textContaining('nine minutes apart'), findsOneWidget);
        await app.tap(k('hpin-on-time'));
        expect(awake.asked, 1);
        awake.late = false;
        for (final state in const [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await app.settle();
        expect(k('hpin-on-time'), findsNothing);
        await app.close();
      }
    });

    testWidgets('the pages name the channel that gets it, wherever it is now', (
      tester,
    ) async {
      for (final page in const [
        SafetyScreen(),
        QuietCallStartScreen(use: SecondPinUse.sos),
      ]) {
        // Kept for slot 1, which has #trail. Public is the one it was.
        final app = await open(
          tester,
          home: page,
          main: (key: '8b' * 16, name: 'Public'),
        );
        expect(find.text('Public'), findsWidgets);
        expect(find.text('#trail'), findsNothing);
        expect(k('hpin-main-gone'), findsNothing);
        await app.close();
      }
    });

    testWidgets('the pages say when it isn’t on the radio any more', (
      tester,
    ) async {
      for (final page in const [
        SafetyScreen(),
        QuietCallStartScreen(use: SecondPinUse.sos),
      ]) {
        final app = await open(
          tester,
          home: page,
          main: (key: '33' * 16, name: '#old'),
        );
        expect(
          find.textContaining('#old isn’t on this radio any more'),
          findsOneWidget,
        );
        expect(find.text('#trail'), findsNothing);
        await app.close();
      }
    });

    testWidgets('practice says until when, and can be ended', (tester) async {
      final app = await open(tester, home: const QuietCallScreen());
      await app.run(
        () =>
            containerOf(tester)
                .read(quietCallProvider.notifier)
                .setChoice(SecondPinUse.sos),
      );
      await app.tap(k('hpin-practice'));
      await app.tap(k('hpin-practice-start'));
      expect(find.textContaining('Practice is on until'), findsOneWidget);
      expect(state(tester).practiceUntil, isNotNull);
      await app.tap(k('hpin-practice-end'));
      expect(state(tester).practiceUntil, isNull);
      await app.close();
    });

    testWidgets('the cover and the demo close both pages', (tester) async {
      for (final page in const [
        QuietCallScreen(),
        QuietCallStartScreen(use: SecondPinUse.sos),
      ]) {
        final app = await open(tester, home: page);
        containerOf(tester).read(coverModeProvider.notifier).raise();
        await app.settle();
        expect(find.byType(CoverGate), findsOneWidget);
        expect(find.textContaining('SOS'), findsNothing);
        await app.close();
        final demo = await open(tester, home: page, demo: true);
        expect(find.byType(DemoGate), findsOneWidget);
        await demo.close();
      }
    });

    testWidgets('fits a small phone with large text in every language', (
      tester,
    ) async {
      for (final locale in AppLocalizations.supportedLocales) {
        final app = await open(
          tester,
          home: const QuietCallStartScreen(use: SecondPinUse.message),
          locale: locale,
          textScale: 2,
          size: const Size(320, 9000),
        );
        expect(tester.takeException(), isNull, reason: '$locale');
        await app.close();
      }
    });
  });
}

bool listEqualsBytes(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
