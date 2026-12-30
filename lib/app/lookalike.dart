/// Warning about a contact whose name could be taken for a favourite's.
///
/// Anyone can give a radio any name, so a match proves nothing. It only
/// means the two are easy to mix up, and worth checking with the person.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/data.dart';
import 'connection.dart';
import 'contact_room.dart';
import 'text_folding.dart';

/// Groups of characters that pass for one another at a glance.
const _shapes = ['o0', 'li1', 's5', 'b8', 'z2', 'g69'];

final _trailingNumber = RegExp(r'\p{N}+$', unicode: true);

/// A name reduced to its shapes, and the number it ends in ("Relay 2").
typedef _Glance = ({String shape, String number});

_Glance _glance(String name) {
  final plain = foldedWords(name).join();
  final number = _trailingNumber.stringMatch(plain) ?? '';
  final rest = plain.substring(0, plain.length - number.length);
  var shape = (rest.isEmpty ? number : rest).replaceAll('rn', 'm');
  for (final group in _shapes) {
    shape = shape.replaceAll(RegExp('[$group]'), group[0]);
  }
  return (shape: shape, number: rest.isEmpty ? '' : number);
}

/// Whether one changed, added, missing or swapped character is all that
/// tells [a] from [b].
bool _oneSlipApart(String a, String b) {
  if ((a.length - b.length).abs() > 1) return false;
  var start = 0;
  while (start < a.length && start < b.length && a[start] == b[start]) {
    start++;
  }
  var endA = a.length, endB = b.length;
  while (endA > start && endB > start && a[endA - 1] == b[endB - 1]) {
    endA--;
    endB--;
  }
  final (inA, inB) = (a.substring(start, endA), b.substring(start, endB));
  if (inA.length <= 1 && inB.length <= 1) return true;
  return inA.length == 2 && inB.length == 2 && inA == inB[1] + inB[0];
}

bool _alike(_Glance a, _Glance b) {
  if (a.shape.isEmpty || b.shape.isEmpty) return false;
  // "Relay 1" and "Relay 2" are two of a set, not one posing as the other.
  if (a.number != b.number) return false;
  if (a.shape == b.shape) return true;
  // In a short name one letter is a different name: Tom and Tim.
  return a.shape.length >= 5 &&
      b.shape.length >= 5 &&
      _oneSlipApart(a.shape, b.shape);
}

/// Whether [name] could be taken for [trusted]. The same name counts, since
/// the two are different radios.
bool looksAlike(String name, String trusted) =>
    _alike(_glance(name), _glance(trusted));

/// Contacts whose name could be taken for a favourite of the same kind, by
/// public key, with that favourite. [known] holds the names the person has
/// said are fine, by public key; a new name is checked again.
Map<String, Contact> lookalikes(
  List<Contact> contacts, {
  Map<String, String> known = const {},
}) {
  final trusted = [
    for (final c in contacts)
      if (isFavourite(c)) (contact: c, glance: _glance(c.name)),
  ];
  if (trusted.isEmpty) return const {};
  final found = <String, Contact>{};
  for (final c in contacts) {
    if (isFavourite(c) || known[c.publicKey] == c.name) continue;
    final glance = _glance(c.name);
    for (final t in trusted) {
      if (t.contact.type == c.type && _alike(glance, t.glance)) {
        found[c.publicKey] = t.contact;
        break;
      }
    }
  }
  return found;
}

const _knownPrefix = 'lookalike_known:';

final _knownNamesProvider = StreamProvider<Map<String, String>>(
  (ref) => ref.watch(storeProvider).watchSettingsWithPrefix(_knownPrefix),
);

/// [lookalikes] among a radio's contacts, as they change.
final lookalikesProvider = Provider.family<Map<String, Contact>, String>(
  (ref, radioKey) => lookalikes(
    ref.watch(contactsProvider(radioKey)).value ?? const [],
    known: ref.watch(_knownNamesProvider).value ?? const {},
  ),
);

/// Stops the warning for this contact, until it changes its name.
Future<void> saveKnownName(MeshStore store, Contact contact) =>
    store.saveSetting('$_knownPrefix${contact.publicKey}', contact.name);
