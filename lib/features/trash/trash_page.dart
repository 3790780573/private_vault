import 'package:flutter/material.dart';
import '../../core/vault_blob_bridge.dart';
import '../../core/vault_bridge.dart';
import '../../core/vault_data_bridge.dart';
import '../../core/vault_preferences_store.dart';
import '../../domain/vault_models.dart';
import '../../ui/widgets/vault_glass_surface.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import '../../ui/widgets/vault_motion.dart';
import '../library/library_controller.dart';
import '../library/vault_thumbnail_image.dart';
import 'trash_confirm_dialog.dart';
import 'trash_pin_gate.dart';

enum _TrashMenuAction { restore, purge, select }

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
  final Set<String> _selected = {};
  final VaultDataBridge _data = VaultDataBridge(); final VaultBlobBridge _blobs = VaultBlobBridge();
  bool get _selecting => _selected.isNotEmpty;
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
    setState(() { _unlocked = true; _selected.clear(); });
  }
  void _toast(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
  void _restore(String itemId) {
    final ok = widget.controller.restoreTrashItem(itemId);
    if (!ok) _toast(widget.controller.error ?? '恢复失败');
  }
  void _toggleSelection(String id) {
    setState(() {
      if (!_selected.add(id)) _selected.remove(id);
    });
  }
  Future<void> _openMenu(VaultItemRecord item) async {
    final action = await showVaultMenu<_TrashMenuAction>(
      context: context,
      builder: (sheetContext) {
        Widget row(IconData icon, String label, _TrashMenuAction value, {bool destructive = false}) {
          return ListTile(
            leading: Icon(icon, color: destructive ? Colors.red : null),
            title: Text(label, style: destructive ? const TextStyle(color: Colors.red) : null),
            onTap: () => Navigator.pop(sheetContext, value),
          );
        }
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: VaultGlassSurface(
              kind: 'card',
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                row(Icons.restore_rounded, '恢复', _TrashMenuAction.restore),
                row(Icons.delete_forever_outlined, '永久删除', _TrashMenuAction.purge, destructive: true),
                row(Icons.checklist_rounded, '选择多项', _TrashMenuAction.select),
              ]),
            ),
          ),
        );
      },
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _TrashMenuAction.restore:
        _restore(item.id);
      case _TrashMenuAction.purge:
        await _purge(item);
      case _TrashMenuAction.select:
        setState(() => _selected.add(item.id));
    }
  }
  Future<void> _restoreSelected() async {
    if (_selected.isEmpty) return;
    final ids = _selected.toList(growable: false);
    var restored = 0;
    String? error;
    for (final id in ids) {
      if (widget.controller.restoreTrashItem(id)) {
        restored++;
      } else {
        error = widget.controller.error;
      }
    }
    if (!mounted) return;
    setState(_selected.clear);
    _toast(restored == ids.length ? '已恢复 $restored 项' : '已恢复 $restored 项，其余失败${error == null ? '' : '：$error'}');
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
  Future<void> _purgeSelected() async {
    final entries = widget.controller.trash.items.where((entry) => _selected.contains(entry.item.id)).toList();
    if (entries.isEmpty) return;
    final ok = await showTrashPasswordConfirmDialog(
      context, bridge: widget.bridge, title: '永久删除所选内容？',
      message: '将永久删除选中的 ${entries.length} 项内容，且无法恢复。', confirmLabel: '永久删除',
    );
    if (!ok || !mounted) return;
    final removed = <VaultItemRecord>[];
    for (final entry in entries) {
      final item = widget.controller.purgeTrashItem(entry.item.id);
      if (item != null) removed.add(item);
    }
    if (!mounted) return;
    setState(_selected.clear);
    if (removed.isEmpty) { _toast(widget.controller.error ?? '删除失败'); return; }
    await _deleteBlobs(removed, '已永久删除 ${removed.length} 项');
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
    if (!mounted) return;
    setState(_selected.clear);
    if (removed.isNotEmpty) await _deleteBlobs(removed, '已清空 ${removed.length} 项');
  }
  @override
  Widget build(BuildContext context) {
    if (!_unlocked) return TrashPinGate(bridge: widget.bridge, onUnlocked: _unlockedNow);
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final entries = widget.controller.trash.items;
        final scheme = Theme.of(context).colorScheme;
        return Scaffold(
          appBar: AppBar(
            title: Text(_selecting ? '已选择 ${_selected.length} 项' : '回收站'),
            leading: _selecting ? IconButton(tooltip: '取消选择', onPressed: () => setState(_selected.clear), icon: const Icon(Icons.close_rounded)) : null,
            actions: _selecting ? [
              IconButton(tooltip: '全选', onPressed: entries.isEmpty ? null : () => setState(() => _selected.addAll(entries.map((entry) => entry.item.id))), icon: const Icon(Icons.select_all_rounded)),
              IconButton(tooltip: '恢复所选', onPressed: _restoreSelected, icon: const Icon(Icons.restore_rounded)),
              IconButton(tooltip: '永久删除所选', onPressed: _purgeSelected, icon: const Icon(Icons.delete_forever_outlined)),
            ] : [
              if (entries.isNotEmpty) IconButton(tooltip: '清空回收站', onPressed: _clear, icon: const Icon(Icons.delete_sweep_outlined)),
            ],
          ),
          body: entries.isEmpty ? const Center(child: Text('回收站是空的')) : ListView.separated(
            itemCount: entries.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final entry = entries[index];
              final item = entry.item;
              final selected = _selected.contains(item.id);
              final deleted = DateTime.fromMillisecondsSinceEpoch(entry.deletedAtUtcMs).toLocal().toString().substring(0, 16);
              return ListTile(
                onLongPress: () => _openMenu(item),
                onTap: _selecting ? () => _toggleSelection(item.id) : null,
                leading: SizedBox(
                  width: 56,
                  height: 56,
                  child: Stack(fit: StackFit.expand, children: [
                    ClipRRect(borderRadius: BorderRadius.circular(8), child: VaultThumbnailImage(item: item)),
                    if (_selecting)
                      Align(
                        alignment: Alignment.topRight,
                        child: Container(
                          width: 22,
                          height: 22,
                          margin: const EdgeInsets.all(2),
                          decoration: BoxDecoration(shape: BoxShape.circle, color: selected ? scheme.primary : Colors.black38, border: Border.all(color: Colors.white, width: 1.5)),
                          child: selected ? Icon(Icons.check_rounded, size: 16, color: scheme.onPrimary) : null,
                        ),
                      ),
                  ]),
                ),
                title: Text(item.displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('删除于 $deleted'),
                trailing: _selecting ? null : Row(mainAxisSize: MainAxisSize.min, children: [
                  VaultGlassButton(label: '恢复', onPressed: () => _restore(item.id)),
                  IconButton(tooltip: '永久删除', onPressed: () => _purge(item), icon: const Icon(Icons.delete_forever_outlined)),
                ]),
              );
            },
          ),
        );
      },
    );
  }
}
