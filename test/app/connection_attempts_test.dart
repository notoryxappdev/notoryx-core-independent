import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/radio_connector.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/radio.dart';

import '../support/fake_radio_link.dart';
import '../support/scripted_radio.dart';

/// One call to open a link, answered when the test says so.
class _Opening {
  _Opening(this.target);

  final RadioTarget target;
  final _answer = Completer<RadioLink>();
  final link = FakeRadioLink();
  var closed = false;

  /// The radio is there. With [talks] off it says nothing, as when setup is
  /// still going on.
  void arrive({bool talks = true}) {
    if (talks) ScriptedRadio(link);
    link.done.then((_) => closed = true);
    _answer.complete(link);
  }

  void fail() => _answer.completeError(const LinkClosedException('not there'));
}

/// Opens nothing by itself, and notes when two links to one radio overlap.
class _Slow implements RadioConnector {
  final opened = <_Opening>[];

  @override
  bool get supportsUsb => false;

  @override
  Stream<BleTarget> scanBluetooth({bool all = false}) => const Stream.empty();

  @override
  Future<List<UsbTarget>> listUsb() async => const [];

  @override
  Future<RadioLink> open(RadioTarget target) {
    final opening = _Opening(target);
    opened.add(opening);
    return opening._answer.future;
  }
}

const _a = BleTarget(deviceId: 'aa', label: 'A');
const _b = BleTarget(deviceId: 'bb', label: 'B');
const _c = TcpTarget(host: '10.0.0.3');

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late MeshDatabase db;
  late MeshStore store;
  late _Slow radios;
  late ProviderContainer app;
  late List<SwitchFailure?> failures;

  void launch() {
    radios = _Slow();
    app = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        radioConnectorProvider.overrideWithValue(radios),
        reconnectDelaysProvider.overrideWithValue(const [
          Duration(milliseconds: 40),
        ]),
      ],
    );
    failures = [];
    app
      ..listen(connectionProvider, (_, _) {})
      ..listen(switchFailureProvider, (_, next) => failures.add(next));
  }

  setUp(() {
    db = MeshDatabase.inMemory();
    store = MeshStore(db);
    launch();
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 150));

  tearDown(() async {
    app.dispose();
    await settle();
    // Whatever was opened is closed in the end.
    for (final o in radios.opened) {
      if (o._answer.isCompleted && !o.closed) await o.link.close();
    }
    await db.close();
  });

  ConnectionController controller() => app.read(connectionProvider.notifier);
  RadioConnectionState state() => app.read(connectionProvider);
  RadioTarget? connectedTo() => switch (state()) {
    Connected(:final target) => target,
    _ => null,
  };
  Future<Map<String, Object?>?> last() async {
    final raw = await store.setting(ConnectionController.lastRadioSetting);
    return raw == null ? null : jsonDecode(raw) as Map<String, Object?>;
  }

  /// Connects to [target] with nothing in the way.
  Future<_Opening> use(RadioTarget target) async {
    unawaited(controller().connect(target));
    await settle();
    final opening = radios.opened.last..arrive();
    await settle();
    expect(connectedTo(), target);
    return opening;
  }

  /// Whether the connection in use still answers.
  Future<bool> works() async {
    final now = state();
    if (now is! Connected) return false;
    try {
      await now.sync.batteryAndStorage().timeout(const Duration(seconds: 2));
      return true;
    } on Object {
      return false;
    }
  }

  test('a cancelled try that comes late leaves the next one alone', () async {
    unawaited(controller().connect(_a));
    await settle();
    await controller().disconnect();
    expect(state(), isA<Disconnected>());
    final second = await use(_b);
    radios.opened.first.arrive();
    await settle();
    expect(radios.opened.first.closed, isTrue);
    expect(connectedTo(), _b);
    expect(second.closed, isFalse);
    expect(await works(), isTrue);

    // And when the one in use drops, the app still notices.
    second.link.drop();
    await Future<void>.delayed(Duration.zero);
    expect(state(), isA<Reconnecting>());
  });

  test('a cancelled try that comes first is closed, not used', () async {
    unawaited(controller().connect(_a));
    await settle();
    await controller().disconnect();
    unawaited(controller().connect(_b));
    await settle();
    radios.opened[0].arrive();
    await settle();
    expect(radios.opened[0].closed, isTrue);
    expect(state(), isA<Connecting>());
    radios.opened[1].arrive();
    await settle();
    expect(connectedTo(), _b);
    expect(await works(), isTrue);
  });

  test('a late failure of a cancelled try is no failure of the next', () async {
    unawaited(controller().connect(_a));
    await settle();
    await controller().disconnect();
    await use(_b);
    radios.opened.first.fail();
    await settle();
    expect(connectedTo(), _b);
    expect(await works(), isTrue);
  });

  for (final order in [
    [0, 1, 2],
    [0, 2, 1],
    [1, 0, 2],
    [1, 2, 0],
    [2, 0, 1],
    [2, 1, 0],
  ]) {
    test('of three tries only the last counts, coming as $order', () async {
      for (final target in const [_a, _b, _c]) {
        unawaited(controller().connect(target));
        await settle();
        if (target != _c) await controller().disconnect();
      }
      expect(radios.opened, hasLength(3));
      for (final i in order) {
        radios.opened[i].arrive();
        await settle();
      }
      expect(connectedTo(), _c);
      expect([for (final o in radios.opened) o.closed], [true, true, false]);
      expect(await works(), isTrue);
      expect((await last())!['target'], _c.toJson());
    });
  }

  test('the same radio again waits until the earlier try is gone', () async {
    unawaited(controller().connect(_a));
    await settle();
    await controller().disconnect();
    unawaited(controller().connect(_a));
    await settle();
    // Closing the first link would take the second one with it.
    expect(radios.opened, hasLength(1));
    radios.opened.first.arrive();
    await settle();
    expect(radios.opened.first.closed, isTrue);
    expect(radios.opened, hasLength(2));
    radios.opened.last.arrive();
    await settle();
    expect(connectedTo(), _a);
    expect(await works(), isTrue);
  });

  test('cancelling while that wait goes on opens nothing', () async {
    unawaited(controller().connect(_a));
    await settle();
    await controller().disconnect();
    unawaited(controller().connect(_a));
    await settle();
    await controller().disconnect();
    radios.opened.single.fail();
    await settle();
    expect(radios.opened, hasLength(1));
    expect(state(), isA<Disconnected>());
  });

  test('cancelling during setup closes the link and connects no one', () async {
    unawaited(controller().connect(_a));
    await settle();
    radios.opened.single.arrive(talks: false);
    await settle();
    expect(state(), isA<Connecting>());
    await controller().disconnect();
    await settle();
    expect(radios.opened.single.closed, isTrue);
    expect(state(), isA<Disconnected>());
    expect((state() as Disconnected).error, isNull);
    await use(_b);
    expect(await works(), isTrue);
  });

  test('connecting twice at once opens one link', () async {
    unawaited(controller().connect(_a));
    unawaited(controller().connect(_b));
    await settle();
    expect(radios.opened.single.target, _a);
  });

  group('while reconnecting', () {
    setUp(() async {
      final first = await use(_a);
      first.link.drop();
      await settle();
      expect(state(), isA<Reconnecting>());
      expect(radios.opened, hasLength(2));
    });

    test('Try now does not start a second try beside the first', () async {
      controller()
        ..retryNow()
        ..retryNow();
      await settle();
      expect(radios.opened, hasLength(2));
      radios.opened.last.arrive();
      await settle();
      expect(connectedTo(), _a);
      expect(await works(), isTrue);
    });

    test('Try now during the wait leaves no other try behind', () async {
      radios.opened.last.fail();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      controller().retryNow();
      await settle();
      expect(radios.opened, hasLength(3));
      radios.opened.last.arrive();
      await settle();
      expect(radios.opened, hasLength(3));
      expect(connectedTo(), _a);
    });

    test('stopping wins over a try that then gets through', () async {
      await controller().disconnect();
      radios.opened.last.arrive();
      await settle();
      expect(state(), isA<Disconnected>());
      expect(radios.opened.last.closed, isTrue);
      expect((await last())!['autoConnect'], isFalse);
      await settle();
      expect(radios.opened, hasLength(2));
    });

    test('another radio wins over a try that then gets through', () async {
      unawaited(controller().switchTo(_b));
      await settle();
      radios.opened[2].arrive();
      await settle();
      radios.opened[1].arrive();
      await settle();
      expect(connectedTo(), _b);
      expect(radios.opened[1].closed, isTrue);
      expect(await works(), isTrue);
    });
  });

  test(
    'disconnecting does not undo a connection asked for meanwhile',
    () async {
      final first = await use(_a);
      first.link.drop();
      await settle();
      unawaited(controller().disconnect());
      unawaited(controller().connect(_b));
      await settle();
      expect(state(), isA<Connecting>());
      radios.opened.last.arrive();
      await settle();
      expect(connectedTo(), _b);
      expect((await last())!['autoConnect'], isTrue);
    },
  );

  test('ending the app closes a link that comes afterwards', () async {
    unawaited(controller().connect(_a));
    await settle();
    app.dispose();
    radios.opened.single.arrive();
    await settle();
    expect(radios.opened.single.closed, isTrue);
  });

  group('switching', () {
    test('goes to the new radio and lets go of the old', () async {
      final first = await use(_a);
      unawaited(controller().switchTo(_b));
      await settle();
      expect(first.closed, isTrue);
      radios.opened.last.arrive();
      await settle();
      expect(connectedTo(), _b);
      expect(failures, isEmpty);
      expect((await last())!['target'], _b.toJson());
    });

    test('goes back to the radio in use when it fails, and says so', () async {
      await use(_a);
      unawaited(controller().switchTo(_b));
      await settle();
      radios.opened.last.fail();
      await settle();
      expect(failures.single!.name, 'B');
      expect(failures.single!.back, isNotEmpty);
      expect(state(), isA<Reconnecting>());
      expect(radios.opened.last.target, _a);
      radios.opened.last.arrive();
      await settle();
      expect(connectedTo(), _a);
      expect(await works(), isTrue);
      expect((await last())!['autoConnect'], isTrue);
    });

    test('keeps the old radio for the next launch until it worked', () async {
      await use(_a);
      unawaited(controller().switchTo(_b));
      await settle();
      final saved = (await last())!;
      expect(saved['target'], _a.toJson());
      expect(saved['autoConnect'], isTrue);
      // The app goes away in the middle, and comes back.
      app.dispose();
      radios.opened.last.fail();
      await settle();
      launch();
      await settle();
      expect(radios.opened.single.target.toJson(), _a.toJson());
      expect(state(), isA<Reconnecting>());
    });
  });
}
