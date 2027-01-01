import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/app/delivery.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

Message _message({
  MessageStatus status = MessageStatus.failed,
  int attempts = 8,
  bool? flooded,
  MessageKind kind = MessageKind.direct,
  int? pathLength,
}) => Message(
  id: 1,
  radioKey: 'r',
  kind: kind,
  thread: 'd:aa',
  outgoing: true,
  body: 'hi',
  sentAt: 0,
  storedAt: 0,
  status: status,
  attempts: attempts,
  flooded: flooded,
  pathLength: pathLength,
  textType: 0,
);

Contact _contact(int pathLength) => Contact(
  radioKey: 'r',
  publicKey: 'aa',
  name: 'Ann',
  type: 1,
  flags: 0,
  outPathLength: pathLength,
  outPath: Uint8List(0),
  lastAdvert: 0,
  lastModified: 0,
);

final en = lookupAppLocalizations(const Locale('en'));

void main() {
  test('a failed message lists likely causes and the route', () {
    final r = deliveryReport(
      l10n: en,
      _message(),
      retrying: false,
      contact: _contact(2),
    );
    expect(r.headline, 'No confirmation after 8 tries');
    expect(r.details, ['Known route to Ann: 2 hops.']);
  });

  group('what to try', () {
    final now = DateTime.utc(2026, 12, 30);
    List<DeliveryAction?> tries(
      Message m, {
      bool wroteBack = true,
      Duration? quiet = const Duration(hours: 1),
      Contact? contact,
    }) => [
      for (final tip in deliveryTips(
        m,
        l10n: en,
        wroteBack: wroteBack,
        now: now,
        contact: contact,
        lastHeard: quiet == null ? null : now.subtract(quiet),
      ))
        tip.action,
    ];

    test('nothing for a message that got through or still waits', () {
      expect(tries(_message(status: MessageStatus.delivered)), isEmpty);
      expect(tries(_message(status: MessageStatus.waiting)), isEmpty);
    });

    test('just again when the radio refused it, or for a channel', () {
      const again = [DeliveryAction.sendAgain];
      expect(tries(_message(attempts: 0)), again);
      expect(tries(_message(kind: MessageKind.channel)), again);
    });

    test('an advert first for someone who never wrote back', () {
      expect(tries(_message(), wroteBack: false, contact: _contact(2)), [
        DeliveryAction.advertise,
        DeliveryAction.sendAgain,
        DeliveryAction.chooseRoute,
      ]);
      expect(tries(_message(), contact: _contact(2)), [
        DeliveryAction.sendAgain,
        DeliveryAction.chooseRoute,
      ]);
    });

    test('automatic first when one route was fixed for them', () {
      final tips = deliveryTips(
        _message(),
        l10n: en,
        wroteBack: true,
        now: now,
        contact: _contact(2),
        lastHeard: now,
        keptRoute: true,
      );
      expect(tips.first.action, DeliveryAction.automaticRoute);
      expect(tips.first.text, contains('You fixed one route for Ann'));
    });

    test('says when they were last heard, if that is long ago', () {
      String all(Duration? quiet) => deliveryTips(
        _message(),
        l10n: en,
        wroteBack: true,
        now: now,
        contact: _contact(2),
        lastHeard: quiet == null ? null : now.subtract(quiet),
      ).map((t) => t.text).join(' ');
      expect(all(const Duration(days: 3)), contains('3 days ago'));
      expect(all(null), contains('never heard Ann'));
      expect(all(const Duration(hours: 1)), isNot(contains('last heard')));
    });
  });

  test('a waiting or held message says what happens next', () {
    for (final (status, headline) in [
      (MessageStatus.waiting, 'Waiting for the radio'),
      (MessageStatus.held, 'Not sent yet'),
    ]) {
      final r = deliveryReport(
        l10n: en,
        _message(status: status, attempts: 0),
        retrying: false,
      );
      expect(r.headline, headline);
      expect(r.details, hasLength(1));
    }
  });

  test('a message the radio refused says so', () {
    final r = deliveryReport(l10n: en, _message(attempts: 0), retrying: false);
    expect(r.headline, 'The radio didn’t send it');
  });

  test('the route a message took is said in words', () {
    List<String> details(int? pathLength) => deliveryReport(
      l10n: en,
      _message(status: MessageStatus.delivered, pathLength: pathLength),
      retrying: false,
    ).details;
    const said = 'Sent along a known route. Repeaters on the way: 3.';
    expect(details(0x43), contains(said));
    expect(details(0).join(), isNot(contains('known route')));
    expect(details(pathUnknown).join(), isNot(contains('known route')));
  });

  test('a flooded delivery explains the route was found again', () {
    final r = deliveryReport(
      l10n: en,
      _message(status: MessageStatus.delivered, attempts: 5, flooded: true),
      retrying: false,
      contact: _contact(pathUnknown),
    );
    expect(r.headline, 'Delivered after 5 tries');
    expect(r.details.first, contains('flood'));
    expect(r.details.last, contains('No known route'));
  });

  test('a retrying message shows how many tries it can come to', () {
    final r = deliveryReport(
      l10n: en,
      _message(status: MessageStatus.sent, attempts: 2),
      retrying: true,
      mostTries: 5,
    );
    expect(r.headline, 'Not confirmed yet: 2 tries so far, up to 5');
  });

  test('channel messages have no confirmation', () {
    final r = deliveryReport(
      l10n: en,
      _message(status: MessageStatus.sent, kind: MessageKind.channel),
      retrying: false,
    );
    expect(r.headline, 'Sent to the channel');
  });

  test('a direct route reads as direct', () {
    final r = deliveryReport(
      l10n: en,
      _message(status: MessageStatus.delivered, attempts: 1),
      retrying: false,
      contact: _contact(0),
    );
    expect(r.headline, 'Delivered after 1 try');
    expect(r.details, ['Known route to Ann: direct.']);
  });
}
