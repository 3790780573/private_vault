import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/vault_blob_bridge.dart';
import '../../core/vault_bridge.dart';
import '../../core/vault_data_bridge.dart';
import '../../core/vault_preferences_store.dart';
import '../../domain/vault_models.dart';
import '../../ui/widgets/vault_glass_surface.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import '../library/library_controller.dart';
import '../library/vault_thumbnail_image.dart';
import 'trash_pin_gate.dart';

class TrashPage extends StatefulWidget {
  const TrashPage({
    super.key,
    required this.bridge,
    required this.controller,
    this.onViewerOpened,
    this.onViewerClosed,
  });
  final VaultBridge bridge;
  final LibraryController controller;
  final VoidCallback? onViewerOpened;
  final ValueChanged<bool>? onViewerClosed;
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
    widget.controller.mergePendingTrash();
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
    final hasMissingThumbnails = widget.controller.trash.items.any((entry) => entry.item.thumbnailBlobId == null);
    if (hasMissingThumbnails) {
      try {
        await _data.saveTrash(widget.controller.trash);
      } catch (_) {}
      try {
        final updated = await _blobs.backfillThumbnails();
        if (updated > 0 && mounted) {
          final refreshed = await _data.loadTrash();
          if (refreshed != null && mounted) widget.controller.replaceTrash(refreshed);
        }
      } catch (_) {}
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
  Future<void> _openMenu(VaultItemRecord item, {Offset? position}) async {
    final size = MediaQuery.sizeOf(context);
    final pos = position ?? Offset(size.width / 2, size.height / 2);
    final action = await const MethodChannel('private_vault/context_menu').invokeMethod<String>(
      'show',
      {
        'x': pos.dx,
        'y': pos.dy,
        'items': [
          {'id': 'view', 'label': '查看'},
          {'id': 'detail', 'label': '详情'},
          {'id': 'restore', 'label': '恢复'},
          {'id': 'purge', 'label': '永久删除', 'destructive': true},
        ],
      },
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'view':
        await _openViewer(item);
      case 'detail':
        _toast('${item.displayName} · ${item.sizeBytes} 字节');
      case 'restore':
        _restore(item.id);
      case 'purge':
        await _purge(item);
    }
  }
  Future<void> _restoreSelected() async {
    if (_selected.isEmpty) return;
    final ids = _selected.toList(growable: false);
    final restored = widget.controller.restoreTrashItems(ids);
    if (!mounted) return;
    setState(_selected.clear);
    _toast(restored ? '已恢复 ${ids.length} 项' : (widget.controller.error ?? '恢复失败'));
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
    final removed = widget.controller.purgeTrashItem(item.id);
    if (removed == null) { _toast(widget.controller.error ?? '删除失败'); return; }
    await _deleteBlobs([removed], '已永久删除 1 项');
  }
  Future<void> _purgeSelected() async {
    final entries = widget.controller.trash.items.where((entry) => _selected.contains(entry.item.id)).toList();
    if (entries.isEmpty) return;
    final removed = widget.controller.purgeTrashItems(entries.map((entry) => entry.item.id));
    if (!mounted) return;
    setState(_selected.clear);
    if (removed.isEmpty) { _toast(widget.controller.error ?? '删除失败'); return; }
    await _deleteBlobs(removed, '已永久删除 ${removed.length} 项');
  }
  Future<void> _clear() async {
    if (widget.controller.trash.items.isEmpty) return;
    final removed = widget.controller.clearTrash();
    if (widget.controller.error != null) { _toast(widget.controller.error!); return; }
    if (!mounted) return;
    setState(_selected.clear);
    if (removed.isNotEmpty) await _deleteBlobs(removed, '已清空 ${removed.length} 项');
  }
  Future<void> _openViewer(VaultItemRecord item) async {
    widget.onViewerOpened?.call();
    final items = [for (final entry in widget.controller.trash.items) entry.item];
    final index = items.indexWhere((entry) => entry.id == item.id);
    try {
      final background = await _data.openViewer(
        item,
        items: items,
        index: index < 0 ? 0 : index,
        onCurrent: (_) {},
      );
      widget.onViewerClosed?.call(background);
    } on VaultBridgeException catch (error) {
      widget.onViewerClosed?.call(false);
      if (!mounted) return;
      _toast(error.code == 'viewer_unsupported' ? '这种文件暂时不支持预览' : '无法打开该文件');
    } catch (_) {
      widget.onViewerClosed?.call(false);
      if (mounted) _toast('无法打开该文件');
    }
  }
  String _visibleName(VaultItemRecord item) {
    final name = item.displayName.trim();
    if (!RegExp(r'^item-\d+(\.[A-Za-z0-9]+)?$', caseSensitive: false).hasMatch(name)) return name;
    final category = switch (item.category) {
      MediaCategory.photo => '照片',
      MediaCategory.video => '视频',
      MediaCategory.file => '文件',
    };
    final date = DateTime.fromMillisecondsSinceEpoch(item.importedAtUtcMs).toLocal();
    return '$category · ${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }
  @override
  Widget build(BuildContext context) {
    if (!_unlocked) return TrashPinGate(bridge: widget.bridge, onUnlocked: _unlockedNow);
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final entries = widget.controller.trash.items
            .where((entry) => entry.item.category == widget.controller.category)
            .toList();
        int countFor(MediaCategory category) =>
            widget.controller.trash.items.where((entry) => entry.item.category == category).length;
        final theme = Theme.of(context);
        final scheme = Theme.of(context).colorScheme;
        return Scaffold(
          body: SafeArea(
            bottom: false,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                child: VaultGlassSurface(
                  kind: 'card',
                  padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                  child: Row(children: [
                    if (_selecting)
                      IconButton(tooltip: '取消选择', onPressed: () => setState(_selected.clear), icon: const Icon(Icons.close_rounded)),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(_selecting ? '已选择 ${_selected.length} 项' : '回收站', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(
                          _selecting ? '选择要恢复或永久删除的项目' : '独立密码保护 · 可恢复或永久删除',
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ]),
                    ),
                    if (_selecting) ...[
                      IconButton(
                        tooltip: '全选',
                        onPressed: entries.isEmpty ? null : () => setState(() => _selected.addAll(entries.map((entry) => entry.item.id))),
                        icon: const Icon(Icons.select_all_rounded),
                      ),
                      IconButton(tooltip: '恢复所选', onPressed: _restoreSelected, icon: const Icon(Icons.restore_rounded)),
                      IconButton(tooltip: '永久删除所选', onPressed: _purgeSelected, icon: const Icon(Icons.delete_forever_outlined)),
                    ] else if (entries.isNotEmpty)
                      IconButton(tooltip: '清空回收站', onPressed: _clear, icon: const Icon(Icons.delete_sweep_outlined)),
                  ]),
                ),
              ),
              if (!_selecting) ...[
                const SizedBox(height: 8),
                VaultGlassSurface(
                  kind: 'capsule',
                  padding: const EdgeInsets.all(3),
                  child: VaultGlassSegment(
                    labels: [
                      for (final category in MediaCategory.values)
                        category == MediaCategory.photo
                            ? '照片 ${countFor(category)}'
                            : category == MediaCategory.video
                                ? '视频 ${countFor(category)}'
                                : '文件 ${countFor(category)}',
                    ],
                    selectedIndex: widget.controller.category.index,
                    onChanged: (index) {
                      if (index >= 0 && index < MediaCategory.values.length) {
                        widget.controller.selectCategory(MediaCategory.values[index]);
                      }
                    },
                  ),
                ),
              ],
              Expanded(
                child: entries.isEmpty
                    ? Center(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.delete_outline_rounded, size: 48, color: scheme.onSurfaceVariant),
                          const SizedBox(height: 10),
                          Text('回收站是空的', style: theme.textTheme.titleMedium?.copyWith(color: scheme.onSurfaceVariant)),
                        ]),
                      )
                    : ValueListenableBuilder<VaultPreferences>(
                        valueListenable: VaultPreferencesStore.changes,
                        builder: (context, preferences, _) {
                          if (preferences.libraryLayout == LibraryLayout.grid) {
                            return GridView.builder(
                              padding: const EdgeInsets.fromLTRB(8, 8, 8, 28),
                              itemCount: entries.length,
                              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 3,
                                mainAxisSpacing: 4,
                                crossAxisSpacing: 4,
                                childAspectRatio: 1,
                              ),
                              itemBuilder: (context, index) {
                                final entry = entries[index];
                                return _TrashGridTile(
                                  item: entry.item,
                                  label: _visibleName(entry.item),
                                  selecting: _selecting,
                                  selected: _selected.contains(entry.item.id),
                                  onTap: () => _selecting ? _toggleSelection(entry.item.id) : _openViewer(entry.item),
                                  onLongPressAt: (position) => _openMenu(entry.item, position: position),
                                );
                              },
                            );
                          }
                          return ListView.separated(
                            padding: const EdgeInsets.fromLTRB(8, 8, 8, 28),
                            itemCount: entries.length,
                            separatorBuilder: (_, __) => Divider(height: 1, indent: 96, endIndent: 12, color: scheme.onSurface.withAlpha(22)),
                            itemBuilder: (context, index) {
                              final entry = entries[index];
                              final item = entry.item;
                              final selected = _selected.contains(item.id);
                              final deleted = DateTime.fromMillisecondsSinceEpoch(entry.deletedAtUtcMs).toLocal().toString().substring(0, 16);
                              return GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onLongPressStart: (details) => _openMenu(item, position: details.globalPosition),
                                child: ListTile(
                                onTap: _selecting ? () => _toggleSelection(item.id) : () => _openViewer(item),
                                leading: SizedBox(
                                  width: 68,
                                  height: 68,
                                  child: Stack(fit: StackFit.expand, children: [
                                    ClipRRect(borderRadius: BorderRadius.circular(12), child: VaultThumbnailImage(item: item)),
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
                                title: Text(_visibleName(item), maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text('删除于 $deleted'),
                                trailing: _selecting ? null : Row(mainAxisSize: MainAxisSize.min, children: [
                                  VaultGlassButton(label: '恢复', onPressed: () => _restore(item.id)),
                                  IconButton(tooltip: '永久删除', onPressed: () => _purge(item), icon: const Icon(Icons.delete_forever_outlined)),
                                ]),
                              ),
                              );
                            },
                          );
                        },
                      ),
              ),
            ]),
          ),
        );
      },
    );
  }
}

class _TrashGridTile extends StatelessWidget {
  const _TrashGridTile({
    required this.item,
    required this.label,
    required this.selecting,
    required this.selected,
    required this.onTap,
    required this.onLongPressAt,
  });

  final VaultItemRecord item;
  final String label;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final void Function(Offset)? onLongPressAt;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return VaultGlassSurface(
      kind: 'card',
      padding: const EdgeInsets.all(2),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onLongPressStart: onLongPressAt == null ? null : (details) => onLongPressAt!(details.globalPosition),
          child: Stack(fit: StackFit.expand, children: [
            VaultThumbnailImage(item: item),
            if (selected) const ColoredBox(color: Color(0x33000000)),
            Align(
              alignment: Alignment.bottomCenter,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                color: Colors.black.withAlpha(90),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ),
            ),
            if (selecting)
              Align(
                alignment: Alignment.topRight,
                child: Container(
                  width: 22,
                  height: 22,
                  margin: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? scheme.primary : Colors.black38,
                    border: Border.all(color: Colors.white, width: 1.5),
                  ),
                  child: selected ? Icon(Icons.check_rounded, size: 16, color: scheme.onPrimary) : null,
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
