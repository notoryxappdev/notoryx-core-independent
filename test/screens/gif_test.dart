import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:notoryx_core/app/connection.dart';
import 'package:notoryx_core/app/gifs.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/l10n/l10n.dart';
import 'package:notoryx_core/screens/appearance_screen.dart';
import 'package:notoryx_core/screens/gif_picker.dart';
import 'package:notoryx_core/screens/gif_view.dart';

const _id = '3o7aD2saalBwwftBIY';
const _link = 'https://giphy.com/gifs/dog-happy-$_id';

const _red = Color(0xFFFF0000);
const _blue = Color(0xFF0000FF);

/// A moving picture: red, then blue, for a fifth of a second each.
final _moving = () {
  img.Image frame(int r, int g, int b) => img.fill(
    img.Image(width: 40, height: 20, frameDuration: 200),
    color: img.ColorRgb8(r, g, b),
  );
  return img.encodeGif(frame(255, 0, 0)..addFrame(frame(0, 0, 255)));
}();

/// GIPHY as the app's HTTP client sees it. It notes every address asked for,
/// whichever part of the app asks.
class _Giphy extends HttpOverrides {
  final asked = <Uri>[];
  int status = HttpStatus.ok;
  Uint8List picture = _moving;

  /// Answers wait for this, when set.
  Completer<void>? hold;

  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(this);
}

class _Client extends Fake implements HttpClient {
  _Client(this._giphy);

  final _Giphy _giphy;

  @override
  Duration? connectionTimeout;

  @override
  String? userAgent;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    _giphy.asked.add(url);
    return _Request(_giphy);
  }

  @override
  void close({bool force = false}) {}
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this._giphy);

  final _Giphy _giphy;

  @override
  int maxRedirects = 5;

  @override
  Future<HttpClientResponse> close() async {
    await _giphy.hold?.future;
    return _Response(_giphy.status, _giphy.picture);
  }
}

class _Response extends StreamView<List<int>> implements HttpClientResponse {
  _Response(this.statusCode, Uint8List picture)
    : contentLength = picture.length,
      super(Stream.value(picture));

  @override
  final int statusCode;

  @override
  final int contentLength;

  @override
  final HttpHeaders headers = _Headers();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Headers extends Fake implements HttpHeaders {
  @override
  ContentType get contentType => ContentType('image', 'webp');
}

final _picture = find.descendant(
  of: find.byType(GifView),
  matching: find.byType(RawImage),
);

/// One widget in the app, with the settings it saves.
class _App {
  _App(this._tester);

  final WidgetTester _tester;
  final _db = MeshDatabase.inMemory();
  late final store = MeshStore(_db);

  static Future<_App> open(
    WidgetTester tester,
    Widget home, {
    bool gifsOn = true,
    double textScale = 1,
  }) async {
    final app = _App(tester);
    if (gifsOn) {
      await tester.runAsync(() => setShowGifs(app.store, on: true));
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(app._db)],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Scaffold(body: home),
        ),
      ),
    );
    await app.settle();
    return app;
  }

  /// Lets the database and the screen catch up.
  Future<void> settle([int rounds = 10]) async {
    for (var i = 0; i < rounds; i++) {
      await _tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await _tester.pump(const Duration(milliseconds: 80));
    }
  }

  Future<void> tap(Finder finder) async {
    await _tester.ensureVisible(finder);
    await settle(2);
    await _tester.tap(finder);
    await settle();
  }

  /// Waits for the picture, however long this computer takes to draw it.
  Future<void> seePicture() async {
    for (var i = 0; i < 200; i++) {
      final shown = _tester.widgetList<RawImage>(_picture);
      if (shown.isNotEmpty && shown.single.image != null) return;
      await settle(1);
    }
    fail('No picture');
  }

  /// The colours the picture shows over the next second.
  Future<Set<Color>> colours() async {
    await seePicture();
    final seen = <Color>{};
    for (var i = 0; i < 12; i++) {
      final frame = _tester.widget<RawImage>(_picture).image!.clone();
      final data = await _tester.runAsync(frame.toByteData);
      frame.dispose();
      seen.add(
        Color.fromARGB(
          data!.getUint8(3),
          data.getUint8(0),
          data.getUint8(1),
          data.getUint8(2),
        ),
      );
      await settle(1);
    }
    return seen;
  }

  /// Whatever can be tapped now is big enough to hit and has a name.
  Future<void> checkButtons() async {
    final semantics = _tester.ensureSemantics();
    await settle(1);
    await expectLater(_tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(_tester, meetsGuideline(labeledTapTargetGuideline));
    semantics.dispose();
  }

  Future<String?> setting() =>
      _tester.runAsync<String?>(() => store.setting(showGifsSetting));

  /// Ends a test. The app stops watching the database on both clocks before
  /// it closes, or the close waits on work that can't run.
  Future<void> close() async {
    await _tester.pumpWidget(const SizedBox());
    await settle(4);
    await _tester.runAsync(
      () => _db.close().timeout(const Duration(seconds: 2), onTimeout: () {}),
    );
    await _tester.pump(const Duration(seconds: 1));
  }
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late _Giphy giphy;

  setUp(() {
    giphy = _Giphy();
    final before = HttpOverrides.current;
    HttpOverrides.global = giphy;
    addTearDown(() => HttpOverrides.global = before);
  });

  void turnAnimationsOff(WidgetTester tester) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
  }

  void useSmallPhone(WidgetTester tester) {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(320, 568);
    addTearDown(tester.view.reset);
  }

  group('A GIF in a chat', () {
    const gif = Center(child: GifView(id: _id));

    testWidgets('asks nobody while GIFs are off, and says why first', (
      tester,
    ) async {
      final app = await _App.open(tester, gif, gifsOn: false);
      expect(find.text('GIF, not loaded'), findsOneWidget);
      expect(_picture, findsNothing);

      await app.tap(find.text('Show GIFs'));
      for (final part in [
        'comes from GIPHY, a website',
        'your internet address and which GIFs you look at',
        'uses some data',
        'turn this off again in Appearance',
      ]) {
        expect(find.textContaining(part), findsOneWidget);
      }
      await app.tap(find.text('Not now'));
      expect(find.text('GIF, not loaded'), findsOneWidget);
      expect(await app.setting(), isNull);
      expect(giphy.asked, isEmpty);

      await app.tap(find.text('Show GIFs'));
      await app.tap(find.text('Turn on'));
      expect(await app.setting(), '1');
      await app.seePicture();
      expect(giphy.asked, [gifAddress(_id)]);
      expect(find.text('GIF, not loaded'), findsNothing);
      expect(find.text('Powered by GIPHY'), findsOneWidget);

      // Off again: the picture goes, and nothing more is asked.
      await tester.runAsync(() => setShowGifs(app.store, on: false));
      await app.settle();
      expect(find.text('GIF, not loaded'), findsOneWidget);
      expect(_picture, findsNothing);
      expect(giphy.asked, hasLength(1));
      await app.close();
    });

    testWidgets('is asked for once, and moves nothing when it arrives', (
      tester,
    ) async {
      giphy.hold = Completer();
      final app = await _App.open(tester, gif);
      expect(find.text('Loading the GIF…'), findsOneWidget);
      final loading = tester.getRect(find.byType(GifView));

      giphy.hold!.complete();
      expect(await app.colours(), {_red, _blue});
      expect(find.text('Loading the GIF…'), findsNothing);
      expect(tester.getRect(find.byType(GifView)), loading);
      expect(find.bySemanticsLabel('GIF, no description'), findsOneWidget);
      // Only for phones with animations turned off.
      expect(find.byType(IconButton), findsNothing);
      expect(giphy.asked, [gifAddress(_id)]);
      await app.close();
    });

    testWidgets('says when it could not load, and tries again', (tester) async {
      giphy.status = HttpStatus.notFound;
      final app = await _App.open(tester, gif);
      expect(find.text('Couldn’t load this GIF'), findsOneWidget);
      await tester.pump(const Duration(minutes: 5));
      await app.settle();
      expect(giphy.asked, hasLength(1), reason: 'never tries by itself');

      // The tap shows at once, even when the answer is slow to come.
      giphy
        ..status = HttpStatus.ok
        ..hold = Completer();
      await app.tap(find.text('Try again'));
      expect(find.text('Loading the GIF…'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      giphy.hold!.complete();
      await app.seePicture();
      expect(giphy.asked, hasLength(2));
      await app.close();
    });

    testWidgets('counts as not loaded when the picture is broken', (
      tester,
    ) async {
      turnAnimationsOff(tester);
      giphy.picture = Uint8List.fromList(List.filled(200, 7));
      final app = await _App.open(tester, gif);
      expect(find.text('Couldn’t load this GIF'), findsOneWidget);
      expect(find.byTooltip('Play'), findsNothing);

      giphy.picture = _moving;
      await app.tap(find.text('Try again'));
      await app.seePicture();
      expect(find.byTooltip('Play'), findsOneWidget);
      await app.close();
    });

    testWidgets('stays still when the phone has animations off, until played', (
      tester,
    ) async {
      turnAnimationsOff(tester);
      final app = await _App.open(tester, gif);
      expect(await app.colours(), {_red});

      await app.tap(find.byTooltip('Play'));
      expect(await app.colours(), {_red, _blue});

      await app.tap(find.byTooltip('Pause'));
      expect(await app.colours(), hasLength(1));
      expect(find.byTooltip('Play'), findsOneWidget);
      expect(giphy.asked, hasLength(1));
      await app.close();
    });

    testWidgets('asks in the app’s colours, not the chat bubble’s', (
      tester,
    ) async {
      const bubble = Color(0xFF123456);
      final app = await _App.open(
        tester,
        Builder(
          builder: (context) {
            final theme = Theme.of(context);
            return Theme(
              data: theme.copyWith(
                textTheme: theme.textTheme.apply(
                  bodyColor: bubble,
                  displayColor: bubble,
                ),
              ),
              child: gif,
            );
          },
        ),
        gifsOn: false,
      );
      Color? colourOf(Finder text) =>
          tester.renderObject<RenderParagraph>(text).text.style?.color;
      expect(colourOf(find.text('GIF, not loaded')), bubble);
      await app.tap(find.text('Show GIFs'));
      expect(colourOf(find.text('Show GIFs?')), isNot(bubble));
      expect(colourOf(find.textContaining('comes from GIPHY')), isNot(bubble));
      await app.close();
    });

    testWidgets('fits a small phone with double size text', (tester) async {
      useSmallPhone(tester);
      turnAnimationsOff(tester);
      giphy.status = HttpStatus.notFound;
      final app = await _App.open(
        tester,
        // As wide as the inside of a chat bubble there.
        const SingleChildScrollView(
          child: SizedBox(
            width: 272,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [GifView(id: _id)],
            ),
          ),
        ),
        gifsOn: false,
        textScale: 2,
      );
      await app.checkButtons();
      await app.tap(find.text('Show GIFs'));
      expect(find.text('Show GIFs?'), findsOneWidget);
      await app.checkButtons();
      await app.tap(find.text('Turn on'));
      expect(find.text('Couldn’t load this GIF'), findsOneWidget);
      await app.checkButtons();

      giphy
        ..status = HttpStatus.ok
        ..hold = Completer();
      await app.tap(find.text('Try again'));
      expect(find.text('Loading the GIF…'), findsOneWidget);
      giphy.hold!.complete();
      await app.seePicture();
      expect(find.byTooltip('Play'), findsOneWidget);
      await app.checkButtons();
      await app.close();
    });
  });

  group('The switch', () {
    final tile = find.byKey(const ValueKey('show-gifs'));

    testWidgets('is in Appearance, off until turned on', (tester) async {
      final app = await _App.open(
        tester,
        const AppearanceScreen(),
        gifsOn: false,
      );
      bool on() => tester.widget<SwitchListTile>(tile).value;
      // It comes after the themes and the background.
      await tester.scrollUntilVisible(
        tile,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(on(), isFalse);

      await app.tap(tile);
      expect(on(), isTrue);
      expect(await app.setting(), '1');
      await app.tap(tile);
      expect(on(), isFalse);
      expect(await app.setting(), isNull);
      expect(giphy.asked, isEmpty);
      await app.close();
    });

    testWidgets('says who sees what, on a small phone with double size text', (
      tester,
    ) async {
      useSmallPhone(tester);
      final app = await _App.open(
        tester,
        const SingleChildScrollView(child: GifTile()),
        gifsOn: false,
        textScale: 2,
      );
      expect(
        find.descendant(
          of: tile,
          matching: find.textContaining(
            'GIPHY website, which sees your internet address and which GIFs',
          ),
        ),
        findsOneWidget,
      );
      await app.close();
    });
  });

  group('Picking a GIF to send', () {
    late List<String?> picked;
    late String? copied;

    /// What the phone was asked to open, and whether it can.
    late List<String> opened;
    late bool canOpen;

    final box = find.byKey(const ValueKey('gif-link'));
    final use = find.byKey(const ValueKey('gif-use'));
    bool canUse(WidgetTester tester) =>
        tester.widget<FilledButton>(use).onPressed != null;

    setUp(() {
      picked = [];
      copied = null;
      opened = [];
      canOpen = true;
    });

    Future<_App> open(
      WidgetTester tester, {
      bool gifsOn = true,
      double textScale = 1,
    }) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      const launcher = MethodChannel('plugins.flutter.io/url_launcher');
      messenger
        ..setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async => call.method == 'Clipboard.getData' && copied != null
              ? {'text': copied}
              : null,
        )
        ..setMockMethodCallHandler(launcher, (call) async {
          opened.add((call.arguments as Map)['url'] as String);
          return canOpen;
        });
      addTearDown(
        () => messenger
          ..setMockMethodCallHandler(SystemChannels.platform, null)
          ..setMockMethodCallHandler(launcher, null),
      );
      final app = await _App.open(
        tester,
        Consumer(
          builder: (context, ref, _) => TextButton(
            onPressed: () async => picked.add(await pickGif(context, ref)),
            child: const Text('pick'),
          ),
        ),
        gifsOn: gifsOn,
        textScale: textScale,
      );
      await app.tap(find.text('pick'));
      return app;
    }

    testWidgets('asks to turn GIFs on first, and stops there if not', (
      tester,
    ) async {
      final app = await open(tester, gifsOn: false);
      expect(find.text('Show GIFs?'), findsOneWidget);
      expect(box, findsNothing);
      await app.tap(find.text('Not now'));
      expect(box, findsNothing);
      expect(picked, [null]);
      expect(await app.setting(), isNull);

      await app.tap(find.text('pick'));
      await app.tap(find.text('Turn on'));
      expect(await app.setting(), '1');
      expect(box, findsOneWidget);
      expect(giphy.asked, isEmpty);
      await app.close();
    });

    testWidgets('pastes a link, shows the GIF and returns what to send', (
      tester,
    ) async {
      final app = await open(tester);
      expect(canUse(tester), isFalse);
      expect(find.byType(GifView), findsNothing);

      copied = '$_link\n';
      await app.tap(find.byTooltip('Paste'));
      expect(find.text(_link), findsOneWidget);
      await app.seePicture();
      expect(giphy.asked, [gifAddress(_id)]);

      await app.tap(use);
      expect(picked, ['g:$_id']);
      expect(box, findsNothing);
      await app.close();
    });

    testWidgets('returns nothing when it is closed', (tester) async {
      final app = await open(tester);
      copied = _link;
      await app.tap(find.byTooltip('Paste'));
      await tester.tapAt(const Offset(10, 10));
      await app.settle();
      expect(box, findsNothing);
      expect(picked, [null]);
      await app.close();
    });

    testWidgets('keeps what is in the box when there is nothing to paste', (
      tester,
    ) async {
      final app = await open(tester);
      await tester.enterText(box, _link);
      await app.settle();
      for (final nothing in [null, '', '  \n']) {
        copied = nothing;
        await app.tap(find.byTooltip('Paste'));
        expect(find.text(_link), findsOneWidget);
      }
      await app.close();
    });

    testWidgets('waits for typing to stop before asking or complaining', (
      tester,
    ) async {
      final app = await open(tester);
      for (var length = 1; length <= _link.length; length++) {
        await tester.enterText(box, _link.substring(0, length));
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.textContaining('That isn’t a link'), findsNothing);
      }
      expect(giphy.asked, isEmpty);
      await app.seePicture();
      expect(giphy.asked, [gifAddress(_id)]);

      // Closing it while it waits leaves nothing running.
      await tester.enterText(box, 'x');
      await tester.tapAt(const Offset(10, 10));
      await app.settle();
      expect(picked, [null]);
      await app.close();
    });

    testWidgets('says what is wrong with other links', (tester) async {
      final app = await open(tester);
      await tester.enterText(box, 'https://example.org/dog.gif');
      await app.settle();
      expect(
        find.text('That isn’t a link to a GIF on giphy.com.'),
        findsOneWidget,
      );
      expect(canUse(tester), isFalse);

      await tester.enterText(box, 'https://gph.is/g/1gsWDcL');
      await app.settle();
      expect(
        find.textContaining('A short link doesn’t say which GIF it is'),
        findsOneWidget,
      );
      expect(canUse(tester), isFalse);

      // An empty box is not a mistake.
      await tester.enterText(box, '');
      await app.settle();
      expect(find.textContaining('That isn’t a link'), findsNothing);
      expect(find.textContaining('A short link'), findsNothing);
      expect(giphy.asked, isEmpty);
      await app.close();
    });

    testWidgets('sends GIPHY no lone word that was pasted by mistake', (
      tester,
    ) async {
      final app = await open(tester);
      copied = 'c0ffee00c0ffee00c0ffee00c0ffee00';
      await app.tap(find.byTooltip('Paste'));
      expect(giphy.asked, isEmpty);

      copied = _id;
      await app.tap(find.byTooltip('Paste'));
      expect(giphy.asked, isEmpty);
      expect(canUse(tester), isTrue);
      await app.tap(find.text('Show preview'));
      await app.seePicture();
      expect(giphy.asked, [gifAddress(_id)]);

      // Saying yes to one word says nothing about the next.
      await tester.enterText(box, 'another1');
      await app.settle();
      expect(giphy.asked, hasLength(1));

      // A whole GIF message is no accident.
      await tester.enterText(box, 'g:abcdef');
      await app.settle();
      expect(giphy.asked, [gifAddress(_id), gifAddress('abcdef')]);
      await app.close();
    });

    testWidgets('opens giphy.com, or says that it could not', (tester) async {
      final app = await open(tester);
      canOpen = false;
      await app.tap(find.text('Open giphy.com'));
      expect(find.text("Couldn't open giphy.com"), findsOneWidget);
      canOpen = true;
      await app.tap(find.text('Open giphy.com'));
      expect(find.text("Couldn't open giphy.com"), findsNothing);
      expect(opened, ['https://giphy.com', 'https://giphy.com']);
      expect(giphy.asked, isEmpty);
      await app.close();
    });

    testWidgets('fits a small phone with double size text and a keyboard', (
      tester,
    ) async {
      useSmallPhone(tester);
      final app = await open(tester, gifsOn: false, textScale: 2);
      await app.tap(find.text('Turn on'));
      canOpen = false;
      await app.tap(find.text('Open giphy.com'));
      await app.checkButtons();

      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      for (final text in [
        'https://example.org/dog.gif',
        'https://gph.is/g/1gsWDcL',
        _id,
        _link,
      ]) {
        await tester.enterText(box, text);
        await app.settle();
        expect(tester.getRect(use).bottom, lessThanOrEqualTo(568 - 260));
        expect(use.hitTestable(), findsOneWidget);
      }
      await tester.ensureVisible(find.byType(GifView));
      await app.seePicture();
      await app.tap(use);
      expect(picked, ['g:$_id']);
      await app.close();
    });
  });
}
