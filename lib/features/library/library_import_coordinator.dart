import 'package:flutter/material.dart';
import '../../core/vault_preferences_store.dart';
import '../../core/vault_bridge.dart';
import '../../core/vault_import_bridge.dart';
import '../../domain/vault_models.dart';
import 'import_source_sheet.dart';
import 'library_controller.dart';

class LibraryImportCoordinator {
  LibraryImportCoordinator({VaultImportBridge? bridge})
      : _bridge = bridge ?? VaultImportBridge();

  final VaultImportBridge _bridge;

  Future<void> run(
    BuildContext context,
    LibraryController controller, {
    required VaultImportSource source,
    bool Function()? isLocked,
  }) async {
    final darkMode = Theme.of(context).brightness == Brightness.dark;
    final preferences = await VaultPreferencesStore().load();
    if (!context.mounted) return;
    final deleteOriginals = source != VaultImportSource.files && preferences.deleteOriginalsAfterImport;
    try {
      final imported = switch (source) {
        VaultImportSource.photos => await _bridge.pickPhotos(kind: 'photo'),
        VaultImportSource.videos => await _bridge.pickPhotos(kind: 'video'),
        VaultImportSource.files => await _bridge.pickFiles(darkMode: darkMode),
      };
      if (imported.isEmpty) return;
      final records = <VaultItemRecord>[];
      for (final media in imported) {
        final folder = controller.library.folders
            .where((f) => f.category == media.category && f.isDefault)
            .firstOrNull;
        if (folder == null) throw StateError('缺少默认文件夹');
        records.add(media.toRecord(folderId: folder.id));
      }
      if (isLocked?.call() == true) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('保险库已锁定，导入结果未保存，请解锁后重试')),
          );
        }
        return;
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
