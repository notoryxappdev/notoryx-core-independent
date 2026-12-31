// Choosing a photo and what it costs, and how one shows in a chat.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:notoryx_core/app/area_messages.dart';
import 'package:notoryx_core/app/cover_mode.dart';
import 'package:notoryx_core/app/photo_making.dart';
import 'package:notoryx_core/app/safety.dart';
import 'package:notoryx_core/data/data.dart';
import 'package:notoryx_core/radio/protocol/colour_photo.dart';
import 'package:notoryx_core/radio/protocol/mesh_photo.dart';
import 'package:notoryx_core/radio/radio.dart';
import 'package:notoryx_core/screens/conversation_screen.dart';
import 'package:notoryx_core/screens/mesh_photo_view.dart';
import 'package:notoryx_core/screens/photo_composer_screen.dart';

import '../support/connected_app.dart';
import '../support/radio_frames.dart';
import '../support/test_pictures.dart';

void main() {
  group('composer', () {
    final picture = img.encodeJpg(testPictures()['hills at dusk']!);
    PhotoToSend? sent;

    // The work runs on the test's own thread, so that settling is enough.
    Future<ConnectedApp> open(
      WidgetTester tester, {
      Future<Uint8List?> Function({required bool camera})? picker,
    }) async {
      sent = null;
      final app = await ConnectedApp.open(
        tester,
        home: (_) => Builder(
          builder: (context) => TextButton(
            onPressed: () async => sent = await Navigator.of(context).push(
              MaterialPageRoute<PhotoToSend>(
                builder: (_) => const PhotoComposerScreen(),
              ),
            ),
            child: const Text('go'),
          ),
        ),
        overrides: [
          photoCameraProvider.overrideWithValue(true),
          photoPickerProvider.overrideWithValue(
            picker ?? ({required camera}) async => picture,
          ),
          photoOpenerProvider.overrideWithValue((b) async => openPhoto(b)),
          photoMakerProvider.overrideWithValue(
            (photo, shape, slide) async => makePhotos(photo, shape, slide),
          ),
        ],
      );
      await app.tap(find.text('go'));
      return app;
    }

    testWidgets('shows what each size costs, and gives back the one chosen', (
      tester,
    ) async {
      final app = await open(tester);
      expect(find.byKey(const ValueKey('photo-send')), findsNothing);
      await app.tap(find.byKey(const ValueKey('photo-gallery')));
      expect(find.byKey(const ValueKey('photo-preview')), findsOneWidget);
      await app.scrollTo(find.byKey(const ValueKey('photo-look-grey')));
      for (final look in PhotoLook.values) {
        final tile = find.byKey(ValueKey('photo-look-${look.name}'));
        expect(
          find.descendant(of: tile, matching: find.textContaining('Packets: ')),
          findsOneWidget,
          reason: look.name,
        );
        expect(
          find.descendant(
            of: tile,
            matching: find.textContaining('Time on air: '),
          ),
          findsOneWidget,
        );
      }
      await app.tap(find.byKey(const ValueKey('photo-look-small')));
      await app.scrollTo(find.byKey(const ValueKey('photo-recovery')));
      await app.tap(find.byKey(const ValueKey('photo-recovery')));
      await app.scrollTo(find.byKey(const ValueKey('photo-send')));
      await app.tap(find.byKey(const ValueKey('photo-send')));
      expect(sent!.colour, isTrue);
      expect(sent!.recovery, isFalse);
      expect(sent!.bytes.length, lessThanOrEqualTo(3 * photoPieceRoom));
      await app.close();
    });

    testWidgets('a shape cuts the picture and offers which part', (
      tester,
    ) async {
      final app = await open(tester);
      await app.tap(find.byKey(const ValueKey('photo-gallery')));
      expect(find.byKey(const ValueKey('photo-slide')), findsNothing);
      await app.scrollTo(find.text('Square'));
      await app.tap(find.text('Square'));
      expect(find.byKey(const ValueKey('photo-slide')), findsOneWidget);
      await app.scrollTo(find.byKey(const ValueKey('photo-look-medium')));
      expect(find.textContaining('128 × 128'), findsOneWidget);
      await app.close();
    });

    testWidgets('a closed camera and a file that is no picture are said', (
      tester,
    ) async {
      final app = await open(
        tester,
        picker: ({required camera}) async => camera
            ? throw PlatformException(code: 'camera_access_denied')
            : Uint8List.fromList([1, 2, 3]),
      );
      await app.tap(find.byKey(const ValueKey('photo-camera')));
      expect(find.textContaining('camera couldn’t be opened'), findsOneWidget);
      await app.tap(find.byKey(const ValueKey('photo-gallery')));
      expect(find.textContaining('camera couldn’t be opened'), findsNothing);
      expect(find.byKey(const ValueKey('photo-send')), findsNothing);
      await app.close();
    });
  });

  Future<ConnectedApp> openChat(
    WidgetTester tester, {
    void Function()? onPiece,
  }) => ConnectedApp.open(
    tester,
    prepare: (radio) {
      final answer = radio.link.onSend!;
      radio.link.onSend = (f) {
        if (f[0] != CommandCode.sendChannelData) return answer(f);
        onPiece?.call();
        return [okFrame()];
      };
    },
    home: (_) => const ConversationScreen(
      thread: 'c:1',
      title: '#trail',
      isChannel: true,
    ),
    overrides: [
      photoPickerProvider.overrideWithValue(
        ({required camera}) async =>
            img.encodeJpg(testPictures()['hills at dusk']!),
      ),
      photoOpenerProvider.overrideWithValue((b) async => openPhoto(b)),
      photoMakerProvider.overrideWithValue(
        (photo, shape, slide) async => makePhotos(photo, shape, slide),
      ),
      photoAssemblerProvider.overrideWithValue(
        (pieces) async => showColour(pieces),
      ),
    ],
  );

  Future<void> choosePhoto(ConnectedApp app) async {
    await app.tap(find.byIcon(Icons.add_location_alt_outlined));
    await app.tap(find.text('A small picture, in colour or grey'));
  }

  /// Sends one and waits for it to be out, or until [until] shows.
  Future<void> sendPhoto(
    WidgetTester tester,
    ConnectedApp app, {
    Finder? until,
  }) async {
    await choosePhoto(app);
    await app.tap(find.byKey(const ValueKey('photo-gallery')));
    await app.scrollTo(find.byKey(const ValueKey('photo-send')));
    await app.tap(find.byKey(const ValueKey('photo-send')));
    for (var i = 0; i < 24; i++) {
      if (until != null && until.evaluate().isNotEmpty) return;
      await tester.pump(const Duration(seconds: 1));
      await app.settle(2);
    }
  }

  int piecesSent(ConnectedApp app) => app.radio.link.sentCodes
      .where((c) => c == CommandCode.sendChannelData)
      .length;

  // Each stops after its first piece, is told apart, and goes on from there
  // with "Send again", also within the five minutes between two photos.
  for (final (name, stop, go, text) in [
    (
      'a call for help',
      (ProviderContainer c) {
        final call = Completer<void>();
        unawaited(
          c
              .read(callingForHelpProvider)
              .during(SafetyCall.sos, DateTime.now, () => call.future),
        );
        return call;
      },
      (ProviderContainer c, Object? call) => (call! as Completer).complete(),
      'No photos go out while this phone is calling for help.',
    ),
    (
      'the limit to an area',
      (ProviderContainer c) {
        c.read(limitedChatsProvider.notifier).setLimited('other', 'c:1');
        return null;
      },
      (ProviderContainer c, Object? _) =>
          c.read(limitedChatsProvider.notifier).setLimited('other', null),
      null,
    ),
  ]) {
    testWidgets('$name stops a photo, and the rest can go later', (
      tester,
    ) async {
      ConversationScreen.forgetLastPhoto();
      late ProviderContainer container;
      var stopped = false;
      Object? held;
      final app = await openChat(
        tester,
        onPiece: () {
          if (stopped) return;
          stopped = true;
          held = stop(container);
        },
      );
      container = ProviderScope.containerOf(
        tester.element(find.byType(ConversationScreen)),
      );
      await app.run(
        () => container.read(areaMessagesProvider.notifier).setOn(true),
      );
      final cut = find.textContaining('didn’t go out completely');
      await sendPhoto(tester, app, until: cut);
      expect(piecesSent(app), 1);
      expect(cut, findsOneWidget);
      if (text != null) expect(find.textContaining(text), findsOneWidget);
      Future<Message> post() =>
          app.run(() => app.db.select(app.db.messages).getSingle());
      expect((await post()).status, MessageStatus.failed);

      Future<void> sendAgain() async {
        await tester.longPress(find.byType(MeshPhotoView));
        await app.settle();
        await app.tap(find.text('Send again').last);
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(seconds: 2));
          await app.settle(3);
        }
      }

      await tester.pump(const Duration(seconds: 10));
      await app.settle();
      await sendAgain();
      expect(piecesSent(app), 1);

      go(container, held);
      await sendAgain();
      expect(piecesSent(app), 6);
      expect(app.radio.sentTexts, hasLength(1));
      expect((await post()).status, MessageStatus.sent);
      await app.close();
    });
  }

  testWidgets('no photo is begun during a call for help', (tester) async {
    ConversationScreen.forgetLastPhoto();
    final app = await openChat(tester);
    final call = Completer<void>();
    unawaited(
      ProviderScope.containerOf(tester.element(find.byType(ConversationScreen)))
          .read(callingForHelpProvider)
          .during(SafetyCall.sos, DateTime.now, () => call.future),
    );
    await choosePhoto(app);
    expect(
      find.text('No photos go out while this phone is calling for help.'),
      findsOneWidget,
    );
    expect(find.byType(PhotoComposerScreen), findsNothing);
    call.complete();
    await app.close();
  });

  testWidgets('a photo goes from the chat to the channel, and shows there', (
    tester,
  ) async {
    ConversationScreen.forgetLastPhoto();
    final app = await openChat(tester);
    await sendPhoto(tester, app);
    // Five pieces and the spare one.
    expect(
      app.radio.link.sentCodes.where((c) => c == CommandCode.sendChannelData),
      hasLength(6),
    );
    expect(anyPhotoIdIn(app.radio.sentTexts.single), isNotNull);
    expect(find.byType(MeshPhotoView), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(MeshPhotoView),
        matching: find.byType(Image),
      ),
      findsOneWidget,
    );
    await app.close();
  });

  group('in a chat', () {
    final trail = List.filled(16, 0x11);
    final stream = encodeColourPhoto(
      shrinkPhoto(testPictures()['face']!, ColourPhotoSize.small),
      ColourPhotoSize.small,
    );
    final pieces = [
      for (final p in colourPieces(9, stream, recovery: true))
        parseColourPiece(p)!,
    ];
    final count = pieces.first.count;

    Future<ConnectedApp> open(
      WidgetTester tester,
      Iterable<int> have, {
      List<int>? secret,
      Duration age = Duration.zero,
      String thread = 'c:1',
    }) => ConnectedApp.open(
      tester,
      home: (_) => Scaffold(
        body: MeshPhotoView(
          caption: colourCaption(9),
          thread: thread,
          storedAt: DateTime.now().subtract(age).millisecondsSinceEpoch,
        ),
      ),
      before: (app) async {
        for (final i in have) {
          await app.store.savePhotoChunk(
            app.radioKey,
            photoFileKey(secret ?? trail, 9, colour: true),
            pieces[i].index,
            count,
            pieces[i].data,
          );
        }
      },
      overrides: [
        photoAssemblerProvider.overrideWithValue(
          (pieces) async => showColour(pieces),
        ),
      ],
    );

    testWidgets('a whole photo, also with one piece made up for', (
      tester,
    ) async {
      final app = await open(tester, [
        for (var i = 1; i < pieces.length; i++) i,
      ]);
      expect(find.byType(Image), findsOneWidget);
      expect(find.byType(Text), findsNothing);
      await app.close();
    });

    testWidgets('the first piece gives a rough one and says so', (
      tester,
    ) async {
      final app = await open(tester, [0]);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('Photo arriving: 1 of $count'), findsOneWidget);
      await app.close();
    });

    testWidgets('one that never came whole stops waiting', (tester) async {
      final app = await open(tester, [0], age: const Duration(hours: 1));
      expect(find.text('Only 1 of $count packets arrived.'), findsOneWidget);
      await app.close();
    });

    testWidgets('nothing shows from another channel with that slot', (
      tester,
    ) async {
      final app = await open(
        tester,
        [for (var i = 0; i < pieces.length; i++) i],
        secret: List.filled(16, 0x22),
        age: const Duration(hours: 1),
      );
      expect(find.byType(Image), findsNothing);
      expect(find.text('This photo didn’t arrive.'), findsOneWidget);
      await app.close();
    });

    testWidgets('nothing shows under the cover', (tester) async {
      final app = await ConnectedApp.open(
        tester,
        home: (_) => Scaffold(
          body: MeshPhotoView(
            caption: colourCaption(9),
            thread: 'c:1',
            storedAt: DateTime.now().millisecondsSinceEpoch,
          ),
        ),
        before: (app) async {
          for (final p in pieces) {
            await app.store.savePhotoChunk(
              app.radioKey,
              photoFileKey(trail, 9, colour: true),
              p.index,
              count,
              p.data,
            );
          }
        },
        overrides: [coverModeProvider.overrideWithBuild((_, _) => true)],
      );
      expect(find.byType(Image), findsNothing);
      await app.close();
    });
  });
}
