import 'package:flutter/material.dart';
import '../../core/vault_blob_bridge.dart';
import '../../core/vault_bridge.dart';
import '../../core/vault_preferences_store.dart';
import '../../domain/vault_models.dart';
import '../backup/backup_center_page.dart';
import '../backup/backup_import_page.dart';
import '../library/library_controller.dart';
import 'vault_rekey_page.dart';
import '../../ui/widgets/vault_glass_controls.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.bridge, required this.controller, this.onTapItem});

  final VaultBridge bridge;
  final LibraryController controller;
  final ValueChanged<String>? onTapItem;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  SignatureSnapshot? _signature;
  bool _signatureFailed = false;
  final VaultPreferencesStore _preferences = VaultPreferencesStore();
  TrashRetention _retention = TrashRetention.days30;
  VaultPreferences _settings = VaultPreferences();

  @override
  void initState() {
    super.initState();
    _loadSignature();
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    final preferences = await _preferences.load();
    if (mounted) setState(() { _settings = preferences; _retention = preferences.trashRetention; });
  }

  Future<void> _pickRetention() async {
    final selected = await showDialog<TrashRetention>(
      context: context,
      builder: (dialogContext) => VaultGlassDialog(
        title: Text('回收站保留天数', style: Theme.of(dialogContext).textTheme.titleLarge),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final retention in TrashRetention.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, retention),
              child: Text(_retentionLabel(retention)),
            ),
        ]),
        actions: const [],
      ),
    );
    if (selected == null || !mounted) return;
    try {
      final current = await _preferences.load();
      final updated = current.copyWith(trashRetention: selected);
      await _preferences.save(updated);
      if (mounted) setState(() { _retention = selected; _settings = updated; });
      await _cleanupNow(selected);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('保存保留期限失败')));
      }
    }
  }

  Future<void> _cleanupNow(TrashRetention retention) async {
    if (!widget.controller.trashReady) return;
    final removed = widget.controller.purgeTrash(
      retention: retention,
      nowMs: DateTime.now().millisecondsSinceEpoch,
    );
    if (removed.isEmpty) return;
    final ids = <String>[for (final item in removed) ...[item.blobId, if (item.thumbnailBlobId != null) item.thumbnailBlobId!]];
    var failed = ids.length;
    try {
      failed = (await VaultBlobBridge().deleteMany(ids)).failed;
    } catch (_) {}
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(failed > 0 ? '已自动清理 ${removed.length} 项记录，但部分密文清理失败' : '已按新期限自动清理 ${removed.length} 项'),
    ));
  }

  String _retentionLabel(TrashRetention retention) => switch (retention) {
    TrashRetention.days7 => '保留 7 天',
    TrashRetention.days30 => '保留 30 天',
    TrashRetention.days90 => '保留 90 天',
    TrashRetention.forever => '永不自动清理',
  };

  void _openRekey(BuildContext context) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => VaultRekeyPage(controller: widget.controller),
    ));
  }

  Future<void> _saveSettings(VaultPreferences updated) async {
    try {
      await _preferences.save(updated);
      if (mounted) setState(() => _settings = updated);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('保存设置失败')));
      }
    }
  }

  String _appearanceLabel(AppearanceMode mode) => switch (mode) {
    AppearanceMode.system => '跟随系统',
    AppearanceMode.dark => '深色',
  };

  Future<void> _pickAppearance() async {
    final selected = await showDialog<AppearanceMode>(
      context: context,
      builder: (dialogContext) => VaultGlassDialog(
        title: Text('外观', style: Theme.of(dialogContext).textTheme.titleLarge),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final mode in AppearanceMode.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, mode),
              child: Text(_appearanceLabel(mode)),
            ),
        ]),
        actions: const [],
      ),
    );
    if (selected == null || !mounted) return;
    await _saveSettings(_settings.copyWith(appearance: selected));
  }

  Future<void> _showImportStorage() async {
    var value = _settings.deleteOriginalsAfterImport;
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => VaultGlassDialog(
          title: Text('导入与存储', style: Theme.of(context).textTheme.titleLarge),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('从相册导入时，可选择是否删除系统相册原件。开启后会在导入成功并写入主库后自动删除，不再每次询问。'),
            SwitchListTile(
              title: const Text('导入成功后自动删除相册原件'),
              value: value,
              onChanged: (next) => setDialogState(() => value = next),
            ),
          ]),
          actions: [
            VaultGlassButton(label: '保存', onPressed: () => Navigator.pop(dialogContext, value)),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    await _saveSettings(_settings.copyWith(deleteOriginalsAfterImport: result));
  }

  VaultItemRecord _withoutThumbnail(VaultItemRecord item) => VaultItemRecord(
    id: item.id, category: item.category, folderId: item.folderId,
    displayName: item.displayName, uti: item.uti, sizeBytes: item.sizeBytes,
    plaintextSha256Hex: item.plaintextSha256Hex, blobId: item.blobId,
    thumbnailBlobId: null, keyEpoch: item.keyEpoch, importedAtUtcMs: item.importedAtUtcMs,
  );

  Future<void> _cleanupThumbnails() async {
    final library = widget.controller.library;
    final trash = widget.controller.trash;
    final ids = <String>[
      for (final item in library.items) if (item.thumbnailBlobId != null) item.thumbnailBlobId!,
      for (final entry in trash.items) if (entry.item.thumbnailBlobId != null) entry.item.thumbnailBlobId!,
    ];
    if (ids.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('没有缩略图缓存')));
      return;
    }
    var failed = ids.length;
    try { failed = (await VaultBlobBridge().deleteMany(ids)).failed; } catch (_) {}
    final newLibrary = library.copyWith(
      items: [for (final item in library.items) item.thumbnailBlobId == null ? item : _withoutThumbnail(item)],
      revision: library.revision + 1,
    );
    final newTrash = trash.copyWith(
      items: [for (final entry in trash.items) entry.item.thumbnailBlobId == null
        ? entry : TrashItemRecord(item: _withoutThumbnail(entry.item), deletedAtUtcMs: entry.deletedAtUtcMs)],
      revision: trash.revision + 1,
    );
    widget.controller.replaceIndexes(library: newLibrary, trash: newTrash);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(failed > 0 ? '缩略图缓存已清理，但有 $failed 个密文文件删除失败' : '已清理 ${ids.length} 张缩略图'),
      ));
    }
  }

  Future<void> _showAbout() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => VaultGlassDialog(
        title: Text('关于暗匣', style: Theme.of(dialogContext).textTheme.titleLarge),
        content: const Text('暗匣·私密相册\n版本 1.0.0\n\n本地加密的私密相册与文件保险库。'),
        actions: [
          VaultGlassButton(label: '关闭', onPressed: () => Navigator.pop(dialogContext)),
        ],
      ),
    );
  }

  Future<void> _loadSignature() async {
    try {
      final snapshot = await widget.bridge.signatureSnapshot();
      if (!mounted) return;
      setState(() {
        _signature = snapshot;
        _signatureFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _signatureFailed = true);
    }
  }

  String get _signatureLabel {
    if (_signatureFailed) return '未知';
    final snapshot = _signature;
    if (snapshot == null) return '读取中';
    final expiry = snapshot.expiresAtUtcMs;
    if (expiry == null) return '未知';
    final remaining = expiry - DateTime.now().millisecondsSinceEpoch;
    if (remaining <= 0) return '已过期';
    final minutes = remaining ~/ 60000;
    final tail = snapshot.origin == SignatureOrigin.installEstimate ? '（估算）' : '';
    return '剩余 ${minutes ~/ 1440}天${(minutes % 1440) ~/ 60}小时${minutes % 60}分钟$tail';
  }

  Widget _header(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: Theme.of(context).colorScheme.primary,
            ),
      ),
    );
  }

  Widget _tile(String id, String title, {String? subtitle, IconData? icon, VoidCallback? onTap}) {
    final active = onTap != null || widget.onTapItem != null;
    return ListTile(
      leading: icon == null ? null : Icon(icon),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
      trailing: active ? const Icon(Icons.chevron_right_rounded) : null,
      onTap: onTap ?? (widget.onTapItem == null ? null : () => widget.onTapItem!(id)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        children: [
          _header('安全与解锁'),
          _tile('change_master_password', '修改主密码', icon: Icons.password_rounded, onTap: () => _openRekey(context)),
          _tile('unlock_credentials', '解锁方式与密码', icon: Icons.lock_outline_rounded, onTap: () => _openRekey(context)),
          _tile('recovery_key', '恢复密钥', icon: Icons.key_rounded, onTap: () => _openRekey(context)),
          _header('导入与存储'),
          _tile('import_storage', '导入与存储', icon: Icons.folder_outlined, onTap: _showImportStorage),
          _header('回收站'),
          _tile('trash_retention', '回收站保留天数', subtitle: _retentionLabel(_retention), icon: Icons.delete_outline_rounded, onTap: _pickRetention),
          _header('隐私与显示'),
          SwitchListTile(secondary: const Icon(Icons.screenshot_monitor_outlined), title: const Text('截屏提示'),
            value: _settings.screenshotNoticeEnabled,
            onChanged: (value) => _saveSettings(_settings.copyWith(screenshotNoticeEnabled: value))),
          SwitchListTile(secondary: const Icon(Icons.blur_on_rounded), title: const Text('切后台模糊'),
            value: _settings.backgroundPrivacyCoverEnabled,
            onChanged: (value) => _saveSettings(_settings.copyWith(backgroundPrivacyCoverEnabled: value))),
          _tile('appearance', '外观', subtitle: _appearanceLabel(_settings.appearance), icon: Icons.brightness_6_outlined, onTap: _pickAppearance),
          _header('关于与维护'),
          _tile('signature', '签名剩余时间', subtitle: _signatureLabel, icon: Icons.verified_user_outlined),
          _tile('backup_export', '导出加密备份', icon: Icons.ios_share_rounded,
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => BackupCenterPage(bridge: widget.bridge)))),
          _tile('backup_import', '从备份导入', icon: Icons.settings_backup_restore_rounded,
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => BackupImportPage(controller: widget.controller)))),
          _tile('cleanup', '清理缩略图缓存', icon: Icons.cleaning_services_outlined, onTap: _cleanupThumbnails),
          _tile('about', '关于暗匣', icon: Icons.info_outline_rounded, onTap: _showAbout),
        ],
      ),
    );
  }
}
