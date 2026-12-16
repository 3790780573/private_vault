import 'package:flutter/material.dart';
import '../../ui/widgets/vault_glass_surface.dart';

enum VaultImportSource { photos, files }

Future<VaultImportSource?> showVaultImportSourceSheet(BuildContext context) {
  return showModalBottomSheet<VaultImportSource>(
    context: context,
    backgroundColor: Colors.transparent,
    elevation: 0,
    builder: (sheetContext) {
      return VaultGlassSurface(
        kind: 'card',
        padding: const EdgeInsets.fromLTRB(8, 10, 8, 8),
        child: SafeArea(
          child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('从相册导入照片或视频'),
              subtitle: const Text('通过系统选择器，只读取你选中的项目'),
              onTap: () => Navigator.pop(sheetContext, VaultImportSource.photos),
            ),
            ListTile(
              leading: const Icon(Icons.folder_open_rounded),
              title: const Text('从文件导入'),
              subtitle: const Text('保留原始字节，不压缩、不转码'),
              onTap: () => Navigator.pop(sheetContext, VaultImportSource.files),
            ),
            const Divider(height: 1),
            ListTile(
              title: const Text('取消', textAlign: TextAlign.center),
              onTap: () => Navigator.pop(sheetContext),
            ),
          ],
          ),
        ),
      );
    },
  );
}
