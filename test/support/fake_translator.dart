import 'package:notoryx_core/app/translate.dart';

/// Tells languages by a few words, and "translates" by naming the language
/// in front of the text: `[de] text`. Has no language but English until one
/// is downloaded.
final class FakeTranslator implements MessageTranslator {
  final models = {'en'};
  final asked = <String>[];
  final downloaded = <String>[];
  bool fails = false;

  /// What to make of a text, in place of naming the language.
  String Function(String text)? makes;

  @override
  Future<String?> detect(String text) async {
    if (text.contains(RegExp(r'\b(?:der|die|das|ist)\b'))) return 'de';
    if (text.contains(RegExp(r'\b(?:el|la|en|hola)\b'))) return 'es';
    if (text.contains(RegExp('[а-я]')) && !text.contains(RegExp('[a-z]'))) {
      return 'ru';
    }
    if (text.contains(RegExp(r'\b(?:the|is|we)\b'))) return 'en';
    return null;
  }

  @override
  bool supports(String code) => {'en', 'de', 'es', 'ru'}.contains(code);

  @override
  Future<bool> hasModel(String code) async => models.contains(code);

  @override
  Future<bool> download(String code) async {
    downloaded.add(code);
    return models.add(code);
  }

  @override
  Future<String> translate(
    String text, {
    required String from,
    required String to,
  }) async {
    asked.add(text);
    if (fails) throw StateError('no');
    return makes?.call(text) ?? '[$to] $text';
  }
}
