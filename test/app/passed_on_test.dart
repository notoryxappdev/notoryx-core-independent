import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/message_paths.dart';
import 'package:notoryx_core/app/passed_on.dart';
import 'package:notoryx_core/data/data.dart';

const _at = 1700000000;

Message _post({
  bool outgoing = true,
  String thread = 'c:1',
  MessageStatus status = MessageStatus.sent,
  String body = 'at the hut',
}) => Message(
  id: 1,
  radioKey: 'r',
  kind: thread.startsWith('c:') ? MessageKind.channel : MessageKind.direct,
  thread: thread,
  outgoing: outgoing,
  body: body,
  senderName: null,
  sentAt: _at,
  storedAt: _at * 1000,
  status: status,
  attempts: 0,
  textType: 0,
);

DateTime _after(int seconds) =>
    DateTime.fromMillisecondsSinceEpoch((_at + seconds) * 1000);

void main() {
  PassedOn? look(
    Message m, {
    MessageCopies? copies,
    int after = 600,
    bool connected = true,
  }) => passedOn(m, copies, now: _after(after), connected: connected);

  test('only your own channel posts that went out have it', () {
    expect(look(_post(outgoing: false)), isNull);
    expect(look(_post(thread: 'd:aabb')), isNull);
    expect(look(_post(status: MessageStatus.pending)), isNull);
    expect(look(_post(status: MessageStatus.failed)), isNull);
    expect(look(_post()), isNotNull);
  });

  test('says nobody only when the radio listened', () {
    expect(look(_post(), after: 5)!.state, PassedOnState.listening);
    expect(
      look(_post(), after: 5, connected: false)!.state,
      PassedOnState.unknown,
    );
    expect(look(_post())!.state, PassedOnState.unknown);
    expect(
      look(
        _post(),
        copies: const MessageCopies(after: AfterSending.listened),
      )!.state,
      PassedOnState.nobody,
    );
    expect(
      look(
        _post(),
        copies: const MessageCopies(after: AfterSending.area),
      )!.state,
      PassedOnState.area,
    );
  });

  test('counts the copies and who they were heard from', () {
    final heard = look(
      _post(),
      copies: const MessageCopies(
        ways: [
          (hops: ['a1b2'], snr: -3, count: 2),
          (hops: ['c3d4', 'a1b2'], snr: 4, count: 1),
          (hops: ['a1b2', 'e5f6'], snr: 1, count: 1),
          // The radio's own signal isn't a copy.
          (hops: [], snr: 9, count: 1),
        ],
        relayed: 4,
        after: AfterSending.listened,
      ),
    )!;
    expect(heard.state, PassedOnState.heard);
    expect(heard.times, 4);
    expect(heard.by, [(hash: 'a1b2', snr: 4.0), (hash: 'e5f6', snr: 1.0)]);
    expect(heard.atLeast, isFalse);
    // Two repeaters can share a one byte ID, and ways can be lost.
    for (final copies in const [
      MessageCopies(
        ways: [
          (hops: ['a1'], snr: 1, count: 1),
        ],
        relayed: 1,
      ),
      MessageCopies(
        ways: [
          (hops: ['a1b2'], snr: 1, count: 1),
        ],
        relayed: 2,
      ),
    ]) {
      expect(look(_post(), copies: copies)!.atLeast, isTrue);
    }
  });

  test('your post is found whatever the radio is called now', () {
    final m = _post();
    const mine = MessageCopies(relayed: 1);
    const old = MessageCopies(relayed: 2);
    final all = {ownPostKey(1, _at, m.body): mine};
    expect(copiesOf(m, all, radioName: 'New name'), mine);
    expect(copiesOf(_post(body: 'other'), all, radioName: 'x'), isNull);
    expect(copiesOf(_post(outgoing: false), all, radioName: 'x'), isNull);
    expect(
      copiesOf(m, {messagePathKey(1, _at, 'Me'): old}, radioName: 'Me'),
      old,
    );
  });
}
