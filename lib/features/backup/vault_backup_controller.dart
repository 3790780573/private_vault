import 'package:flutter/foundation.dart';
import '../../core/vault_backup_bridge.dart';
import '../../core/vault_bridge.dart';
import '../../core/vault_preferences_store.dart';

class VaultBackupController extends ChangeNotifier {
  VaultBackupController({required VaultBridge auth, VaultBackupBridge? backup})
      : _auth = auth,
        _backup = backup ?? VaultBackupBridge();

  final VaultBridge _auth;
  final VaultBackupBridge _backup;
  bool _busy = false;
  bool _evaluated = false;
  String? _error;
  VaultBackupCreation? _latest;
  bool _reminderDue = false;

  bool get busy => _busy;
  String? get error => _error;
  VaultBackupCreation? get latest => _latest;
  String? get backupPath => _latest?.path;
  List<String> get damagedItems => _latest?.damagedItems ?? const [];
  bool get reminderDue => _reminderDue;

  Future<void> onUnlocked() async {
    if (_evaluated) return;
    try {
      final snapshot = await _auth.signatureSnapshot();
      _evaluated = true;
      final expiry = snapshot.expiresAtUtcMs;
      final preferences = await VaultPreferencesStore().load();
      final now = DateTime.now().millisecondsSinceEpoch;
      if (preferences.lastBackupAtUtcMs > 0 &&
          now - preferences.lastBackupAtUtcMs > const Duration(days: 7).inMilliseconds &&
          (preferences.lastBackupReminderAtUtcMs == 0 ||
              now - preferences.lastBackupReminderAtUtcMs > const Duration(days: 1).inMilliseconds)) {
        _reminderDue = true;
        try {
          await VaultPreferencesStore().save(
            preferences.copyWith(lastBackupReminderAtUtcMs: now),
          );
        } catch (_) {}
        notifyListeners();
      }
      if (expiry == null) return;
      final remaining = expiry - DateTime.now().millisecondsSinceEpoch;
      if (remaining <= const Duration(hours: 27).inMilliseconds) {
        final ok = await createNow();
        if (!ok) _evaluated = false;
      }
    } catch (_) {
      _evaluated = false;
    }
  }

  Future<bool> createNow() async {
    if (_busy) return false;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      _latest = await _backup.createBackup();
      try {
        final store = VaultPreferencesStore();
        final current = await store.load();
        await store.save(current.copyWith(
          lastBackupAtUtcMs: DateTime.now().millisecondsSinceEpoch,
          lastBackupReminderAtUtcMs: 0,
        ));
      } catch (_) {}
      _reminderDue = false;
      return true;
    } on VaultBridgeException catch (error) {
      _error = error.code == 'not_unlocked' ? '保险库已锁定，请重新解锁' : '生成加密备份失败';
      return false;
    } catch (_) {
      _error = '生成加密备份失败';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<bool> exportLatest() => _boolAction((path) => _backup.exportBackup(path));
  Future<bool> shareLatest() => _boolAction((path) => _backup.shareBackup(path));

  Future<String?> copyLatestText() async {
    final latest = _latest;
    if (latest == null) return null;
    try {
      final text = await _backup.copyEncryptedText(latest.path);
      _error = null;
      return text;
    } catch (_) {
      _error = '复制加密备份文本失败';
      return null;
    } finally {
      notifyListeners();
    }
  }

  Future<bool> _boolAction(Future<bool> Function(String path) action) async {
    final latest = _latest;
    if (latest == null || _busy) return false;
    _busy = true;
    notifyListeners();
    try {
      final ok = await action(latest.path);
      _error = null;
      return ok;
    } on VaultBridgeException catch (error) {
      _error = error.code == 'no_presenter' ? '当前无法打开系统界面' : '备份操作失败';
      return false;
    } catch (_) {
      _error = '备份操作失败';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }
}
