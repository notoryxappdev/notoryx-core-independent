import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/communities.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/communities_screen.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../support/connected_app.dart';
import '../support/scripted_radio.dart';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));
  final secret = List.generate(32, (i) => (i * 5 + 1) & 0xFF);
  final walkers = Community(name: 'Ridge Walkers', secret: secret);

  String? scanned;
  setUp(() => scanned = null);

  Future<ConnectedApp> open(
    WidgetTester tester, {
    void Function(ScriptedRadio radio)? prepare,
    Future<void> Function(ConnectedApp app)? before,
    bool camera = true,
  }) => ConnectedApp.open(
    tester,
    home: (_) => const CommunitiesScreen(),
    prepare: prepare,
    before: before,
    overrides: [
      communityScannerProvider.overrideWithValue(
        camera ? (context) async => scanned : null,
      ),
    ],
  );

  Future<List<Community>> stored(ConnectedApp app) async {
    final raw = await app.run(
      () => app.store.setting('communities:${app.radioKey}'),
    );
    return [
      for (final c in (jsonDecode(raw ?? '[]') as List).cast<Map>())
        Community(
          name: c['name'] as String,
          secret: base64Url.decode(base64Url.normalize(c['k'] as String)),
          tags: [...?(c['tags'] as List?)?.cast<String>()],
        ),
    ];
  }

  testWidgets('creates a community, adds its channel and shows the code', (
    tester,
  ) async {
    final app = await open(tester);
    expect(find.text(l10n.communityNone), findsOneWidget);
    await app.tap(find.byKey(const Key('community-create')));
    // The main channel is offered, and ticked.
    expect(
      tester
          .widget<CheckboxListTile>(find.byKey(const Key('community-add-main')))
          .value,
      isTrue,
    );
    // A name is needed.
    await app.tap(find.byKey(const Key('community-create-ok')));
    expect(find.text(l10n.communityNameMissing), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('community-name')),
      'Ridge Walkers',
    );
    await app.tap(find.byKey(const Key('community-create-ok')));
    await app.settle(12);

    final made = (await stored(app)).single;
    expect(made.name, 'Ridge Walkers');
    expect(made.secret, hasLength(32));
    // Its main channel went to the radio's free slot, with the derived key.
    expect(app.radio.channels[2]!.$1, 'Ridge Walkers');
    expect(app.radio.channels[2]!.$2, made.mainKey);

    // The code is shown with the warning that it isn't encrypted.
    expect(find.byKey(const Key('community-qr')), findsOneWidget);
    expect(find.text(l10n.communityQrWarning), findsOneWidget);
    expect(find.text(l10n.communityIdLabel(made.id)), findsOneWidget);
    final qr = tester.widget<QrImageView>(find.byType(QrImageView));
    expect(
      find.bySemanticsLabel(l10n.qrCodeFor('Ridge Walkers')),
      findsOneWidget,
    );
    expect(qr, isNotNull);

    // The code can be copied, and is the agreed JSON.
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await app.tap(find.byKey(const Key('community-copy')));
    expect(jsonDecode(copied.single), {
      'v': 1,
      'type': 'meshcore_community',
      'name': 'Ridge Walkers',
      'k': base64Url.encode(made.secret),
    });

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await app.settle(24);
    expect(find.byKey(Key('community-${made.id}')), findsOneWidget);
    expect(find.byKey(const Key('community-qr')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(Key('community-${made.id}')),
        matching: find.text('Ridge Walkers'),
      ),
      findsOneWidget,
    );
    expect(find.text(l10n.communityNone), findsNothing);
    await app.close();
  });

  testWidgets('says so when the radio has no free slot for its channel', (
    tester,
  ) async {
    final app = await open(
      tester,
      prepare: (radio) => radio.channels[2] = ('Full', List.filled(16, 9)),
    );
    await app.tap(find.byKey(const Key('community-create')));
    await tester.enterText(
      find.byKey(const Key('community-name')),
      'Ridge Walkers',
    );
    await app.tap(find.byKey(const Key('community-create-ok')));
    await app.settle(12);
    expect(find.text(l10n.communityNoSlot), findsOneWidget);
    expect(find.byKey(const Key('community-qr')), findsNothing);
    await app.tap(find.byKey(const Key('community-told')));
    // Saved all the same, and the code is shown next.
    expect(find.byKey(const Key('community-qr')), findsOneWidget);
    expect((await stored(app)).single.name, 'Ridge Walkers');
    expect(app.radio.channels[2]!.$1, 'Full');
    await app.close();
  });

  testWidgets('without the tick no channel is added', (tester) async {
    final app = await open(tester);
    await app.tap(find.byKey(const Key('community-create')));
    await tester.enterText(find.byKey(const Key('community-name')), 'Quiet');
    await app.tap(find.byKey(const Key('community-add-main')));
    await app.tap(find.byKey(const Key('community-create-ok')));
    await app.settle(12);
    expect(find.byKey(const Key('community-qr')), findsOneWidget);
    expect(app.radio.channels.containsKey(2), isFalse);
    await app.close();
  });

  testWidgets('a scanned code is checked, confirmed, then joined', (
    tester,
  ) async {
    final app = await open(tester);

    scanned = '{"v":1,"type":"meshcore_community","name":"Bad","k":"AAAA"}';
    await app.tap(find.byKey(const Key('community-scan')));
    expect(find.text(l10n.communityInvalid), findsOneWidget);
    expect(find.text(l10n.communityJoinTitle), findsNothing);
    expect(await stored(app), isEmpty);

    scanned = walkers.qrText;
    await app.tap(find.byKey(const Key('community-scan')));
    expect(find.text(l10n.communityJoinTitle), findsOneWidget);
    expect(find.text('Ridge Walkers'), findsOneWidget);
    expect(find.text(l10n.communityIdLabel(walkers.id)), findsOneWidget);
    expect(
      tester
          .widget<CheckboxListTile>(
            find.byKey(const Key('community-join-add-main')),
          )
          .value,
      isTrue,
    );
    // Backing out joins nothing.
    await app.tap(find.text(l10n.cancel));
    expect(await stored(app), isEmpty);
    expect(app.radio.channels.containsKey(2), isFalse);

    await app.tap(find.byKey(const Key('community-scan')));
    await app.tap(find.byKey(const Key('community-join-ok')));
    await app.settle(12);
    expect(find.text(l10n.communityJoined('Ridge Walkers')), findsOneWidget);
    expect((await stored(app)).single.secret, secret);
    expect(app.radio.channels[2]!.$2, walkers.mainKey);
    expect(find.byKey(Key('community-${walkers.id}')), findsOneWidget);

    // The same code again: already a member, nothing to confirm.
    await app.tap(find.byKey(const Key('community-scan')));
    expect(find.text(l10n.communityAlready('Ridge Walkers')), findsOneWidget);
    expect(find.text(l10n.communityJoinTitle), findsNothing);
    expect(await stored(app), hasLength(1));
    await app.close();
  });

  testWidgets('a pasted code works where there is no camera', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? <String, Object?>{'text': walkers.qrText}
          : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final app = await open(
      tester,
      camera: false,
      prepare: (radio) => radio.channels[2] = ('Full', List.filled(16, 9)),
    );
    expect(find.byKey(const Key('community-scan')), findsNothing);
    await app.tap(find.byKey(const Key('community-paste')));
    await app.tap(find.byKey(const Key('community-join-ok')));
    await app.settle(12);
    // Joined, and told plainly that the channel found no slot.
    expect(find.text(l10n.communityNoSlot), findsOneWidget);
    await app.tap(find.byKey(const Key('community-told')));
    expect((await stored(app)).single.name, 'Ridge Walkers');
    await app.close();
  });

  testWidgets('a community’s page adds hashtag channels and leaves', (
    tester,
  ) async {
    final app = await open(
      tester,
      prepare: (radio) => radio.channels.remove(1),
      before: (app) async {
        await app.store.saveSetting(
          'communities:${app.radioKey}',
          jsonEncode([
            {'name': 'Ridge Walkers', 'k': base64Url.encode(secret)},
          ]),
        );
      },
    );
    await app.tap(find.byKey(Key('community-${walkers.id}')));
    expect(find.byKey(const Key('community-page')), findsOneWidget);
    expect(find.text(l10n.communityChannelsOnRadio(0)), findsOneWidget);

    await app.tap(find.byKey(const Key('community-add-main-now')));
    await app.settle(12);
    expect(app.radio.channels[1]!.$2, walkers.mainKey);
    expect(find.text(l10n.communityChannelsOnRadio(1)), findsOneWidget);
    expect(find.byKey(const Key('community-add-main-now')), findsNothing);

    await app.tap(find.byKey(const Key('community-add-tag')));
    await tester.enterText(find.byKey(const Key('community-tag')), ' #Hiking ');
    await app.tap(find.byKey(const Key('community-tag-ok')));
    await app.settle(12);
    expect(app.radio.channels[2]!.$1, '#hiking');
    expect(app.radio.channels[2]!.$2, communityChannelKey(secret, 'hiking'));
    expect(find.text(l10n.communityChannelsOnRadio(2)), findsOneWidget);
    expect((await stored(app)).single.tags, ['hiking']);

    // The radio is full now, and says so.
    await app.tap(find.byKey(const Key('community-add-tag')));
    await tester.enterText(find.byKey(const Key('community-tag')), 'camp');
    await app.tap(find.byKey(const Key('community-tag-ok')));
    await app.settle(12);
    expect(find.text(l10n.communityChannelNoRoom), findsOneWidget);

    // The code can be shown again.
    await app.tap(find.byKey(const Key('community-show-qr')));
    expect(find.text(l10n.communityQrWarning), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await app.settle(24);

    // Leaving asks first, then takes its channels off the radio.
    await app.tap(find.byKey(const Key('community-leave')));
    expect(
      find.text(l10n.communityLeaveTitle('Ridge Walkers')),
      findsOneWidget,
    );
    expect(find.text(l10n.communityLeaveBody(2)), findsOneWidget);
    await app.tap(find.text(l10n.cancel));
    expect(app.radio.channels.keys, [0, 1, 2]);
    await app.tap(find.byKey(const Key('community-leave')));
    await app.tap(find.byKey(const Key('community-leave-ok')));
    await app.settle(12);
    expect(app.radio.channels.keys, [0]);
    expect(await stored(app), isEmpty);
    expect(find.byKey(const Key('community-page')), findsNothing);
    expect(find.text(l10n.communityNone), findsOneWidget);
    await app.close();
  });

  testWidgets('leaving waits for the radio when channels are on it', (
    tester,
  ) async {
    final app = await open(
      tester,
      prepare: (radio) =>
          radio.channels[2] = ('Ridge Walkers', walkers.mainKey),
      before: (app) async {
        await app.store.saveSetting(
          'communities:${app.radioKey}',
          jsonEncode([
            {'name': 'Ridge Walkers', 'k': base64Url.encode(secret)},
          ]),
        );
      },
    );
    await app.setConnected(false);
    await app.tap(find.byKey(Key('community-${walkers.id}')));
    expect(find.text(l10n.communityChannelsOnRadio(1)), findsOneWidget);
    await app.tap(find.byKey(const Key('community-leave')));
    await app.tap(find.byKey(const Key('community-leave-ok')));
    await app.settle(12);
    expect(find.text(l10n.communityLeaveNeedsRadio), findsOneWidget);
    expect(await stored(app), hasLength(1));
    expect(app.radio.channels.containsKey(2), isTrue);
    await app.close();
  });
}
