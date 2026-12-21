import 'vault_models.dart';

enum FolderRuleError implements Exception {
  folderNotFound, itemNotFound, invalidName, invalidInput, invalidOrder,
  duplicateId, defaultFolderProtected, categoryMismatch, vaultMismatch,
}
enum FolderDeleteMode { moveToDefault, moveToTrash }
typedef FolderDeleteResult = ({LibraryIndex library, TrashIndex trash});
class FolderRules {
  static const int maxNameLength = 64;
  static String _cleanName(String raw) {
    final name = raw.trim();
    if (name.isEmpty || name.length > maxNameLength) throw FolderRuleError.invalidName;
    return name;
  }
  static LibraryIndex createFolder(
    LibraryIndex index, {
    required String id,
    required MediaCategory category,
    required String name,
    required int nowMs,
  }) {
    if (id.isEmpty || nowMs < 0) throw FolderRuleError.invalidInput;
    if (index.folders.any((folder) => folder.id == id)) throw FolderRuleError.duplicateId;
    final clean = _cleanName(name);
    var nextSort = 0;
    for (final folder in index.folders) {
      if (folder.category == category && folder.sortIndex >= nextSort) nextSort = folder.sortIndex + 1;
    }
    final folder = FolderRecord(
      id: id, category: category, name: clean, sortIndex: nextSort,
      isDefault: false, createdAtUtcMs: nowMs,
    );
    return index.copyWith(folders: [...index.folders, folder], revision: index.revision + 1);
  }
  static LibraryIndex renameFolder(LibraryIndex index, {required String folderId, required String name}) {
    final clean = _cleanName(name);
    var found = false;
    final folders = index.folders.map((folder) {
      if (folder.id != folderId) return folder;
      found = true;
      if (!folder.isDefault) return folder.copyWith(name: clean);
      final base = clean.replaceAll(RegExp(r'\s*[（(]默认[)）]\s*$'), '').trim();
      return folder.copyWith(name: '${base.isEmpty ? '默认' : base} (默认)');
    }).toList(growable: false);
    if (!found) throw FolderRuleError.folderNotFound;
    return index.copyWith(folders: folders, revision: index.revision + 1);
  }
  static LibraryIndex reorderFolders(
    LibraryIndex index, {required MediaCategory category, required List<String> orderedIds}
  ) {
    final inCategory = index.folders.where((f) => f.category == category).toList();
    final byId = {for (final folder in inCategory) folder.id: folder};
    if (orderedIds.length != byId.length ||
        orderedIds.toSet().length != orderedIds.length ||
        orderedIds.any((id) => !byId.containsKey(id))) throw FolderRuleError.invalidOrder;
    final ordered = [
      for (var i = 0; i < orderedIds.length; i++) byId[orderedIds[i]]!.copyWith(sortIndex: i),
    ];
    return index.copyWith(
      folders: [...index.folders.where((f) => f.category != category), ...ordered],
      revision: index.revision + 1,
    );
  }
  static LibraryIndex moveItem(LibraryIndex index, {required String itemId, required String targetFolderId}) {
    final folder = index.folders.where((f) => f.id == targetFolderId).firstOrNull;
    final item = index.items.where((i) => i.id == itemId).firstOrNull;
    if (folder == null) throw FolderRuleError.folderNotFound;
    if (item == null) throw FolderRuleError.itemNotFound;
    if (folder.category != item.category) throw FolderRuleError.categoryMismatch;
    if (item.folderId == targetFolderId) return index;
    final items = [
      for (final current in index.items)
        current.id == itemId ? current.withFolderId(targetFolderId) : current,
    ];
    return index.copyWith(items: items, revision: index.revision + 1);
  }
  static FolderDeleteResult deleteFolder(
    LibraryIndex library,
    TrashIndex trash, {
    required String folderId,
    required FolderDeleteMode mode,
    required int nowMs,
  }) {
    if (nowMs < 0 || library.vaultId != trash.vaultId) {
      throw library.vaultId != trash.vaultId
          ? FolderRuleError.vaultMismatch
          : FolderRuleError.invalidInput;
    }
    final folder = library.folders.where((f) => f.id == folderId).firstOrNull;
    if (folder == null) throw FolderRuleError.folderNotFound;
    if (folder.isDefault) throw FolderRuleError.defaultFolderProtected;
    final movedItems = library.items.where((i) => i.folderId == folderId).toList();
    final remainingFolders = library.folders.where((f) => f.id != folderId).toList();
    if (mode == FolderDeleteMode.moveToDefault) {
      final target = remainingFolders
          .where((f) => f.category == folder.category && f.isDefault).firstOrNull;
      if (target == null) throw FolderRuleError.folderNotFound;
      final items = [
        for (final item in library.items)
          item.folderId == folderId ? item.withFolderId(target.id) : item,
      ];
      return (
        library: library.copyWith(
          folders: remainingFolders, items: items, revision: library.revision + 1,
        ),
        trash: trash,
      );
    }
    final trashIds = {for (final entry in trash.items) entry.item.id};
    if (movedItems.any((item) => trashIds.contains(item.id))) throw FolderRuleError.duplicateId;
    final items = library.items.where((i) => i.folderId != folderId).toList();
    final entries = [
      ...trash.items,
      for (final item in movedItems) TrashItemRecord(item: item, deletedAtUtcMs: nowMs),
    ];
    return (
      library: library.copyWith(
        folders: remainingFolders, items: items, revision: library.revision + 1,
      ),
      trash: trash.copyWith(items: entries, revision: trash.revision + 1),
    );
  }
}
