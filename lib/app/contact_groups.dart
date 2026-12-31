/// The person's own groups of contacts, such as Family or Repeaters north.
/// They live on this phone only, with a separate list for each radio.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';
import 'cover_mode.dart';
import 'text_folding.dart';

final class ContactGroup {
  const ContactGroup({
    required this.id,
    required this.name,
    this.members = const {},
  });

  /// Stays the same when the group is renamed.
  final String id;
  final String name;

  /// Public keys in hex. Someone who leaves the radio keeps their place, so
  /// they're in the group again if they come back.
  final Set<String> members;

  ContactGroup copyWith({String? name, Set<String>? members}) => ContactGroup(
    id: id,
    name: name ?? this.name,
    members: members ?? this.members,
  );
}

/// Why a group can't have the name it was given.
enum GroupNameProblem implements Exception { missing, taken }

String _setting(String radioKey) => 'contact_groups:$radioKey';

List<ContactGroup> _decode(String? raw) {
  if (raw == null) return const [];
  Object? stored;
  try {
    stored = jsonDecode(raw);
  } on FormatException {
    return const [];
  }
  return [
    if (stored is List)
      for (final entry in stored)
        if (entry case {
          'id': final String id,
          'name': final String name,
          'members': final List<Object?> members,
        })
          ContactGroup(
            id: id,
            name: name,
            members: members.whereType<String>().toSet(),
          ),
  ]..sort((a, b) => foldText(a.name).compareTo(foldText(b.name)));
}

/// A radio's groups, by name.
final contactGroupsProvider = StreamProvider.family<List<ContactGroup>, String>(
  (ref, radioKey) => uncovered(
    ref,
    const [],
    () => ref
        .watch(storeProvider)
        .watchSettingsWithPrefix(_setting(radioKey))
        .map((settings) => _decode(settings[''])),
  ),
);

final groupEditorProvider = Provider.family<GroupEditor, String>(
  (ref, radioKey) => GroupEditor(ref.watch(storeProvider), radioKey),
);

/// Changes a radio's groups.
class GroupEditor {
  GroupEditor(this._store, this._radioKey);

  final MeshStore _store;
  final String _radioKey;

  Future<void> _change(
    List<ContactGroup> Function(List<ContactGroup> groups) change,
  ) => _store.changeSetting(_setting(_radioKey), (raw) {
    final groups = change(_decode(raw));
    if (groups.isEmpty) return null;
    return jsonEncode([
      for (final g in groups)
        {'id': g.id, 'name': g.name, 'members': g.members.toList()},
    ]);
  });

  /// [name] tidied up. Throws a [GroupNameProblem] if it's empty or one of
  /// [others] has it already.
  static String _checked(String name, Iterable<ContactGroup> others) {
    final folded = foldText(name);
    if (folded.isEmpty) throw GroupNameProblem.missing;
    if (others.any((g) => foldText(g.name) == folded)) {
      throw GroupNameProblem.taken;
    }
    return name.trim();
  }

  /// Adds a group and returns its id. Throws a [GroupNameProblem] when it
  /// can't be called [name].
  Future<String> add(String name, {Set<String> members = const {}}) async {
    final id = '${math.Random().nextInt(1 << 32)}';
    await _change(
      (groups) => [
        ...groups,
        ContactGroup(id: id, name: _checked(name, groups), members: members),
      ],
    );
    return id;
  }

  /// Throws a [GroupNameProblem] when the group can't be called [name].
  Future<void> rename(String id, String name) => _change((groups) {
    final free = _checked(name, groups.where((g) => g.id != id));
    return [for (final g in groups) g.id == id ? g.copyWith(name: free) : g];
  });

  /// Removes a group. The contacts in it stay on the radio.
  Future<void> remove(String id) => _change(
    (groups) => [
      for (final g in groups)
        if (g.id != id) g,
    ],
  );

  /// Puts a contact in a group, or takes them out.
  Future<void> setMember(String id, String publicKey, {required bool inside}) =>
      _change(
        (groups) => [
          for (final g in groups)
            g.id == id
                ? g.copyWith(
                    members: {
                      ...g.members.where((key) => key != publicKey),
                      if (inside) publicKey,
                    },
                  )
                : g,
        ],
      );
}
