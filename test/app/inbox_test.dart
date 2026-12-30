import 'dart:typed_data';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/inbox.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/screens/home_tab.dart';

Message _said(int at) => Message(
  id: at,
  radioKey: 'r',
  kind: MessageKind.channel,
  thread: 't',
  outgoing: false,
  body: 'hello',
  sentAt: at,
  storedAt: at,
  status: MessageStatus.received,
  attempts: 1,
  textType: 0,
);

InboxEntry _chat(
  String name, {
  int? at,
  bool pinned = false,
  bool channel = false,
  ChatAlerts alerts = ChatAlerts.all,
  int unread = 0,
}) => InboxEntry(
  thread: name,
  title: name,
  latest: at == null ? null : _said(at),
  pinned: pinned,
  alerts: alerts,
  unread: unread,
  channel: channel
      ? Channel(radioKey: 'r', slot: 1, name: name, secret: Uint8List(16))
      : null,
);

HeardPathRow _path(String hops, {double? snr, required DateTime at}) =>
    HeardPathRow(
      id: 0,
      radioKey: 'r',
      hops: hops,
      hashBytes: 1,
      count: 1,
      lastSnr: snr,
      lastAt: at.millisecondsSinceEpoch,
    );

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  List<String> names(List<InboxEntry> list) => [for (final e in list) e.title];

  test('pinned chats first, then newest, then those with no messages', () {
    final list = [
      _chat('empty one'),
      _chat('old', at: 10),
      _chat('empty two'),
      _chat('new', at: 30),
      _chat('pinned', at: 5, pinned: true),
    ];
    expect(names(arrangeInbox(list)), [
      'pinned',
      'new',
      'old',
      'empty one',
      'empty two',
    ]);
  });

  test('the filters and the search narrow the list', () {
    final list = [
      _chat('#trail', at: 4, channel: true, unread: 2),
      _chat(
        '#busy',
        at: 3,
        channel: true,
        unread: 9,
        alerts: ChatAlerts.mentions,
      ),
      _chat('Maya', at: 2, unread: 1),
      _chat('Sam', at: 1),
    ];
    expect(names(arrangeInbox(list, filter: InboxFilter.unread)), [
      '#trail',
      'Maya',
    ], reason: 'a muted chat never asks to be read');
    expect(names(arrangeInbox(list, filter: InboxFilter.direct)), [
      'Maya',
      'Sam',
    ]);
    expect(names(arrangeInbox(list, filter: InboxFilter.channels)), [
      '#trail',
      '#busy',
    ]);
    expect(names(arrangeInbox(list, query: ' MAY ')), ['Maya']);
  });

  test('a pin is kept for its own radio, and can be taken off', () async {
    final db = MeshDatabase.inMemory();
    addTearDown(db.close);
    final store = MeshStore(db);
    await setPinned(store, 'r', 'channel:1', true);
    expect(await store.setting('pin:r:channel:1'), isNotNull);
    expect(await store.setting('pin:other:channel:1'), isNull);
    await setPinned(store, 'r', 'channel:1', false);
    expect(await store.setting('pin:r:channel:1'), isNull);
  });

  test('best repeaters: strongest first, from the last day only', () {
    final now = DateTime(2026, 12, 29, 12);
    final recent = now.subtract(const Duration(hours: 1));
    final best = nearestRepeaters([
      _path('aa', snr: -4, at: recent),
      _path('bb', snr: 8, at: recent),
      _path('cc', at: recent),
      _path('dd', snr: 12, at: now.subtract(const Duration(days: 2))),
      _path('ee', snr: 1, at: recent),
      _path('ff', snr: 3, at: recent),
    ], now);
    expect([for (final r in best) r.hash], ['bb', 'ff', 'ee']);
  });
}
