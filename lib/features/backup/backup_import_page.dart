import 'package:flutter/material.dart';
import '../../core/vault_backup_import_bridge.dart';
import '../../core/vault_bridge.dart';
import '../../core/vault_data_bridge.dart';
import '../../domain/vault_models.dart';
import '../../ui/widgets/recovery_key_field.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import '../../ui/widgets/vault_glass_surface.dart';
import '../../ui/widgets/vault_secondary_page.dart';
import '../library/library_controller.dart';
import '../trash/trash_confirm_dialog.dart';

class BackupImportPage extends StatefulWidget {
  const BackupImportPage({super.key, required this.controller, this.bridge});

  final VaultBackupImportBridge? bridge;
  final LibraryController controller;

  @override
  State<BackupImportPage> createState() => _BackupImportPageState();
}

class _BackupImportPageState extends State<BackupImportPage> {
  final _master = TextEditingController();
  final _recovery = TextEditingController();
  late final VaultBackupImportBridge _bridge;
  VaultBackupPickedFile? _picked;
  VaultBackupPreview? _preview;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _bridge = widget.bridge ?? VaultBackupImportBridge();
  }

  @override
  void dispose() {
    _master.dispose();
    _recovery.dispose();
    super.dispose();
  }

  String _message(Object error) {
    if (error is VaultBridgeException) {
      if (error.code == 'backup_pick_failed') return '读取所选备份文件失败';
      if (error.code == 'backup_busy') return '请等待当前操作完成';
      if (error.code == 'backup_invalid_path') return '备份文件已失效，请重新选择';
      if (error.code == 'backup_failed') return '验证失败：密码、恢复密钥或备份文件有误';
      if (error.code == 'backup_restore_failed') return '恢复失败：主密码、恢复密钥或备份文件有误';
      if (error.code == 'not_unlocked') return '保险库已锁定，请重新解锁';
    }
    return '操作失败，请重试';
  }

  Future<void> _pick() async {
    if (_busy) return;
    try {
      final picked = await _bridge.pick();
      if (!mounted) return;
      setState(() { _picked = picked; _preview = null; _error = null; });
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    }
  }

  Future<void> _verify() async {
    if (_busy) return;
    if (_picked == null || _master.text.isEmpty || _recovery.text.trim().isEmpty) {
      setState(() => _error = '请先选择备份，并填写主密码和恢复密钥');
      return;
    }
    setState(() { _busy = true; _error = null; _preview = null; });
    try {
      final preview = await _bridge.inspect(
        path: _picked!.path,
        masterPassword: _master.text,
        recoveryKey: _recovery.text.trim(),
      );
      if (!mounted) return;
      setState(() => _preview = preview);
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _ensureTrashReady() async {
    if ((_preview?.trashItemCount ?? 0) == 0 || widget.controller.trashReady) return true;
    final ok = await showTrashPasswordConfirmDialog(
      context,
      bridge: VaultBridge(),
      title: '解锁回收站',
      message: '备份包含回收站内容，恢复前需要输入回收站密码。',
      confirmLabel: '解锁并继续',
    );
    if (ok != true || !mounted) return false;
    try {
      final trash = await VaultDataBridge().loadTrash();
      if (trash != null) {
        widget.controller.replaceTrash(trash);
      } else {
        widget.controller.enableTrash();
      }
      widget.controller.mergePendingTrash();
      return true;
    } catch (_) {
      if (mounted) setState(() => _error = '无法读取回收站，请重试');
      return false;
    }
  }

  Future<void> _restore() async {
    final picked = _picked;
    if (_busy || picked == null || _preview == null) return;
    if (!await _ensureTrashReady() || !mounted) return;
    setState(() { _busy = true; _error = null; });
    try {
      final imported = await _bridge.restore(
        path: picked.path,
        masterPassword: _master.text,
        recoveryKey: _recovery.text.trim(),
      );
      final controller = widget.controller;
      final libraryHashes = {for (final item in controller.library.items) item.plaintextSha256Hex};
      final trashHashes = {for (final entry in controller.trash.items) entry.item.plaintextSha256Hex};
      final unique = imported
          .where((media) => media.restoredToTrash
              ? !trashHashes.contains(media.plaintextSha256)
              : !libraryHashes.contains(media.plaintextSha256))
          .toList();
      final records = <VaultItemRecord>[];
      final trashEntries = <TrashItemRecord>[];
      var restoredFolders = 0;
      for (final media in unique) {
        String? folderId;
        final folderName = media.sourceFolderName?.trim();
        if (folderName != null && folderName.isNotEmpty) {
          folderId = controller.ensureRestoredFolder(
            category: media.category,
            name: folderName,
            id: 'restored-${DateTime.now().microsecondsSinceEpoch}-${restoredFolders++}',
            nowMs: DateTime.now().millisecondsSinceEpoch,
          );
        }
        folderId ??= controller.library.folders
            .where((f) => f.category == media.category && f.isDefault)
            .firstOrNull?.id;
        if (folderId == null) throw StateError('缺少默认文件夹');
        final record = media.toRecord(folderId: folderId);
        if (media.restoredToTrash) {
          trashEntries.add(TrashItemRecord(
            item: record,
            deletedAtUtcMs: media.deletedAtUtcMs ?? DateTime.now().millisecondsSinceEpoch,
          ));
        } else {
          records.add(record);
        }
      }
      final ok = controller.addImportedItems(records);
      if (!mounted) return;
      if (!ok) {
        setState(() => _error = controller.error ?? '保存恢复记录失败');
        return;
      }
      if (trashEntries.isNotEmpty) {
        if (!controller.addRestoredTrashItems(trashEntries) || !mounted) {
          setState(() => _error = controller.error ?? '保存回收站恢复记录失败');
          return;
        }
        try {
          await VaultDataBridge().saveTrash(controller.trash);
        } catch (_) {
          if (mounted) setState(() => _error = '回收站内容已导入，但保存回收站索引失败，请重试');
          return;
        }
      }
      setState(() { _preview = null; _picked = null; _master.clear(); _recovery.clear(); });
      final total = records.length + trashEntries.length;
      final suffix = trashEntries.isEmpty ? '' : '，其中 ${trashEntries.length} 项在回收站';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已恢复 $total 项到主库$suffix')));
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _size(int bytes) => bytes < 1024 * 1024
      ? '${(bytes / 1024).toStringAsFixed(1)} KB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final errorColor = theme.colorScheme.error;
    return VaultSecondaryPage(
      title: '从备份恢复',
      child: ListView(padding: const EdgeInsets.fromLTRB(20, 14, 20, 28), children: [
        const Text('请选择 .vaultbackup 文件，同时输入主密码和恢复密钥。'),
        const SizedBox(height: 12),
        VaultGlassButton(
          onPressed: _busy ? null : _pick,
          icon: Icons.file_open_outlined,
          label: _picked == null ? '选择备份文件' : '已选择：${_picked!.name}（点击重选）',
          expanded: true,
        ),
        const SizedBox(height: 12),
        VaultGlassSurface(
          kind: 'card',
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            TextField(controller: _master, obscureText: true, enabled: !_busy,
              decoration: const InputDecoration(labelText: '主密码', border: OutlineInputBorder())),
            const SizedBox(height: 12),
            RecoveryKeyField(controller: _recovery, enabled: !_busy),
          ]),
        ),
        if (_error != null)
          Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: TextStyle(color: errorColor))),
        const SizedBox(height: 16),
        VaultGlassButton(
          onPressed: _busy ? null : _verify,
          icon: Icons.verified_user_outlined,
          label: _busy ? '正在验证…' : '验证备份',
          expanded: true,
        ),
        if (_preview != null) Padding(
          padding: const EdgeInsets.only(top: 20),
          child: VaultGlassSurface(kind: 'card', padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('验证通过', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text('文件数量：${_preview!.fileCount}'),
            Text('总大小：${_size(_preview!.totalBytes)}'),
            Text('创建时间：${_preview!.createdAt.toLocal()}'),
            if (_preview!.trashItemCount > 0) Text('其中回收站：${_preview!.trashItemCount} 项'),
            const SizedBox(height: 8),
            const Text('验证通过。恢复时会尽量还原原文件夹名称，回收站中的内容也会放回回收站。'),
          ])),
        ),
        if (_preview != null) Padding(
          padding: const EdgeInsets.only(top: 12),
          child: VaultGlassButton(
            onPressed: _busy ? null : _restore,
            icon: Icons.restore_rounded,
            label: _busy ? '正在恢复…' : '恢复到当前主库',
            expanded: true,
          ),
        ),
      ]),
    );
  }
}
