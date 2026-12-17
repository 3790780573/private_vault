import 'package:flutter/material.dart';
import '../../core/vault_bridge.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import '../../ui/widgets/vault_glass_surface.dart';
import '../../ui/widgets/vault_secondary_page.dart';
import 'vault_backup_controller.dart';

class BackupCenterPage extends StatefulWidget {
  const BackupCenterPage({super.key, required this.bridge});

  final VaultBridge bridge;

  @override
  State<BackupCenterPage> createState() => _BackupCenterPageState();
}

class _BackupCenterPageState extends State<BackupCenterPage> {
  late final VaultBackupController _backup;
  String _signatureLabel = '读取中';

  @override
  void initState() {
    super.initState();
    _backup = VaultBackupController(auth: widget.bridge);
    _backup.addListener(_changed);
    _loadSignature();
    _backup.onUnlocked();
  }

  @override
  void dispose() {
    _backup.removeListener(_changed);
    _backup.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _loadSignature() async {
    try {
      final snapshot = await widget.bridge.signatureSnapshot();
      final expiry = snapshot.expiresAtUtcMs;
      String label = '未知';
      if (expiry != null) {
        final minutes = (expiry - DateTime.now().millisecondsSinceEpoch) ~/ 60000;
        label = minutes <= 0
            ? '已过期'
            : '剩余 ${minutes ~/ 1440}天${(minutes % 1440) ~/ 60}小时${minutes % 60}分钟';
      }
      if (mounted) setState(() => _signatureLabel = label);
    } catch (_) {}
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _create() async {
    final ok = await _backup.createNow();
    _toast(ok ? '加密备份已生成到应用沙盒' : (_backup.error ?? '生成失败'));
  }

  Future<void> _export() async {
    final ok = await _backup.exportLatest();
    if (!ok && _backup.error != null) _toast(_backup.error!);
  }

  Future<void> _share() async {
    final ok = await _backup.shareLatest();
    if (!ok && _backup.error != null) _toast(_backup.error!);
  }

  Future<void> _copyText() async {
    final text = await _backup.copyLatestText();
    _toast(text == null ? (_backup.error ?? '备份过大或无法复制') : '密文文本已复制；存进备忘录并不安全');
  }

  String _sizeLabel(int bytes) {
    if (bytes < 1024) return '$bytes 字节';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} 千字节';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} 兆字节';
  }

  @override
  Widget build(BuildContext context) {
    final latest = _backup.latest;
    final busy = _backup.busy;
    return VaultSecondaryPage(
      title: '加密备份',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 28),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 8, 4, 14),
            child: Text('备份只保存密文和加密资料；导入时必须同时输入主密码和恢复密钥。应用不会静默写入“文件”或备忘录。当前备份只含主库，不含回收站。'),
          ),
          VaultGlassSurface(
            kind: 'card',
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(children: [
              ListTile(
                leading: const Icon(Icons.verified_user_outlined, size: 22),
                title: const Text('签名剩余时间'),
                subtitle: Text(_signatureLabel),
              ),
              ListTile(
                leading: Icon(latest == null ? Icons.inventory_2_outlined : Icons.inventory_2_rounded, size: 22),
                title: Text(latest == null ? '沙盒里还没有备份' : '沙盒里有待导出的加密备份'),
                subtitle: Text(latest == null ? '签名剩余不足 27 小时时会自动尝试生成。' : '${latest.fileCount} 个文件，约 ${_sizeLabel(latest.totalDataBytes)}'),
              ),
            ]),
          ),
          if (_backup.error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(_backup.error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: VaultGlassButton(
              onPressed: busy ? null : _create,
              icon: Icons.backup_outlined,
              label: busy ? '正在处理…' : '立即生成加密备份',
              expanded: true,
            ),
          ),
          VaultGlassSurface(
            kind: 'card',
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(children: [
              ListTile(
                leading: const Icon(Icons.save_alt_rounded, size: 22),
                title: const Text('保存到“我的 iPhone”或 iCloud Drive'),
                subtitle: const Text('由系统文件选择器决定保存位置'),
                enabled: latest != null && !busy,
                onTap: latest == null || busy ? null : _export,
              ),
              ListTile(
                leading: const Icon(Icons.ios_share_rounded, size: 22),
                title: const Text('打开分享面板'),
                subtitle: const Text('分享的是加密备份文件'),
                enabled: latest != null && !busy,
                onTap: latest == null || busy ? null : _share,
              ),
              ListTile(
                leading: const Icon(Icons.content_copy_rounded, size: 22),
                title: const Text('复制加密备份文本'),
                subtitle: const Text('仅两兆以内可用；备忘录明文保存并不安全'),
                enabled: latest != null && !busy,
                onTap: latest == null || busy ? null : _copyText,
              ),
            ]),
          ),
        ],
      ),
    );
  }
}
