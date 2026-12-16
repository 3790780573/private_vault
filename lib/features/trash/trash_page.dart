import 'package:flutter/material.dart';
import '../../core/vault_blob_bridge.dart';
import '../../core/vault_bridge.dart';
import '../../core/vault_data_bridge.dart';
import '../../core/vault_preferences_store.dart';
import '../../domain/vault_models.dart';
import '../library/library_controller.dart';
import 'trash_confirm_dialog.dart';
import 'trash_pin_gate.dart';
class TrashPage extends StatefulWidget {
  const TrashPage({super.key, required this.bridge, required this.controller});
  final VaultBridge bridge;
  final LibraryController controller;
  @override
  State<TrashPage> createState() => _TrashPageState();
}
class _TrashPageState extends State<TrashPage> {
  bool _unlocked = false;
  bool _listening = false;
  final VaultDataBridge _data = VaultDataBridge(); final VaultBlobBridge _blobs = VaultBlobBridge();
  @override
  void dispose() {
    if (_listening) widget.controller.removeListener(_saveTrash);
    super.dispose();
  }
  void _saveTrash() => _data.saveTrash(widget.controller.trash).ignore();
  Future<void> _unlockedNow() async {
    TrashIndex? loaded;
    var loadOk = false;
    try { loaded = await _data.loadTrash(); loadOk = true; } catch (_) {}
    if (!mounted) return;
    if (!loadOk) { _toast('无法读取回收站，请重试'); return; }
    if (loaded != null) { widget.controller.replaceTrash(loaded); } else { widget.controller.enableTrash(); }
    if (!_listening) { widget.controller.addListener(_saveTrash); _listening = true; }
    final preferences = await VaultPreferencesStore().load();
    final removed = widget.controller.purgeTrash(
      retention: preferences.trashRetention,
      nowMs: DateTime.now().millisecondsSinceEpoch,
    );
    if (!mounted) return;
    if (removed.isNotEmpty) {
      await _deleteBlobs(removed, '已自动清理 ${removed.length} 项到期内容');
      if (!mounted) return;
    }
    setState(() => _unlocked = true);
  }
  IconData _icon(MediaCategory category) => switch (category) {
    MediaCategory.photo => Icons.image_outlined,
    MediaCategory.video => Icons.videocam_outlined,
    MediaCategory.file => Icons.description_outlined,
  };
  void _toast(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
  void _restore(String itemId) {
    final ok = widget.controller.restoreTrashItem(itemId);
    if (!ok) _toast(widget.controller.error ?? '恢复失败');
  }
  Future<void> _deleteBlobs(List<VaultItemRecord> removed, String success) async {
    final ids = <String>[for (final item in removed) ...[item.blobId, if (item.thumbnailBlobId != null) item.thumbnailBlobId!]];
    try {
      final result = await _blobs.deleteMany(ids);
      if (!mounted) return;
      _toast(result.failed > 0 ? '记录已删除，但有 ${result.failed} 个密文文件清理失败' : success);
    } catch (_) { _toast('记录已删除，但密文文件清理失败'); }
  }
  Future<void> _purge(VaultItemRecord item) async {
    final ok = await showTrashPasswordConfirmDialog(
      context, bridge: widget.bridge, title: '永久删除这一项？',
      message: '“${item.displayName}”将被永久删除，无法恢复。', confirmLabel: '永久删除',
    );
    if (!ok || !mounted) return;
    final removed = widget.controller.purgeTrashItem(item.id);
    if (removed == null) { _toast(widget.controller.error ?? '删除失败'); return; }
    await _deleteBlobs([removed], '已永久删除 1 项');
  }
  Future<void> _clear() async {
    if (widget.controller.trash.items.isEmpty) return;
    final ok = await showTrashPasswordConfirmDialog(
      context, bridge: widget.bridge, title: '清空回收站？',
      message: '这将永久删除回收站内的全部内容，且无法恢复。', confirmLabel: '确认清空',
    );
    if (!ok || !mounted) return;
    final removed = widget.controller.clearTrash();
    if (widget.controller.error != null) { _toast(widget.controller.error!); return; }
    if (removed.isNotEmpty) await _deleteBlobs(removed, '已清空 ${removed.length} 项');
  }
  @override
  Widget build(BuildContext context) {
    if (!_unlocked) return TrashPinGate(bridge: widget.bridge, onUnlocked: _unlockedNow);
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final entries = widget.controller.trash.items;
        return Scaffold(
          appBar: AppBar(title: const Text('回收站'), actions: [
            if (entries.isNotEmpty) IconButton(tooltip: '清空回收站', onPressed: _clear, icon: const Icon(Icons.delete_sweep_outlined)),
          ]),
          body: entries.isEmpty ? const Center(child: Text('回收站是空的')) : ListView.separated(
            itemCount: entries.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final entry = entries[index];
              final deleted = DateTime.fromMillisecondsSinceEpoch(entry.deletedAtUtcMs).toLocal().toString().substring(0, 16);
              return ListTile(
                leading: Icon(_icon(entry.item.category)),
                title: Text(entry.item.displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('删除于 $deleted'),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  TextButton(onPressed: () => _restore(entry.item.id), child: const Text('恢复')),
                  IconButton(tooltip: '永久删除', onPressed: () => _purge(entry.item), icon: const Icon(Icons.delete_forever_outlined)),
                ]),
              );
            },
          ),
        );
      },
    );
  }
}
