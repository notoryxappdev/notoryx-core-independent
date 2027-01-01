import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/radio_frames.dart';
import '../support/scripted_radio.dart';

List<int> _c(int n, {int? changed}) =>
    contactFrame('N$n', keyByte: n, lastModified: changed ?? n);

List<List<int>> _list(int total, List<List<int>> contacts, int newest) => [
  [ResponseCode.contactsStart, ...u32(total)],
  ...contacts,
  [ResponseCode.endOfContacts, ...u32(newest)],
];

/// A radio with four contacts this phone has read, whose next answers to a
/// question for them are [answers], one after the other.
class _Rig {
  _Rig(this.async, {MeshDatabase? db, List<List<List<int>>>? first})
    : db = db ?? MeshDatabase.inMemory() {
    answers.addAll(first ?? const []);
    final radio = ScriptedRadio(link);
    radio.contacts
      ..clear()
      ..addAll([for (var i = 1; i <= 4; i++) _c(i)]);
    final usual = link.onSend!;
    link.onSend = (frame) {
      if (frame[0] != CommandCode.getContacts) return usual(frame);
      final answer = answers.isEmpty ? usual(frame) : answers.removeAt(0);
      asked.add(radioSince(frame));
      return answer;
    };
    sync = MeshSync(
      RadioSession(link, timeout: const Duration(seconds: 5)),
      store,
    );
    sync
        .start(now: DateTime.utc(2027))
        .then<void>((r) => ended = r, onError: (Object e) => ended = e);
    async.elapse(const Duration(seconds: 1));
  }

  static int? radioSince(List<int> frame) =>
      frame.length < 5 ? null : frame[1] | frame[2] << 8;

  final FakeAsync async;
  final MeshDatabase db;
  late final store = MeshStore(db);
  final link = FakeRadioLink();
  late final MeshSync sync;
  String get key => sync.radio!.key;

  /// How connecting ended.
  Object? ended;
  final answers = <List<List<int>>>[];
  final asked = <int?>[];

  T now<T>(Future<T> work) {
    late T result;
    work.then((v) => result = v);
    async.elapse(const Duration(milliseconds: 20));
    return result;
  }

  /// Reads all of it again, as pulling the list down does.
  Object? pull() {
    Object? ended;
    sync.readAllContacts().then<void>(
      (_) => ended = true,
      onError: (Object e) => ended = e,
    );
    async.elapse(const Duration(seconds: 6));
    return ended;
  }

  /// A contact changed, as the radio says by itself.
  void changed() {
    link.emit([PushCode.pathUpdated, ...List.filled(32, 1)]);
    async.elapse(const Duration(seconds: 30));
  }

  Set<String> get names => {for (final c in now(store.contacts(key))) c.name};
  int get since => now(store.radio(key))!.contactsSince;
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  const all = {'N1', 'N2', 'N3', 'N4'};

  void run(void Function(_Rig rig) body) => fakeAsync((async) {
    final rig = _Rig(async);
    rig.asked.clear();
    expect(rig.names, all);
    expect(rig.since, 4);
    body(rig);
    rig.sync.stop();
    async.flushMicrotasks();
    rig.db.close();
    async.flushMicrotasks();
  });

  test('a contact the radio no longer has goes here too', () {
    run((rig) {
      rig.answers.add(_list(3, [_c(1), _c(2), _c(4)], 4));
      expect(rig.pull(), isTrue);
      expect(rig.names, {'N1', 'N2', 'N4'});
      expect(rig.asked, [null]);
    });
  });

  for (var sent = 1; sent < 6; sent++) {
    test('pulled down twice with a stall after $sent frames loses nobody', () {
      run((rig) {
        final whole = _list(4, [for (var i = 1; i <= 4; i++) _c(i)], 4);
        rig.answers.addAll([
          whole.take(sent).toList(),
          // The rest comes ahead of what is asked for next.
          [...whole.skip(sent), ...whole],
        ]);
        expect(rig.pull(), isA<RadioTimeout>());
        expect(rig.names, all);
        expect(rig.pull(), isTrue);
        expect(rig.names, all);
        expect(rig.asked, [null, null]);
      });
    });
  }

  test('a short list removes nobody, and is asked for once more', () {
    run((rig) {
      rig.answers.addAll([
        _list(4, [_c(1), _c(4)], 4),
        _list(3, [_c(1), _c(2), _c(4)], 4),
      ]);
      expect(rig.pull(), isTrue);
      expect(rig.asked, [null, null]);
      // The second was whole, so that one counts.
      expect(rig.names, {'N1', 'N2', 'N4'});
    });
  });

  test('a list that is always short removes nobody', () {
    run((rig) {
      rig.answers.addAll([
        for (var i = 0; i < 2; i++) _list(4, [_c(1), _c(9, changed: 9)], 9),
      ]);
      expect(rig.pull(), isTrue);
      expect(rig.names, {...all, 'N9'});
      // Nothing was lost on the way, so the next read starts from there.
      expect(rig.since, 9);
    });
  });

  test('two lists with other gaps are not taken for all there is', () {
    run((rig) {
      rig.answers.addAll([
        _list(4, [_c(1), _c(9, changed: 9)], 9),
        _list(4, [_c(2), _c(9, changed: 9)], 9),
      ]);
      expect(rig.pull(), isTrue);
      expect(rig.names, {...all, 'N9'});
      expect(rig.since, 4);
    });
  });

  test('changes that were lost are asked for again', () {
    run((rig) {
      // One of two changes arrives, and the whole list doesn't either.
      rig.answers.addAll([
        _list(5, [_c(5)], 6),
        [
          [ResponseCode.contactsStart, ...u32(5)],
        ],
      ]);
      rig.changed();
      expect(rig.asked.take(2), [4, null]);
      expect(rig.names, containsAll(all));
      expect(rig.since, 4);
    });
  });

  test('a new contact that was lost is missed by the count', () {
    run((rig) {
      rig.answers.addAll([
        _list(6, [_c(6)], 6),
        _list(6, [for (var i = 1; i <= 6; i++) _c(i)], 6),
      ]);
      rig.changed();
      expect(rig.asked, [4, null]);
      expect(rig.names, {...all, 'N5', 'N6'});
      expect(rig.since, 6);
    });
  });

  test('changes that all came need no more than one question', () {
    run((rig) {
      rig.answers.add(_list(5, [_c(5)], 5));
      rig.changed();
      expect(rig.asked, [4]);
      expect(rig.names, {...all, 'N5'});
      expect(rig.since, 5);
    });
  });

  test('a radio that always counts more is read in full only once', () {
    run((rig) {
      // It counts one more than it sends.
      final whole = _list(5, [for (var i = 1; i <= 4; i++) _c(i)], 4);
      rig.answers.addAll([whole, whole]);
      expect(rig.pull(), isTrue);
      expect(rig.asked, [null, null]);
      // The next connection.
      final next = _Rig(rig.async, db: rig.db, first: [_list(5, [], 0)]);
      expect(next.asked, [4]);
      expect(next.names, all);
      next.answers.add(whole);
      expect(next.pull(), isTrue);
      expect(next.asked, [4, null]);
      // One more that is missing is still noticed.
      next.answers.addAll([
        _list(7, [_c(6)], 6),
        _list(7, [for (var i = 1; i <= 6; i++) _c(i)], 6),
      ]);
      next.changed();
      expect(next.asked, [4, null, 4, null]);
      expect(next.names, {...all, 'N5', 'N6'});
      // And so is it that the radio counts as others do now.
      next.answers.add(_list(1, [_c(1)], 1));
      expect(next.pull(), isTrue);
      expect(next.names, {'N1'});
      expect(
        next.now(next.store.setting('contacts_short:${next.key}')),
        isNull,
      );
      next.sync.stop();
      rig.async.flushMicrotasks();
    });
  });

  test('a radio too busy for its contacts is connected all the same', () {
    run((rig) {
      final next = _Rig(
        rig.async,
        db: rig.db,
        first: [
          for (var i = 0; i < 20; i++) [errorFrame(RadioErrorCode.badState)],
        ],
      );
      rig.async.elapse(const Duration(seconds: 20));
      expect(next.sync.radio, isNotNull);
      expect(next.ended, isA<ConnectedRadio>());
      expect(next.names, all);
      // They are read a little later, once the radio has the time.
      next.answers.clear();
      final before = next.asked.length;
      rig.async.elapse(const Duration(seconds: 10));
      expect(next.asked.length, greaterThan(before));
      expect(next.names, all);
      next.sync.stop();
      rig.async.flushMicrotasks();
    });
  });
}
