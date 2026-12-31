import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stands in for the phone's clipboard during one test.
final class FakeClipboard {
  FakeClipboard(WidgetTester tester) {
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = SystemChannels.platform;
    messenger.setMockMethodCallHandler(channel, _answer);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  /// What was copied last, or null.
  String? text;

  Future<Object?> _answer(MethodCall call) async {
    if (call case MethodCall(
      method: 'Clipboard.setData',
      arguments: {'text': final String copied},
    )) {
      text = copied;
    }
    return null;
  }
}
