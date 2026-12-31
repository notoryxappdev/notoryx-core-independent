// What a chat says about emergency messages, about your own posts being
// passed on, and about who heard one; and the page for missed posts.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:notoryx_core/app/analyzer_server.dart';
import 'package:notoryx_core/app/message_paths.dart';
import 'package:notoryx_core/app/missed_posts.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';
import 'package:notoryx_core/screens/emergency_label.dart';
import 'package:notoryx_core/screens/missed_posts_screen.dart';

import '../support/connected_app.dart';
import '../support/mesh_packets.dart';
import '../support/radio_frames.dart';

const _trail = 'c:1';

void main() {
  Future<ConnectedApp> openChat(
    WidgetTester tester, {
    Future<void> Function(ConnectedApp app)? before,
    List<Override> overrides = const [],
  }) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    return ConnectedApp.open(
      tester,
      before: before,
      overrides: overrides,
      home: (_) => Consumer(
        builder: (_, ref, _) {
          ref.watch(messagePathRecorderProvider);
          return const ConversationScreen(
            thread: _trail,
            title: '#trail',
            isChannel: true,
          );
        },
      ),
    );
  }

  Future<void> Function(ConnectedApp) posts(List<String> texts) => (app) async {
    for (final (i, text) in texts.indexed) {
      await app.store.saveIncoming(
        app.radioKey,
        channelPost(text, 1700000000 + i, slot: 1),
      );
    }
  };

  Future<Message> send(
    WidgetTester tester,
    ConnectedApp app,
    String text,
  ) async {
    await tester.enterText(find.byType(TextField), text);
    await app.tap(find.byTooltip('Send'));
    final all = await app.run(
      () => app.store.threadSnapshot(app.radioKey, _trail),
    );
    return all.lastWhere((m) => m.outgoing);
  }

  /// The radio hears [text] on the air, passed on by [path].
  Future<void> hear(
    WidgetTester tester,
    ConnectedApp app,
    String text,
    int at, {
    List<int> path = const [0xA1],
  }) async {
    final channels = await app.run(
      () => app.store.watchChannels(app.radioKey).first,
    );
    app.radio.link.emit([
      PushCode.rxLog,
      20,
      -90 & 0xFF,
      ...postPacket(
        text,
        secret: channels.firstWhere((c) => c.slot == 1).secret,
        at: at,
        path: path,
      ),
    ]);
    await app.settle();
    await tester.pump(messagePathSaveDelay + const Duration(seconds: 1));
    await app.settle();
  }

  Future<void> pick(WidgetTester tester, ConnectedApp app, String text) async {
    await tester.scrollUntilVisible(
      find.text(text),
      80,
      scrollable: find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await app.settle(2);
    await tester.tap(find.text(text));
    await app.settle();
  }

  group('an emergency message', () {
    testWidgets('says in words what it is, under its own text', (tester) async {
      final app = await openChat(
        tester,
        before: posts([
          'Sam: MECP/0/M01 P05 at the ford',
          'Kim: MECP/1/D01 practice',
          'Kim: say MECP/0/M01 for help',
        ]),
      );
      expect(find.text('MECP/0/M01 P05 at the ford'), findsOneWidget);
      expect(
        find.text('Emergency message: mayday, the most serious kind'),
        findsOneWidget,
      );
      expect(
        find.text('Marked as a drill. Emergency message: urgent'),
        findsOneWidget,
      );
      expect(
        find.text('Anyone can send this. The sender isn’t proven.'),
        findsNWidgets(2),
      );
      expect(find.byKey(const ValueKey('emergency-label')), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      await app.close();
    });

    testWidgets('a mistyped one gets no word on how serious it is', (
      tester,
    ) async {
      final app = await openChat(
        tester,
        before: posts(['Ann: MECP/0/ broken leg']),
      );
      expect(find.text('MECP/0/ broken leg'), findsOneWidget);
      expect(find.text('Emergency message'), findsOneWidget);
      await app.close();
    });

    testWidgets('can be copied, and not hidden as spam', (tester) async {
      final app = await openChat(
        tester,
        before: posts(['Sam: MECP/0/M01 at the ford', 'Sam: hello']),
      );
      await tester.longPress(find.text('MECP/0/M01 at the ford'));
      await app.settle();
      expect(find.text('Hide as spam', skipOffstage: false), findsNothing);
      await pick(tester, app, 'Copy text');
      await app.close();
    });

    testWidgets('your own needs no word on who sent it', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Material(
              child: MediaQuery(
                data: MediaQueryData(
                  size: Size(320, 640),
                  textScaler: TextScaler.linear(3),
                ),
                child: EmergencyLabel('MECP/2/W01 high water', mine: true),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Emergency message: safety'), findsOneWidget);
      expect(find.textContaining('Anyone can'), findsNothing);
    });
  });

  group('your own post', () {
    testWidgets('shows how often it was heard being passed on', (tester) async {
      final app = await openChat(tester);
      final m = await send(tester, app, 'at the hut');
      expect(find.byKey(const ValueKey('passed-on')), findsNothing);

      // By whatever name, and also when it went out twice from one repeater.
      await hear(tester, app, 'Old: name: at the hut', m.sentAt);
      await hear(
        tester,
        app,
        'Old: name: at the hut',
        m.sentAt,
        path: [0xB2, 0xA1],
      );
      await hear(tester, app, 'Old: name: at the hut', m.sentAt, path: [0xC3]);
      // Someone else's in the same second isn't it.
      await hear(tester, app, 'Sam: other words', m.sentAt);

      final sign = find.byKey(const ValueKey('passed-on'));
      expect(find.text('× 3'), findsOneWidget);
      expect(
        tester.getSemantics(sign).label,
        contains('Times heard being passed on: 3'),
      );
      expect(tester.getSize(sign).height, greaterThanOrEqualTo(44));
      await app.tap(sign);
      expect(find.text('Times heard being passed on: 3'), findsOneWidget);
      expect(
        find.text('Repeaters your radio heard it from: at least 2'),
        findsOneWidget,
      );
      expect(find.text('A1 · 5.0 dB'), findsOneWidget);
      expect(find.text('C3 · 5.0 dB'), findsOneWidget);
      expect(
        find.text('This doesn’t show that anyone read it.'),
        findsOneWidget,
      );
      await app.close();
    });

    testWidgets('nobody was heard only after listening', (tester) async {
      final app = await openChat(tester);
      final m = await send(tester, app, 'at the hut');
      Future<MessageCopies?> noted() async {
        await app.settle();
        final raw = await app.run(
          () => app.store.setting('message_paths:${app.radioKey}'),
        );
        return raw == null || !raw.contains('listened')
            ? null
            : const MessageCopies(after: AfterSending.listened);
      }

      await tester.pump(passedOnListenTime - const Duration(seconds: 2));
      expect(await noted(), isNull);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(messagePathSaveDelay + const Duration(seconds: 1));
      expect(await noted(), isNotNull);

      await tester.longPress(find.text('at the hut'));
      await app.settle();
      await pick(tester, app, 'Delivery details');
      expect(
        find.textContaining('Your radio heard nobody pass it on.'),
        findsOneWidget,
      );
      expect(find.textContaining('Move or get higher'), findsOneWidget);
      // One that comes late takes it back while this is open.
      await hear(tester, app, 'Base: at the hut', m.sentAt);
      expect(find.text('Times heard being passed on: 1'), findsOneWidget);
      expect(find.textContaining('heard nobody'), findsNothing);
      await app.close();
    });

    testWidgets('older ones that deleting brings up aren’t noted', (
      tester,
    ) async {
      final ids = <int>[];
      final app = await openChat(
        tester,
        before: (app) async {
          for (var i = 0; i < 40; i++) {
            final id = await app.store.saveOutgoing(
              app.radioKey,
              thread: _trail,
              body: 'post $i',
              sentAt: 1700000000 + i,
            );
            await app.store.markSent(id);
            ids.add(id);
          }
        },
      );
      unawaited(app.store.deleteMessages(ids.sublist(20)));
      await app.settle();
      await tester.pump(passedOnListenTime + const Duration(seconds: 1));
      await tester.pump(messagePathSaveDelay + const Duration(seconds: 1));
      await app.settle();
      expect(
        await app.run(() => app.store.setting('message_paths:${app.radioKey}')),
        isNull,
      );
      await app.close();
    });

    testWidgets('one limited to an area says that instead', (tester) async {
      final app = await openChat(tester);
      app.radio.areaLimits = true;
      // Not waited for: it stores the post while the chat is open.
      unawaited(
        app.sync.sendChannel(
          1,
          'near me',
          area: const [AreaCircle(latitude: 35, longitude: -83)],
        ),
      );
      await app.settle();
      await tester.pump(const Duration(minutes: 1));
      await app.settle();
      await tester.longPress(find.text('near me'));
      await app.settle();
      await pick(tester, app, 'Delivery details');
      expect(
        find.textContaining('This post was limited to an area.'),
        findsOneWidget,
      );
      await app.close();
    });

    testWidgets('a radio that left while listening can’t say', (tester) async {
      final app = await openChat(tester);
      await send(tester, app, 'at the hut');
      await app.setConnected(false);
      await tester.pump(const Duration(minutes: 1));
      await app.settle();
      await tester.longPress(find.text('at the hut'));
      await app.settle();
      await pick(tester, app, 'Delivery details');
      expect(
        find.textContaining('Whether it was passed on isn’t known.'),
        findsOneWidget,
      );
      await app.close();
    });
  });

  testWidgets('who heard a message is asked on a tap, after saying what is '
      'sent', (tester) async {
    final asked = <Uri>[];
    final app = await openChat(
      tester,
      before: posts(['Sam: hi there']),
      overrides: [
        analyzerClientProvider.overrideWithValue(
          () => MockClient((r) async {
            asked.add(r.url);
            return http.Response(
              jsonEncode({
                'traces': [
                  {
                    'observer': 'AA',
                    'observer_name': 'Ridge Relay',
                    'snr': 4,
                    'path_json': '["a1","b2"]',
                  },
                ],
              }),
              200,
            );
          }),
        ),
      ],
    );
    // Without a copy heard on the air the ID isn't known.
    await tester.longPress(find.text('hi there'));
    await app.settle();
    expect(find.text('Ask who heard this'), findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await app.settle();

    await hear(tester, app, 'Sam: hi there', 1700000000);
    await tester.longPress(find.text('hi there'));
    await app.settle();
    await pick(tester, app, 'Ask who heard this');
    expect(
      find.textContaining('This asks analyzer.on8ar.eu which'),
      findsOneWidget,
    );
    expect(asked, isEmpty);
    await app.tap(find.byKey(const ValueKey('who-heard-ask')));
    expect(asked, hasLength(1));
    expect(find.textContaining('Stations that heard it: 1'), findsOneWidget);
    expect(find.text('Ridge Relay'), findsOneWidget);
    expect(find.text('2 hops · 4.0 dB'), findsOneWidget);
    expect(find.text('Check again'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await app.close();
  });

  testWidgets('missed posts need an area before they can be on', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => const MissedPostsScreen(),
    );
    Future<MissedPosts> saved() async => MissedPosts.decode(
      await app.run(() => app.store.setting(missedPostsSetting)),
    );
    final on = find.byKey(const ValueKey('missed-on'));
    await app.scrollTo(on);
    await app.tap(on);
    expect((await saved()).on, isFalse);
    expect(
      find.text('Enter 1 to 5 codes of three or four letters.'),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('missed-area')),
      'ams, rtm',
    );
    await app.tap(on);
    expect((await saved()).asks, 'AMS,RTM');
    expect(find.text('Hasn’t worked yet'), findsOneWidget);
    await app.tap(on);
    expect((await saved()).asks, isNull);
    expect((await saved()).area, 'AMS,RTM');
    await app.close();
  });
}
