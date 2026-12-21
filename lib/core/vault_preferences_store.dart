import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../domain/vault_models.dart';

class VaultPreferencesStore {
  static final ValueNotifier<VaultPreferences> changes = ValueNotifier(VaultPreferences());
  VaultPreferencesStore({File? file}) : _file = file ?? _defaultFile();

  final File _file;

  static File _defaultFile() {
    final container = Directory.systemTemp.parent;
    return File('${container.path}/Library/Application Support/PrivateVault/preferences.json');
  }

  Future<VaultPreferences> load() async {
    try {
      if (!await _file.exists()) return VaultPreferences();
      final raw = jsonDecode(await _file.readAsString());
      if (raw is! Map) return VaultPreferences();
      final preferences = VaultPreferences.fromJson(raw.cast<String, Object?>());
      changes.value = preferences;
      return preferences;
    } catch (_) {
      try {
        final backup = File('${_file.path}.corrupt-${DateTime.now().millisecondsSinceEpoch}');
        if (await _file.exists()) await _file.copy(backup.path);
      } catch (_) {}
      return VaultPreferences();
    }
  }

  Future<void> save(VaultPreferences preferences) async {
    await _file.parent.create(recursive: true);
    final temporary = File('${_file.path}.tmp');
    await temporary.writeAsString(jsonEncode(preferences.toJson()), flush: true);
    if (await _file.exists()) await _file.delete();
    await temporary.rename(_file.path);
    changes.value = preferences;
  }
}
