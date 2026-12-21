import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import '../../core/vault_preferences_store.dart';
import '../../core/vault_bridge.dart';
import '../../core/vault_data_bridge.dart';
import '../../domain/vault_models.dart';
import '../../ui/widgets/vault_glass_surface.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import '../../ui/widgets/vault_motion.dart';
import '../folders/folder_manager_page.dart';
import 'import_source_sheet.dart';
import 'library_controller.dart';
import 'vault_thumbnail_image.dart';

enum _LibraryMenuAction { delete, select }

class LibraryPage extends StatefulWidget {
  const LibraryPage({
    super.key,
    required this.controller,
    required this.onImport,
    this.onManageFolders,
    this.onViewerOpened,
    this.onViewerClosed,
    this.favoritesOnly = false,
    this.dataBridge,
    this.bridge,
  });
  final LibraryController controller;
  final ValueChanged<VaultImportSource> onImport;
  final VoidCallback? onManageFolders;
  final VoidCallback? onViewerOpened;
  final ValueChanged<bool>? onViewerClosed;
  final bool favoritesOnly;
  final VaultDataBridge? dataBridge;
  final VaultBridge? bridge;
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final Set<String> _selected = {};
  late final VaultBridge _bridge;
  Timer? _securityTimer;
  VaultSecurityState? _security;
  bool _refreshingSecurity = false;
  LibraryController get controller => widget.controller;
  ValueChanged<VaultImportSource> get onImport => widget.onImport;
  VoidCallback? get onManageFolders => widget.onManageFolders;
  VaultDataBridge? get dataBridge => widget.dataBridge;
  bool get _selecting => _selected.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _bridge = widget.bridge ?? VaultBridge();
    _refreshSecurity();
    _securityTimer = Timer.periodic(const Duration(seconds: 2), (_) => _refreshSecurity());
    VaultPreferencesStore.changes.addListener(_refreshSecurity);
  }

  @override
  void dispose() {
    _securityTimer?.cancel();
    VaultPreferencesStore.changes.removeListener(_refreshSecurity);
    super.dispose();
  }

  Future<void> _refreshSecurity() async {
    if (_refreshingSecurity) return;
    _refreshingSecurity = true;
    try {
      final state = await _bridge.securityState();
      if (mounted) setState(() => _security = state);
    } catch (_) {
      if (mounted) setState(() => _security = null);
    } finally {
      _refreshingSecurity = false;
    }
  }

  String _securitySummary(VaultPreferences preferences) {
    final state = _security;
    if (state == null) return '正在读取实时安全状态…';
    if (!state.unlocked) return '保险库已锁定';
    if (state.screenCaptured) return '检测到屏幕正在被录制 · 已解锁';
    if (!state.encryptionReady) return '加密材料未就绪 · 已解锁';
    if (!state.screenshotMonitoring) return '截屏监听未运行 · 已解锁';
    if (!preferences.screenshotNoticeEnabled) return '截屏提醒已关闭 · 已解锁 · 截屏监听运行中';
    return '实时安全防护中 · 已解锁 · 加密已就绪 · 截屏监听运行中';
  }

  String _categoryLabel(MediaCategory category) {
    return switch (category) { MediaCategory.photo => '照片', MediaCategory.video => '视频', MediaCategory.file => '文件' };
  }
  VaultImportSource get _importSource => switch (controller.category) {
    MediaCategory.photo => VaultImportSource.photos,
    MediaCategory.video => VaultImportSource.videos,
    MediaCategory.file => VaultImportSource.files,
  };
  IconData get _importIcon => switch (controller.category) {
    MediaCategory.photo => Icons.photo_outlined,
    MediaCategory.video => Icons.videocam_outlined,
    MediaCategory.file => Icons.insert_drive_file_outlined,
  };
  String get _importLabel => switch (controller.category) {
    MediaCategory.photo => '导入照片',
    MediaCategory.video => '导入视频',
    MediaCategory.file => '导入文件',
  };
  void _openFolders(BuildContext context) {
    if (onManageFolders != null) { onManageFolders!(); return; }
    Navigator.of(context).push(VaultSpringPageRoute(builder: (_) => FolderManagerPage(controller: controller)));
  }
  void _openFavorites(BuildContext context) {
    Navigator.of(context).push(VaultSpringPageRoute(
      builder: (_) => LibraryPage(
        controller: controller,
        favoritesOnly: true,
        onImport: (_) {},
        onViewerOpened: widget.onViewerOpened,
        onViewerClosed: widget.onViewerClosed,
        bridge: widget.bridge,
      ),
    ));
  }
  Future<void> _open(BuildContext context, VaultItemRecord item) async {
    widget.onViewerOpened?.call();
    var closedInBackground = false;
    VaultItemRecord? pendingItem;
    final items = controller.visibleItems;
    final currentIndex = items.indexWhere((entry) => entry.id == item.id);
    var currentItem = item;
    try {
      closedInBackground = await (dataBridge ?? VaultDataBridge()).openViewer(
        item,
        items: items,
        index: currentIndex < 0 ? 0 : currentIndex,
        onPrevious: () {
          final index = items.indexWhere((entry) => entry.id == item.id);
          if (index > 0) pendingItem = items[index - 1];
        },
        onNext: () {
          final index = items.indexWhere((entry) => entry.id == item.id);
          if (index >= 0 && index < items.length - 1) pendingItem = items[index + 1];
        },
        onCurrent: (itemId) {
          final index = items.indexWhere((entry) => entry.id == itemId);
          if (index >= 0) currentItem = items[index];
        },
        onDelete: () {
          controller.deleteItem(itemId: currentItem.id, nowMs: DateTime.now().millisecondsSinceEpoch);
        },
        onFavorite: () {
          controller.toggleFavorite(currentItem.id);
        },
      );
    } on VaultBridgeException catch (error) {
      if (!context.mounted) return;
      final message = switch (error.code) {
        'viewer_unsupported' => '这种文件暂时不支持预览',
        'viewer_no_presenter' => '无法打开查看器',
        _ => '无法打开该文件',
      };
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('无法打开该文件')));
    } finally {
      widget.onViewerClosed?.call(closedInBackground);
    }
    if (!context.mounted || pendingItem == null) return;
    await _open(context, pendingItem!);
  }
  Future<void> _deleteItem(BuildContext context, VaultItemRecord item) async {
    final moved = controller.deleteItem(itemId: item.id, nowMs: DateTime.now().millisecondsSinceEpoch);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(moved ? '已移到回收站' : (controller.error ?? '删除失败'))),
    );
  }
  void _toggleSelection(String itemId) {
    setState(() {
      if (!_selected.add(itemId)) _selected.remove(itemId);
    });
  }
  void _cancelSelection() => setState(_selected.clear);
  void _selectAll() => setState(() {
    _selected
      ..clear()
      ..addAll(controller.visibleItems.map((item) => item.id));
  });
  Future<void> _showItemMenu(BuildContext context, VaultItemRecord item, {Offset? position}) async {
    final pos = position;
    if (pos != null) {
      final favorite = controller.isFavorite(item.id);
      final items = <Map<String, Object?>>[
        {'id': 'view', 'label': '查看'},
        {'id': 'favorite', 'label': favorite ? '取消收藏' : '收藏'},
        {'id': 'detail', 'label': '详情'},
        if (!widget.favoritesOnly) {'id': 'move', 'label': '移动到文件夹'},
        if (!widget.favoritesOnly) {'id': 'select', 'label': '批量选择'},
        {'id': 'delete', 'label': '移入回收站', 'destructive': true},
      ];
      final action = await const MethodChannel('private_vault/context_menu').invokeMethod<String>(
        'show',
        {'x': pos.dx, 'y': pos.dy, 'items': items},
      );
      if (!mounted || action == null) return;
      switch (action) {
        case 'view':
          await _open(context, item);
        case 'favorite':
          controller.toggleFavorite(item.id);
        case 'detail':
          await _showDetail(context, item);
        case 'move':
          _openFolders(context);
        case 'select':
          setState(() => _selected.add(item.id));
        case 'delete':
          await _deleteItem(context, item);
      }
      return;
    }
    final action = await showVaultMenu<_LibraryMenuAction>(
      context: context,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: VaultGlassSurface(
            kind: 'card',
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded, color: Colors.red),
                title: const Text('移到回收站', style: TextStyle(color: Colors.red)),
                onTap: () => Navigator.pop(sheetContext, _LibraryMenuAction.delete),
              ),
              ListTile(
                leading: const Icon(Icons.checklist_rounded),
                title: const Text('选择多项'),
                onTap: () => Navigator.pop(sheetContext, _LibraryMenuAction.select),
              ),
              const Divider(height: 1),
              ListTile(
                title: const Text('取消', textAlign: TextAlign.center),
                onTap: () => Navigator.pop(sheetContext),
              ),
            ]),
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == _LibraryMenuAction.delete) {
      await _deleteItem(context, item);
    } else if (action == _LibraryMenuAction.select) {
      setState(() => _selected.add(item.id));
    }
  }

  Future<void> _showDetail(BuildContext context, VaultItemRecord item) async {
    final date = DateTime.fromMillisecondsSinceEpoch(item.importedAtUtcMs).toLocal();
    final text = '${date.month}月${date.day}日 ${date.hour}:${date.minute}\n'
        '${item.uti}\n'
        '大小：${item.sizeBytes} 字节';
    await showVaultDialog<void>(
      context: context,
      builder: (dialogContext) => VaultGlassDialog(
        title: Text(item.displayName, style: Theme.of(dialogContext).textTheme.titleLarge),
        content: Text(text, textAlign: TextAlign.center),
        actions: [VaultGlassButton(label: '关闭', onPressed: () => Navigator.pop(dialogContext))],
      ),
    );
  }
  Future<void> _deleteSelected() async {
    if (_selected.isEmpty) return;
    final count = _selected.length;
    final ok = await showVaultDialog<bool>(
      context: context,
      builder: (dialogContext) => VaultGlassDialog(
        title: Text('将所选 $count 项移到回收站？', style: Theme.of(dialogContext).textTheme.titleLarge),
        content: const Text('之后可以在回收站恢复。'),
        actions: [
          VaultGlassButton(label: '取消', onPressed: () => Navigator.pop(dialogContext, false)),
          VaultGlassButton(label: '移到回收站', onPressed: () => Navigator.pop(dialogContext, true)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final moved = controller.deleteItems(itemIds: _selected, nowMs: DateTime.now().millisecondsSinceEpoch);
    if (!moved) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(controller.error ?? '删除失败')));
      return;
    }
    if (mounted) setState(_selected.clear);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(animation: controller, builder: (context, _) {
      final items = widget.favoritesOnly
          ? controller.library.items
                .where((item) => item.isFavorite && item.category == controller.category)
                .toList()
          : controller.visibleItems;
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final favoriteCount = controller.library.items.where((item) => item.isFavorite).length;
      int countFor(MediaCategory category) => controller.library.items
          .where((item) => item.category == category && (!widget.favoritesOnly || item.isFavorite))
          .length;
      String folderLabel(String name, String? folderId) {
        final count = folderId == null
            ? countFor(controller.category)
            : controller.library.items
                  .where((item) => item.category == controller.category && item.folderId == folderId)
                  .length;
        return '$name $count';
      }
      var headerTitle = widget.favoritesOnly ? '收藏 $favoriteCount' : '相匣';
      if (!widget.favoritesOnly && controller.selectedFolderId != null) {
        for (final folder in controller.folders) {
          if (folder.id == controller.selectedFolderId) headerTitle = '${folder.name} ${items.length}';
        }
      }
      return Scaffold(
        body: SafeArea(bottom: false, child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              VaultGlassSurface(
                kind: 'card',
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                child: Row(children: [
                  if (_selecting) IconButton(tooltip: '取消选择', onPressed: _cancelSelection, icon: const Icon(Icons.close_rounded)),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(_selecting ? '已选择 ${_selected.length} 项' : headerTitle, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    ValueListenableBuilder<VaultPreferences>(
                      valueListenable: VaultPreferencesStore.changes,
                      builder: (context, preferences, _) => Text(
                        _securitySummary(preferences),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: _security == null || _security?.screenCaptured == true ? scheme.error : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ])),
                  if (_selecting) ...[
                    IconButton(tooltip: '全选', onPressed: _selectAll, icon: const Icon(Icons.select_all_rounded)),
                    IconButton(tooltip: '移到回收站', onPressed: _deleteSelected, icon: const Icon(Icons.delete_outline_rounded)),
                  ] else if (widget.favoritesOnly)
                    IconButton(tooltip: '返回', onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.chevron_left_rounded))
                  else
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(tooltip: '收藏', onPressed: () => _openFavorites(context), icon: const Icon(Icons.favorite_border_rounded)),
                      IconButton(tooltip: '管理文件夹', onPressed: () => _openFolders(context), icon: const Icon(Icons.folder_outlined)),
                    ]),
                ]),
              ),
              if (!_selecting) ...[
                const SizedBox(height: 8),
                VaultGlassSurface(
                  kind: 'capsule',
                  padding: const EdgeInsets.all(3),
                  child: VaultGlassSegment(
                    labels: [
                      for (final category in MediaCategory.values)
                        '${_categoryLabel(category)} ${countFor(category)}',
                    ],
                    selectedIndex: controller.category.index,
                    onChanged: (index) {
                      if (index >= 0 && index < MediaCategory.values.length) {
                        controller.selectCategory(MediaCategory.values[index]);
                      }
                    },
                  ),
                ),
                const SizedBox(height: 8),
                if (!widget.favoritesOnly) ...[
                  SizedBox(
                  height: 36,
                  child: VaultGlassSurface(
                    kind: 'capsule',
                    child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 6), children: [
                      _folderChip(context, folderLabel('全部', null), controller.selectedFolderId == null, () => controller.selectFolder(null)),
                      for (final folder in controller.folders)
                        _folderChip(context, folderLabel(folder.name, folder.id), controller.selectedFolderId == folder.id, () => controller.selectFolder(folder.id)),
                    ]),
                  ),
                  ),
                ],
              ],
            ]),
          ),
          if (controller.error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text(controller.error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          Expanded(
            child: ValueListenableBuilder<VaultPreferences>(
              valueListenable: VaultPreferencesStore.changes,
              builder: (context, preferences, _) {
                if (items.isEmpty) return const Center(child: Text('这里还没有内容'));
                if (preferences.libraryLayout == LibraryLayout.list) {
                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 28),
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return _ListItemTile(
                        item: item,
                        selecting: _selecting,
                        selected: _selected.contains(item.id),
                        onTap: () => _selecting ? _toggleSelection(item.id) : _open(context, item),
                        onLongPressAt: (position) => _selecting ? _toggleSelection(item.id) : _showItemMenu(context, item, position: position),
                        onMore: () => _showItemMenu(context, item),
                      );
                    },
                  );
                }
                return GridView.builder(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 28),
                  itemCount: items.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 4, crossAxisSpacing: 4, childAspectRatio: 1),
                  itemBuilder: (context, index) {
                    final item = items[index];
                    return _ItemTile(
                      item: item,
                      selecting: _selecting,
                      selected: _selected.contains(item.id),
                      onTap: () => _selecting ? _toggleSelection(item.id) : _open(context, item),
                      onLongPressAt: (position) => _selecting ? _toggleSelection(item.id) : _showItemMenu(context, item, position: position),
                    );
                  },
                );
              },
            ),
          ),
        ])),
        floatingActionButton: _selecting || widget.favoritesOnly
            ? null
            : VaultGlassButton(
                onPressed: () => onImport(_importSource),
                icon: _importIcon,
                label: _importLabel,
              ),
      );
    });
  }
  Widget _folderChip(BuildContext context, String label, bool selected, VoidCallback onTap) {
    return _SpringFolderChip(label: label, selected: selected, onTap: onTap);
  }
}

class _SpringFolderChip extends StatefulWidget {
  const _SpringFolderChip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_SpringFolderChip> createState() => _SpringFolderChipState();
}

class _SpringFolderChipState extends State<_SpringFolderChip> with SingleTickerProviderStateMixin {
  late final AnimationController _selection = AnimationController.unbounded(
    vsync: this,
    value: widget.selected ? 1 : 0,
  );

  static final SpringDescription _spring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 300),
    bounce: 0.18,
  );

  @override
  void didUpdateWidget(covariant _SpringFolderChip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected == widget.selected) return;
    _selection.animateWith(SpringSimulation(
      _spring,
      _selection.value,
      widget.selected ? 1.0 : 0.0,
      0.0,
      tolerance: const Tolerance(distance: 0.0005, velocity: 0.0005),
      snapToEnd: true,
    ));
  }

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedBuilder(
          animation: _selection,
          builder: (context, _) {
            final t = _selection.value.clamp(0.0, 1.0);
            return Transform.scale(
              scale: 1.0 + 0.025 * t,
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 2),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: Color.lerp(Colors.transparent, scheme.onSurface.withAlpha(24), t),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  widget.label,
                  style: TextStyle(
                    fontWeight: FontWeight.lerp(FontWeight.w400, FontWeight.w600, t),
                    color: scheme.onSurface,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

Widget _selectionBadge(BuildContext context, {required bool selecting, required bool selected}) {
  if (!selecting) return const SizedBox.shrink();
  final scheme = Theme.of(context).colorScheme;
  return Align(
    alignment: Alignment.topRight,
    child: Container(
      width: 24,
      height: 24,
      margin: const EdgeInsets.all(4),
      decoration: BoxDecoration(shape: BoxShape.circle, color: selected ? scheme.primary : Colors.black38, border: Border.all(color: Colors.white, width: 1.5)),
      child: selected ? Icon(Icons.check_rounded, size: 17, color: scheme.onPrimary) : null,
    ),
  );
}

String _visibleName(VaultItemRecord item) {
  final name = item.displayName.trim();
  if (!RegExp(r'^item-\d+(\.[A-Za-z0-9]+)?$', caseSensitive: false).hasMatch(name)) return name;
  return switch (item.category) {
    MediaCategory.photo => '照片',
    MediaCategory.video => '视频',
    MediaCategory.file => '文件',
  };
}

class _ItemTile extends StatelessWidget {
  const _ItemTile({required this.item, required this.selecting, required this.selected, required this.onTap, required this.onLongPressAt});
  final VaultItemRecord item;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final void Function(Offset)? onLongPressAt;
  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPressStart: onLongPressAt == null
            ? null
            : (details) => onLongPressAt!(details.globalPosition),
        child: Stack(fit: StackFit.expand, children: [
          VaultThumbnailImage(item: item),
          if (selected) const ColoredBox(color: Color(0x33000000)),
          _selectionBadge(context, selecting: selecting, selected: selected),
        ]),
      ),
    );
  }
}

class _ListItemTile extends StatelessWidget {
  const _ListItemTile({required this.item, required this.selecting, required this.selected, required this.onTap, required this.onLongPressAt, required this.onMore});
  final VaultItemRecord item;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final void Function(Offset)? onLongPressAt;
  final VoidCallback onMore;

  String get _date {
    final date = DateTime.fromMillisecondsSinceEpoch(item.importedAtUtcMs).toLocal();
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPressStart: onLongPressAt == null
          ? null
          : (details) => onLongPressAt!(details.globalPosition),
      child: SizedBox(
        height: 92,
        child: Row(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 92,
              height: 92,
              child: Stack(fit: StackFit.expand, children: [
                VaultThumbnailImage(item: item),
                if (selected) const ColoredBox(color: Color(0x33000000)),
                _selectionBadge(context, selecting: selecting, selected: selected),
              ]),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_visibleName(item), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500)),
              const SizedBox(height: 4),
              Text('${item.category.name == 'photo' ? '照片' : item.category.name == 'video' ? '视频' : '文件'} · $_date', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ]),
          ),
          if (!selecting) IconButton(tooltip: '更多操作', onPressed: onMore, icon: const Icon(Icons.more_horiz_rounded)),
        ]),
      ),
    );
  }
}
