import 'dart:math';
import 'package:flutter/material.dart';
import '../../domain/vault_models.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import '../../ui/widgets/vault_glass_surface.dart';
import '../../ui/widgets/vault_secondary_page.dart';
import '../library/library_controller.dart';
import 'folder_dialogs.dart';

class FolderManagerPage extends StatelessWidget {
  const FolderManagerPage({super.key, required this.controller});

  final LibraryController controller;

  String _label(MediaCategory category) {
    return switch (category) {
      MediaCategory.photo => '照片',
      MediaCategory.video => '视频',
      MediaCategory.file => '文件',
    };
  }

  String _newId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return 'folder-${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
  }

  void _showError(BuildContext context) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(controller.error ?? '操作失败')),
    );
  }

  Future<void> _add(BuildContext context) async {
    final name = await showFolderNameDialog(context, title: '新建文件夹');
    if (name == null) return;
    final ok = controller.createFolder(
      id: _newId(),
      name: name,
      nowMs: DateTime.now().millisecondsSinceEpoch,
    );
    if (!ok) _showError(context);
  }

  Future<void> _rename(BuildContext context, FolderRecord folder) async {
    final name = await showFolderNameDialog(
      context,
      title: '重命名文件夹',
      initialName: folder.name,
    );
    if (name == null) return;
    if (!controller.renameFolder(folderId: folder.id, name: name)) {
      _showError(context);
    }
  }

  Future<void> _delete(BuildContext context, FolderRecord folder) async {
    final hasItems = controller.library.items.any((item) => item.folderId == folder.id);
    final mode = await showFolderDeleteDialog(
      context,
      folderName: folder.name,
      hasItems: hasItems,
    );
    if (mode == null) return;
    if (!controller.deleteFolder(
      folderId: folder.id,
      mode: mode,
      nowMs: DateTime.now().millisecondsSinceEpoch,
    )) {
      _showError(context);
    }
  }

  void _reorder(BuildContext context, List<FolderRecord> folders, int oldIndex, int newIndex) {
    if (newIndex > oldIndex) newIndex -= 1;
    final ids = [for (final folder in folders) folder.id];
    final moved = ids.removeAt(oldIndex);
    ids.insert(newIndex, moved);
    if (!controller.reorderFolders(ids)) _showError(context);
  }

  @override
  Widget build(BuildContext context) {
    return VaultSecondaryPage(
      title: '${_label(controller.category)}文件夹',
      child: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          final folders = controller.folders;
          final maxHeight = MediaQuery.sizeOf(context).height * 0.58;
          int countFor(FolderRecord folder) => controller.library.items
              .where((item) => item.category == controller.category && item.folderId == folder.id)
              .length;
          return Column(
            children: [
              if (controller.error != null)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    controller.error!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: 128, maxHeight: maxHeight),
                      child: SizedBox(
                        width: double.infinity,
                        child: VaultGlassSurface(
                          kind: 'card',
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: folders.isEmpty
                              ? const SizedBox(
                                  height: 88,
                                  child: Center(child: Text('还没有文件夹')),
                                )
                              : ReorderableListView.builder(
                                shrinkWrap: true,
                                itemCount: folders.length,
                                onReorder: (oldIndex, newIndex) => _reorder(context, folders, oldIndex, newIndex),
                                itemBuilder: (context, index) {
                                  final folder = folders[index];
                                  return ListTile(
                                    key: ValueKey(folder.id),
                                    visualDensity: VisualDensity.compact,
                                    leading: Icon(folder.isDefault ? Icons.star_rounded : Icons.folder_outlined, size: 22),
                                    title: Text('${folder.name} (${countFor(folder)})', maxLines: 1, overflow: TextOverflow.ellipsis),
                                    subtitle: Text(folder.isDefault ? '默认文件夹，可改名，不可删除' : '长按拖动可排序'),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          tooltip: '重命名',
                                          onPressed: () => _rename(context, folder),
                                          icon: const Icon(Icons.edit_outlined),
                                        ),
                                        if (!folder.isDefault)
                                          IconButton(
                                            tooltip: '删除',
                                            onPressed: () => _delete(context, folder),
                                            icon: const Icon(Icons.delete_outline_rounded),
                                          ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
                child: VaultGlassButton(
                  label: '新建文件夹',
                  icon: Icons.create_new_folder_outlined,
                  onPressed: () => _add(context),
                  expanded: true,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
