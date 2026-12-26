import 'package:flutter/material.dart';
import 'package:settings_ui_plus/settings_ui_plus.dart';
import '../../core/vault_blob_bridge.dart';
import '../../core/vault_bridge.dart';
import '../../core/vault_preferences_store.dart';
import '../../domain/vault_models.dart';
import '../backup/backup_center_page.dart';
import '../backup/backup_import_page.dart';
import '../library/library_controller.dart';
import 'vault_rekey_page.dart';
import '../../ui/widgets/vault_glass_surface.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import '../../ui/widgets/vault_motion.dart';
import '../../ui/widgets/vault_secondary_page.dart';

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
  bool _wiping = false;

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
    final selected = await Navigator.of(context).push<TrashRetention>(
      VaultSpringPageRoute(
        builder: (_) => VaultChoicePage<TrashRetention>(
          title: '回收站保留天数',
          current: _retention,
          options: [for (final retention in TrashRetention.values) VaultChoiceOption(value: retention, label: _retentionLabel(retention))],
        ),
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
    Navigator.of(context).push(VaultSpringPageRoute(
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
    AppearanceMode.light => '浅色',
    AppearanceMode.dark => '深色',
  };

  Future<void> _pickAppearance() async {
    final selected = await Navigator.of(context).push<AppearanceMode>(
      VaultSpringPageRoute(
        builder: (_) => VaultChoicePage<AppearanceMode>(
          title: '外观',
          current: _settings.appearance,
          options: [for (final mode in AppearanceMode.values) VaultChoiceOption(value: mode, label: _appearanceLabel(mode))],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    await _saveSettings(_settings.copyWith(appearance: selected));
  }

  String _layoutLabel(LibraryLayout layout) => switch (layout) {
    LibraryLayout.grid => '网格',
    LibraryLayout.list => '列表',
  };

  Future<void> _pickLayout() async {
    final selected = await Navigator.of(context).push<LibraryLayout>(
      VaultSpringPageRoute(
        builder: (_) => VaultChoicePage<LibraryLayout>(
          title: '排版',
          current: _settings.libraryLayout,
          options: const [
            VaultChoiceOption(value: LibraryLayout.grid, label: '网格'),
            VaultChoiceOption(value: LibraryLayout.list, label: '列表'),
          ],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    await _saveSettings(_settings.copyWith(libraryLayout: selected));
  }

  Future<void> _showAbout() async {
    await Navigator.of(context).push<void>(
      VaultSpringPageRoute(
        builder: (aboutContext) => VaultSecondaryPage(
          title: '关于相匣',
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 28),
            children: [
              Center(
                child: ClipPath(
                  clipper: ShapeBorderClipper(
                    shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(24)),
                  ),
                  child: Image.asset('assets/images/app_icon.png', width: 96, height: 96, fit: BoxFit.cover),
                ),
              ),
              const SizedBox(height: 16),
              Text('相匣', textAlign: TextAlign.center, style: Theme.of(aboutContext).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text('只属于你的私人空间', textAlign: TextAlign.center, style: Theme.of(aboutContext).textTheme.bodyMedium?.copyWith(color: Theme.of(aboutContext).colorScheme.onSurfaceVariant)),
              const SizedBox(height: 24),
              VaultGlassSurface(
                kind: 'card',
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                child: Column(children: [
                  _aboutRow(aboutContext, '作者', 'LTY'),
                  Divider(height: 1, color: Theme.of(aboutContext).colorScheme.onSurface.withAlpha(24)),
                  _aboutRow(aboutContext, '版本', '2.3.0'),
                  Divider(height: 1, color: Theme.of(aboutContext).colorScheme.onSurface.withAlpha(24)),
                  _aboutRow(aboutContext, '工程名', 'private_vault'),
                ]),
              ),
              const SizedBox(height: 18),
              Text(
                '本地加密的私密相册与文件保险库。照片、视频和文件先加密，再写入相匣。\n不联网、不上传，所有数据仅保存在本机沙盒中。',
                textAlign: TextAlign.center,
                style: Theme.of(aboutContext).textTheme.bodyMedium?.copyWith(color: Theme.of(aboutContext).colorScheme.onSurfaceVariant, height: 1.5),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _wipeAll() async {
    if (_wiping) return;
    final ok = await showVaultDialog<bool>(
      context: context,
      builder: (dialogContext) => VaultGlassDialog(
        title: Text('清空所有数据？', style: Theme.of(dialogContext).textTheme.titleLarge),
        content: const Text('将删除全部照片、视频、文件、回收站、密钥和设置，无法恢复。清空后相当于重新安装。', textAlign: TextAlign.center),
        actions: [
          VaultGlassButton(label: '取消', onPressed: () => Navigator.pop(dialogContext, false)),
          VaultGlassButton(label: '确认清空', onPressed: () => Navigator.pop(dialogContext, true)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _wiping = true);
    try {
      await widget.bridge.clearAllData();
      VaultBridge.wipeEvents.value += 1;
    } catch (_) {
      if (!mounted) return;
      setState(() => _wiping = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('清空失败，请重试')));
    }
  }

  Widget _aboutRow(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(children: [
        Text(label, style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
        const Spacer(),
        Text(value, style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
      ]),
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

  @override
  Widget build(BuildContext context) {
    return SettingsList(
      sections: [
        SettingsSection(
          title: const Text('安全与解锁'),
          tiles: [
            SettingsTile(
              title: const Text('修改主密码'),
              leading: const Icon(Icons.password_rounded),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onPressed: (context) => _openRekey(context),
            ),
            SettingsTile(
              title: const Text('解锁方式与密码'),
              leading: const Icon(Icons.lock_outline_rounded),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onPressed: (context) => _openRekey(context),
            ),
            SettingsTile(
              title: const Text('恢复密钥'),
              leading: const Icon(Icons.key_rounded),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onPressed: (context) => _openRekey(context),
            ),
          ],
        ),
        SettingsSection(
          title: const Text('导入与回收站'),
          tiles: [
            SettingsTile.switchTile(
              title: const Text('导入成功后自动删除相册原件'),
              leading: const Icon(Icons.photo_library_outlined),
              initialValue: _settings.deleteOriginalsAfterImport,
              onToggle: (value) => _saveSettings(_settings.copyWith(deleteOriginalsAfterImport: value)),
            ),
            SettingsTile(
              title: const Text('回收站保留天数'),
              leading: const Icon(Icons.delete_outline_rounded),
              value: Text(_retentionLabel(_retention)),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onPressed: (context) => _pickRetention(),
            ),
          ],
        ),
        SettingsSection(
          title: const Text('隐私与显示'),
          tiles: [
            SettingsTile.switchTile(
              title: const Text('截屏提示'),
              leading: const Icon(Icons.screenshot_monitor_outlined),
              initialValue: _settings.screenshotNoticeEnabled,
              onToggle: (value) => _saveSettings(_settings.copyWith(screenshotNoticeEnabled: value)),
            ),
            SettingsTile.switchTile(
              title: const Text('切后台模糊'),
              leading: const Icon(Icons.blur_on_rounded),
              initialValue: _settings.backgroundPrivacyCoverEnabled,
              onToggle: (value) => _saveSettings(_settings.copyWith(backgroundPrivacyCoverEnabled: value)),
            ),
            SettingsTile(
              title: const Text('外观'),
              leading: const Icon(Icons.brightness_6_outlined),
              value: Text(_appearanceLabel(_settings.appearance)),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onPressed: (context) => _pickAppearance(),
            ),
            SettingsTile(
              title: const Text('排版'),
              leading: const Icon(Icons.grid_view_rounded),
              value: Text(_layoutLabel(_settings.libraryLayout)),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onPressed: (context) => _pickLayout(),
            ),
          ],
        ),
        SettingsSection(
          title: const Text('关于与维护'),
          tiles: [
            SettingsTile(
              title: const Text('签名剩余时间'),
              leading: const Icon(Icons.verified_user_outlined),
              value: Text(_signatureLabel),
            ),
            SettingsTile(
              title: const Text('导出加密备份'),
              leading: const Icon(Icons.ios_share_rounded),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onPressed: (context) => Navigator.of(context).push(VaultSpringPageRoute(builder: (_) => BackupCenterPage(bridge: widget.bridge))),
            ),
            SettingsTile(
              title: const Text('从备份导入'),
              leading: const Icon(Icons.settings_backup_restore_rounded),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onPressed: (context) => Navigator.of(context).push(VaultSpringPageRoute(builder: (_) => BackupImportPage(controller: widget.controller))),
            ),
            SettingsTile(
              title: const Text('关于相匣'),
              leading: const Icon(Icons.info_outline_rounded),
              trailing: const Icon(Icons.chevron_right_rounded, size: 20),
              onPressed: (context) => _showAbout(),
            ),
          ],
        ),
        SettingsSection(
          tiles: [
            SettingsTile(
              title: const Text('清空所有数据', style: TextStyle(color: Colors.red)),
              onPressed: (context) => _wipeAll(),
            ),
          ],
        ),
      ],
    );
  }
}
