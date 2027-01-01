import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/connection.dart';
import '../app/cover_mode.dart';
import '../app/gifs.dart';
import '../app/inbox.dart';
import '../data/data.dart';
import '../radio/radio.dart';
import 'chats_tab.dart';
import '../l10n/l10n.dart';

/// Opens a chat that was found.
typedef OpenFound = void Function({
  required String thread,
  required String title,
  required bool isChannel,
});

/// Searches the chats stored on this device for the connected radio.
class SearchScreen extends StatefulWidget {
  const SearchScreen({required this.radioKey, super.key});

  final String radioKey;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: ChatSearchField(controller: _query)),
    body: ValueListenableBuilder(
      valueListenable: _query,
      builder: (context, query, _) => ChatSearchResults(
        radioKey: widget.radioKey,
        query: query.text,
        onOpen: ({required thread, required title, required isChannel}) =>
            openThread(
              context,
              thread: thread,
              title: title,
              isChannel: isChannel,
            ),
      ),
    ),
  );
}

/// The box to type in what to look for in the chats.
class ChatSearchField extends StatelessWidget {
  const ChatSearchField({required this.controller, super.key});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    autofocus: true,
    textInputAction: TextInputAction.search,
    decoration: InputDecoration(
      hintText: context.l10n.cviewSearchHint,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      filled: false,
    ),
  );
}

/// What was found for [query]: first chats by their names, and the people
/// there is no chat with yet, then every message.
class ChatSearchResults extends ConsumerStatefulWidget {
  const ChatSearchResults({
    required this.radioKey,
    required this.query,
    required this.onOpen,
    this.bottom = 0,
    super.key,
  });

  final String radioKey;
  final String query;
  final OpenFound onOpen;

  /// Room to leave below the last one.
  final double bottom;

  @override
  ConsumerState<ChatSearchResults> createState() => _ChatSearchResultsState();
}

class _ChatSearchResultsState extends ConsumerState<ChatSearchResults> {
  Timer? _debounce;
  List<Message> _results = const [];
  String _searched = '';

  @override
  void didUpdateWidget(ChatSearchResults old) {
    super.didUpdateWidget(old);
    if (old.query == widget.query) return;
    _debounce?.cancel();
    // Wait for a pause in typing so each keystroke isn't a query.
    final text = widget.query;
    _debounce = Timer(const Duration(milliseconds: 250), () => _search(text));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _search(String text) async {
    final results = ref.read(coverModeProvider)
        ? const <Message>[]
        : await ref
              .read(storeProvider)
              .searchMessages(
                widget.radioKey,
                text,
                stillWanted: () => mounted && text == widget.query,
              );
    // A slow answer to what was typed before says nothing now.
    if (!mounted || text != widget.query) return;
    setState(() {
      _results = results;
      _searched = text.trim();
    });
  }

  @override
  Widget build(BuildContext context) {
    final channels =
        ref.watch(channelsProvider(widget.radioKey)).value ?? const [];
    final contacts =
        ref.watch(contactsProvider(widget.radioKey)).value ?? const [];
    String titleFor(String thread) {
      final id = thread.substring(2);
      if (thread.startsWith('c:')) {
        final slot = int.parse(id);
        return channels.where((c) => c.slot == slot).firstOrNull?.name ??
            context.l10n.channelSlot(slot);
      }
      return contacts.where((c) => c.publicKey == id).firstOrNull?.name ??
          context.l10n.unknownThread(id.substring(0, 6));
    }

    final covered = ref.watch(coverModeProvider);
    final typed = widget.query.trim();
    final inbox = watchInbox(ref, context.l10n, widget.radioKey);
    final chats = [
      for (final e in arrangeInbox(inbox))
        if (nameMatches(e.title, typed)) e,
    ];
    final threads = {for (final e in inbox) e.thread};
    final people = [
      if (!covered)
        for (final c in contacts)
          if (c.type == NodeType.chat.value &&
              nameMatches(c.name, typed) &&
              !threads.contains(Threads.direct(c.publicKey)))
            c,
    ];
    final messages = covered || typed.isEmpty ? const <Message>[] : _results;
    final rows = [
      if (chats.isNotEmpty || people.isNotEmpty) ...[
        _Heading(context.l10n.cviewChatsHeading),
        for (final e in chats)
          _ChatHit(
            thread: e.thread,
            name: e.title,
            isChannel: e.isChannel,
            query: typed,
            onOpen: widget.onOpen,
          ),
        for (final c in people)
          _ChatHit(
            thread: Threads.direct(c.publicKey),
            name: c.name,
            query: typed,
            onOpen: widget.onOpen,
            isNew: true,
          ),
        if (messages.isNotEmpty) _Heading(context.l10n.cviewMessagesHeading),
      ],
    ];

    return typed.isEmpty
        ? Center(child: Text(context.l10n.typeToSearchYourChats))
        : rows.isEmpty && messages.isEmpty
        // Until the messages have been looked through, nothing is known.
        ? _searched != typed
              ? const SizedBox()
              : Center(child: Text(context.l10n.nothingFoundFor(typed)))
        : ListView.builder(
            padding: EdgeInsets.only(bottom: widget.bottom),
            itemCount: rows.length + messages.length,
            itemBuilder: (context, i) {
              if (i < rows.length) return rows[i];
              final m = messages[i - rows.length];
              final title = titleFor(m.thread);
              final when = DateTime.fromMillisecondsSinceEpoch(m.sentAt * 1000);
              return ListTile(
                leading: Icon(
                  m.kind == MessageKind.channel
                      ? Icons.tag
                      : Icons.person_outline,
                ),
                title: Text(title),
                subtitle: _Highlighted(
                  text: [
                    if (m.outgoing) context.l10n.youLabel else ?m.senderName,
                    previewText(m.body),
                  ].join(': '),
                  query: _searched,
                ),
                trailing: Text(
                  MaterialLocalizations.of(context).formatShortDate(when),
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                onTap: () => widget.onOpen(
                  thread: m.thread,
                  title: title,
                  isChannel: m.kind == MessageKind.channel,
                ),
              );
            },
          );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleSmall),
    ),
  );
}

/// A chat whose name matches, or a person to start one with.
class _ChatHit extends StatelessWidget {
  const _ChatHit({
    required this.thread,
    required this.name,
    required this.query,
    required this.onOpen,
    this.isChannel = false,
    this.isNew = false,
  });

  final String thread;
  final String name;
  final String query;
  final OpenFound onOpen;
  final bool isChannel;

  /// There is no chat with them yet.
  final bool isNew;

  @override
  Widget build(BuildContext context) => ListTile(
    key: ValueKey('chat-hit-$thread'),
    leading: Icon(isChannel ? Icons.tag : Icons.person_outline),
    title: _Highlighted(text: name, query: query),
    subtitle: isNew ? Text(context.l10n.cviewNoChatYet) : null,
    onTap: () => onOpen(thread: thread, title: name, isChannel: isChannel),
  );
}

/// [text] with each case-insensitive match of [query] in bold.
class _Highlighted extends StatelessWidget {
  const _Highlighted({required this.text, required this.query});

  final String text;
  final String query;

  @override
  Widget build(BuildContext context) {
    final lower = text.toLowerCase();
    final needle = query.toLowerCase();
    final spans = <TextSpan>[];
    var start = 0;
    while (needle.isNotEmpty) {
      final at = lower.indexOf(needle, start);
      if (at < 0) break;
      spans
        ..add(TextSpan(text: text.substring(start, at)))
        ..add(
          TextSpan(
            text: text.substring(at, at + needle.length),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        );
      start = at + needle.length;
    }
    spans.add(TextSpan(text: text.substring(start)));
    return Text.rich(
      TextSpan(children: spans),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }
}
