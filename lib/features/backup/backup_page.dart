import 'package:flutter/material.dart';
import '../../ui/widgets/vault_secondary_page.dart';

class BackupPage extends StatelessWidget {
  const BackupPage({
    super.key,
    required this.signatureLabel,
    required this.hasPendingBackup,
    this.onBackupNow,
    this.onExport,
    this.onShare,
    this.onCopyEncryptedText,
    this.onImport,
  });

  final String signatureLabel;
  final bool hasPendingBackup;
  final VoidCallback? onBackupNow;
  final VoidCallback? onExport;
  final VoidCallback? onShare;
  final VoidCallback? onCopyEncryptedText;
  final VoidCallback? onImport;

  Widget _section(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
      child: Text(title, style: Theme.of(context).textTheme.labelLarge),
    );
  }

  Widget _action(BuildContext context, IconData icon, String title, String subtitle, VoidCallback? onTap) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return VaultSecondaryPage(
      title: '加密备份',
      child: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              '备份只保存密文和加密资料；导入时必须同时输入主密码和恢复密钥。应用不会静默写入“文件”或备忘录。',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          _section(context, '当前状态'),
          ListTile(
            leading: Icon(Icons.verified_user_outlined, color: scheme.primary),
            title: const Text('签名剩余时间'),
            subtitle: Text(signatureLabel),
          ),
          ListTile(
            leading: Icon(
              hasPendingBackup ? Icons.inventory_2_outlined : Icons.inventory_2_rounded,
              color: hasPendingBackup ? scheme.primary : scheme.outline,
            ),
            title: Text(hasPendingBackup ? '沙盒里已有待导出的加密备份' : '沙盒里还没有自动备份'),
            subtitle: Text(
              hasPendingBackup
                  ? '请选择安全位置保存，或使用分享面板。'
                  : '签名剩余不足 27 小时且打开应用时会自动生成。',
            ),
          ),
          _section(context, '保存与分享'),
          _action(
            context,
            Icons.save_alt_rounded,
            '保存到“我的 iPhone”或 iCloud Drive',
            '由系统文件选择器决定保存位置',
            hasPendingBackup ? onExport : null,
          ),
          _action(
            context,
            Icons.ios_share_rounded,
            '打开分享面板',
            '分享的是加密备份文件',
            hasPendingBackup ? onShare : null,
          ),
          _action(
            context,
            Icons.content_copy_rounded,
            '复制加密备份文本',
            '仅两兆以内的小备份可用；备忘录明文保存并不安全',
            hasPendingBackup ? onCopyEncryptedText : null,
          ),
          _section(context, '其他操作'),
          _action(
            context,
            Icons.backup_outlined,
            '立即生成加密备份',
            '生成到应用沙盒，不会自动写入外部',
            onBackupNow,
          ),
          _action(
            context,
            Icons.file_open_outlined,
            '从外部备份导入',
            '需要主密码与恢复密钥，且不会与现有资料合并',
            onImport,
          ),
        ],
      ),
    );
  }
}
