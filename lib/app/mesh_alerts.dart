/// Alerts about the mesh and about your own radio: a favourite that is back, a
/// radio that hears nothing or stopped answering, and new nodes. Only the
/// phone's clock counts, because nodes often report a wrong time.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import '../l10n/l10n.dart';
import '../radio/radio.dart';
import 'automated_text.dart';
import 'blocking.dart';
import 'connection.dart';
import 'contact_room.dart' show isFavourite;
import 'language.dart';
import 'node_journal.dart';
import 'notifications.dart';
import 'safety.dart' show lastWrittenAt, safetyClockProvider;

/// Which alerts are on, kept as one setting for every radio.
class MeshAlertSettings {
  const MeshAlertSettings({
    this.back = false,
    this.backAfter = const Duration(hours: 6),
    this.quiet = false,
    this.quietAfter = const Duration(hours: 1),
    this.newNodes = false,
  });

  /// Whether to tell when a favourite is back, and after how long a silence.
  final bool back;
  final Duration backAfter;

  /// Whether to tell when the radio hears nothing, and after how long.
  final bool quiet;
  final Duration quietAfter;

  /// Whether to tell about nodes never heard before.
  final bool newNodes;

  static const key = 'mesh_alerts.v1';

  static const backChoices = [
    Duration(hours: 1),
    Duration(hours: 6),
    Duration(hours: 24),
    Duration(days: 3),
  ];

  static const quietChoices = [
    Duration(minutes: 30),
    Duration(hours: 1),
    Duration(hours: 3),
    Duration(hours: 6),
  ];

  MeshAlertSettings copyWith({
    bool? back,
    Duration? backAfter,
    bool? quiet,
    Duration? quietAfter,
    bool? newNodes,
  }) => MeshAlertSettings(
    back: back ?? this.back,
    backAfter: backAfter ?? this.backAfter,
    quiet: quiet ?? this.quiet,
    quietAfter: quietAfter ?? this.quietAfter,
    newNodes: newNodes ?? this.newNodes,
  );

  String encode() => jsonEncode({
    'back': back,
    'backAfter': backAfter.inMinutes,
    'quiet': quiet,
    'quietAfter': quietAfter.inMinutes,
    'newNodes': newNodes,
  });

  static MeshAlertSettings decode(String? raw) {
    const standard = MeshAlertSettings();
    if (raw == null) return standard;
    try {
      final j = jsonDecode(raw);
      if (j is! Map) return standard;
      return MeshAlertSettings(
        back: j['back'] == true,
        backAfter: backChoices.firstWhere(
          (d) => d.inMinutes == j['backAfter'],
          orElse: () => standard.backAfter,
        ),
        quiet: j['quiet'] == true,
        quietAfter: quietChoices.firstWhere(
          (d) => d.inMinutes == j['quietAfter'],
          orElse: () => standard.quietAfter,
        ),
        newNodes: j['newNodes'] == true,
      );
    } on FormatException {
      return standard;
    }
  }
}

final meshAlertSettingsProvider =
    AsyncNotifierProvider<MeshAlertSettingsNotifier, MeshAlertSettings>(
      MeshAlertSettingsNotifier.new,
    );

class MeshAlertSettingsNotifier extends AsyncNotifier<MeshAlertSettings> {
  MeshStore get _store => ref.read(storeProvider);

  @override
  Future<MeshAlertSettings> build() async =>
      MeshAlertSettings.decode(await _store.setting(MeshAlertSettings.key));

  Future<void> save(MeshAlertSettings settings) async {
    state = AsyncData(settings);
    await _store.saveSetting(MeshAlertSettings.key, settings.encode());
  }
}

/// Notices when someone is heard again after a silence.
class ReturnWatch {
  /// Starts from when everyone was [lastHeard], by key.
  ReturnWatch([Map<String, DateTime> lastHeard = const {}])
    : _lastHeard = {...lastHeard};

  final Map<String, DateTime> _lastHeard;

  /// Notes that [key] was heard at [now]. Says how long they had been quiet
  /// when that's at least [after], and null when it isn't, when they were
  /// never heard before, or when the clock was set back since.
  Duration? heard(String key, DateTime now, {required Duration after}) {
    final before = _lastHeard[key];
    _lastHeard[key] = now;
    if (before == null) return null;
    final silence = now.difference(before);
    return silence < after ? null : silence;
  }
}

/// When each contact of a radio was last heard, as far as is known at [now].
/// Contacts this phone never heard from are left out.
Future<Map<String, DateTime>> lastHeardTimes(
  MeshStore store,
  String radioKey, {
  required List<JournalNode> logged,
  required DateTime now,
  bool bySender = false,
}) async {
  final adverts = {
    for (final n in logged)
      n.nodeKey: DateTime.fromMillisecondsSinceEpoch(n.lastHeard),
  };
  final times = <String, DateTime>{};
  for (final c in await store.contacts(radioKey)) {
    final advert = adverts[c.publicKey];
    final message = isFavourite(c)
        ? await lastWrittenAt(
            store,
            radioKey,
            Threads.direct(c.publicKey),
            bySender: bySender,
          )
        : null;
    if (advert == null && message == null) continue;
    // The radio goes on hearing people while the phone is away, and notes
    // when, by the clock the phone set. Without this they would all seem to
    // have been quiet for as long as the phone was gone.
    final noted = DateTime.fromMillisecondsSinceEpoch(c.lastModified * 1000);
    final last = [
      ?advert,
      ?message,
      noted,
    ].reduce((a, b) => a.isAfter(b) ? a : b);
    times[c.publicKey] = last.isAfter(now) ? now : last;
  }
  return times;
}

/// Notices when a connected radio has received nothing for a while.
class QuietRadio {
  String? _radioKey;
  DateTime? _since;
  bool _told = false;

  /// The silence counts from connecting, whatever came before. A radio
  /// already told about has to hear something first, also after connecting
  /// again.
  void connected(String radioKey, DateTime now) {
    if (radioKey != _radioKey) _told = false;
    _radioKey = radioKey;
    _since = now;
  }

  void heard(DateTime now) {
    _since = now;
    _told = false;
  }

  /// How long nothing was received, when that's at least [after] and wasn't
  /// told yet.
  Duration? due(DateTime now, {required Duration after}) {
    final since = _since;
    if (since == null || now.isBefore(since)) {
      _since = now; // the clock was set back
      return null;
    }
    final silence = now.difference(since);
    return _told || silence < after ? null : silence;
  }

  void told() => _told = true;
}

/// A node heard for the first time.
typedef NewNode = ({String key, String name, int type});

/// Gathers nodes heard for the first time, so several are told together.
class NewNodes {
  /// The least time between two notifications.
  static const apart = Duration(minutes: 10);

  final _waiting = <String, NewNode>{};
  DateTime? _told;

  void add(NewNode node) => _waiting[node.key] = node;

  void clear() => _waiting.clear();

  /// Everything gathered, or nothing while it's too soon to tell.
  List<NewNode> take(DateTime now) {
    if (_waiting.isEmpty) return const [];
    final told = _told;
    if (told != null && now.difference(told) < apart) {
      if (now.isBefore(told)) _told = now; // the clock was set back
      return const [];
    }
    _told = now;
    final nodes = [..._waiting.values];
    _waiting.clear();
    return nodes;
  }
}

/// "30 minutes", "6 hours" or "3 days", rounded down.
String alertTime(AppLocalizations l10n, Duration time) => time.inHours < 1
    ? l10n.everyMinutes(time.inMinutes)
    : time.inHours < 48
    ? l10n.everyHours(time.inHours)
    : l10n.keepDays(time.inDays);

/// The notification about [nodes]: one with its kind, or the first few names.
({String title, String body}) newNodesText(
  AppLocalizations l10n,
  List<NewNode> nodes,
) {
  if (nodes case [final node]) {
    final kind = switch (NodeType.fromByte(node.type)) {
      NodeType.repeater => l10n.kindRepeater,
      NodeType.room => l10n.kindRoomServer,
      NodeType.sensor => l10n.kindSensor,
      _ => l10n.kindPerson,
    };
    return (
      title: l10n.alertNewTitle(node.name),
      body: l10n.alertNewBody(kind),
    );
  }
  final names = [for (final n in nodes.take(3)) n.name];
  final more = nodes.length - names.length;
  return (
    title: l10n.alertNewCount(nodes.length),
    body: more > 0
        ? l10n.alertNamesAndMore(more, names.join(', '))
        : l10n.whoAnd(names.take(names.length - 1).join(', '), names.last),
  );
}

void _notify(
  Ref ref, {
  required String radioKey,
  required String id,
  required String title,
  required String body,
  ChatLink chat = (thread: '', title: '', isChannel: false),
}) => unawaited(
  ref
      .read(messageNotifierProvider)
      .show(
        id: id.hashCode & 0x7fffffff,
        title: title,
        body: body,
        chat: chat,
        kind: AlertKind.mesh,
        radioKey: radioKey,
      ),
);

/// The connected radio, or null. Stays the same when only its settings
/// change, so what watches it isn't started over.
final _connectedProvider = Provider<({String radioKey, MeshSync sync})?>(
  (ref) => switch (ref.watch(connectionProvider)) {
    Connected(:final radio, :final sync) => (radioKey: radio.key, sync: sync),
    _ => null,
  },
);

/// Whether new firmware is being written to the radio, so that nothing else
/// asks it anything. Over at the latest when the connection ends.
final updatingFirmwareProvider = NotifierProvider<UpdatingFirmware, bool>(
  UpdatingFirmware.new,
);

class UpdatingFirmware extends Notifier<bool> {
  @override
  bool build() {
    ref.watch(_connectedProvider);
    return false;
  }

  void set(bool updating) {
    if (ref.mounted) state = updating;
  }
}

/// Whether the link is up but the radio no longer answers.
final silentLinkProvider = NotifierProvider<RadioWatch, bool>(RadioWatch.new);

/// Checks now and then that the connected radio still answers, and notifies
/// when it doesn't, or when it hears nothing.
class RadioWatch extends Notifier<bool> {
  static const checkEvery = Duration(minutes: 2);

  final _quiet = QuietRadio();

  @override
  bool build() {
    ref.listen(meshAlertSettingsProvider, (_, _) {}); // keeps it loaded
    final connected = ref.watch(_connectedProvider);
    if (connected == null) return false;
    final session = connected.sync.session;
    final clock = ref.read(safetyClockProvider);
    _quiet.connected(connected.radioKey, clock());

    // Whether anything came from the radio since the last check.
    var answered = false;
    var asking = false;
    var missed = 0;
    var told = false;

    final received = session.received.listen((_) {
      answered = true;
      missed = 0;
      told = false;
      if (state) state = false;
    });
    final pushes = session.pushes.listen((push) {
      // The radio's own readings come this way too, but not over the air.
      if (push is! TelemetryResponse) _quiet.heard(clock());
    });

    Duration? quietFor() {
      final settings = ref.read(meshAlertSettingsProvider).value;
      if (settings == null || !settings.quiet) return null;
      return _quiet.due(clock(), after: settings.quietAfter);
    }

    void stoppedAnswering() {
      if (!state) {
        ref.read(connectionLogProvider).add('the radio stopped answering');
        state = true;
      }
      if (told || ref.read(foregroundCheckProvider)()) return;
      told = true;
      final l10n = ref.read(appL10nProvider);
      _notify(
        ref,
        radioKey: connected.radioKey,
        id: 'silent|${connected.radioKey}',
        title: l10n.alertSilent,
        body: l10n.alertSilentBody,
      );
    }

    void hearsNothing(Duration silence) {
      _quiet.told();
      final l10n = ref.read(appL10nProvider);
      _notify(
        ref,
        radioKey: connected.radioKey,
        id: 'quiet|${connected.radioKey}',
        title: l10n.alertQuiet,
        body: l10n.alertQuietBody(alertTime(l10n, silence)),
      );
    }

    Future<void> check() async {
      if (asking || ref.read(updatingFirmwareProvider)) return;
      final fine = answered && quietFor() == null;
      answered = false;
      if (fine) return;
      asking = true;
      try {
        // Reading the clock changes nothing on the radio and sends nothing
        // over the air.
        await session.request<CurrentTime>(const GetDeviceTime());
      } on RadioRequestException {
        // Any answer will do, and [answered] tells whether one came.
      } finally {
        asking = false;
      }
      if (session.isClosed || !ref.mounted) return;
      if (!answered) {
        if (++missed >= 2) stoppedAnswering();
        return;
      }
      answered = false;
      // Whatever the radio still had to pass on came before its answer.
      if (quietFor() case final silence?) hearsNothing(silence);
    }

    final timer = Timer.periodic(checkEvery, (_) => check());
    ref.onDispose(() {
      timer.cancel();
      unawaited(received.cancel());
      unawaited(pushes.cancel());
    });
    return false;
  }
}

/// Kept from one connection to the next, so a dropped link doesn't make for
/// more notifications.
final _newNodesProvider = Provider<NewNodes>((ref) => NewNodes());

/// Notifies when a favourite is back and when new nodes are heard, while a
/// radio is connected.
final meshAlertWatcherProvider = Provider<void>((ref) {
  ref.listen(meshAlertSettingsProvider, (_, _) {}); // keeps it loaded
  final connected = ref.watch(_connectedProvider);
  if (connected == null) return;
  final (:radioKey, :sync) = connected;
  final store = ref.read(storeProvider);
  final clock = ref.read(safetyClockProvider);
  final newNodes = ref.read(_newNodesProvider);
  MeshAlertSettings settings() =>
      ref.read(meshAlertSettingsProvider).value ?? const MeshAlertSettings();

  // Read now, before what is heard from here on adds to it.
  final logged = loggedNodes(ref.read(databaseProvider), radioKey);
  final now = clock();
  final returns = logged.then(
    (nodes) async => ReturnWatch(
      await lastHeardTimes(store, radioKey, logged: nodes, now: now),
    ),
  );
  final known = <String>{};
  final knownLoaded = logged.then(
    (nodes) => known.addAll(nodes.map((n) => n.nodeKey)),
  );

  Future<void> heardFrom(String key) async {
    final at = clock();
    final watch = await returns;
    if (!ref.mounted) return;
    final MeshAlertSettings(:back, :backAfter) = settings();
    final silence = watch.heard(key, at, after: backAfter);
    if (!back || silence == null) return;
    final contact = await store.contact(radioKey, key);
    if (contact == null || !isFavourite(contact)) return;
    final blocked = await readBlockList(store);
    if (blocked.keys.contains(key) || !ref.mounted) return;
    final l10n = ref.read(appL10nProvider);
    final isPerson = NodeType.fromByte(contact.type) == NodeType.chat;
    _notify(
      ref,
      radioKey: radioKey,
      id: 'back|$key',
      title: l10n.alertBackTitle(contact.name),
      body: l10n.alertBackBody(alertTime(l10n, silence)),
      chat: (
        thread: isPerson ? Threads.direct(key) : '',
        title: contact.name,
        isChannel: false,
      ),
    );
  }

  var settled = false;

  Future<void> heardAdvert(AdvertData advert) async {
    final key = advert.publicKey;
    if (key == radioKey || known.contains(key)) return;
    // Asked before the radio's own news of this node can be stored.
    final stored = store.knowsNode(radioKey, key);
    await knownLoaded;
    if (!known.add(key) || await stored || !ref.mounted) return;
    if (!settled || !settings().newNodes) return;
    final name = advert.name ?? '';
    newNodes.add((
      key: key,
      name: name.isEmpty ? key.substring(0, 8) : name,
      type: advert.type,
    ));
  }

  void tellNewNodes() {
    if (!settings().newNodes) newNodes.clear();
    if (!settled) return;
    final nodes = newNodes.take(clock());
    if (nodes.isEmpty) return;
    final (:title, :body) = newNodesText(ref.read(appL10nProvider), nodes);
    _notify(
      ref,
      radioKey: radioKey,
      id: 'new|${nodes.first.key}',
      title: title,
      body: body,
    );
  }

  final subscriptions = [
    // The radio only reports adverts it could verify this way.
    sync.session.pushes.listen((push) {
      if (push is AdvertHeard) unawaited(heardFrom(push.publicKey.hex));
    }),
    sync.incoming.listen((message) {
      if (message.kind != MessageKind.direct) return;
      // Their phone sent this by itself.
      if (isAutomated(message.body)) return;
      unawaited(heardFrom(message.thread.substring(2)));
    }),
    sync.heard.listen((packet) {
      final heard = advertIn(packet);
      if (heard != null) unawaited(heardAdvert(heard.advert));
    }),
  ];
  final timers = [
    // Stored contacts and messages arrive in the first minutes.
    Timer(const Duration(minutes: 3), () => settled = true),
    Timer.periodic(const Duration(minutes: 1), (_) => tellNewNodes()),
  ];
  ref.onDispose(() {
    for (final timer in timers) {
      timer.cancel();
    }
    for (final subscription in subscriptions) {
      unawaited(subscription.cancel());
    }
  });
});
