import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/alert_choices.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/icon_badge.dart';
import 'package:notoryx_core/app/radios.dart';

final class _Cover extends CoverMode {
  @override
  bool build() => false;

  void become(bool on) => state = on;
}

void main() {
  late List<int> set;
  late ProviderContainer app;
  var unread = 4;

  Future<void> start({AlertShows shows = AlertShows.everything}) async {
    set = [];
    unread = 4;
    app = ProviderContainer(
      overrides: <Override>[
        iconBadgeSetterProvider.overrideWithValue((n) async => set.add(n)),
        allUnreadProvider.overrideWith((ref) => unread),
        coverModeProvider.overrideWith(_Cover.new),
        alertChoicesProvider.overrideWith(
          (ref) => Stream.value(AlertChoices(shows: shows)),
        ),
      ],
    );
    addTearDown(app.dispose);
    app.listen(iconBadgeProvider, (_, _) {});
    await pumpEventQueue();
  }

  test('shows what is unread and follows it', () async {
    await start();
    unread = 0;
    app.invalidate(allUnreadProvider);
    await pumpEventQueue();
    expect(set, [4, 0]);
  });

  test('goes away under the cover and comes back after', () async {
    await start();
    final cover = app.read(coverModeProvider.notifier) as _Cover;
    cover.become(true);
    await pumpEventQueue();
    cover.become(false);
    await pumpEventQueue();
    expect(set, [4, 0, 4]);
  });

  test('is cleared when alerts show nothing', () async {
    await start(shows: AlertShows.nothing);
    expect(set, [0]);
  });
}
