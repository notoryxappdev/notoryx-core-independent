/// The mark on every message this app sends by itself, so that no phone
/// answers a machine.
library;

/// What an automatic message starts with. Stays English: other apps look
/// for it.
const automatedTag = '[auto]';

/// Marks other apps put in front of their own automatic messages.
const _knownTags = [automatedTag, '[bot]'];

/// [text] marked as automatic.
String taggedAutomatic(String text) =>
    isAutomated(text) ? text : '$automatedTag $text';

/// Whether [body] says it was sent by a machine.
bool isAutomated(String body) {
  final start = body.trimLeft().toLowerCase();
  return _knownTags.any(start.startsWith);
}
