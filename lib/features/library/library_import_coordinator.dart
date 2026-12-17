import 'package:flutter/material.dart';
import '../../core/vault_preferences_store.dart';
import '../../core/vault_bridge.dart';
import '../../core/vault_import_bridge.dart';
import '../../domain/vault_models.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import '../../ui/widgets/vault_motion.dart';
import 'import_source_sheet.dart';
import 'library_controller.dart';

class LibraryImportCoordinator {
  LibraryImportCoordinator({VaultImportBridge? bridge})
      : _bridge = bridge ?? VaultImportBridge();

  final VaultImportBridge _bridge;

  Future<void> run(BuildContext context, LibraryController controller) async {
    final source = await showVaultImportSourceSheet(context);
    if (source == null || !context.mounted) return;
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    var deleteOriginals = false;
    if (source == VaultImportSource.photos) {
      final preferences = await VaultPreferencesStore().load();
      if (!context.mounted) return;
      if (preferences.deleteOriginalsAfterImport) {
        deleteOriginals = true;
      } else {
        final choice = await showVaultDialog<bool>(
          context: context,
          builder: (dialogContext) => VaultGlassDialog(
            title: Text('导入后删除相册原件？', style: Theme.of(dialogContext).textTheme.titleLarge),
            content: const Text('删除后会从系统相册移除刚选中的原件。加密副本仍会保存在相匣中；未授予相册权限时，原件会保留。'),
            actions: [
              VaultGlassButton(onPressed: () => Navigator.pop(dialogContext), label: '取消'),
              VaultGlassButton(onPressed: () => Navigator.pop(dialogContext, false), label: '保留原件'),
              VaultGlassButton(label: '导入后删除原件', onPressed: () => Navigator.pop(dialogContext, true)),
            ],
          ),
        );
        if (choice == null || !context.mounted) return;
        deleteOriginals = choice;
      }
    }
    try {
      final imported = source == VaultImportSource.photos
          ? await _bridge.pickPhotos()
          : await _bridge.pickFiles(darkMode: darkMode);
      if (imported.isEmpty) return;
      final records = <VaultItemRecord>[];
      for (final media in imported) {
        final folder = controller.library.folders
            .where((f) => f.category == media.category && f.isDefault)
            .firstOrNull;
        if (folder == null) throw StateError('缺少默认文件夹');
        records.add(media.toRecord(folderId: folder.id));
      }
      final ok = controller.addImportedItems(records);
      if (!context.mounted) return;
      var message = ok ? '已导入 ${records.length} 项' : '导入记录保存失败';
      if (ok && deleteOriginals) {
        final identifiers = imported
            .map((media) => media.sourceAssetIdentifier)
            .whereType<String>()
            .toList(growable: false);
        if (identifiers.isNotEmpty) {
          try {
            final deleted = await _bridge.deleteOriginals(identifiers);
            if (!context.mounted) return;
            message += deleted >= identifiers.length
                ? '，并已删除 $deleted 个相册原件'
                : '，已删除 $deleted 个相册原件，其余未删除';
          } on VaultBridgeException catch (error) {
            message += error.code == 'photo_access_denied'
                ? '；未授予相册权限，原件未删除'
                : '；相册原件删除失败，请检查权限';
          } catch (_) {
            message += '；相册原件删除失败，请检查权限';
          }
        }
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } on VaultBridgeException catch (error) {
      if (!context.mounted) return;
      final message = error.code == 'not_unlocked'
          ? '保险库已锁定，请重新解锁'
          : '导入失败，请重试';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('导入失败，请重试')),
      );
    }
  }
}
