import 'dart:async';

import '../app/units.dart';
import '../widgets/backdrop.dart';
import 'background_layer.dart';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../app/bookmarks.dart';
import '../app/compression.dart';
import '../app/area_messages.dart';
import '../app/blocking.dart';
import '../app/gifs.dart';
import '../app/internet_posts.dart';
import '../app/message_filters.dart';
import '../app/missed_posts.dart' show notePostDeleted;
import '../app/outbox.dart';
import '../app/sentinel.dart';
import '../app/chat_send.dart';
import '../app/post_signing.dart';
import '../app/safety.dart';
import '../app/scheduled_messages.dart';
import '../app/channel_regions.dart';
import '../app/message_runs.dart';
import '../app/side_chat.dart';
import 'add_each_other_note.dart';
import 'channel_region_picker.dart';
import 'chat_menu.dart';
import 'chat_plus_menu.dart';
import 'clear_chat.dart';
import '../app/spam_filter.dart';
import '../app/appearance.dart';
import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/delivery.dart';
import '../app/emoji_choices.dart';
import '../app/notification_replies.dart';
import '../app/notifications.dart';
import '../app/link_preview.dart';
import '../app/mesh_links.dart';
import '../app/open_at_new.dart';
import '../app/place_post.dart';
import '../app/places.dart' show sharedPlaceLabel, sharedPlaceName;
import '../app/position.dart';
import '../app/radios.dart';
import '../app/read_aloud.dart';
import '../app/read_new.dart';
import '../app/reactions.dart';
import '../app/reply_links.dart';
import '../app/short_letters.dart';
import '../app/chat_mark.dart';
import '../app/chat_translation.dart';
import '../app/translate.dart';
import '../app/who_heard.dart' show whoHeardId;
import '../app/shared_items.dart';
import '../app/team_bundle.dart' show isOpenChannel;
import '../app/team_tracking.dart' show parseTeamPost;
import '../data/data.dart';
import '../radio/protocol/colour_photo.dart' show anyPhotoIdIn;
import '../radio/protocol/emergency_text.dart';
import '../radio/radio.dart';
import '../theme/core_palette.dart';
import 'area_messages_screen.dart' show areaRadiusLabel;
import 'chat_alerts.dart';
import 'chat_person_title.dart';
import 'corridor_send.dart';
import 'delivery_help.dart';
import 'emoji_picker.dart';
import 'emergency_label.dart';
import 'path_map_screen.dart' show MessagePathScreen;
import 'gif_picker.dart';
import 'gif_view.dart';
import 'hidden_posts_screen.dart';
import 'internet_post_bubble.dart';
import 'lookalike_note.dart';
import 'mention_strip.dart';
import 'message_actions.dart';
import 'message_box.dart';
import 'message_status_icon.dart';
import 'sentinel_screen.dart';
import 'team_tracking_screen.dart' show TeamPositionLine;
import 'manage_actions.dart';
import 'open_check_in_label.dart';
import 'passed_on_view.dart';
import 'places_screen.dart' show saveSharedPlace;
import 'place_line.dart';
import 'position_map_screen.dart';
import 'quick_messages_screen.dart';
import 'radios_screen.dart' show chatElsewhereProvider, continueElsewhere;
import 'route_screen.dart';
import 'scheduled_screen.dart';
import '../l10n/l10n.dart';
import '../widgets/chat_scroll.dart';
import '../widgets/chat_zoom.dart';
import '../widgets/fade_in.dart';
import '../widgets/linked_text.dart';
import '../widgets/notice.dart';
import '../widgets/swipe_to_reply.dart';
import 'chat_text_sheet.dart';
import 'link_preview_card.dart';
import 'who_heard_sheet.dart';
import 'translation_views.dart';
import 'mesh_photo_view.dart';
import 'photo_composer_screen.dart';
import 'route_note_strip.dart';
import 'sarneg/sarneg.dart';
import 'sarneg/sarneg_ui.dart';
import '../app/demo_mode.dart';

/// One direct or channel conversation with a box to reply.
class ConversationScreen extends ConsumerStatefulWidget {
  const ConversationScreen({
    required this.thread,
    required this.title,
    this.isChannel = false,
    this.onClose,
    super.key,
  });

  final String thread;
  final String title;
  final bool isChannel;

  /// Closes the chat when it sits beside the list. Null when it is a page of
  /// its own.
  final VoidCallback? onClose;

  /// How wide a chat gets at most.
  static const maxWidth = 920.0;

  /// Lets the next photo go without the wait after the last one.
  @visibleForTesting
  static void forgetLastPhoto() => _ConversationScreenState._lastPhoto = null;

  @override
  ConsumerState<ConversationScreen> createState() => _ConversationScreenState();
}

class _ConversationScreenState extends ConsumerState<ConversationScreen>
    with WidgetsBindingObserver {
  final _text = TextEditingController();
  final _box = FocusNode();
  bool _sending = false;

  /// What was in the box when Send was tapped while a message was still on
  /// its way to the radio. It goes out after that one.
  String? _next;

  /// Whether the chat can be seen. Beside the list it stays open under a
  /// page that covers it.
  bool _inSight = true;

  /// Whether the next channel posts are limited to the area around the
  /// radio (experimental; only when the option is on).
  bool _inArea = false;
  late final LimitedChats _limitedChats;
  late final OpenThread _openThread;
  late final SideChats _sideChats;
  late final MeshStore _store;

  /// The radio the draft in the box belongs to, once it has been loaded.
  String? _draftRadio;

  /// Which chat this is, as a slot can hold another channel later. Null for
  /// a channel that isn't on the radio.
  String? _chatId;

  /// Tells whether another radio was put in use since this chat opened.
  late final int _radioSwitches;
  Timer? _draftSave;
  late final StreamSubscription<DraftAddition> _draftAdded;

  /// Newest message id already marked read.
  int? _readUpTo;

  /// The first message that was new when the chat was opened, or when the app
  /// came back to the front with it open, and the last one there was then.
  ({int first, int last})? _new;
  bool _findNew = true;

  final _scroll = ChatScrollController();

  /// Whether the newest messages are out of sight.
  bool _farUp = false;

  /// Set when leaving the chat with messages marked unread.
  bool _keepUnread = false;

  /// The message being replied to, and who sent it.
  ({Message message, String name})? _replyTo;

  /// The newest message that was there already. What comes after it fades in.
  int? _oldNews;

  /// How many of the latest messages this chat loads. Grows by
  /// [threadPage] each time you scroll up to the oldest one loaded.
  int _shown = threadPage;

  /// The messages last shown, kept on screen while a longer page loads.
  List<Message> _lastMessages = const [];

  /// What replies on screen answer but isn't loaded, kept the same way.
  List<Message> _olderOriginals = const [];

  /// Whether the chat still has to go to the line above what's new.
  bool _toNewLine = false;
  bool _opening = true;

  /// The message to go to as soon as it is loaded.
  int? _goal;

  /// The message that stands out for a moment, after going to it.
  int? _marked;
  Timer? _unmark;

  /// Going back to a message loads no more than this many.
  static const _farthest = 2000;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _openThread = ref.read(openThreadProvider.notifier);
    _sideChats = ref.read(sideChatProvider.notifier);
    _radioSwitches = ref.read(radioSwitchesProvider);
    _limitedChats = ref.read(limitedChatsProvider.notifier);
    _store = ref.read(storeProvider);
    _text.addListener(_draftChanged);
    _scroll.addListener(() {
      if (!_scroll.hasClients) return;
      final farUp =
          _scroll.offset > 400 || (_scroll.leftBehind && _scroll.offset > 24);
      if (farUp != _farUp) setState(() => _farUp = farUp);
    });
    unawaited(_loadDraft());
    _draftAdded = ref.read(chatDraftsProvider).added.listen((draft) {
      if (draft.radioKey == _draftRadio && draft.thread == widget.thread) {
        _insert(draft.text);
      }
    });
    // After this frame: providers can't change while the tree builds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // There is only one chat open at a time.
      if (widget.onClose == null) _sideChats.close();
      if (_inSight) _openThread.open(widget.thread);
      _opened = _inSight;
    });
  }

  /// Whether [_openThread] has this chat.
  bool _opened = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.onClose == null) return;
    final inSight = TickerMode.valuesOf(context).enabled;
    if (inSight == _inSight) return;
    _inSight = inSight;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _opened == _inSight) return;
      _opened = _inSight;
      if (_opened) {
        _openThread.open(widget.thread);
        _findNew = true;
        unawaited(_markRead());
      } else {
        _openThread.close(widget.thread);
      }
    });
  }

  /// Leaves the chat: the page, or the place beside the list.
  void _leave() {
    if (widget.onClose case final close?) return close();
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // Providers can't change while the tree is being torn down.
    final openThread = _openThread, thread = widget.thread;
    final limitedChats = _limitedChats, wasLimited = _inArea;
    final opened = _opened;
    Future(() {
      if (opened) openThread.close(thread);
      if (wasLimited) limitedChats.setLimited(this, null);
    });
    unawaited(_draftAdded.cancel());
    // Only what isn't stored yet: the chat can be open elsewhere by now.
    if (_draftSave != null) _flushDraft();
    _unmark?.cancel();
    _text.dispose();
    _box.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Messages that arrived while the app was in the background are read
    // once it's back in front with this chat open.
    if (state == AppLifecycleState.resumed) {
      _findNew = true;
      _markRead();
    } else if (_draftSave != null) {
      // A notification can open this chat again before the timer runs.
      _flushDraft();
    }
  }

  Future<void> _loadDraft() async {
    final radioKey = ref.read(radioKeyProvider);
    // Under the cover no stored draft is shown, and none is written.
    if (radioKey == null || ref.read(coverModeProvider)) return;
    final draft = await _store.draft(radioKey, widget.thread);
    final id = await chatIdNow(_store, radioKey, widget.thread);
    final kept = await _keptChoices(radioKey, id);
    if (!mounted) return;
    _chatId = id;
    _draftRadio = radioKey;
    // Before the text shows, so it can't be sent without them.
    if (kept != null) {
      if (kept.inArea) _setInArea(true);
      if (kept.replyTo case final reply? when _replyTo == null) {
        setState(() => _replyTo = reply);
      }
    }
    _keepChoices();
    if (draft != null && _text.text.isEmpty) {
      _text.value = TextEditingValue(
        text: draft,
        selection: TextSelection.collapsed(offset: draft.length),
      );
    }
  }

  /// What was chosen here when the chat was last open, as far as it still
  /// holds: the slot can have another channel by now, and the message
  /// can be gone.
  Future<ChatChoices?> _keptChoices(String radioKey, String? id) async {
    final thread = widget.thread;
    final kept = _sideChats.choicesIn(radioKey, thread);
    if (kept == null) return null;
    if (kept.id != id) {
      _sideChats.forgetChoices(radioKey, thread);
      return null;
    }
    final reply = kept.replyTo;
    final there =
        reply != null && await _store.message(reply.message.id) != null;
    return (inArea: kept.inArea, replyTo: there ? reply : null, id: id);
  }

  /// The draft stays when the chat goes, so these have to as well.
  void _keepChoices() {
    final radioKey = _draftRadio;
    if (radioKey == null) return;
    _sideChats.keep(
      radioKey,
      widget.thread,
      inArea: _inArea,
      replyTo: _replyTo,
      id: _chatId,
    );
  }

  void _setReply(({Message message, String name})? reply) {
    if (!mounted) return;
    setState(() => _replyTo = reply);
    _keepChoices();
  }

  /// The reply to [answered] went out, or is set to. The chat can be gone by
  /// now, or be open anew.
  void _replied(int? answered) {
    if (mounted) return _setReply(null);
    final radioKey = _draftRadio, thread = widget.thread;
    if (radioKey == null || answered == null) return;
    final kept = _sideChats.choicesIn(radioKey, thread);
    if (kept?.replyTo?.message.id != answered) return;
    _sideChats.keep(
      radioKey,
      thread,
      inArea: kept!.inArea,
      replyTo: null,
      id: kept.id,
    );
  }

  /// Runs [work], which ends in something this chat does. Beside the list
  /// the chat stays until then.
  Future<void> _hold(Future<void> work) =>
      widget.onClose == null ? work : _sideChats.hold(work);

  /// Saves what's in the box shortly after typing stops.
  void _draftChanged() {
    if (_draftRadio == null) return;
    _draftSave?.cancel();
    _draftSave = Timer(const Duration(milliseconds: 600), _flushDraft);
  }

  void _flushDraft() {
    _draftSave?.cancel();
    _draftSave = null;
    final radioKey = _draftRadio;
    if (radioKey == null) return;
    unawaited(_store.saveDraft(radioKey, widget.thread, _text.text));
  }

  /// Puts [text] in the box, after anything already typed, to check
  /// before sending.
  void _insert(String text) {
    final current = _text.text.trimRight();
    final next = current.isEmpty ? text : '$current $text';
    _text.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }

  /// Opens the menu of the plus button and does what was picked.
  Future<void> _plus(List<Contact> contacts, AreaChoice? area) async {
    final choice = await showPlusMenu(
      context,
      offered: {
        PlusChoice.quick,
        PlusChoice.position,
        PlusChoice.contact,
        if (widget.isChannel && ref.read(connectionProvider) is Connected)
          PlusChoice.photo,
        PlusChoice.gif,
      },
      area: area,
    );
    if (!mounted || choice == null) return;
    final messenger = ScaffoldMessenger.of(context);
    if (choice == PlusChoice.quick) return _pickQuick();
    if (choice == PlusChoice.area) {
      return _inArea ? _setInArea(false) : _limitArea();
    }
    if (choice == PlusChoice.photo) {
      await _sendPhoto();
      return;
    }
    if (choice == PlusChoice.gif) {
      final gif = await pickGif(context, ref);
      if (gif != null && mounted) await _send(gif);
      return;
    }
    if (choice == PlusChoice.position) {
      LatLng? here;
      try {
        here = await ref
            .read(phonePositionProvider)()
            .timeout(const Duration(seconds: 15));
      } on Object {
        here = null;
      }
      final state = ref.read(connectionProvider);
      if (here == null && state is Connected) {
        final self = state.radio.self;
        if (self.latitude case final lat? when self.longitude != null) {
          here = LatLng(lat, self.longitude!);
        }
      }
      if (!mounted) return;
      if (here == null) {
        messenger.showSnackBar(
          SnackBar(content: Text(context.l10n.noPositionTurnOnLocationOr)),
        );
        return;
      }
      _insert(positionText(here));
      return;
    }
    final picked = await showDialog<Contact>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(context.l10n.shareAContact),
        children: [
          if (contacts.isEmpty)
            Padding(
              padding: EdgeInsets.all(16),
              child: Text(context.l10n.noContactsOnThisRadioYet),
            ),
          for (final c in contacts)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, c),
              child: Text(c.name),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    _insert(
      ContactLink(
        name: picked.name,
        publicKey: PublicKey.fromHex(picked.publicKey),
        type: NodeType.fromByte(picked.type),
      ).url,
    );
  }

  Future<void> _pickQuick() async {
    final pick = await showQuickMessagePicker(context);
    if (pick == null || !mounted) return;
    if (pick.edit) {
      _text.value = TextEditingValue(
        text: pick.text,
        selection: TextSelection.collapsed(offset: pick.text.length),
      );
    } else {
      await _send(pick.text);
    }
  }

  /// The circle to limit this post to, or null to send it normally: the
  /// option is off, not chosen here, the firmware can't, or the radio has no
  /// position.
  List<AreaCircle>? _areaFor(Connected state) {
    final settings = ref.read(areaMessagesProvider);
    if (!_inArea || !settings.on) return null;
    if (ref.read(areaSupportProvider).value != AreaSupport.supported) {
      return null;
    }
    return areaAround(state.radio.self, settings.radiusCode);
  }

  void _setInArea(bool on) {
    setState(() => _inArea = on);
    _limitedChats.setLimited(this, on ? widget.thread : null);
    _keepChoices();
  }

  /// Whether the next messages here are meant to be limited to an area.
  bool get _limited =>
      widget.isChannel && _inArea && ref.read(areaMessagesProvider).on;

  /// Takes the limit off and says so when it was chosen but the radio, back
  /// since, can't keep to it. Doing the same again then goes without it.
  bool _limitUnusable() {
    final state = ref.read(connectionProvider);
    if (!_limited || state is! Connected || _areaFor(state) != null) {
      return false;
    }
    _setInArea(false);
    showNotice(context, switch (ref.read(areaSupportProvider).value) {
      AreaSupport.supported => context.l10n.areaNeedsPosition,
      AreaSupport.unsupported => context.l10n.areaNotOnThisFirmware,
      _ => context.l10n.areaSupportUnknown,
    });
    return true;
  }

  /// Refuses what can't be limited to an area while the limit is on, and
  /// says how to take it off. Returns whether it did.
  bool _refusedByLimit() {
    if (_limitUnusable()) return true;
    if (!_limited) return false;
    showNotice(context, context.l10n.areaCantLimit);
    return true;
  }

  Future<void> _markRead() async {
    final radioKey = ref.read(radioKeyProvider);
    if (radioKey == null || _keepUnread || !_inSight) return;
    // On its way out: the same place is another chat on that radio.
    if (_radioSwitches != ref.read(radioSwitchesProvider)) return;
    if (!ref.read(foregroundCheckProvider)()) return;
    final notifier = ref.read(messageNotifierProvider);
    if (_findNew) {
      _findNew = false;
      final first = await _store.firstUnread(radioKey, widget.thread);
      final last = _readUpTo;
      final toLine = _opening && first != null && await opensAtNew(_store);
      _opening = false;
      if (first != null && last != null && mounted) {
        setState(() {
          _new = (first: first, last: last);
          _toNewLine = toLine;
        });
      }
      if (_keepUnread) return;
    }
    await readChat(_store, notifier, radioKey, widget.thread);
  }

  /// Goes to [original], which a reply answers, loading what is between.
  Future<void> _goToOriginal(Message original) async {
    if (!_lastMessages.any((m) => m.id == original.id)) {
      final needed = await _store.countSince(
        original.radioKey,
        original.thread,
        original.id,
      );
      if (!mounted) return;
      if (needed == 0 || needed > _farthest) {
        showNotice(
          context,
          needed == 0 ? context.l10n.cviewGone : context.l10n.cviewTooFar,
        );
        return;
      }
      while (_shown < needed) {
        _shown += threadPage;
      }
    }
    setState(() => _goal = original.id);
  }

  /// Scrolls to message [id], which is in the list now, and marks it.
  Future<void> _showGoal(int id) async {
    final there = await _scroll.goTo(
      id,
      at: 1 / 3,
      slide: !MediaQuery.disableAnimationsOf(context),
    );
    if (!mounted) return;
    if (!there) return showNotice(context, context.l10n.cviewGone);
    setState(() => _marked = id);
    _scroll.focusOn(id);
    _unmark?.cancel();
    _unmark = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _marked = null);
    });
  }

  /// Opens the chat at the line above what's new, on message [id]. Stays at
  /// the newest message when the line is in view from there, or when the
  /// person has scrolled already.
  void _showNewLine(int id) {
    if (!_scroll.hasClients || _scroll.offset > 1 || _scroll.isTopShown(id)) {
      return;
    }
    unawaited(_scroll.goTo(id, at: 1 / 6));
  }

  /// [typed] as it goes out: addressed to someone when it's a reply.
  String _outgoing(String typed) => switch (_replyTo) {
    final reply? when typed.isNotEmpty => replyText(reply.name, typed),
    _ => typed,
  };

  /// Sends what's in the box (as a reply, when one is chosen), or [quick]
  /// as it is, leaving the box alone. With no radio connected it's kept, to
  /// go out when that radio is back.
  Future<void> _send([String? quick]) => _hold(_sendAll(quick));

  Future<void> _sendAll(String? quick) async {
    if (_sending) return;
    await _sendNow(quick);
    while (mounted) {
      final next = _next;
      _next = null;
      // One that came back to the box goes first, when it is sent again.
      if (next == null || !_text.text.startsWith(next)) return;
      await _sendNow(null, typed: next);
    }
  }

  /// Takes the sent [typed] out of the box and leaves what was added since.
  void _takeFromBox(String typed) {
    final rest = _text.text.substring(typed.length).trimLeft();
    _text.value = TextEditingValue(
      text: rest,
      selection: TextSelection.collapsed(offset: rest.length),
    );
    _flushDraft();
  }

  /// Puts [typed] back in the box, before what was typed since, because it
  /// didn't go out. When the chat is closed by now it becomes the draft.
  Future<void> _putBack(
    String typed,
    ({Message message, String name})? reply,
  ) async {
    String before(String since) =>
        since.trim().isEmpty ? typed : '${typed.trimRight()} $since';
    if (mounted) {
      final text = before(_text.text);
      _text.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      if (_replyTo == null && reply != null) _setReply(reply);
      return;
    }
    final radioKey = _draftRadio;
    if (radioKey == null) return;
    final since = await _store.draft(radioKey, widget.thread) ?? '';
    await _store.saveDraft(radioKey, widget.thread, before(since));
  }

  Future<void> _sendNow(String? quick, {String? typed}) async {
    final box = typed ?? _text.text;
    final written = quick?.trim() ?? _outgoing(box.trim());
    final radioKey = ref.read(radioKeyProvider);
    if (written.isEmpty || radioKey == null || _sending) return;
    final state = ref.read(connectionProvider);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final reply = quick == null ? _replyTo : null;
    final replyTo = reply?.message.id;
    var gone = false;
    void tooLong() => messenger.showSnackBar(
      SnackBar(content: Text(l10n.thatMessageIsTooLongTo)),
    );
    void done() {
      gone = true;
      if (!mounted) return;
      if (quick != null && parseReaction(quick) != null) {
        return; // it shows on the message, which is in view
      }
      // Someone who sends wants to see it in the chat. What others write
      // never moves the view.
      unawaited(_scroll.goDown());
    }

    if (_limitUnusable()) return;
    final area = widget.isChannel && state is Connected
        ? _areaFor(state)
        : null;
    // What it costs to wait: the area limit would be lost, and nothing in
    // the chat would show that a reaction hasn't gone out.
    final canWait = area == null && parseReaction(written) == null;
    // Out of the box at once, so that the next message can be typed while
    // this one is on its way.
    if (quick == null) {
      _takeFromBox(box);
      _setReply(null);
    }
    setState(() => _sending = true);
    try {
      final text = await asSentIn(_store, radioKey, widget.thread, written);
      if (state is! Connected) {
        if (_limited) {
          // It would go out later without its limit.
          if (mounted) showNotice(context, l10n.connectToTheRadioFirst);
          return;
        }
        if (!await fitsOneMessage(
          _store,
          widget.thread,
          text,
          radioKey: ref.read(radioKeyProvider) ?? '',
          radioName: ref.read(radioNameProvider) ?? '',
        )) {
          return tooLong();
        }
        await _store.saveWaiting(
          radioKey,
          thread: widget.thread,
          body: text,
          replyTo: replyTo,
        );
      } else if (widget.isChannel) {
        await state.sync.sendChannel(
          int.parse(widget.thread.substring(2)),
          text,
          region: await sendRegionForThread(_store, radioKey, widget.thread),
          signed: (await ref.read(postSigningProvider.future)).all,
          area: area,
          waitIfGone: canWait,
          replyTo: replyTo,
        );
      } else {
        await state.sync.sendDirect(
          PublicKey.fromHex(widget.thread.substring(2)),
          text,
          waitIfGone: canWait,
          replyTo: replyTo,
        );
      }
      done();
    } on ArgumentError {
      tooLong();
    } on RadioRequestException catch (e) {
      // It's in the chat, waiting or with a way to send it again, so don't
      // leave a second copy in the box.
      done();
      if (e is RadioDisconnected && canWait) {
        if (e is RadioAway) {
          messenger.showSnackBar(SnackBar(content: Text(l10n.netWaitsForHome)));
        }
        return;
      }
      final cantLimit =
          area != null &&
          e is RadioRejected &&
          e.code == RadioErrorCode.unsupportedCommand;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            cantLimit
                ? l10n.areaNotOnThisFirmware
                : l10n.theRadioCouldNotSendIt2,
          ),
        ),
      );
    } finally {
      if (!gone && quick == null) await _putBack(box, reply);
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Translates [text] into the app's language on the phone, downloading
  /// models first if the person agrees.
  Future<void> _translate(String text) async {
    final translator = ref.read(translatorProvider);
    if (translator == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final to = Localizations.localeOf(context).languageCode;
    try {
      final from = await translator.detect(withFullLetters(text));
      var plan = await planTranslation(translator, from: from, to: to);
      if (!mounted) return;
      if (plan is NeedsModels) {
        final ok = await askForLanguages(context, plan.codes);
        if (!ok) return;
        messenger.showSnackBar(SnackBar(content: Text(l10n.translating)));
        for (final code in plan.codes) {
          if (!await translator.download(code)) throw StateError('download');
        }
        plan = const Ready();
      }
      switch (plan) {
        case AlreadyInLanguage():
          messenger.showSnackBar(
            SnackBar(content: Text(l10n.alreadyInLanguage)),
          );
        case Unsupported():
          messenger.showSnackBar(SnackBar(content: Text(l10n.cantTranslate)));
        case NeedsModels():
          break;
        case Ready():
          final result = await translateKeeping(
            translator,
            withFullLetters(text),
            from: from!,
            to: to,
          );
          if (!mounted) return;
          await showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text(
                l10n.translationTitle(from.toUpperCase(), to.toUpperCase()),
              ),
              content: SelectableText(result),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(l10n.close),
                ),
              ],
            ),
          );
      }
    } on Object {
      messenger.showSnackBar(SnackBar(content: Text(l10n.translationFailed)));
    }
  }

  /// When this app last sent a photo, to keep to one every 5 minutes.
  static DateTime? _lastPhoto;

  /// Lets the person pick a photo and see what it costs, and sends it on
  /// this channel if they agree.
  Future<void> _sendPhoto() async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    if (!widget.isChannel) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.photoChannelsOnly)));
      return;
    }
    if (_refusedByLimit()) return;
    final hold = _photoHold(widget.thread);
    if (hold() == PhotoStop.calling) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            _stopText(
              l10n,
              PhotoStop.calling,
              covered: ref.read(coverModeProvider),
            ),
          ),
        ),
      );
      return;
    }
    final last = _lastPhoto;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 5)) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.photoWait)));
      return;
    }
    if (ref.read(demoModeProvider)) {
      ref.read(demoRefusalsProvider.notifier).add();
      return;
    }
    final navigator = Navigator.of(context);
    final region = await sendRegionForThread(
      _store,
      ref.read(radioKeyProvider),
      widget.thread,
    );
    if (!mounted) return;
    final photo = await navigator.push(
      MaterialPageRoute<PhotoToSend>(
        builder: (_) => PhotoComposerScreen(inRegion: region != null),
      ),
    );
    if (!mounted) return;
    final ok = photo != null;
    final state = ref.read(connectionProvider);
    if (ok != true || !mounted || state is! Connected) return;
    if (_refusedByLimit()) return;
    if (hold() case final why?) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            _stopText(l10n, why, covered: ref.read(coverModeProvider)),
          ),
        ),
      );
      return;
    }
    _lastPhoto = DateTime.now();
    final app = ProviderScope.containerOf(context, listen: false);
    messenger.showSnackBar(SnackBar(content: Text(l10n.sendingPhoto)));
    try {
      final slot = int.parse(widget.thread.substring(2));
      final (:bytes, :colour, :recovery) = photo!;
      await (colour
          ? state.sync.sendColourPhoto(
              slot,
              bytes,
              recovery: recovery,
              region: region,
              hold: hold,
            )
          : state.sync.sendPhoto(slot, bytes, region: region, hold: hold));
    } on ArgumentError {
      // The channel is gone, so there is nothing to go on with.
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.theRadioCouldNotSendIt)),
      );
    } on Object catch (e) {
      // Over the covered app it would tell of the photo, or of a call for
      // help.
      if (app.read(coverModeProvider)) return;
      final why = e is PhotoStopped && e.why == PhotoStop.calling
          ? '${l10n.cphotoCalling} '
          : '';
      messenger.showSnackBar(
        SnackBar(content: Text('$why${l10n.cphotoStopped}')),
      );
    }
  }

  /// Under the cover it doesn't say that a call for help is going out.
  static String _stopText(
    AppLocalizations l10n,
    PhotoStop why, {
    required bool covered,
  }) => switch (why) {
    PhotoStop.calling when covered => l10n.theRadioCouldNotSendIt,
    PhotoStop.calling => l10n.cphotoCalling,
    PhotoStop.limited => l10n.areaCantLimit,
  };

  /// What stops a photo to [thread]. It can still be going out after this
  /// page is closed, so it doesn't lean on the page.
  PhotoHold _photoHold(String thread) {
    final app = ProviderScope.containerOf(context, listen: false);
    final chat = (radioKey: ref.read(radioKeyProvider) ?? '', thread: thread);
    return () {
      if ((app.read(safetyProvider).value?.sosActive ?? false) ||
          app
              .read(callingForHelpProvider)
              .isOn(app.read(safetyClockProvider)())) {
        return PhotoStop.calling;
      }
      return app.read(chatLimitedProvider(chat)) ? PhotoStop.limited : null;
    };
  }

  Future<void> _toggleCompression(bool on) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final radioKey = ref.read(radioKeyProvider);
    if (radioKey == null) return;
    await setCompressed(ref.read(storeProvider), radioKey, widget.thread, on);
    messenger.showSnackBar(
      SnackBar(
        content: Text(on ? l10n.compressionOnNote : l10n.compressionOffNote),
      ),
    );
  }

  /// Asks which chat, then sends [message] there.
  Future<void> _forward(Message message, String sender) async {
    final key = message.radioKey;
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    // Under the cover there is nobody to pick.
    final covered = ref.read(coverModeProvider);
    final channels = covered ? const <Channel>[] : await _store.channels(key);
    final contacts = covered ? const <Contact>[] : await _store.contacts(key);
    if (!mounted) return;
    final picked = await showModalBottomSheet<(String, String)>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(title: Text(context.l10n.forwardTo)),
            for (final c in channels)
              if (c.name.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.tag),
                  title: Text(c.name),
                  onTap: () =>
                      Navigator.pop(context, (Threads.channel(c.slot), c.name)),
                ),
            for (final c in contacts)
              if (c.type == NodeType.chat.value)
                ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: Text(c.name),
                  onTap: () => Navigator.pop(context, (
                    Threads.direct(c.publicKey),
                    c.name,
                  )),
                ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final (thread, title) = picked;
    if (thread == widget.thread && _refusedByLimit()) return;
    if (thread != widget.thread &&
        ref.read(chatLimitedProvider((radioKey: key, thread: thread)))) {
      // The limit chosen in that chat is still on, and can't be kept here.
      showNotice(context, l10n.areaCantLimit);
      return;
    }
    // A GIF is only one when nothing else is in the message.
    final text = gifIdIn(message.body) != null
        ? message.body
        : forwardText(
            sender,
            placeWrittenOut(message.body),
            bytes: thread.startsWith('c:')
                ? MeshSync.channelTextRoom(ref.read(radioNameProvider) ?? '')
                : maxDirectTextBytes,
          );
    final state = ref.read(connectionProvider);
    String said;
    try {
      if (state is Connected) {
        await sendToThread(state, _store, thread, text, waitIfGone: true);
        said = l10n.forwardedTo(title);
      } else {
        await _store.saveWaiting(
          key,
          thread: thread,
          body: await asSentIn(_store, key, thread, text),
        );
        said = l10n.goesOutWhenBack;
      }
    } on RadioAway {
      said = l10n.netWaitsForHome;
    } on RadioDisconnected {
      said = l10n.goesOutWhenBack;
    } on RadioRequestException {
      said = l10n.theRadioCouldNotSendIt;
    }
    messenger.showSnackBar(SnackBar(content: Text(said)));
  }

  /// Takes what's in the box and sets it to go out later.
  Future<void> _schedule() => _hold(_pickTime());

  Future<void> _pickTime() async {
    final text = _outgoing(_text.text.trim());
    final replyTo = _replyTo?.message.id;
    final radioKey = ref.read(radioKeyProvider);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    if (radioKey == null || radioKey.isEmpty) return;
    if (_refusedByLimit()) return;
    if (text.isEmpty) {
      messenger.showSnackBar(
        SnackBar(content: Text(context.l10n.typeTheMessageFirst)),
      );
      return;
    }
    if (!await fitsOneMessage(
      _store,
      widget.thread,
      text,
      radioKey: ref.read(radioKeyProvider) ?? '',
      radioName: ref.read(radioNameProvider) ?? '',
    )) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.thatMessageIsTooLongTo)),
      );
      return;
    }
    if (!mounted) return;
    final at = await pickSendTime(context, ref.read(safetyClockProvider)());
    if (at == null || !mounted) return;
    await ref
        .read(scheduledMessagesProvider.notifier)
        .add(
          radioKey: radioKey,
          thread: widget.thread,
          title: widget.title,
          text: text,
          at: at,
          replyTo: replyTo,
        );
    _clearBox();
    _replied(replyTo);
    messenger.showSnackBar(SnackBar(content: Text(l10n.scheduled)));
  }

  /// How a post's signature reads: who signed it, or a warning.
  String? _signerLabel(
    BuildContext context,
    Message message,
    List<Contact> contacts,
  ) {
    final signer = message.signer;
    if (signer == null) return null;
    if (message.signatureValid != true) return context.l10n.signatureBad;
    if (message.outgoing) return null;
    for (final c in contacts) {
      if (c.publicKey == signer) return context.l10n.signedBy(c.name);
    }
    return context.l10n.signedByKey(signer.substring(0, 8).toUpperCase());
  }

  void _clearBox() {
    _text.clear();
    _flushDraft();
  }

  /// The contact this direct chat is with, when the radio knows them.
  Contact? _contact(List<Contact> contacts) {
    if (widget.isChannel) return null;
    final key = widget.thread.substring(2);
    for (final c in contacts) {
      if (c.publicKey == key) return c;
    }
    return null;
  }

  /// The saved copy of [message], if it's bookmarked.
  Bookmark? _bookmarkOf(Message message, List<Bookmark> bookmarks) => bookmarks
      .where(
        (b) =>
            b.thread == message.thread &&
            b.sentAt == message.sentAt &&
            b.body == message.body,
      )
      .firstOrNull;

  Future<void> _react(String emoji, Message message) async {
    unawaited(noteEmojiUsed(_store, emoji));
    await _send(reactionText(emoji, message.body));
  }

  Future<void> _pickReaction(Message message) async {
    final emoji = await pickEmoji(context);
    if (emoji == null || !mounted) return;
    // It may have gone while the emoji were open, and a reaction can't wait.
    if (ref.read(connectionProvider) is! Connected) {
      return showNotice(context, context.l10n.connectToTheRadioFirst);
    }
    await _react(emoji, message);
  }

  /// Starts a reply to [message], which [sender] wrote.
  void _startReply(Message message, String sender) {
    _setReply((message: message, name: sender));
    _box.requestFocus();
  }

  /// Sends what is in the box, with a small buzz.
  Future<void> _sendBox() async {
    if (_text.text.trim().isEmpty) return;
    unawaited(HapticFeedback.lightImpact());
    if (_sending) {
      _next = _text.text;
      return;
    }
    await _send();
  }

  Future<void> _showActions(
    ChatItem item,
    String sender, {
    required bool retrying,
    required bool queued,
    required bool canWrite,
    Bookmark? bookmark,
    Contact? contact,
  }) async {
    final message = item.message;
    final connected = ref.read(connectionProvider) is Connected;
    final incoming = !message.outgoing;
    final channel = message.kind == MessageKind.channel;
    // Channel posts are blocked and reported by the name in front of them.
    final named = !channel || (message.senderName ?? '').trim().isNotEmpty;
    // An emergency message is shown as text, whatever else is in it.
    final isPhoto =
        anyPhotoIdIn(message.body) != null &&
        !EmergencyText.isOne(message.body);
    final isPicture = isPhoto || gifIdIn(message.body) != null;
    final packetId = incoming ? await whoHeardId(ref, message) : null;
    if (!mounted) return;
    final action = await showMessageActions(
      context,
      message: message,
      sender: sender,
      onReact: canWrite && connected ? (emoji) => _react(emoji, message) : null,
      onMoreReactions: () => _pickReaction(message),
      offered: {
        if (canWrite) MessageAction.reply,
        if (message.status == MessageStatus.held) MessageAction.sendNow,
        if (message.status == MessageStatus.failed && connected)
          MessageAction.sendAgain,
        if ((retrying || queued) && connected) MessageAction.stopTrying,
        if (!isPhoto) MessageAction.forward,
        if (!isPicture) ...[
          MessageAction.copy,
          bookmark == null
              ? MessageAction.bookmark
              : MessageAction.removeBookmark,
          if (ref.read(translatorProvider) != null) MessageAction.translate,
          MessageAction.readAloud,
        ],
        if (incoming) MessageAction.markUnread else MessageAction.details,
        if (channel) MessageAction.path,
        if (packetId != null) MessageAction.whoHeard,
        if (incoming && channel && !neverHidden(message.body))
          MessageAction.hideAsSpam,
        if (incoming && named) ...[MessageAction.report, MessageAction.block],
        MessageAction.delete,
      },
    );
    if (action == null || !mounted) return;
    switch (action) {
      case MessageAction.reply:
        _startReply(message, sender);
      case MessageAction.sendNow || MessageAction.sendAgain:
        await _sendAgain(message);
      case MessageAction.stopTrying:
        await _stopTrying(message);
      case MessageAction.copy:
        await Clipboard.setData(ClipboardData(text: message.body));
        if (mounted) showNotice(context, context.l10n.textCopied);
      case MessageAction.bookmark:
        await _store.saveBookmark(
          message,
          title: widget.title,
          author: message.outgoing ? null : sender,
        );
        if (mounted) showNotice(context, context.l10n.bookmarkSaved);
      case MessageAction.removeBookmark:
        await _store.removeBookmark(bookmark!.id);
      case MessageAction.forward:
        await _forward(message, sender);
      case MessageAction.translate:
        await _translate(message.body);
      case MessageAction.readAloud:
        await _readAloud(message, sender);
      case MessageAction.markUnread:
        _keepUnread = true;
        await _store.markUnread(
          message.radioKey,
          widget.thread,
          from: message.id,
        );
        if (mounted) _leave();
      case MessageAction.details:
        await _showDetails(
          message,
          retrying: retrying,
          queued: queued,
          contact: contact,
        );
      case MessageAction.whoHeard:
        await showWhoHeard(context, packetId!);
      case MessageAction.path:
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => MessagePathScreen(message: message, sender: sender),
          ),
        );
      case MessageAction.hideAsSpam:
        await _hideAsSpam(message);
      case MessageAction.report:
        await showSentinelReportSheet(
          context,
          sentinel: ref.read(sentinelProvider),
          nodeId: channel
              ? sentinelNameId(message.senderName ?? '')
              : message.thread.substring(2).toLowerCase(),
          nodeName: sender,
          messageExcerpt: message.body,
        );
      case MessageAction.block:
        await _block(message, sender);
      case MessageAction.delete:
        await _delete(item);
    }
  }

  /// How far a message of your own got.
  Future<void> _showDetails(
    Message message, {
    required bool retrying,
    required bool queued,
    Contact? contact,
  }) => showDeliveryHelp(
    context,
    ref,
    message,
    retrying: retrying,
    queued: queued,
    contact: contact,
    onSend: () => _sendAgain(message),
  );

  /// Sends a failed message again, or one that was held back.
  Future<void> _sendAgain(Message message) async {
    if (message.status == MessageStatus.held && !await _stillFor(message)) {
      return;
    }
    if (!mounted) return;
    final state = ref.read(connectionProvider);
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    final hold = _photoHold(message.thread);
    final app = ProviderScope.containerOf(context, listen: false);
    try {
      if (message.status != MessageStatus.held) {
        if (state is Connected) {
          await state.sync.resend(
            message.id,
            region: await sendRegionForThread(
              _store,
              message.radioKey,
              message.thread,
            ),
            hold: hold,
          );
        }
      } else if (state is Connected) {
        await sendStoredMessage(state.sync, _store, message.id);
      } else {
        await _store.waitAgain(message.id);
      }
    } on ArgumentError {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.thatMessageIsTooLongTo)),
      );
    } on PhotoStopped catch (e) {
      if (app.read(coverModeProvider)) return;
      messenger.showSnackBar(
        SnackBar(content: Text(_stopText(l10n, e.why, covered: false))),
      );
    } on StateError {
      // The photo or its channel is gone from here.
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.theRadioCouldNotSendIt)),
      );
    } on RadioAway {
      messenger.showSnackBar(SnackBar(content: Text(l10n.netWaitsForHome)));
    } on AreaLimitLost {
      messenger.showSnackBar(SnackBar(content: Text(l10n.areaResendLost)));
    } on RadioDisconnected {
      return; // waits in the chat for the radio to come back
    } on RadioRequestException {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.theRadioCouldNotSendIt)),
      );
    }
  }

  /// Whether the held [message] can go where its chat leads now. Another
  /// channel can have taken the place of the one it was written for, so the
  /// person is asked by name.
  Future<bool> _stillFor(Message message) async {
    if (message.kind != MessageKind.channel) return true;
    final channel = (await _store.channels(message.radioKey))
        .where((c) => Threads.channel(c.slot) == message.thread)
        .firstOrNull;
    if (!mounted) return false;
    final l10n = context.l10n;
    if (channel == null) {
      showNotice(context, l10n.bookmarksChatGone(widget.title));
      return false;
    }
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.heldSendTo(channel.name)),
        content: Text(message.body),
        scrollable: true,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.sendNow),
          ),
        ],
      ),
    );
    return sure == true;
  }

  Future<void> _stopTrying(Message message) async {
    final state = ref.read(connectionProvider);
    if (state is Connected) await state.sync.stopTrying(message.id);
  }

  Future<void> _readAloud(Message message, String sender) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = context.l10n;
    try {
      await ref
          .read(readingAloudProvider.notifier)
          .now(
            readAloudText(
              sender,
              spokenBody(message.body, l10n),
              mine: message.outgoing,
              l10n: l10n,
            ),
          );
    } on Object {
      messenger.showSnackBar(SnackBar(content: Text(l10n.cantReadAloud)));
    }
  }

  Future<void> _block(Message message, String sender) async {
    final blocking = ref.read(blockingProvider);
    final (block, unblock, who) = message.kind == MessageKind.channel
        ? (blocking.blockName, blocking.unblockName, message.senderName!)
        : (blocking.blockKey, blocking.unblockKey, message.thread.substring(2));
    await block(who);
    if (!mounted) return;
    showNotice(
      context,
      context.l10n.blocked2(sender),
      undo: () => unawaited(unblock(who)),
    );
  }

  Future<void> _hideAsSpam(Message message) async {
    final filters = ref.read(messageFiltersProvider);
    await filters.markSpam(message);
    if (!mounted) return;
    showNotice(
      context,
      context.l10n.hiddenAsSpam,
      undo: () async {
        final hidden = await _store.message(message.id);
        if (hidden != null) await filters.show(hidden);
      },
    );
  }

  /// Deletes a message from this phone, with the reactions shown on it.
  Future<void> _delete(ChatItem item) async {
    final message = item.message;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.deleteMessageTitle),
        content: Text(
          neverSent(message)
              ? context.l10n.deleteUnsentBody
              : context.l10n.deleteMessageBody,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.delete),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    if (_replyTo?.message.id == message.id) _setReply(null);
    // It may have started to go out while the question was open.
    await _stopTrying(message);
    final now = await _store.message(message.id);
    await _forgetInternetCopy(message);
    await _store.deleteMessages([message.id, ...item.reactionIds]);
    if (mounted && neverSent(message) && now != null && !neverSent(now)) {
      showNotice(context, context.l10n.deleteMessageBody);
    }
  }

  /// Forgets the copy of [message] that came over the internet. Left out
  /// while the message was there, it would show up in its place.
  Future<void> _forgetInternetCopy(Message message) async {
    if (!widget.isChannel) return;
    final slot = int.tryParse(message.thread.substring(2));
    final channels = await _store.watchChannels(message.radioKey).first;
    final secret = channels.where((c) => c.slot == slot).firstOrNull?.secret;
    if (secret == null) return;
    final channel = channelMark(secret);
    await notePostDeleted(
      _store,
      message.radioKey,
      channel: channel,
      sentAt: message.sentAt,
      body: message.body,
    );
    await forgetInternetPosts(
      _store,
      message.radioKey,
      which: (p) => p.channel == channel && p.isCopyOf(message),
    );
  }

  /// Who wrote a room post: the contact whose key starts with [prefix].
  static Contact? _member(String prefix, List<Contact> contacts) =>
      contacts.where((c) => c.publicKey.startsWith(prefix)).firstOrNull;

  /// A room post's writer, or their [prefix] for someone not in contacts.
  static String? _authorName(
    AppLocalizations l10n,
    String? prefix,
    List<Contact> contacts,
  ) => prefix == null
      ? null
      : _member(prefix, contacts)?.name ?? l10n.memberPrefix(prefix);

  /// Whether the limit to an area shows as on: chosen, and either usable or
  /// the radio is away, when nothing goes out and it stays chosen.
  bool _areaShownOn(RadioConnectionState connection) {
    if (!_inArea) return false;
    final settings = ref.watch(areaMessagesProvider);
    if (!settings.on) return false;
    if (connection is! Connected) return true;
    return ref.watch(areaSupportProvider).value == AreaSupport.supported &&
        areaAround(connection.radio.self, settings.radiusCode) != null;
  }

  /// Picks how far the next messages go, then turns the limit on.
  Future<void> _limitArea() => _hold(_pickArea());

  Future<void> _pickArea() async {
    final notifier = ref.read(areaMessagesProvider.notifier);
    final code = await pickCorridorSize(
      context,
      current: ref.read(areaMessagesProvider).radiusCode,
      unit: ref.read(distanceUnitProvider),
    );
    if (code == null || !mounted) return;
    await notifier.setRadius(code);
    if (mounted) _setInArea(true);
  }

  /// The limit to an area in the plus menu, when the experimental option is
  /// on and the radio's firmware can do it. It can't be changed, and says
  /// why, when the radio has no position.
  AreaChoice? _areaChoice(RadioConnectionState connection) {
    final settings = ref.watch(areaMessagesProvider);
    if (!widget.isChannel || !settings.on) return null;
    final l = context.l10n;
    final support = ref.watch(areaSupportProvider).value;
    final circle = connection is Connected
        ? areaAround(connection.radio.self, settings.radiusCode)
        : null;
    final on = _areaShownOn(connection);
    if (connection is Connected ? support != AreaSupport.supported : !on) {
      return null;
    }
    return (
      on: on,
      // With the radio away it can only be turned off, so the post can wait.
      canChange: on || circle != null,
      note: switch (circle) {
        _ when on => l.areaLimitOn(areaRadiusLabel(ref)),
        null => l.areaNeedsPosition,
        _ => l.corridorOff,
      },
    );
  }

  Future<void> _openDetails(Contact person) async {
    FocusScope.of(context).unfocus();
    await openChatPerson(context, ref, person.radioKey, person.publicKey);
  }

  /// Does what was picked in the title bar's menu.
  Future<void> _menu(
    ChatMenuChoice choice, {
    required String radioKey,
    required Contact? person,
    required Channel? channel,
    required String? mark,
    required bool compressed,
  }) async {
    switch (choice) {
      case ChatMenuChoice.details:
        if (person != null) await _openDetails(person);
      case ChatMenuChoice.route:
        if (person == null) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => RouteScreen(contact: person)),
        );
      case ChatMenuChoice.region:
        await showChannelRegionPicker(
          context,
          radioKey: radioKey,
          slot: int.parse(widget.thread.substring(2)),
        );
      case ChatMenuChoice.elsewhere:
        await continueElsewhere(
          context,
          ref,
          thread: widget.thread,
          takeText: () {
            final text = _text.text;
            _clearBox();
            return text;
          },
          putBack: _insert,
        );
      case ChatMenuChoice.schedule:
        await _schedule();
      case ChatMenuChoice.text:
        if (!hasTextChoices(ref, mark, _text.text)) {
          return _toggleCompression(!compressed);
        }
        await showChatTextSheet(
          context,
          ref,
          chat: (radioKey: radioKey, thread: widget.thread),
          mark: mark!,
          typed: _text.text,
        );
      case ChatMenuChoice.clear:
        final cleared = await clearChat(
          context,
          ref,
          radioKey: radioKey,
          thread: widget.thread,
          channel: channel,
        );
        if (cleared) _setReply(null);
    }
  }

  /// The row above the oldest message loaded. Being shown means you
  /// scrolled up to it, so the next page is loaded.
  Widget _loadOlder(List<Message> shownNow) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && shownNow.length >= _shown) {
        setState(() => _shown += threadPage);
      }
    });
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: CircularProgressIndicator(
          semanticsLabel: context.l10n.loadingOlderMessages,
        ),
      ),
    );
  }

  /// Tells [row], a [ChatItem] or an [InternetPost], from the others.
  static Object _rowId(Object row) => switch (row) {
    ChatItem(:final message) => message.id,
    InternetPost(:final gotAt, :final sentAt, :final sender, :final body) => (
      gotAt,
      sentAt,
      sender,
      body,
    ),
    _ => row,
  };

  /// The latest messages of the chat, as many as [_shown], or null while they
  /// load.
  List<Message>? _load(String radioKey) => ref
      .watch(
        threadProvider((
          radioKey: radioKey,
          thread: widget.thread,
          newest: _shown,
        )),
      )
      .value;

  /// Whether so much came in at once that what is being read isn't among
  /// the latest messages in [loaded] any more.
  bool _pushedOut(List<Message>? loaded) {
    if (loaded == null || loaded.length < _shown || _shown >= _farthest) {
      return false;
    }
    final reading = _scroll.rowsInView.whereType<int>().toSet();
    if (reading.isEmpty) return false;
    final oldest = loaded.first.id;
    return _lastMessages.any((m) => m.id < oldest && reading.contains(m.id));
  }

  void _afterFrame(VoidCallback act) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) act();
      });

  @override
  Widget build(BuildContext context) {
    final radioKey = ref.watch(radioKeyProvider);
    final chatScale = ref.watch(appearanceProvider.select((a) => a.chatScale));
    final connected = ref.watch(connectionProvider) is Connected;
    var loaded = radioKey == null ? null : _load(radioKey);
    // What is there stays until enough is loaded.
    while (_pushedOut(loaded)) {
      _shown += threadPage;
      loaded = _load(radioKey!);
    }
    final messages = radioKey == null
        ? const <Message>[]
        : _lastMessages = loaded ?? _lastMessages;
    // What comes into an empty chat is seen as it comes.
    if (loaded != null && loaded.isEmpty) _findNew = _opening = false;
    // A full page means there may be older messages still to load.
    final hasOlder = messages.length >= _shown;
    final retrying = ref.watch(retryingProvider).value ?? const <int>{};
    final queued = ref.watch(queuedProvider).value ?? const <int>{};
    final unreadSlots = ref.watch(unreadSlotsProvider).value ?? const <int>{};
    final allContacts = radioKey == null
        ? null
        : ref.watch(contactsProvider(radioKey)).value;
    final contacts = allContacts ?? const <Contact>[];
    final person = _contact(contacts);
    final alerts = radioKey == null
        ? ChatAlerts.all
        : ref.watch(chatAlertsProvider(radioKey)).value?[widget.thread] ??
              ChatAlerts.all;
    final bookmarks = radioKey == null
        ? const <Bookmark>[]
        : ref.watch(bookmarksProvider(radioKey)).value ?? const <Bookmark>[];
    // Everything on screen is read, including messages that land while the
    // chat is open.
    final newest = messages.isEmpty ? null : messages.last.id;
    if (newest != null && newest != _readUpTo) {
      _readUpTo = newest;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _markRead();
      });
    }
    // A direct thread keyed by prefix means the sender isn't a contact yet,
    // so there is no full key to write to, and a radio sends nothing to
    // someone removed from its contacts. With the radio away, what you write
    // waits for it.
    final canWrite =
        radioKey != null &&
        radioKey.isNotEmpty &&
        (widget.isChannel ||
            (widget.thread.length == 2 + 64 &&
                (person != null || allContacts == null)));
    final connection = ref.watch(connectionProvider);
    final myName = ref.watch(radioNameProvider);
    final selfName = myName ?? context.l10n.meLabel;
    String senderOf(Message m) {
      if (m.outgoing) return selfName;
      return _authorName(context.l10n, m.authorPrefix, contacts) ??
          (widget.isChannel
              ? m.senderName ?? context.l10n.someone
              : widget.title);
    }

    final blocked = ref.watch(blockListProvider).value ?? const BlockList();
    final directKey = widget.isChannel ? null : widget.thread.substring(2);
    final threadBlocked = directKey != null && blocked.keys.contains(directKey);
    final sentinel = ref.watch(sentinelProvider);
    bool allows(Message m) => !blocked.blocks(m) && !sentinel.hides(m);
    final allowed = [
      for (final m in messages)
        if (allows(m)) m,
    ];
    final shown = [
      for (final m in allowed)
        if (hiddenReason(m) == null) m,
    ];
    final picked = ref.watch(replyLinksProvider).value ?? const <int, int>{};
    final missing = missingOriginals(messages, picked);
    _olderOriginals = missing.isEmpty
        ? const []
        : ref.watch(olderOriginalsProvider(missing)).value ?? _olderOriginals;
    final items = chatItems(
      shown,
      senderOf: senderOf,
      picked: picked,
      older: {
        for (final m in _olderOriginals)
          if (m.thread == widget.thread &&
              m.radioKey == radioKey &&
              allows(m) &&
              hiddenReason(m) == null)
            m.id: m,
      },
    );
    // Where the line above what's new goes. With older messages still to
    // load, the first new one may be among those.
    final firstNew = switch (_new) {
      (:final first, :final last) => items.indexWhere(
        (i) =>
            !i.message.outgoing &&
            i.message.id >= first &&
            i.message.id <= last,
      ),
      null => -1,
    };
    final newId = firstNew > 0 || (firstNew == 0 && !hasOlder)
        ? items[firstNew].message.id
        : null;

    final compressed =
        ref
            .watch(compressedThreadsProvider(ref.watch(radioKeyProvider) ?? ''))
            .value
            ?.contains(widget.thread) ??
        false;
    final mark = radioKey == null
        ? null
        : ref.watch(
            chatMarkProvider((radioKey: radioKey, thread: widget.thread)),
          );
    final short = ref.watch(shortLettersProvider(mark));
    // Signed channel posts go out as written.
    final squeezed =
        compressed &&
        !(widget.isChannel &&
            ref.watch(postSigningProvider).value?.all == true);

    final channelSlot = widget.isChannel
        ? int.tryParse(widget.thread.substring(2))
        : null;

    // Posts that came over the internet go between the messages by the time
    // they came. They are only shown: nothing else here knows of them.
    final channel = channelSlot == null || radioKey == null
        ? null
        : ref
              .watch(channelsProvider(radioKey))
              .value
              ?.where((c) => c.slot == channelSlot)
              .firstOrNull;
    final secret = channel?.secret;
    final rows = withInternetPosts(
      items,
      secret == null
          ? const []
          : internetPostsToShow(
              ref.watch(filteredInternetPostsProvider(radioKey!)),
              messages,
              channel: channelMark(secret),
              blocked: blocked.names,
              hidesName: sentinel.hidesName,
            ),
      hasOlder: hasOlder,
    );
    _scroll.showRows([for (final row in rows) _rowId(row)]);
    final oldNews = loaded == null ? null : _oldNews ??= newest ?? 0;
    if (newest != null && oldNews != null && newest > oldNews) {
      _afterFrame(() => _oldNews = newest);
    }
    if (loaded != null) {
      if (_toNewLine && _new != null) {
        if (hasOlder &&
            messages.length < openAtNewReach &&
            _new!.first <= messages.first.id) {
          _afterFrame(() => setState(() => _shown += threadPage));
        } else {
          _toNewLine = false;
          if (firstNew >= 0) {
            final id = items[firstNew].message.id;
            _afterFrame(() => _showNewLine(id));
          }
        }
      }
      if (_goal case final goal?) {
        _goal = null;
        _afterFrame(() => unawaited(_showGoal(goal)));
      }
    }

    final area = _areaChoice(connection);

    return BackgroundLayer(
      scene: BackdropScene.chats,
      themeOnly: true,
      child: Scaffold(
        appBar: AppBar(
          centerTitle: false,
          leading: widget.onClose == null
              ? null
              : IconButton(
                  key: const ValueKey('chat-close'),
                  tooltip: context.l10n.uichCloseChat,
                  icon: const Icon(Icons.close),
                  onPressed: widget.onClose,
                ),
          title: widget.isChannel && radioKey != null && channelSlot != null
              ? ChannelRegionTitle(
                  title: widget.title,
                  radioKey: radioKey,
                  slot: channelSlot,
                  open: channel == null
                      ? null
                      : isOpenChannel(channel.name, channel.secret),
                )
              : ChatPersonTitle(
                  title: widget.title,
                  person: person,
                  onOpen: _openDetails,
                ),
          actions: [
            if (radioKey != null) ...[
              IconButton(
                key: const ValueKey('chat-alerts'),
                tooltip:
                    '${context.l10n.chatAlertsTitle}: '
                    '${chatAlertsLabel(context.l10n, alerts)}',
                icon: Icon(chatAlertsIcon(alerts)),
                onPressed: () => pickChatAlerts(
                  context,
                  _store,
                  radioKey: radioKey,
                  thread: widget.thread,
                ),
              ),
              ChatMenuButton(
                labels: {
                  if (person != null) ...{
                    ChatMenuChoice.details: context.l10n.uichDetails,
                    ChatMenuChoice.route: context.l10n.routeButton,
                  },
                  if (channelSlot != null)
                    ChatMenuChoice.region: context.l10n.rgnPickerTitle,
                  if (ref
                      .watch(chatElsewhereProvider(widget.thread))
                      .isNotEmpty)
                    ChatMenuChoice.elsewhere: context.l10n.mradioContinue,
                  ChatMenuChoice.schedule: context.l10n.scheduleMessage,
                  ChatMenuChoice.text: hasTextChoices(ref, mark, '')
                      ? context.l10n.clangChatText
                      : compressed
                      ? context.l10n.compressionOn
                      : context.l10n.compressionOff,
                  ChatMenuChoice.clear: context.l10n.clearChat,
                },
                on: {if (compressed || short) ChatMenuChoice.text},
                onSelected: (choice) => _menu(
                  choice,
                  radioKey: radioKey,
                  person: person,
                  channel: channel,
                  mark: mark,
                  compressed: compressed,
                ),
              ),
            ],
          ],
        ),
        body: _Capped(
          child: Column(
            children: [
              if (threadBlocked)
                MaterialBanner(
                  content: Text(
                    context.l10n.youBlockedTheirMessagesAreHidden(widget.title),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () =>
                          ref.read(blockingProvider).unblockKey(directKey),
                      child: Text(context.l10n.unblock),
                    ),
                  ],
                ),
              if (radioKey != null && directKey != null)
                LookalikeNote(radioKey: radioKey, publicKey: directKey),
              if (radioKey != null && shown.length < allowed.length)
                TextButton.icon(
                  key: const ValueKey('hidden-here'),
                  icon: const Icon(Icons.visibility_off_outlined, size: 18),
                  label: Text(
                    context.l10n.hiddenHere(allowed.length - shown.length),
                  ),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => HiddenPostsScreen(
                        radioKey: radioKey,
                        thread: widget.thread,
                      ),
                    ),
                  ),
                ),
              if (radioKey != null &&
                  directKey != null &&
                  person?.type != NodeType.room.value)
                AddEachOtherNote(
                  radioKey: radioKey,
                  publicKey: directKey,
                  name: widget.title,
                  heard: messages.any((m) => !m.outgoing),
                ),
              Expanded(
                child: rows.isEmpty && !hasOlder
                    ? Center(child: Text(context.l10n.noMessagesYet))
                    : _WithWayDown(
                        show: _farUp,
                        onDown: _scroll.goDown,
                        child: ChatZoom(
                          child: ListView.builder(
                            controller: _scroll,
                            reverse: true,
                            padding: const EdgeInsets.all(12),
                            itemCount: rows.length + (hasOlder ? 1 : 0),
                            itemBuilder: (context, i) {
                              if (i == rows.length) return _loadOlder(messages);
                              final scaled = MediaQuery.of(context).copyWith(
                                textScaler: TextScaler.linear(
                                  MediaQuery.textScalerOf(context).scale(1) *
                                      chatScale,
                                ),
                              );
                              final row = rows[rows.length - 1 - i];
                              if (row is InternetPost) {
                                return ChatSpot(
                                  controller: _scroll,
                                  row: _rowId(row),
                                  child: MediaQuery(
                                    data: scaled,
                                    child: InternetPostBubble(
                                      post: row,
                                      radioKey: radioKey!,
                                    ),
                                  ),
                                );
                              }
                              final item = row as ChatItem;
                              final message = item.message;
                              final replyTo = item.replyTo;
                              final bookmark = _bookmarkOf(message, bookmarks);
                              final place = rows.length - 1 - i;
                              // The line above what's new also starts a new run.
                              bool runsInto(int upper) =>
                                  upper >= 0 &&
                                  upper + 1 < rows.length &&
                                  switch ((rows[upper], rows[upper + 1])) {
                                    (final ChatItem a, final ChatItem b) =>
                                      b.message.id != newId &&
                                          sameRun(a.message, b.message),
                                    _ => false,
                                  };
                              final bubble = MediaQuery(
                                data: scaled,
                                child: _Bubble(
                                  message: message,
                                  goesOn: runsInto(place - 1),
                                  hasMore: runsInto(place),
                                  onReply: canWrite
                                      ? () => _startReply(
                                          message,
                                          senderOf(message),
                                        )
                                      : null,
                                  flagged: sentinel.banForMessage(message),
                                  body: item.replyText ?? message.body,
                                  showSender: widget.isChannel,
                                  author: _authorName(
                                    context.l10n,
                                    message.authorPrefix,
                                    contacts,
                                  ),
                                  signedBy: _signerLabel(
                                    context,
                                    message,
                                    contacts,
                                  ),
                                  replyTo: replyTo == null
                                      ? null
                                      : (
                                          name: senderOf(replyTo),
                                          body: replyTo.body,
                                        ),
                                  onQuoteTap: replyTo == null
                                      ? null
                                      : () => _goToOriginal(replyTo),
                                  reactions: item.reactions,
                                  bookmarked: bookmark != null,
                                  mentionsMe:
                                      !message.outgoing &&
                                      mentions(message.body, myName),
                                  onShowPosition: switch (sharedPosition(
                                    message.body,
                                  )) {
                                    final p? =>
                                      () => Navigator.of(context).push(
                                        MaterialPageRoute<void>(
                                          builder: (_) => PositionMapScreen(
                                            position: p,
                                            label: sharedPlaceLabel(
                                              message.body,
                                              senderOf(message),
                                            ),
                                          ),
                                        ),
                                      ),
                                    null => null,
                                  },
                                  onSavePosition: switch (sharedPosition(
                                    message.body,
                                  )) {
                                    final p? => () => saveSharedPlace(
                                      context,
                                      p,
                                      name: sharedPlaceName(
                                        message.body,
                                        senderOf(message),
                                      ),
                                    ),
                                    null => null,
                                  },
                                  link: message.outgoing
                                      ? null
                                      : sharedLink(message.body),
                                  onAddLink: (link) =>
                                      addLink(context, ref, link),
                                  retrying: retrying.contains(message.id),
                                  queued: queued.contains(message.id),
                                  unreadSlot: waitsForSlot(
                                    unreadSlots,
                                    message.thread,
                                    message.body,
                                  ),
                                  onDetails: () => _showDetails(
                                    message,
                                    retrying: retrying.contains(message.id),
                                    queued: queued.contains(message.id),
                                    contact: _contact(contacts),
                                  ),
                                  onReact: canWrite && connected && !_sending
                                      ? (emoji) => _react(emoji, message)
                                      : null,
                                  onLongPress: () => _showActions(
                                    item,
                                    senderOf(message),
                                    retrying: retrying.contains(message.id),
                                    queued: queued.contains(message.id),
                                    canWrite: canWrite,
                                    bookmark: bookmark,
                                    contact: _contact(contacts),
                                  ),
                                ),
                              );
                              return ChatSpot(
                                controller: _scroll,
                                row: message.id,
                                marked: message.id == _marked,
                                child: FadeIn(
                                  id: message.id,
                                  fresh:
                                      oldNews != null && message.id > oldNews,
                                  child: message.id != newId
                                      ? bubble
                                      : Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [const _NewLine(), bubble],
                                        ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
              ),
              if (widget.isChannel ||
                  _contact(contacts)?.type == NodeType.room.value)
                MentionStrip(
                  controller: _text,
                  recent: () => [
                    for (final m in shown.reversed)
                      if (!m.outgoing)
                        ?switch (m.authorPrefix) {
                          final prefix? => _member(prefix, contacts)?.name,
                          null => m.senderName,
                        },
                  ],
                  others: () => [
                    for (final c in contacts)
                      if (c.type == NodeType.chat.value) c.name,
                  ],
                ),
              LanguageOffer(mark: mark),
              if (canWrite)
                TranslateStrip(
                  controller: _text,
                  mark: mark,
                  fits: (text) => fitsOneMessage(
                    _store,
                    widget.thread,
                    _outgoing(text),
                    radioKey: radioKey,
                    radioName: ref.read(radioNameProvider) ?? '',
                  ),
                ),
              if (person != null && canWrite && !widget.isChannel)
                RouteNoteStrip(contact: person, controller: _text),
              if (_replyTo case final reply? when canWrite)
                _ReplyBanner(
                  name: reply.name,
                  body: previewText(reply.message.body),
                  onCancel: () => _setReply(null),
                ),
              if (widget.isChannel && _areaShownOn(connection))
                CorridorBanner(
                  radius: areaRadiusLabel(ref),
                  onRemove: () => _setInArea(false),
                ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                  child: Row(
                    children: [
                      IconButton(
                        key: const ValueKey('chat-plus'),
                        tooltip: context.l10n.uichPlus,
                        onPressed: canWrite && !_sending
                            ? () => _plus(contacts, area)
                            : null,
                        icon: const Icon(Icons.add),
                      ),
                      SarnegComposeButton(controller: _text, enabled: canWrite),
                      Expanded(
                        child: MessageBox(
                          controller: _text,
                          focusNode: _box,
                          outgoing: (typed) => short
                              ? withShortLetters(_outgoing(typed))
                              : _outgoing(typed),
                          onSend: _sendBox,
                          enabled: canWrite,
                          isChannel: widget.isChannel,
                          squeezed: squeezed,
                          inArea: _areaShownOn(connection),
                          contact: _contact(contacts),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _SendButton(
                        controller: _text,
                        onSend: canWrite ? _sendBox : null,
                        onSchedule: _schedule,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Keeps a chat from getting so wide that the two sides lose each other.
class _Capped extends StatelessWidget {
  const _Capped({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: ConversationScreen.maxWidth),
      child: child,
    ),
  );
}

/// Sends what is in the box, and holding it schedules that. Off while the
/// box is empty.
class _SendButton extends StatelessWidget {
  const _SendButton({
    required this.controller,
    required this.onSend,
    required this.onSchedule,
  });

  final TextEditingController controller;
  final VoidCallback? onSend;
  final VoidCallback onSchedule;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller,
    builder: (context, value, _) {
      final ready = onSend != null && value.text.trim().isNotEmpty;
      return Semantics(
        onLongPressHint: ready ? context.l10n.scheduleMessage : null,
        // Holding is for the schedule, so the name shows for a mouse only.
        child: Tooltip(
          message: context.l10n.send,
          triggerMode: TooltipTriggerMode.manual,
          child: IconButton.filled(
            onPressed: ready ? onSend : null,
            onLongPress: ready ? onSchedule : null,
            icon: const Icon(Icons.send),
          ),
        ),
      );
    },
  );
}

/// The red of your own bubble when its message wasn't sent. The page's text
/// reads on it in every theme.
Color failedBubble(CorePalette p) =>
    Color.alphaBlend(p.alert.withValues(alpha: 0.24), p.page);

class _Bubble extends StatefulWidget {
  const _Bubble({
    required this.message,
    this.goesOn = false,
    this.hasMore = false,
    this.onReply,
    this.signedBy,
    this.flagged,
    required this.body,
    required this.showSender,
    this.retrying = false,
    this.queued = false,
    this.unreadSlot = false,
    this.onLongPress,
    this.onDetails,
    this.onReact,
    this.author,
    this.replyTo,
    this.onQuoteTap,
    this.reactions = const [],
    this.bookmarked = false,
    this.mentionsMe = false,
    this.onShowPosition,
    this.onSavePosition,
    this.link,
    this.onAddLink,
  });

  final bool bookmarked;

  /// Whether this mentions you; such messages stand out.
  final bool mentionsMe;

  /// Opens the position this message shares; null when it shares none.
  final VoidCallback? onShowPosition;

  /// Keeps the position this message shares as a waypoint.
  final VoidCallback? onSavePosition;

  /// A contact or channel this message shares, and how to add it.
  final MeshLink? link;
  final void Function(MeshLink link)? onAddLink;

  final Message message;

  /// "✓ Name" for a signed post, or a warning when it doesn't check out.
  final String? signedBy;

  /// The text shown: a reply's leading mention is left off.
  final String body;
  final bool showSender;

  /// The moderators' ban on the sender, shown as a label (advisory).
  final SentinelBan? flagged;
  final bool retrying;

  /// Whether it waits for those before it.
  final bool queued;

  /// Whether the radio hasn't said yet which channel is in its slot.
  final bool unreadSlot;
  final VoidCallback? onLongPress;

  /// Shows how far your own message got.
  final VoidCallback? onDetails;

  /// Adds the same reaction; null when sending isn't possible.
  final void Function(String emoji)? onReact;

  /// The message this one replies to.
  final ({String name, String body})? replyTo;

  /// Goes to that message.
  final VoidCallback? onQuoteTap;
  final List<ReactionCount> reactions;

  /// Room posts: who wrote it.
  final String? author;

  /// Whether it follows another message of the same run, and whether one
  /// more of that run follows it.
  final bool goesOn, hasMore;

  /// Starts a reply to it; null when nothing can be written here.
  final VoidCallback? onReply;

  @override
  State<_Bubble> createState() => _BubbleState();
}

class _BubbleState extends State<_Bubble> {
  /// Whether a mouse is over the row, and whether the keyboard is on it.
  bool _mouse = false, _keyboard = false;

  @override
  Widget build(BuildContext context) {
    final _Bubble(
      :message,
      :signedBy,
      :flagged,
      :body,
      :showSender,
      :retrying,
      :queued,
      :unreadSlot,
      :onLongPress,
      :onDetails,
      :onReact,
      :author,
      :replyTo,
      :onQuoteTap,
      :reactions,
      :bookmarked,
      :mentionsMe,
      :onShowPosition,
      :onSavePosition,
      :link,
      :onAddLink,
      :goesOn,
      :hasMore,
      :onReply,
    ) = widget;
    final failed = message.outgoing && message.status == MessageStatus.failed;
    final scheme = Theme.of(context).colorScheme;
    final mine = message.outgoing;
    final shownName = mine
        ? null
        : author ?? (showSender ? message.senderName : null);
    final at = DateTime.fromMillisecondsSinceEpoch(message.sentAt * 1000);
    final today = DateTime.now();
    final time = [
      if (at.year != today.year)
        MaterialLocalizations.of(context).formatShortDate(at)
      else if (!DateUtils.isSameDay(at, today))
        MaterialLocalizations.of(context).formatShortMonthDay(at),
      TimeOfDay.fromDateTime(at).format(context),
    ].join(' ');

    final details = [
      time,
      if (message.region case final region?)
        '📍 ${region == unknownRegionMark ? context.l10n.rgnRegional : region}',
      ?signedBy,
      if (!mine) ?_arrivedVia(context.l10n, message.pathLength),
      if (mine && retrying) context.l10n.tryNumber(message.attempts),
      if (mine && queued) context.l10n.msndWaitsTurn,
      if (mine && unreadSlot && message.status == MessageStatus.waiting)
        context.l10n.msndWaitsChannel,
      if (message.status == MessageStatus.failed ||
          message.status == MessageStatus.held)
        context.l10n.holdForDetails,
    ].join(' · ');

    const big = Radius.circular(18), small = Radius.circular(6);
    final top = goesOn ? small : big, bottom = hasMore ? small : big;
    final box = Semantics(
      // Said for each message, though a run shows it once.
      label: goesOn ? shownName : null,
      onLongPressHint: onLongPress == null ? null : context.l10n.showOptions,
      customSemanticsActions: {
        CustomSemanticsAction(label: context.l10n.reply): ?onReply,
      },
      child: FocusableActionDetector(
        enabled: onLongPress != null,
        includeFocusSemantics: false,
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => onLongPress?.call(),
          ),
        },
        onShowFocusHighlight: (on) => setState(() => _keyboard = on),
        child: GestureDetector(
          onLongPress: onLongPress,
          onSecondaryTap: onLongPress,
          child: Container(
            margin: EdgeInsets.only(
              top: goesOn ? 1 : 4,
              bottom: hasMore ? 1 : 4,
            ),
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            decoration: BoxDecoration(
              color: failed
                  ? failedBubble(CorePalette.of(context))
                  : mine
                  ? CorePalette.of(context).mine
                  : mentionsMe
                  ? scheme.tertiaryContainer
                  : scheme.surfaceContainerHigh,
              borderRadius: mine
                  ? BorderRadiusDirectional.only(
                      topStart: big,
                      bottomStart: big,
                      topEnd: top,
                      bottomEnd: bottom,
                    )
                  : BorderRadiusDirectional.only(
                      topStart: top,
                      bottomStart: bottom,
                      topEnd: big,
                      bottomEnd: big,
                    ),
              border: failed
                  ? Border.all(color: scheme.error, width: 2)
                  : mentionsMe
                  ? Border.all(color: scheme.tertiary, width: 2)
                  : null,
            ),
            // Outside, so the bubble keeps its size.
            foregroundDecoration: _keyboard
                ? BoxDecoration(
                    border: Border.all(color: scheme.primary, width: 3),
                    borderRadius: BorderRadius.circular(6),
                  )
                : null,
            child: _BubbleColours(
              // A message that failed is red, with the page's own text.
              own: mine && !failed,
              child: Builder(
                builder: (context) {
                  final scheme = Theme.of(context).colorScheme;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (flagged case final ban?)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: SentinelFlag(ban),
                        ),
                      if (mentionsMe)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.alternate_email,
                              size: 14,
                              color: scheme.onTertiaryContainer,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              context.l10n.mentionsYou,
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(color: scheme.onTertiaryContainer),
                            ),
                          ],
                        ),
                      if (shownName case final name? when !goesOn)
                        Text(
                          name,
                          style: TextStyle(
                            color: scheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      if (replyTo case final quoted?)
                        _Quote(
                          name: quoted.name,
                          body: previewText(quoted.body),
                          onTap: onQuoteTap,
                        ),
                      DefaultTextStyle.merge(
                        style: const TextStyle(fontSize: 16),
                        child: _BubbleBody(message: message, body: body),
                      ),
                      EmergencyLabel(message.body, mine: mine),
                      TranslationUnder(message: message),
                      if (!mine) OpenCheckInLabel(body),
                      if (isSarnegMessage(body))
                        SarnegDecodeLine(
                          text: body,
                          at: DateTime.fromMillisecondsSinceEpoch(
                            message.sentAt * 1000,
                          ),
                        ),
                      const SizedBox(height: 2),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Wraps rather than overflowing a narrow bubble.
                          Flexible(
                            child: Text(
                              details,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                          if (mine) ...[
                            const SizedBox(width: 4),
                            MessageStatusIcon(message.status, queued: queued),
                          ],
                          if (bookmarked) ...[
                            const SizedBox(width: 4),
                            Icon(
                              Icons.bookmark,
                              size: 14,
                              semanticLabel: context.l10n.bookmarked,
                            ),
                          ],
                        ],
                      ),
                      if (onDetails case final details?)
                        PassedOnSign(message: message, onTap: details),
                      if (firstWebLink(body) case final url?)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: LinkPreviewCard(url: url),
                        ),
                      if (onShowPosition != null || link != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              if (onShowPosition case final show?)
                                ActionChip(
                                  avatar: const Icon(
                                    Icons.map_outlined,
                                    size: 18,
                                  ),
                                  label: Text(context.l10n.showOnMap),
                                  onPressed: show,
                                ),
                              if (onSavePosition case final keep?)
                                ActionChip(
                                  avatar: const Icon(
                                    Icons.add_location_alt_outlined,
                                    size: 18,
                                  ),
                                  label: Text(
                                    context.l10n.placesSaveAsWaypoint,
                                  ),
                                  onPressed: keep,
                                ),
                              if (link case final link?)
                                ActionChip(
                                  avatar: Icon(
                                    link is ChannelLink
                                        ? Icons.tag
                                        : Icons.person_add_alt,
                                    size: 18,
                                  ),
                                  label: Text(switch (link) {
                                    ChannelLink(:final name) =>
                                      context.l10n.joinName(name),
                                    ContactLink(:final name) =>
                                      context.l10n.addName(name),
                                    AdvertLink() => context.l10n.addContact,
                                  }),
                                  onPressed: onAddLink == null
                                      ? null
                                      : () => onAddLink(link),
                                ),
                            ],
                          ),
                        ),
                      if (reactions.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: [
                              for (final r in reactions)
                                _ReactionChip(
                                  reaction: r,
                                  onTap: r.mine || onReact == null
                                      ? null
                                      : () => onReact(r.emoji),
                                ),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    return MouseRegion(
      opaque: false,
      hitTestBehavior: HitTestBehavior.translucent,
      onEnter: (_) => setState(() => _mouse = true),
      onExit: (_) => setState(() => _mouse = false),
      child: LayoutBuilder(
        builder: (context, row) {
          final bubble = Flexible(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: row.maxWidth * 0.84),
              child: SwipeToReply(onReply: onReply, child: box),
            ),
          );
          // In the room the bubble leaves, so nothing moves.
          final reply = _mouse && onReply != null
              ? ExcludeSemantics(
                  child: ExcludeFocus(
                    child: IconButton(
                      key: const ValueKey('hover-reply'),
                      tooltip: context.l10n.reply,
                      icon: const Icon(Icons.reply),
                      onPressed: onReply,
                    ),
                  ),
                )
              : null;
          return Row(
            mainAxisAlignment: mine
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            children: mine ? [?reply, bubble] : [bubble, ?reply],
          );
        },
      ),
    );
  }

  /// "arrived via direct / 1 hop / N hops" for a received message.
  static String? _arrivedVia(AppLocalizations l10n, int? pathLength) {
    if (pathLength == null) return null;
    final hops = pathLength == 0xFF ? 0 : pathLength & 0x3F;
    return l10n.arrivedVia(hops);
  }
}

/// What a message says: text, a picture, a place or a position.
class _BubbleBody extends StatelessWidget {
  const _BubbleBody({required this.message, required this.body});

  final Message message;

  /// The text shown: a reply's leading mention is left off.
  final String body;

  @override
  Widget build(BuildContext context) {
    if (EmergencyText.isOne(message.body)) return LinkedText(body);
    if (anyPhotoIdIn(body) != null) {
      return MeshPhotoView(
        caption: body,
        thread: message.thread,
        storedAt: message.storedAt,
      );
    }
    if (gifIdIn(body) case final id?) return GifView(id: id);
    if (helpInPlace(body) case final whole?) return LinkedText(whole);
    if (parseTeamPost(body) != null) return TeamPositionLine(body: body);
    if (parsePlacePost(body) case final place?) return PlaceLine(place);
    return LinkedText(body);
  }
}

/// The line above the first message that was new when the chat was opened.
class _NewLine extends StatelessWidget {
  const _NewLine();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final line = Expanded(child: Divider(color: theme.colorScheme.primary));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: LayoutBuilder(
        builder: (context, box) => Row(
          children: [
            line,
            Container(
              constraints: BoxConstraints(maxWidth: box.maxWidth * 0.8),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                context.l10n.newMessagesHere,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
            line,
          ],
        ),
      ),
    );
  }
}

/// [child] with a button in its corner back to the newest message, while
/// [show] says so.
class _WithWayDown extends StatelessWidget {
  const _WithWayDown({
    required this.show,
    required this.onDown,
    required this.child,
  });

  final bool show;
  final VoidCallback onDown;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(child: child),
      if (show)
        PositionedDirectional(
          end: 12,
          bottom: 8,
          child: FloatingActionButton.small(
            heroTag: null,
            tooltip: context.l10n.toNewestMessage,
            onPressed: onDown,
            child: const Icon(Icons.keyboard_arrow_down),
          ),
        ),
    ],
  );
}

/// Inside your own bubble, every colour is worked out from the bubble's,
/// which can be light on a dark theme.
class _BubbleColours extends StatelessWidget {
  const _BubbleColours({required this.own, required this.child});

  final bool own;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!own) return child;
    final p = CorePalette.of(context);
    final theme = Theme.of(context);
    Color step(double t) => Color.lerp(p.mine, p.onMine, t)!;
    return Theme(
      data: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(
          surface: p.mine,
          onSurface: p.onMine,
          onSurfaceVariant: step(0.8),
          surfaceContainerLowest: p.mine,
          surfaceContainerLow: step(0.04),
          surfaceContainer: step(0.06),
          surfaceContainerHigh: step(0.08),
          surfaceContainerHighest: step(0.1),
          primary: p.onMine,
          onPrimary: p.mine,
          secondaryContainer: step(0.14),
          onSecondaryContainer: p.onMine,
          outline: step(0.6),
          outlineVariant: step(0.3),
          error: contrastBetween(p.alert, p.mine) >= 4.5
              ? p.alert
              : readableOn(p.mine) == Colors.black
              ? const Color(0xFFA3000C)
              : const Color(0xFFFFD5CF),
        ),
        textTheme: theme.textTheme.apply(
          bodyColor: p.onMine,
          displayColor: p.onMine,
        ),
      ),
      child: IconTheme.merge(
        data: IconThemeData(color: p.onMine),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: p.onMine),
          child: child,
        ),
      ),
    );
  }
}

/// The message a reply answers, shown small above the reply. A tap goes to
/// it.
class _Quote extends StatelessWidget {
  const _Quote({required this.name, required this.body, this.onTap});

  final String name;
  final String body;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      container: true,
      button: onTap != null,
      onTap: onTap,
      onTapHint: onTap == null ? null : context.l10n.cviewQuoteHint,
      label: context.l10n.inReplyTo(name, body),
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          margin: const EdgeInsets.only(bottom: 4),
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: scheme.primary, width: 3)),
            color: scheme.surface.withValues(alpha: 0.5),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.reply, size: 14, color: scheme.primary),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      name,
                      style: Theme.of(context).textTheme.labelMedium
                          ?.copyWith(color: scheme.primary),
                    ),
                  ),
                ],
              ),
              Text(
                body,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReactionChip extends StatelessWidget {
  const _ReactionChip({required this.reaction, this.onTap});

  final ReactionCount reaction;

  /// Adds this reaction too; null when it's already yours or can't be sent.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final names = reaction.who.join(', ');
    final who = reaction.mine
        ? context.l10n.reactionIncludingYou(names)
        : names;
    return Semantics(
      button: onTap != null,
      label: context.l10n.reactionLabel(reaction.emoji, reaction.count, who),
      excludeSemantics: true,
      child: Tooltip(
        message: names,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            constraints: const BoxConstraints(minHeight: 28, minWidth: 44),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: reaction.mine ? scheme.primary : scheme.outlineVariant,
                width: reaction.mine ? 2 : 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(reaction.emoji),
                if (reaction.count > 1) ...[
                  const SizedBox(width: 4),
                  Text('${reaction.count}'),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shown above the box while a reply is being written.
class _ReplyBanner extends StatelessWidget {
  const _ReplyBanner({
    required this.name,
    required this.body,
    required this.onCancel,
  });

  final String name;
  final String body;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
        child: Row(
          children: [
            Icon(Icons.reply, color: scheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.l10n.replyingTo(name),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  Text(
                    body,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: context.l10n.cancelReply,
              onPressed: onCancel,
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
    );
  }
}
