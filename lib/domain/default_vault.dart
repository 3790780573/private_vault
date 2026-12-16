import 'vault_models.dart';

class VaultDefaults {
  static LibraryIndex emptyLibrary({required String vaultId, required int nowMs}) {
    final folders = <FolderRecord>[
      for (final category in MediaCategory.values)
        FolderRecord(
          id: 'default-${category.wire}',
          category: category,
          name: '默认',
          sortIndex: 0,
          isDefault: true,
          createdAtUtcMs: nowMs,
        ),
    ];
    return LibraryIndex(
      vaultId: vaultId,
      keyEpoch: 1,
      revision: 1,
      folders: folders,
      items: const [],
    );
  }

  static TrashIndex emptyTrash({required String vaultId}) {
    return TrashIndex(
      vaultId: vaultId,
      revision: 1,
      items: const [],
    );
  }
}
