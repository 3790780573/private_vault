import 'package:flutter/material.dart';
import '../../domain/folder_rules.dart';
import '../../ui/widgets/vault_glass_controls.dart';

Future<String?> showFolderNameDialog(
  BuildContext context, {
  required String title,
  String initialName = '',
}) async {
  final controller = TextEditingController(text: initialName);
  final result = await showDialog<String>(
    context: context,
    builder: (dialogContext) {
      return VaultGlassDialog(
        title: Text(title, style: Theme.of(dialogContext).textTheme.titleLarge),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: FolderRules.maxNameLength,
          decoration: const InputDecoration(labelText: '文件夹名称'),
          onSubmitted: (value) {
            final name = value.trim();
            if (name.isNotEmpty) Navigator.pop(dialogContext, name);
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          VaultGlassButton(
            onPressed: () {
              final name = controller.text.trim();
              if (name.isNotEmpty) Navigator.pop(dialogContext, name);
            },
            label: '确定',
          ),
        ],
      );
    },
  );
  controller.dispose();
  return result;
}

Future<FolderDeleteMode?> showFolderDeleteDialog(
  BuildContext context, {
  required String folderName,
  required bool hasItems,
}) {
  return showDialog<FolderDeleteMode>(
    context: context,
    builder: (dialogContext) {
      return VaultGlassDialog(
        title: Text('删除文件夹“$folderName”', style: Theme.of(dialogContext).textTheme.titleLarge),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          if (hasItems)
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('这个文件夹里还有内容，请选择处理方式：'),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, FolderDeleteMode.moveToDefault),
            child: const Text('将内容移到默认文件夹'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, FolderDeleteMode.moveToTrash),
            child: const Text('将内容移到回收站'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
        ]),
        actions: const [],
      );
    },
  );
}
