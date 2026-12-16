import 'vault_models.dart';

enum TrashRuleError {
  itemNotFound,
  folderNotFound,
  duplicateId,
  vaultMismatch,
  invalidInput,
}

typedef TrashRestoreResult = ({
  LibraryIndex library,
  TrashIndex trash,
  VaultItemRecord item,
});

typedef TrashPurgeResult = ({
  TrashIndex trash,
  List<VaultItemRecord> removed,
});

class TrashRules {
  static const int dayMs = 86400000;

  static TrashRestoreResult restore(
    LibraryIndex library,
    TrashIndex trash, {
    required String itemId,
  }) {
    if (library.vaultId != trash.vaultId) throw TrashRuleError.vaultMismatch;
    final entry = trash.items.where((value) => value.item.id == itemId).firstOrNull;
    if (entry == null) throw TrashRuleError.itemNotFound;
    if (library.items.any((item) => item.id == itemId)) {
      throw TrashRuleError.duplicateId;
    }
    final item = entry.item;
    final original = library.folders.where((f) => f.id == item.folderId).firstOrNull;
    final target = original != null && original.category == item.category
        ? original
        : library.folders
            .where((f) => f.category == item.category && f.isDefault)
            .firstOrNull;
    if (target == null) throw TrashRuleError.folderNotFound;
    final restored = item.withFolderId(target.id);
    return (
      library: library.copyWith(
        items: [...library.items, restored],
        revision: library.revision + 1,
      ),
      trash: trash.copyWith(
        items: trash.items.where((value) => value.item.id != itemId).toList(),
        revision: trash.revision + 1,
      ),
      item: restored,
    );
  }

  static TrashPurgeResult removeMany(TrashIndex trash, Set<String> itemIds) {
    final removed = <VaultItemRecord>[];
    final remaining = <TrashItemRecord>[];
    for (final entry in trash.items) {
      if (itemIds.contains(entry.item.id)) {
        removed.add(entry.item);
      } else {
        remaining.add(entry);
      }
    }
    if (removed.isEmpty) return (trash: trash, removed: const <VaultItemRecord>[]);
    return (
      trash: trash.copyWith(items: remaining, revision: trash.revision + 1),
      removed: List.unmodifiable(removed),
    );
  }

  static TrashPurgeResult purgeExpired(
    TrashIndex trash, {
    required TrashRetention retention,
    required int nowMs,
  }) {
    if (nowMs < 0) throw TrashRuleError.invalidInput;
    final days = retention.retentionDays;
    if (days == null) return (trash: trash, removed: const <VaultItemRecord>[]);
    final expiredIds = <String>{};
    final cutoff = nowMs - days * dayMs;
    for (final entry in trash.items) {
      if (entry.deletedAtUtcMs <= cutoff) expiredIds.add(entry.item.id);
    }
    return removeMany(trash, expiredIds);
  }

  static TrashPurgeResult empty(TrashIndex trash) {
    return removeMany(trash, {for (final entry in trash.items) entry.item.id});
  }
}
