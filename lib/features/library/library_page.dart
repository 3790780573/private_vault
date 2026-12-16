import 'package:flutter/material.dart';
import '../../core/vault_bridge.dart';
import '../../core/vault_data_bridge.dart';
import '../../domain/vault_models.dart';
import '../../ui/widgets/vault_glass_surface.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import '../folders/folder_manager_page.dart';
import 'library_controller.dart';
import 'vault_thumbnail_image.dart';
class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key, required this.controller, required this.onImport, this.onManageFolders, this.dataBridge});
  final LibraryController controller;
  final VoidCallback onImport;
  final VoidCallback? onManageFolders;
  final VaultDataBridge? dataBridge;
  String _categoryLabel(MediaCategory category) {
    return switch (category) { MediaCategory.photo => '照片', MediaCategory.video => '视频', MediaCategory.file => '文件' };
  }
  void _openFolders(BuildContext context) {
    if (onManageFolders != null) { onManageFolders!(); return; }
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => FolderManagerPage(controller: controller)));
  }
  Future<void> _open(BuildContext context, VaultItemRecord item) async {
    try {
      await (dataBridge ?? VaultDataBridge()).openViewer(item);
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
    }
  }
  Future<void> _deleteItem(BuildContext context, VaultItemRecord item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => VaultGlassDialog(
        title: Text('移到回收站？', style: Theme.of(dialogContext).textTheme.titleLarge),
        content: Text('“${item.displayName}”会移到回收站，之后可以在回收站恢复。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('取消')),
          VaultGlassButton(label: '移到回收站', onPressed: () => Navigator.pop(dialogContext, true)),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final moved = controller.deleteItem(itemId: item.id, nowMs: DateTime.now().millisecondsSinceEpoch);
    if (!moved && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(controller.error ?? '删除失败')));
    }
  }
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(animation: controller, builder: (context, _) {
      final items = controller.visibleItems;
      return Scaffold(
        appBar: AppBar(title: const Text('暗匣·私密相册'), actions: [
          IconButton(tooltip: '管理文件夹', onPressed: () => _openFolders(context), icon: const Icon(Icons.folder_outlined)),
        ]),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: VaultGlassSurface(
              kind: 'capsule',
              padding: const EdgeInsets.all(4),
              child: SegmentedButton<MediaCategory>(
                segments: [for (final category in MediaCategory.values) ButtonSegment(value: category, label: Text(_categoryLabel(category)))],
                selected: {controller.category},
                onSelectionChanged: (value) => controller.selectCategory(value.first),
              ),
            ),
          ),
          SizedBox(
            height: 48,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ChoiceChip(label: const Text('全部'), selected: controller.selectedFolderId == null, onSelected: (_) => controller.selectFolder(null)),
              ),
              for (final folder in controller.folders)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(label: Text(folder.name), selected: controller.selectedFolderId == folder.id, onSelected: (_) => controller.selectFolder(folder.id)),
                ),
            ]),
          ),
          if (controller.error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text(controller.error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          Expanded(
            child: items.isEmpty
                ? const Center(child: Text('这里还没有内容'))
                : GridView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: items.length,
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 8, crossAxisSpacing: 8),
                    itemBuilder: (context, index) => _ItemTile(item: items[index], onTap: () => _open(context, items[index]), onLongPress: () => _deleteItem(context, items[index])),
                  ),
          ),
        ]),
        floatingActionButton: FloatingActionButton.extended(onPressed: onImport, icon: const Icon(Icons.add_rounded), label: const Text('导入')),
      );
    });
  }
}
class _ItemTile extends StatelessWidget {
  const _ItemTile({required this.item, required this.onTap, required this.onLongPress});
  final VaultItemRecord item;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(children: [
            Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(8), child: VaultThumbnailImage(item: item))),
            const SizedBox(height: 6),
            Text(item.displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
          ]),
        ),
      ),
    );
  }
}
