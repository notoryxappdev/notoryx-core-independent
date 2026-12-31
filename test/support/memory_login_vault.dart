import 'package:notoryx_core/app/repeater_logins.dart';

/// Saved passwords kept in memory, in place of the phone's secure storage.
final class MemoryLoginVault implements LoginVault {
  final entries = <String, String>{};

  /// Whether the device has no secure storage: everything throws.
  bool broken = false;

  @override
  Future<Map<String, String>> readAll(String prefix) async {
    if (broken) throw StateError('no secure storage');
    return {
      for (final e in entries.entries)
        if (e.key.startsWith(prefix)) e.key: e.value,
    };
  }

  @override
  Future<void> write(String name, String value) async {
    if (broken) throw StateError('no secure storage');
    entries[name] = value;
  }

  @override
  Future<void> delete(String name) async {
    if (broken) throw StateError('no secure storage');
    entries.remove(name);
  }
}
