// Places shared in chats as a layer on the map, and calls for help.
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/shared_places.dart';
import 'package:notoryx_core/data/data.dart';

import '../support/heard_rig.dart';

Message post(
  int id,
  String body, {
  String sender = 'Sam',
  String? thread,
  int? storedAt,
  String? signer,
  bool? valid,
  bool outgoing = false,
}) => Message(
  id: id,
  radioKey: 'r',
  kind: MessageKind.channel,
  thread: thread ?? Threads.channel(1),
  outgoing: outgoing,
  body: body,
  senderName: sender,
  sentAt: 1700000000,
  storedAt: storedAt ?? 1700000000000 + id,
  status: outgoing ? MessageStatus.sent : MessageStatus.received,
  attempts: 0,
  textType: 0,
  signer: signer,
  signatureValid: valid,
);

const camp1 = 'm:46.500000,8.250000|Camp|poi';
const camp2 = 'm:46.600000,8.250000|Camp|poi';

void main() {
  final marks = {Threads.channel(1): 'c:one', Threads.channel(2): 'c:two'};

  List<SharedPlace> gather(List<Message> all, {Map<String, PlaceGone>? gone}) =>
      gatherSharedPlaces(all, marks: marks, gone: gone ?? const {});

  test('shared again, a place moves and leaves a trail', () {
    final p = gather([post(1, camp1), post(2, camp2)]).single;
    expect(p.at, const LatLng(46.6, 8.25));
    expect(p.trail, [const LatLng(46.5, 8.25)]);
    expect(p.message.id, 2);
  });

  test('another sender, chat or name is another place', () {
    expect(
      gather([
        post(1, camp1),
        post(2, camp2, sender: 'Kim'),
        post(3, camp2, thread: Threads.channel(2)),
        post(4, 'm:46.5,8.25|Spring|poi'),
      ]),
      hasLength(4),
    );
  });

  test('a name on a channel can’t move a signed place', () {
    final places = gather([
      post(1, camp1, signer: 'aa', valid: true),
      post(2, camp2),
      post(3, camp2, signer: 'bb', valid: true),
      post(4, camp2, signer: 'aa', valid: false),
    ]);
    expect(places, hasLength(4));
    expect(places.every((p) => p.trail.isEmpty), isTrue);
  });

  test('without a name nothing moves', () {
    expect(
      gather([post(1, 'm:46.5,8.25||poi'), post(2, 'm:46.6,8.25||poi')]),
      hasLength(2),
    );
  });

  test('team positions, text and chats that are gone are left out', () {
    expect(
      gather([
        post(1, 'm:46.5,8.25|Sam|t'),
        post(2, '📍 46.50000,8.25000'),
        post(3, camp1, thread: Threads.channel(7)),
        post(4, 'm:0,0|Nowhere|poi'),
      ]),
      isEmpty,
    );
  });

  test('newest first, and no more than the map can take', () {
    final places = gather([
      for (var i = 1; i <= 230; i++) post(i, 'm:46.5,8.25|P$i|poi'),
    ]);
    expect(places, hasLength(maxSharedPlaces));
    expect(places.first.name, 'P230');
  });

  test('hidden comes back when shared again, removed does not', () {
    final key = gather([post(1, camp1)]).single.key;
    final hidden = {key: (seen: 1, forGood: false)};
    final removed = {key: (seen: 1, forGood: true)};
    expect(gather([post(1, camp1)], gone: hidden), isEmpty);
    expect(
      gather([post(1, camp1), post(2, camp2)], gone: hidden),
      hasLength(1),
    );
    expect(gather([post(1, camp1), post(2, camp2)], gone: removed), isEmpty);
  });

  test('a call for help ends when its sender says so', () {
    const call = 'MECP/0/M01';
    final all = [post(1, call), post(2, call, sender: 'Kim')];
    expect(openCalls(all), hasLength(2));
    expect(
      openCalls([...all, post(3, 'I’m safe now')]).single.message.senderName,
      'Kim',
    );
    // Nobody else can end a signed call.
    final signed = post(1, call, signer: 'aa', valid: true);
    expect(openCalls([signed, post(2, 'I’m safe now')]), hasLength(1));
    expect(
      openCalls([signed, post(2, 'I’m safe now', signer: 'aa', valid: true)]),
      isEmpty,
    );
    expect(openCalls([post(1, 'see you later')]), isEmpty);
  });

  test('a later call without a position keeps the last one given', () {
    const there = 'MECP/0/M01 46.50000,8.25000';
    final open = openCalls([post(1, there), post(2, 'SOS Position unknown.')])
        .single;
    expect((open.message.id, open.placed?.id), (2, 1));
    final moved = openCalls([
      post(1, there),
      post(2, 'SOS'),
      post(3, 'SOS 46.60000,8.25000'),
    ]).single;
    expect(moved.placed?.id, 3);
    // Over means over: a new call doesn't bring the old position back.
    final again = openCalls([
      post(1, there),
      post(2, 'I’m safe now'),
      post(3, 'SOS'),
    ]).single;
    expect((again.message.id, again.placed), (3, null));
  });

  test('a name alone neither replaces nor ends a signed call', () {
    final signed = post(1, 'SOS 46.50000,8.25000', signer: 'aa', valid: true);
    final fake = post(2, 'SOS 10.00000,10.00000');
    List<int> ids(List<Message> all) => [
      for (final c in openCalls(all)) c.message.id,
    ];
    expect(ids([signed, fake]), [1, 2]);
    expect(ids([signed, fake, post(3, 'I’m safe now')]), [1]);
    expect(
      ids([signed, fake, post(3, 'I’m safe now', signer: 'bb', valid: true)]),
      [1],
    );
    expect(
      ids([signed, fake, post(3, 'I’m safe now', signer: 'aa', valid: true)]),
      isEmpty,
    );
    final renamed = post(
      3,
      'I’m safe now',
      sender: 'Sam 2',
      signer: 'aa',
      valid: true,
    );
    expect(ids([signed, renamed]), isEmpty, reason: 'the key counts');
  });

  group('from the chats of a radio', () {
    Future<List<SharedPlace>> shown(HeardRig rig) async {
      rig.container.listen(sharedPlacesProvider(rig.key), (_, _) {});
      await pumpEventQueue(times: 200);
      return rig.container.read(sharedPlacesProvider(rig.key));
    }

    test('places arrive, go and come back', () async {
      final rig = await HeardRig.open();
      await rig.post('Sam: $camp1');
      await rig.direct('m:46.700000,8.250000|Spring|poi');
      final places = await shown(rig);
      expect(places.map((p) => p.name), ['Spring', 'Camp']);

      await takeSharedPlaceOff(rig.store, places.last, forGood: true);
      expect((await shown(rig)).map((p) => p.name), ['Spring']);
      await putSharedPlaceBack(rig.store, places.last);
      expect(await shown(rig), hasLength(2));
    });

    test('none under the cover, and none older than a week', () async {
      final rig = await HeardRig.open();
      await rig.post('Sam: $camp1');
      expect(await shown(rig), hasLength(1));
      rig.container.read(coverModeProvider.notifier).raise();
      expect(await shown(rig), isEmpty);
      rig.container.read(coverModeProvider.notifier).drop();
      rig.now = rig.now.add(const Duration(days: 8));
      rig.container.invalidate(sharedPlacesProvider(rig.key));
      expect(await shown(rig), isEmpty);
    });

    test('the list of removed places is tidied with the chats', () async {
      final rig = await HeardRig.open();
      await rig.post('Sam: $camp1');
      final place = (await shown(rig)).single;
      await takeSharedPlaceOff(rig.store, place, forGood: true);
      final key = 'shared_places.gone:${rig.key}';
      await tidyPlacesGone(rig.db, rig.store, rig.key);
      expect(await rig.store.setting(key), isNotNull);
      await rig.db.delete(rig.db.messages).go();
      await tidyPlacesGone(rig.db, rig.store, rig.key);
      expect(await rig.store.setting(key), isNull);
    });

    test('a call for help is found with its position', () async {
      final rig = await HeardRig.open();
      await rig.post('Sam: MECP/0/M01 46.50000,8.25000');
      rig.container.listen(helpCallsProvider(rig.key), (_, _) {});
      await pumpEventQueue(times: 200);
      final call = rig.container.read(helpCallsProvider(rig.key)).single;
      expect(helpPosition(call.placed!), const LatLng(46.5, 8.25));
      expect(calledForHelp([call], publicKey: 'ff' * 32, name: 'Sam'), isTrue);
      expect(calledForHelp([call], publicKey: 'ff' * 32, name: 'Kim'), isFalse);
    });
  });
}
