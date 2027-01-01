// A link opened from outside: asked about first, kept while locked, and
// ignored under the cover.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/app_lock.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/deep_link_handler.dart';
import 'package:notoryx_core/app/incoming_link.dart';
import 'package:notoryx_core/app/mesh_links.dart';
import 'package:notoryx_core/screens/home_screen.dart';
import 'package:notoryx_core/screens/link_question.dart';

import '../support/connected_app.dart';

class _Lock extends AppLock {
  @override
  AppLockState build() =>
      const AppLockState(loaded: true, locked: false, enabled: true);

  void locked(bool on) => state = state.copyWith(locked: on);
}

final _link = ChannelLink(name: 'Trail', secret: List.filled(16, 7));

void main() {
  group('a link from outside', () {
    late StreamController<MeshLink?> links;
    late ProviderContainer c;

    setUp(() async {
      links = StreamController<MeshLink?>();
      c = ProviderContainer(
        overrides: [
          deepLinkProvider.overrideWith((ref) => links.stream),
          appLockProvider.overrideWith(_Lock.new),
        ],
      );
      addTearDown(c.dispose);
      c.listen(incomingLinkProvider, (_, _) {});
    });

    Future<void> arrives(MeshLink? link) async {
      links.add(link);
      await pumpEventQueue();
    }

    test('is given once', () async {
      await arrives(_link);
      final waiting = c.read(incomingLinkProvider.notifier);
      expect(waiting.take(), _link);
      expect(waiting.take(), isNull);
      await arrives(null);
      expect(waiting.take(), isNull);
    });

    test('waits for the lock to open', () async {
      final lock = c.read(appLockProvider.notifier) as _Lock..locked(true);
      await arrives(_link);
      final waiting = c.read(incomingLinkProvider.notifier);
      expect(waiting.take(), isNull);
      lock.locked(false);
      expect(waiting.take(), _link);
    });

    test('is dropped under the cover, also one that waited', () async {
      final lock = c.read(appLockProvider.notifier) as _Lock..locked(true);
      await arrives(_link);
      final cover = c.read(coverModeProvider.notifier)..raise();
      lock.locked(false);
      await arrives(_link);
      await pumpEventQueue();
      cover.drop();
      expect(c.read(incomingLinkProvider.notifier).take(), isNull);
    });
  });

  for (final early in [true, false]) {
    testWidgets('home asks about a link that came ${early ? 'before' : 'after'}'
        ' it was there', (tester) async {
      final links = StreamController<MeshLink?>();
      if (early) links.add(_link);
      var home = false;
      late StateSetter change;
      final app = await ConnectedApp.open(
        tester,
        overrides: [deepLinkProvider.overrideWith((ref) => links.stream)],
        home: (app) => StatefulBuilder(
          builder: (context, setState) {
            change = setState;
            return Consumer(
              builder: (context, ref, _) {
                ref.listen(incomingLinkProvider, (_, _) {});
                return home
                    ? HomeScreen(radioKey: app.radioKey, radioName: 'Base')
                    : const SizedBox();
              },
            );
          },
        ),
      );
      expect(find.text('Add this?'), findsNothing);
      change(() => home = true);
      await app.settle();
      if (!early) {
        expect(find.text('Add this?'), findsNothing);
        links.add(_link);
        await app.settle();
      }
      expect(find.text('Add this?'), findsOneWidget);
      await app.tap(find.text('Cancel'));
      await app.close();
    });
  }

  testWidgets('nothing is added before the person says so', (tester) async {
    final app = await ConnectedApp.open(
      tester,
      home: (_) => Scaffold(
        body: Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () => askAboutLink(context, ref, _link),
            child: const Text('link'),
          ),
        ),
      ),
    );
    Future<Iterable<String>> channels() => app.run(
      () async => (await app.store.watchChannels(app.radioKey).first).map(
        (c) => c.name,
      ),
    );
    await app.tap(find.text('link'));
    expect(find.textContaining('“Trail”'), findsOneWidget);
    await app.tap(find.text('Cancel'));
    expect(await channels(), isNot(contains('Trail')));
    await app.tap(find.text('link'));
    await app.tap(find.byKey(const ValueKey('link-add')));
    await app.settle();
    expect(await channels(), contains('Trail'));
    await app.close();
  });

  test('an advert that can not be read still has something to show', () {
    expect(advertName(Uint8List(3)), '?');
  });
}
