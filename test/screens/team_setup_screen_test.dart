import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/team_bundle.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/team_setup_screen.dart';

import '../support/connected_app.dart';

const _pass = 'correct horse battery';
const _rounds = 20;

/// The real sealing and opening, with few rounds and on this isolate.
final TeamCrypto _quick = (
  seal: (bundle, passphrase, onProgress) async {
    onProgress(0.5);
    return sealTeamBundle(bundle, passphrase, rounds: _rounds);
  },
  open: (text, passphrase, onProgress) async {
    onProgress(0.5);
    return openTeamBundle(text, passphrase, rounds: _rounds);
  },
);

class _Places implements TeamPlaces {
  _Places({this.waypoints = const [], this.routes = const []});

  List<TeamWaypoint> waypoints;
  List<TeamRoute> routes;
  final added = <String>[];

  @override
  Future<({List<TeamWaypoint> waypoints, List<TeamRoute> routes})>
  read() async => (waypoints: waypoints, routes: routes);

  @override
  Future<int> add({
    required List<TeamWaypoint> waypoints,
    required List<TeamRoute> routes,
  }) async {
    added.addAll([
      for (final w in waypoints) w.name,
      for (final r in routes) r.name,
    ]);
    return waypoints.length + routes.length;
  }
}

TeamWaypoint _spot(int i) => (
  name: 'Spot $i',
  lat: 46 + i * 0.01371,
  lon: 8 + i * 0.02953,
  ele: 900.0 + i * 7,
  note: 'note ${i * 7919}',
);

final _teamKey = Uint8List.fromList(List.generate(16, (i) => 0x40 + i));

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  final saved = <(String, Uint8List)>[];
  Uint8List? toPick;
  Object? pickFails;
  setUp(() {
    saved.clear();
    toPick = null;
    pickFails = null;
  });

  List<Override> seams({
    _Places? places,
    String? scanned,
    bool camera = true,
  }) => [
    teamCryptoProvider.overrideWithValue(_quick),
    teamFilesProvider.overrideWithValue((
      save: (name, bytes) async {
        saved.add((name, bytes));
        return true;
      },
      pick: () async {
        if (pickFails case final problem?) throw problem;
        return toPick;
      },
    )),
    teamScannerProvider.overrideWithValue(
      camera ? (context) async => scanned : null,
    ),
    if (places != null) teamPlacesProvider.overrideWithValue(places),
  ];

  Future<ConnectedApp> open(
    WidgetTester tester, {
    _Places? places,
    String? scanned,
    bool camera = true,
  }) {
    // Tall enough that the whole page is built at once.
    tester.view
      ..physicalSize = const Size(800, 2600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return ConnectedApp.open(
      tester,
      home: (_) => const TeamSetupScreen(),
      overrides: seams(places: places, scanned: scanned, camera: camera),
    );
  }

  bool ticked(WidgetTester tester, String key) =>
      tester.widget<CheckboxListTile>(find.byKey(Key(key))).value!;
  bool enabled(WidgetTester tester, String key) =>
      tester.widget<CheckboxListTile>(find.byKey(Key(key))).onChanged != null;

  String code({bool radio = true, List<TeamWaypoint> waypoints = const []}) =>
      sealTeamBundle(
        TeamBundle(
          radio: radio
              ? (
                  frequencyMhz: 869.618,
                  bandwidthKhz: 62.5,
                  spreadingFactor: 8,
                  codingRate: 8,
                  powerDbm: 14,
                )
              : null,
          channels: [
            (name: 'Ridge team', key: _teamKey),
            (name: '#trail', key: Uint8List.fromList(List.filled(16, 0x11))),
          ],
          waypoints: waypoints.isEmpty ? null : waypoints,
        ),
        _pass,
        rounds: _rounds,
      );

  group('Share', () {
    testWidgets('makes a code, shows it as a QR code and saves it as a file', (
      tester,
    ) async {
      final app = await open(
        tester,
        places: _Places(
          waypoints: [_spot(1)],
          routes: [
            (
              name: 'Ridge loop',
              points: [(lat: 46.0, lon: 8.0), (lat: 46.1, lon: 8.1)],
            ),
          ],
        ),
      );
      for (final part in ['radio', 'channels', 'places']) {
        expect(ticked(tester, 'team-share-$part'), isTrue, reason: part);
      }
      expect(find.textContaining('910.525 MHz'), findsOneWidget);
      expect(find.text(l10n.teamPartChannelsCount(1)), findsOneWidget);
      expect(find.text(l10n.teamPartPlacesCount(1, 1)), findsOneWidget);
      expect(find.text(l10n.teamShareWarning), findsOneWidget);

      // Too short a passphrase can't be used, and the hint says how far.
      FilledButton create() =>
          tester.widget<FilledButton>(find.byKey(const Key('team-create')));
      expect(create().onPressed, isNull);
      await tester.enterText(
        find.byKey(const Key('team-share-passphrase')),
        'short one',
      );
      await tester.pump();
      expect(create().onPressed, isNull);
      expect(find.text(l10n.teamStrengthTooShort(3)), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('team-share-passphrase')),
        'aaaaaaaaaaaa',
      );
      await tester.pump();
      expect(find.text(l10n.teamStrengthWeak), findsOneWidget);
      expect(create().onPressed, isNotNull);

      // The passphrase is hidden until asked for.
      TextField field() => tester.widget<TextField>(
        find.byKey(const Key('team-share-passphrase')),
      );
      expect(field().obscureText, isTrue);
      await tester.tap(find.byTooltip(l10n.teamPassphraseShow));
      await tester.pump();
      expect(field().obscureText, isFalse);
      expect(find.byTooltip(l10n.teamPassphraseHide), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('team-share-passphrase')),
        _pass,
      );
      await tester.pump();
      await app.tap(find.byKey(const Key('team-create')));
      expect(find.byKey(const Key('team-qr')), findsOneWidget);
      expect(find.byKey(const Key('team-no-qr')), findsNothing);
      expect(find.bySemanticsLabel(l10n.teamQrLabel), findsOneWidget);

      await app.tap(find.byKey(const Key('team-save-file')));
      expect(saved.single.$1, 'team-setup.notoryx');
      final text = utf8.decode(saved.single.$2);
      expect(text, startsWith('notoryx-team:1:'));
      expect(text.length, lessThanOrEqualTo(teamBundleQrLimit));
      final bundle = openTeamBundle(text, _pass, rounds: _rounds);
      expect(bundle.radio!.frequencyMhz, 910.525);
      expect(bundle.radio!.powerDbm, 22);
      expect([for (final c in bundle.channels!) c.name], ['#trail']);
      expect(bundle.waypoints!.single.name, 'Spot 1');
      expect(bundle.routes!.single.name, 'Ridge loop');
      expect(bundle.routes!.single.points, hasLength(2));
      expect(find.text(l10n.teamSaved), findsOneWidget);
      await app.close();
    });

    testWidgets('copies the code, and leaves out what is unticked', (
      tester,
    ) async {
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
      final app = await open(tester);
      await app.tap(find.byKey(const Key('team-share-radio')));
      await app.tap(find.byKey(const Key('team-share-places')));
      await tester.enterText(
        find.byKey(const Key('team-share-passphrase')),
        _pass,
      );
      await tester.pump();
      await app.tap(find.byKey(const Key('team-create')));
      await app.tap(find.byKey(const Key('team-copy')));
      final bundle = openTeamBundle(copied.single, _pass, rounds: _rounds);
      expect(bundle.radio, isNull);
      expect(bundle.hasPlaces, isFalse);
      expect(bundle.channels, hasLength(1));
      await app.close();
    });

    testWidgets('says so when the radio settings can’t go in the code', (
      tester,
    ) async {
      tester.view
        ..physicalSize = const Size(800, 2600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = await ConnectedApp.open(
        tester,
        home: (_) => const TeamSetupScreen(),
        // Lower than a code carries.
        prepare: (radio) => radio.txPower = -20,
        overrides: seams(),
      );
      await tester.enterText(
        find.byKey(const Key('team-share-passphrase')),
        _pass,
      );
      await tester.pump();
      await app.tap(find.byKey(const Key('team-create')));
      expect(find.byKey(const Key('team-left-out')), findsOneWidget);
      expect(find.text(l10n.teamLeftOutRadio), findsOneWidget);
      await app.close();
    });

    testWidgets('says nothing was left out when nothing was', (tester) async {
      final app = await open(tester);
      await tester.enterText(
        find.byKey(const Key('team-share-passphrase')),
        _pass,
      );
      await tester.pump();
      await app.tap(find.byKey(const Key('team-create')));
      expect(find.byKey(const Key('team-qr')), findsOneWidget);
      expect(find.byKey(const Key('team-left-out')), findsNothing);
      await app.close();
    });

    testWidgets('a code too long for a QR code is offered as a file only', (
      tester,
    ) async {
      final app = await open(
        tester,
        places: _Places(waypoints: [for (var i = 0; i < 300; i++) _spot(i)]),
      );
      await tester.enterText(
        find.byKey(const Key('team-share-passphrase')),
        _pass,
      );
      await tester.pump();
      await app.tap(find.byKey(const Key('team-create')));
      expect(find.byKey(const Key('team-qr')), findsNothing);
      expect(find.text(l10n.teamTooBigForQr), findsOneWidget);
      await app.tap(find.byKey(const Key('team-save-file')));
      expect(saved.single.$2.length, greaterThan(teamBundleQrLimit));
      expect(
        openTeamBundle(
          utf8.decode(saved.single.$2),
          _pass,
          rounds: _rounds,
        ).waypoints,
        hasLength(300),
      );
      await app.close();
    });

    testWidgets('with nothing ticked it says so and makes no code', (
      tester,
    ) async {
      final app = await open(tester);
      for (final part in ['radio', 'channels', 'places']) {
        await app.tap(find.byKey(Key('team-share-$part')));
      }
      await tester.enterText(
        find.byKey(const Key('team-share-passphrase')),
        _pass,
      );
      await tester.pump();
      await app.tap(find.byKey(const Key('team-create')));
      expect(find.text(l10n.teamNothingPicked), findsOneWidget);
      expect(find.byKey(const Key('team-save-file')), findsNothing);
      await app.close();
    });

    testWidgets('without a radio only places can be shared', (tester) async {
      final app = await open(tester, places: _Places(waypoints: [_spot(2)]));
      await app.setConnected(false);
      expect(enabled(tester, 'team-share-radio'), isFalse);
      expect(ticked(tester, 'team-share-radio'), isFalse);
      expect(find.text(l10n.teamPartRadioNeedsRadio), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('team-share-passphrase')),
        _pass,
      );
      await tester.pump();
      await app.tap(find.byKey(const Key('team-create')));
      await app.tap(find.byKey(const Key('team-save-file')));
      final bundle = openTeamBundle(
        utf8.decode(saved.single.$2),
        _pass,
        rounds: _rounds,
      );
      expect(bundle.radio, isNull);
      expect(bundle.waypoints, hasLength(1));
      await app.close();
    });
  });

  group('Receive', () {
    Future<void> toReceive(WidgetTester tester, ConnectedApp app) async {
      await tester.tap(find.byKey(const Key('team-tab-receive')));
      await app.settle();
    }

    Future<void> openWith(
      WidgetTester tester,
      ConnectedApp app,
      String passphrase,
    ) async {
      await tester.enterText(
        find.byKey(const Key('team-receive-passphrase')),
        passphrase,
      );
      await tester.pump();
      await app.tap(find.byKey(const Key('team-open')));
    }

    testWidgets('opens a scanned code, reviews it and applies it', (
      tester,
    ) async {
      final places = _Places();
      final app = await open(
        tester,
        places: places,
        scanned: code(waypoints: [_spot(1), _spot(2)]),
      );
      await toReceive(tester, app);
      expect(find.byKey(const Key('team-open')), findsNothing);
      await app.tap(find.byKey(const Key('team-scan')));
      expect(find.byKey(const Key('team-code-loaded')), findsOneWidget);
      // Nothing to open with until a passphrase is typed.
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('team-open')))
            .onPressed,
        isNull,
      );

      // A wrong passphrase and a damaged code read the same.
      await openWith(tester, app, 'not the right words');
      expect(find.text(l10n.teamCannotOpen), findsOneWidget);
      expect(find.byKey(const Key('team-apply')), findsNothing);

      await openWith(tester, app, _pass);
      expect(find.text(l10n.teamCannotOpen), findsNothing);
      expect(find.text(l10n.teamReviewTitle), findsOneWidget);
      expect(ticked(tester, 'team-apply-places'), isTrue);
      expect(ticked(tester, 'team-apply-channels'), isTrue);
      expect(
        ticked(tester, 'team-apply-radio'),
        isFalse,
        reason: 'radio settings are never ticked for you',
      );
      expect(find.text(l10n.teamReviewRadioWarning), findsOneWidget);
      expect(find.textContaining('869.618 MHz'), findsOneWidget);
      expect(find.textContaining('Ridge team'), findsOneWidget);
      expect(find.text(l10n.teamPartPlacesCount(2, 0)), findsOneWidget);

      await app.tap(find.byKey(const Key('team-apply')));
      await app.settle(12);
      expect(find.byKey(const Key('team-summary')), findsOneWidget);
      expect(find.text(l10n.teamSumDone), findsOneWidget);
      expect(find.text(l10n.teamSumPlaces(2)), findsOneWidget);
      // '#trail' was on the radio already, by its key.
      expect(find.text(l10n.teamSumChannels(1, 1)), findsOneWidget);
      expect(find.text(l10n.teamSumRadioChanged), findsNothing);
      expect(places.added, ['Spot 1', 'Spot 2']);
      expect(app.radio.channels[2]!.$1, 'Ridge team');
      expect(app.radio.channels[2]!.$2, _teamKey);
      expect(app.radio.channels[1]!.$1, '#trail');
      expect(app.radio.radioParamChanges, 0);
      expect(app.radio.txPower, 22);

      await app.tap(find.byKey(const Key('team-start-over')));
      expect(find.byKey(const Key('team-scan')), findsOneWidget);
      expect(find.byKey(const Key('team-code-loaded')), findsNothing);
      await app.close();
    });

    testWidgets('changes the radio only when that is ticked, and last', (
      tester,
    ) async {
      toPick = Uint8List.fromList(utf8.encode('${code()}\n'));
      final app = await open(tester);
      await toReceive(tester, app);
      await app.tap(find.byKey(const Key('team-open-file')));
      await openWith(tester, app, _pass);
      expect(find.byKey(const Key('team-apply-places')), findsNothing);
      await app.tap(find.byKey(const Key('team-apply-radio')));
      expect(ticked(tester, 'team-apply-radio'), isTrue);
      await app.tap(find.byKey(const Key('team-apply')));
      await app.settle(12);
      expect(find.text(l10n.teamSumRadioChanged), findsOneWidget);
      expect(app.radio.radioParamChanges, 1);
      expect(app.radio.frequencyKhz, 869618);
      expect(app.radio.txPower, 14);
      expect(app.radio.channels[2]!.$1, 'Ridge team');
      expect(app.radio.channels[2]!.$2, _teamKey);
      await app.close();
    });

    testWidgets('says how many channels found no free slot', (tester) async {
      final full = sealTeamBundle(
        TeamBundle(
          channels: [
            for (var i = 0; i < 3; i++)
              (
                name: 'Team $i',
                key: Uint8List.fromList(List.filled(16, 0x50 + i)),
              ),
          ],
        ),
        _pass,
        rounds: _rounds,
      );
      final app = await open(tester, scanned: full);
      await toReceive(tester, app);
      await app.tap(find.byKey(const Key('team-scan')));
      await openWith(tester, app, _pass);
      await app.tap(find.byKey(const Key('team-apply')));
      await app.settle(12);
      expect(find.text(l10n.teamSumPartly), findsOneWidget);
      expect(find.text(l10n.teamSumChannels(1, 0)), findsOneWidget);
      expect(find.text(l10n.teamSumLeftOut(2)), findsOneWidget);
      await app.close();
    });

    testWidgets('refuses what is not a code, and files that are too big', (
      tester,
    ) async {
      final app = await open(tester, scanned: 'https://example.invalid/x');
      await toReceive(tester, app);
      await app.tap(find.byKey(const Key('team-scan')));
      expect(find.text(l10n.teamNotACode), findsOneWidget);
      expect(find.byKey(const Key('team-open')), findsNothing);

      pickFails = const TeamBundleException(TeamBundleProblem.tooBig);
      await app.tap(find.byKey(const Key('team-open-file')));
      expect(find.text(l10n.teamTooBig), findsOneWidget);

      pickFails = null;
      toPick = Uint8List(teamBundleMaxBytes + 1);
      await app.tap(find.byKey(const Key('team-open-file')));
      expect(find.text(l10n.teamTooBig), findsOneWidget);
      expect(find.byKey(const Key('team-open')), findsNothing);

      // A damaged code gives the wrong passphrase message, nothing more.
      final good = code();
      final at = good.length - 9;
      final damaged =
          good.substring(0, at) +
          (good[at] == 'A' ? 'B' : 'A') +
          good.substring(at + 1);
      toPick = Uint8List.fromList(utf8.encode(damaged));
      await app.tap(find.byKey(const Key('team-open-file')));
      expect(find.byKey(const Key('team-code-loaded')), findsOneWidget);
      await openWith(tester, app, _pass);
      expect(find.text(l10n.teamCannotOpen), findsOneWidget);
      expect(find.byKey(const Key('team-apply')), findsNothing);
      await app.close();
    });

    testWidgets('pastes a code; with no radio only places are applied', (
      tester,
    ) async {
      final pasted = code(waypoints: [_spot(3)]);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => call.method == 'Clipboard.getData'
            ? <String, Object?>{'text': pasted}
            : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final places = _Places();
      final app = await open(tester, places: places, camera: false);
      await app.setConnected(false);
      await toReceive(tester, app);
      expect(find.byKey(const Key('team-scan')), findsNothing);
      await app.tap(find.byKey(const Key('team-paste')));
      await openWith(tester, app, _pass);
      expect(enabled(tester, 'team-apply-channels'), isFalse);
      expect(enabled(tester, 'team-apply-radio'), isFalse);
      expect(ticked(tester, 'team-apply-channels'), isFalse);
      expect(find.text(l10n.teamNeedsRadio), findsNWidgets(2));
      await app.tap(find.byKey(const Key('team-apply')));
      await app.settle(12);
      expect(find.text(l10n.teamSumDone), findsOneWidget);
      expect(find.text(l10n.teamSumPlaces(1)), findsOneWidget);
      expect(places.added, ['Spot 3']);
      expect(app.radio.channels.containsKey(2), isFalse);
      expect(app.radio.radioParamChanges, 0);
      await app.close();
    });
  });
}
