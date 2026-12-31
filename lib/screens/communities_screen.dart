import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../app/communities.dart';
import '../app/connection.dart';
import '../data/data.dart';
import '../l10n/l10n.dart';
import '../widgets/notice.dart';
import 'qr_widgets.dart';

/// Scans a QR code for a community code, or null if the person backs out
/// or this device has no camera to scan with. Tests replace it.
final communityScannerProvider =
    Provider<Future<String?> Function(BuildContext context)?>(
      (ref) => canScanQr
          ? (context) => scanQrText(
              context,
              accepts: (text) => parseCommunityCode(text) != null,
              refusedHint: context.l10n.communityInvalid,
            )
          : null,
    );

MeshSync? _syncOf(WidgetRef ref) => switch (ref.read(connectionProvider)) {
  Connected(:final sync) => sync,
  _ => null,
};

/// What to say after trying to add a community's channel.
String? _channelNotice(
  AppLocalizations l10n,
  CommunityChannelResult result, {
  required bool justSaved,
}) => switch (result) {
  CommunityChannelResult.added || CommunityChannelResult.already => null,
  CommunityChannelResult.noRoom =>
    justSaved ? l10n.communityNoSlot : l10n.communityChannelNoRoom,
  CommunityChannelResult.noRadio =>
    justSaved ? l10n.communityNoRadio : l10n.connectARadioToUseThis,
  CommunityChannelResult.failed =>
    justSaved ? l10n.communityChannelFailed : l10n.theRadioCouldNotMakeThat,
};

/// Tells the person something they must not miss, and waits for OK.
Future<void> _tell(BuildContext context, String text) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    content: Text(text),
    actions: [
      FilledButton(
        key: const Key('community-told'),
        onPressed: () => Navigator.pop(context),
        child: Text(MaterialLocalizations.of(context).okButtonLabel),
      ),
    ],
  ),
);

/// The communities this radio belongs to, with ways to create one, join
/// one from its code, and manage each.
class CommunitiesScreen extends ConsumerWidget {
  const CommunitiesScreen({super.key});

  Future<void> _create(
    BuildContext context,
    WidgetRef ref,
    String radioKey,
  ) async {
    final l10n = context.l10n;
    final made = await showDialog<({String name, bool addMain})>(
      context: context,
      builder: (_) => const _NameDialog(),
    );
    if (made == null || !context.mounted) return;
    final editor = ref.read(communityEditorProvider(radioKey));
    final community = newCommunity(made.name);
    try {
      await editor.save(community);
    } on CommunityProblem {
      if (context.mounted) showNotice(context, l10n.communityTooMany);
      return;
    }
    if (made.addMain) {
      final result = await editor.addMainChannel(community, _syncOf(ref));
      final notice = _channelNotice(l10n, result, justSaved: true);
      if (notice != null && context.mounted) await _tell(context, notice);
    }
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CommunityQrScreen(community: community),
      ),
    );
  }

  Future<void> _join(
    BuildContext context,
    WidgetRef ref,
    String radioKey,
    String? text,
  ) async {
    if (text == null) return;
    final l10n = context.l10n;
    final community = parseCommunityCode(text);
    if (community == null) {
      showNotice(context, l10n.communityInvalid);
      return;
    }
    final editor = ref.read(communityEditorProvider(radioKey));
    if (await editor.has(community.secret)) {
      if (context.mounted) {
        showNotice(context, l10n.communityAlready(community.name));
      }
      return;
    }
    if (!context.mounted) return;
    final addMain = await showDialog<bool>(
      context: context,
      builder: (_) => _JoinDialog(community: community),
    );
    if (addMain == null || !context.mounted) return;
    try {
      await editor.save(community);
    } on CommunityProblem catch (problem) {
      if (context.mounted) {
        showNotice(
          context,
          problem == CommunityProblem.alreadyMember
              ? l10n.communityAlready(community.name)
              : l10n.communityTooMany,
        );
      }
      return;
    }
    String? notice;
    if (addMain) {
      notice = _channelNotice(
        l10n,
        await editor.addMainChannel(community, _syncOf(ref)),
        justSaved: true,
      );
    }
    if (!context.mounted) return;
    if (notice != null) {
      await _tell(context, notice);
    } else {
      showNotice(context, l10n.communityJoined(community.name));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final radioKey = ref.watch(radioKeyProvider);
    final scanner = ref.watch(communityScannerProvider);
    final communities = radioKey == null
        ? const <Community>[]
        : ref.watch(communitiesProvider(radioKey)).value ?? const <Community>[];
    return Scaffold(
      appBar: AppBar(title: Text(l10n.communityTitle)),
      body: radioKey == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  l10n.connectARadioToUseThis,
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView.builder(
              key: const Key('community-list'),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              itemCount: communities.length + 2,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        key: const Key('community-create'),
                        icon: const Icon(Icons.add),
                        label: Text(l10n.communityCreate),
                        onPressed: () => _create(context, ref, radioKey),
                      ),
                      if (scanner != null)
                        FilledButton.tonalIcon(
                          key: const Key('community-scan'),
                          icon: const Icon(Icons.qr_code_scanner),
                          label: Text(l10n.communityScan),
                          onPressed: () async {
                            final text = await scanner(context);
                            if (!context.mounted) return;
                            await _join(context, ref, radioKey, text);
                          },
                        ),
                      OutlinedButton.icon(
                        key: const Key('community-paste'),
                        icon: const Icon(Icons.paste),
                        label: Text(l10n.communityPaste),
                        onPressed: () async {
                          final data = await Clipboard.getData(
                            Clipboard.kTextPlain,
                          );
                          if (!context.mounted) return;
                          await _join(context, ref, radioKey, data?.text ?? '');
                        },
                      ),
                    ],
                  );
                }
                if (i == 1) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: communities.isEmpty
                        ? Text(l10n.communityNone)
                        : const SizedBox.shrink(),
                  );
                }
                final c = communities[i - 2];
                return Card(
                  child: ListTile(
                    key: Key('community-${c.id}'),
                    leading: const Icon(Icons.groups_outlined),
                    title: Text(c.name),
                    subtitle: Text(l10n.communityIdLabel(c.id)),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => CommunityScreen(
                          radioKey: radioKey,
                          secret: c.secret,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

/// Asks for a new community's name and whether to add its main channel.
class _NameDialog extends StatefulWidget {
  const _NameDialog();

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final _name = TextEditingController();
  bool _addMain = true;
  bool _missing = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _missing = true);
      return;
    }
    Navigator.pop(context, (name: name, addMain: _addMain));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.communityCreate),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('community-name'),
              controller: _name,
              autofocus: true,
              maxLength: communityNameMax,
              onSubmitted: (_) => _done(),
              decoration: InputDecoration(
                labelText: l10n.communityName,
                errorText: _missing ? l10n.communityNameMissing : null,
              ),
            ),
            CheckboxListTile(
              key: const Key('community-add-main'),
              contentPadding: EdgeInsets.zero,
              value: _addMain,
              onChanged: (v) => setState(() => _addMain = v ?? false),
              title: Text(l10n.communityAddMain),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('community-create-ok'),
          onPressed: _done,
          child: Text(l10n.create),
        ),
      ],
    );
  }
}

/// Shows whose community a code is for, and asks whether to join. Closes
/// with whether the main channel is wanted, or null for no.
class _JoinDialog extends StatefulWidget {
  const _JoinDialog({required this.community});

  final Community community;

  @override
  State<_JoinDialog> createState() => _JoinDialogState();
}

class _JoinDialogState extends State<_JoinDialog> {
  bool _addMain = true;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.communityJoinTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.community.name,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(l10n.communityIdLabel(widget.community.id)),
            const SizedBox(height: 8),
            CheckboxListTile(
              key: const Key('community-join-add-main'),
              contentPadding: EdgeInsets.zero,
              value: _addMain,
              onChanged: (v) => setState(() => _addMain = v ?? false),
              title: Text(l10n.communityAddMain),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('community-join-ok'),
          onPressed: () => Navigator.pop(context, _addMain),
          child: Text(l10n.join),
        ),
      ],
    );
  }
}

/// A community's QR code, with the warning that goes with showing it.
class CommunityQrScreen extends StatelessWidget {
  const CommunityQrScreen({required this.community, super.key});

  final Community community;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(community.name)),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Center(
            child: Container(
              key: const Key('community-qr'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
              ),
              child: QrImageView(
                data: community.qrText,
                size: 260,
                backgroundColor: Colors.white,
                semanticsLabel: l10n.qrCodeFor(community.name),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            l10n.communityIdLabel(community.id),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.errorContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber, color: scheme.onErrorContainer),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      l10n.communityQrWarning,
                      key: const Key('community-qr-warning'),
                      style: TextStyle(color: scheme.onErrorContainer),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Center(
            child: OutlinedButton.icon(
              key: const Key('community-copy'),
              icon: const Icon(Icons.copy),
              label: Text(l10n.teamCopyCode),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: community.qrText));
                if (context.mounted) showNotice(context, l10n.teamCodeCopied);
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// One community: its code, its channels on the radio, and leaving it.
class CommunityScreen extends ConsumerWidget {
  const CommunityScreen({
    required this.radioKey,
    required this.secret,
    super.key,
  });

  final String radioKey;
  final List<int> secret;

  Future<void> _addTag(
    BuildContext context,
    WidgetRef ref,
    Community community,
  ) async {
    final l10n = context.l10n;
    final tag = await showDialog<String>(
      context: context,
      builder: (_) => const _TagDialog(),
    );
    if (tag == null || !context.mounted) return;
    final result = await ref
        .read(communityEditorProvider(radioKey))
        .addTagChannel(community, tag, _syncOf(ref));
    if (!context.mounted) return;
    showNotice(context, switch (result) {
      CommunityChannelResult.added => l10n.communityChannelAdded(
        '#${communityTag(tag)}',
      ),
      CommunityChannelResult.already => l10n.communityChannelAlready,
      _ => _channelNotice(l10n, result, justSaved: false)!,
    });
  }

  Future<void> _addMain(
    BuildContext context,
    WidgetRef ref,
    Community community,
  ) async {
    final l10n = context.l10n;
    final result = await ref
        .read(communityEditorProvider(radioKey))
        .addMainChannel(community, _syncOf(ref));
    if (!context.mounted) return;
    showNotice(context, switch (result) {
      CommunityChannelResult.added => l10n.communityChannelAdded(
        community.name,
      ),
      CommunityChannelResult.already => l10n.communityChannelAlready,
      _ => _channelNotice(l10n, result, justSaved: false)!,
    });
  }

  Future<void> _leave(
    BuildContext context,
    WidgetRef ref,
    Community community,
    int onRadio,
  ) async {
    final l10n = context.l10n;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.communityLeaveTitle(community.name)),
        content: Text(l10n.communityLeaveBody(onRadio)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('community-leave-ok'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.communityLeave),
          ),
        ],
      ),
    );
    if (sure != true || !context.mounted) return;
    final removed = await ref
        .read(communityEditorProvider(radioKey))
        .leave(community, _syncOf(ref));
    if (!context.mounted) return;
    if (removed == null) {
      showNotice(context, l10n.communityLeaveNeedsRadio);
      return;
    }
    Navigator.of(context).pop();
    showNotice(context, l10n.communityLeft(community.name));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final community =
        (ref.watch(communitiesProvider(radioKey)).value ?? const [])
            .where((c) => c.id == communityId(secret))
            .firstOrNull;
    if (community == null) {
      return Scaffold(appBar: AppBar(), body: const SizedBox.shrink());
    }
    final channels =
        ref.watch(channelsProvider(radioKey)).value ?? const <Channel>[];
    final keys = [
      community.mainKey,
      for (final tag in community.tags)
        communityChannelKey(community.secret, tag),
    ];
    bool same(List<int> a, List<int> b) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (a[i] != b[i]) return false;
      }
      return true;
    }

    final theirs = [
      for (final c in channels)
        if (keys.any((k) => same(k, c.secret)) ||
            (c.name.startsWith('#') &&
                same(
                  c.secret,
                  communityChannelKey(community.secret, communityTag(c.name)),
                )))
          c,
    ];
    final hasMain = channels.any((c) => same(c.secret, community.mainKey));
    return Scaffold(
      appBar: AppBar(title: Text(community.name)),
      body: ListView(
        key: const Key('community-page'),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Text(l10n.communityIdLabel(community.id)),
          const SizedBox(height: 4),
          Text(
            l10n.communityChannelsOnRadio(theirs.length),
            key: const Key('community-channel-count'),
          ),
          for (final c in theirs)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.lock_outline),
              title: Text(c.name),
            ),
          const SizedBox(height: 12),
          ListTile(
            key: const Key('community-show-qr'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.qr_code_2),
            title: Text(l10n.communityShowQr),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => CommunityQrScreen(community: community),
              ),
            ),
          ),
          if (!hasMain)
            ListTile(
              key: const Key('community-add-main-now'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.add_comment_outlined),
              title: Text(l10n.communityAddMainNow),
              onTap: () => _addMain(context, ref, community),
            ),
          ListTile(
            key: const Key('community-add-tag'),
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.tag),
            title: Text(l10n.communityAddTag),
            subtitle: Text(l10n.communityTagHelp),
            onTap: () => _addTag(context, ref, community),
          ),
          ListTile(
            key: const Key('community-leave'),
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.logout,
              color: Theme.of(context).colorScheme.error,
            ),
            title: Text(l10n.communityLeave),
            onTap: () => _leave(context, ref, community, theirs.length),
          ),
        ],
      ),
    );
  }
}

/// Asks for a hashtag channel's name.
class _TagDialog extends StatefulWidget {
  const _TagDialog();

  @override
  State<_TagDialog> createState() => _TagDialogState();
}

class _TagDialogState extends State<_TagDialog> {
  final _tag = TextEditingController();

  @override
  void dispose() {
    _tag.dispose();
    super.dispose();
  }

  void _done() {
    final tag = communityTag(_tag.text);
    if (tag.isEmpty) return;
    Navigator.pop(context, tag);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.communityAddTag),
      content: TextField(
        key: const Key('community-tag'),
        controller: _tag,
        autofocus: true,
        maxLength: 24,
        onSubmitted: (_) => _done(),
        decoration: InputDecoration(
          labelText: l10n.communityTagName,
          prefixText: '#',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const Key('community-tag-ok'),
          onPressed: _done,
          child: Text(l10n.add),
        ),
      ],
    );
  }
}
