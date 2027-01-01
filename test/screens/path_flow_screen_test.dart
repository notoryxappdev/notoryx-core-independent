import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/path_graph.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/path_graph_screen.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';

void main() {
  /// Floods [count] packets to the radio over [path].
  Future<void> hear(ConnectedApp app, List<int> path, int count) async {
    for (var i = 0; i < count; i++) {
      app.radio.link.emit([
        PushCode.rxLog,
        12,
        0xB0,
        PayloadKind.ack.value << 2 | RouteKind.flood.index,
        path.length,
        ...path,
        1, 2, 3, 4, //
      ]);
    }
    await app.settle();
  }

  testWidgets('periods, the busiest, and what one passed on', (tester) async {
    var now = DateTime(2026, 12, 20, 9);
    final app = await ConnectedApp.open(
      tester,
      clock: () => now,
      prepare: (radio) => radio.contacts.addAll([
        contactFrame(
          'Ridge Relay',
          keyByte: 0x42,
          type: NodeType.repeater,
          lastModified: 20,
        ),
      ]),
      home: (_) => Consumer(
        builder: (_, ref, child) {
          ref.listen(pathRecorderProvider, (_, _) {});
          return child!;
        },
        child: const PathGraphScreen(),
      ),
    );
    await hear(app, [0xA1, 0x42], 3);
    now = DateTime(2026, 12, 31, 9);
    await hear(app, [0x42], 2);
    await hear(app, [0xA1, 0x42, 0xC3], 1);

    await app.tap(find.text('Busiest'));
    expect(find.text('Ridge Relay'), findsOneWidget);
    expect(find.text('×6'), findsOneWidget);
    await app.tap(find.byKey(const ValueKey('path-today')));
    expect(find.text('×3'), findsOneWidget);
    expect(find.text('×6'), findsNothing);
    expect(find.textContaining('Counted by the day'), findsNothing);

    await app.tap(find.text('Ridge Relay'));
    expect(find.text('It passed on 3 of the 3 packets heard.'), findsOneWidget);
    expect(
      find.text('The sender: this repeater was the first'),
      findsOneWidget,
    );
    expect(find.text('Details of Ridge Relay'), findsOneWidget);
    expect(find.textContaining('share the short ID'), findsNothing);
    ProviderScope.containerOf(tester.element(find.text('Right before it')))
        .read(coverModeProvider.notifier)
        .raise();
    await app.settle(2);
    expect(find.textContaining('Ridge Relay'), findsNothing);
    await app.close();
  });

  testWidgets('a short ID that several share is said to be one of them', (
    tester,
  ) async {
    final app = await ConnectedApp.open(
      tester,
      prepare: (radio) => radio.contacts.addAll([
        contactFrame(
          'Ridge Relay',
          keyByte: 0x42,
          type: NodeType.repeater,
          lastModified: 20,
        ),
        [
          ...contactFrame(
            'Valley Relay',
            keyByte: 0x42,
            type: NodeType.repeater,
            lastModified: 21,
          ),
        ]..[20] = 0x77,
      ]),
      home: (_) => Consumer(
        builder: (_, ref, child) {
          ref.listen(pathRecorderProvider, (_, _) {});
          return child!;
        },
        child: const PathGraphScreen(),
      ),
    );
    await hear(app, [0x42], 2);
    await app.tap(find.text('Busiest'));
    await app.tap(find.text('×2'));
    expect(
      find.textContaining('Several share the short ID 42: '),
      findsOneWidget,
    );
    await app.close();
  });
}
