// Holding a chat in place while its rows change, with rows of many heights.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notoryx_core/widgets/chat_scroll.dart';

/// Short and tall rows mixed, some of them many screens' worth in a row.
double mixed(int row) => switch (row % 40) {
  < 12 => 36,
  < 16 => 420,
  _ => 40 + (row * 37 % 110).toDouble(),
};

class _Chat extends StatefulWidget {
  const _Chat(this.controller, this.rows, this.height);

  final ChatScrollController controller;

  /// The oldest first.
  final List<int> rows;
  final double Function(int row) height;

  @override
  State<_Chat> createState() => _ChatState();
}

class _ChatState extends State<_Chat> {
  late List<int> rows = widget.rows;

  void show(List<int> next) => setState(() => rows = next);

  @override
  Widget build(BuildContext context) {
    widget.controller.showRows(rows);
    return ListView.builder(
      controller: widget.controller,
      reverse: true,
      padding: const EdgeInsets.all(12),
      itemCount: rows.length,
      itemBuilder: (context, i) {
        final row = rows[rows.length - 1 - i];
        return ChatSpot(
          controller: widget.controller,
          row: row,
          child: SizedBox(height: widget.height(row), child: Text('row $row')),
        );
      },
    );
  }
}

List<int> range(int from, int to) => [for (var i = from; i < to; i++) i];

void main() {
  late ChatScrollController scroll;

  Future<_ChatState> open(
    WidgetTester tester,
    List<int> rows, {
    double Function(int row) height = mixed,
  }) async {
    scroll = ChatScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: _Chat(scroll, rows, height))),
    );
    return tester.state(find.byType(_Chat));
  }

  Finder spot(int row) =>
      find.byWidgetPredicate((w) => w is ChatSpot && w.row == row);

  /// The rows in view, the lowest first.
  List<int> inView(WidgetTester tester) {
    final view = tester.getRect(find.byType(ListView));
    final shown = [
      for (final w in tester.widgetList<ChatSpot>(find.byType(ChatSpot)))
        if (tester.getRect(spot(w.row as int)).overlaps(view)) w.row as int,
    ];
    return shown..sort((a, b) => b - a);
  }

  double bottomOf(WidgetTester tester, int row) =>
      tester.getRect(spot(row)).bottom;

  testWidgets('the oldest row gets smaller while it is at the top', (
    tester,
  ) async {
    var oldest = 60.0;
    final chat = await open(
      tester,
      range(0, 100),
      height: (row) => row == 0 ? oldest : 57,
    );
    for (var i = 0; i < 20; i++) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump();
    }
    expect(inView(tester).last, 0);
    oldest = 58;
    chat.show(range(0, 100));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(scroll.offset, scroll.position.maxScrollExtent);
  });

  for (final count in [150, 200, 900]) {
    for (final (name, height) in <(String, double Function(int))>[
      ('mixed', mixed),
      ('tall below short ones', (row) => row < 100 ? 30 : 500),
      ('short below tall ones', (row) => row < 100 ? 500 : 30),
    ]) {
      testWidgets('$count rows at once, $name', (tester) async {
        final chat = await open(tester, range(0, 100), height: height);
        scroll.jumpTo(900);
        await tester.pump();
        final reading = inView(tester).first;
        final at = bottomOf(tester, reading);
        chat.show(range(0, 100 + count));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(bottomOf(tester, reading), closeTo(at, 1));
        expect(scroll.leftBehind, isTrue);
        // And as many gone again.
        chat.show(range(0, 100));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(bottomOf(tester, reading), closeTo(at, 1));
      });
    }
  }

  testWidgets('when the lowest row goes too, the next one stays', (
    tester,
  ) async {
    final chat = await open(
      tester,
      range(0, 100),
      height: (row) => 60.0 + row % 5 * 20,
    );
    scroll.jumpTo(900);
    await tester.pump();
    final shown = inView(tester);
    expect(shown.length, greaterThan(3));
    final at = bottomOf(tester, shown[2]);
    chat.show([
      for (final row in range(0, 130))
        if (row != shown[0] && row != shown[1]) row,
    ]);
    await tester.pump();
    expect(bottomOf(tester, shown[2]), closeTo(at, 1));
  });

  testWidgets('when all in view go, the nearest row left is there', (
    tester,
  ) async {
    final chat = await open(tester, range(0, 100));
    scroll.jumpTo(900);
    await tester.pump();
    final shown = inView(tester);
    chat.show([
      for (final row in range(0, 160))
        if (row < shown.last || row > shown.first + 3) row,
    ]);
    await tester.pump();
    expect(inView(tester), contains(shown.last - 1));
  });

  testWidgets('two changes before a frame hold the same row', (tester) async {
    final chat = await open(tester, range(0, 100));
    scroll.jumpTo(900);
    await tester.pump();
    final shown = inView(tester);
    final at = bottomOf(tester, shown[1]);
    chat.show(range(0, 130));
    tester.binding.buildOwner!.buildScope(
      tester.element(find.byType(MaterialApp)),
    );
    chat.show([
      for (final row in range(0, 160))
        if (row != shown[0]) row,
    ]);
    await tester.pump();
    expect(bottomOf(tester, shown[1]), closeTo(at, 1));
  });

  for (final (from, to) in [(6000.0, 300.0), (300.0, 6000.0)]) {
    testWidgets('a jump from $from to $to isn’t taken back', (tester) async {
      final chat = await open(tester, range(0, 200));
      scroll.jumpTo(from);
      await tester.pump();
      // The rows there aren't built yet when older ones come in.
      scroll.jumpTo(to);
      chat.show(range(-200, 200));
      await tester.pump();
      expect(scroll.offset, to);
    });
  }

  testWidgets('going far back gets there while rows keep coming', (
    tester,
  ) async {
    // Tall ones at the bottom make the first jump go much too far.
    final chat = await open(
      tester,
      range(0, 400),
      height: (row) => row > 380 ? 400 : 40,
    );
    bool? there;
    scroll.goTo(250, at: 1 / 3).then((v) => there = v);
    var oldest = 0;
    for (var frame = 0; frame < 25 && there == null; frame++) {
      chat.show(range(oldest -= 20, 400));
      await tester.pump();
    }
    expect(there, isTrue);
    await tester.pump();
    final view = tester.getRect(find.byType(ListView));
    expect(tester.getRect(spot(250)).top, closeTo(view.height / 3, 2));
  });
}
