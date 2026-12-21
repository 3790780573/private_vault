import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_vault/core/vault_bridge.dart';
import 'package:private_vault/domain/default_vault.dart';
import 'package:private_vault/domain/folder_rules.dart';
import 'package:private_vault/domain/trash_rules.dart';
import 'package:private_vault/domain/vault_models.dart';
import 'package:private_vault/features/library/library_controller.dart';

void main() {
  final item = VaultItemRecord(
    id: 'item-1',
    category: MediaCategory.photo,
    folderId: 'folder-1',
    displayName: '旅行.jpg',
    uti: 'public.jpeg',
    sizeBytes: 5,
    plaintextSha256Hex: List.filled(64, 'a').join(),
    blobId: 'blob-1',
    thumbnailBlobId: null,
    keyEpoch: 1,
    importedAtUtcMs: 3000,
  );

  test('文件夹移到回收站后可恢复，并能序列化往返', () {
    var library = VaultDefaults.emptyLibrary(vaultId: 'vault-test', nowMs: 1000);
    library = FolderRules.createFolder(
      library,
      id: 'folder-1',
      category: MediaCategory.photo,
      name: '旅行',
      nowMs: 2000,
    );
    library = library.copyWith(items: [item], revision: library.revision + 1);
    final encoded = jsonEncode(library.toJson());
    final decoded = LibraryIndex.fromJson(jsonDecode(encoded) as Map<String, Object?>);
    expect(decoded.items.single.id, 'item-1');

    final result = FolderRules.deleteFolder(
      decoded,
      VaultDefaults.emptyTrash(vaultId: 'vault-test'),
      folderId: 'folder-1',
      mode: FolderDeleteMode.moveToTrash,
      nowMs: 5000,
    );
    expect(result.library.items, isEmpty);
    expect(result.trash.items.single.item.id, 'item-1');

    final restored = TrashRules.restore(result.library, result.trash, itemId: 'item-1');
    expect(restored.library.items.single.folderId, 'default-photo');
    expect(restored.trash.items, isEmpty);
  });

  test('回收站按保留天数清理，永久保留不会删除', () {
    final trash = TrashIndex(
      vaultId: 'vault-test',
      revision: 1,
      items: [TrashItemRecord(item: item, deletedAtUtcMs: 1000)],
    );
    final never = TrashRules.purgeExpired(
      trash,
      retention: TrashRetention.forever,
      nowMs: 1000 + 365 * TrashRules.dayMs,
    );
    expect(never.removed, isEmpty);
    expect(never.trash.items, hasLength(1));
    final expired = TrashRules.purgeExpired(
      trash,
      retention: TrashRetention.days30,
      nowMs: 1000 + 31 * TrashRules.dayMs,
    );
    expect(expired.removed.single.id, 'item-1');
    expect(expired.trash.items, isEmpty);
  });

  test('未解锁回收站时可移入待合并回收站，解锁后可恢复', () {
    final single = VaultItemRecord(
      id: 'item-2', category: MediaCategory.photo, folderId: 'default-photo',
      displayName: '海边.jpg', uti: 'public.jpeg', sizeBytes: 5,
      plaintextSha256Hex: List.filled(64, 'b').join(), blobId: 'blob-2',
      thumbnailBlobId: null, keyEpoch: 1, importedAtUtcMs: 3000,
    );
    final library = VaultDefaults.emptyLibrary(vaultId: 'vault-test', nowMs: 1000)
        .copyWith(items: [single], revision: 2);
    final controller = LibraryController(
      library: library,
      trash: VaultDefaults.emptyTrash(vaultId: 'vault-test'),
    );
    expect(controller.deleteItem(itemId: 'item-2', nowMs: 5000), isTrue);
    expect(controller.library.items, isEmpty);
    expect(controller.library.pendingTrash.single.item.id, 'item-2');
    expect(controller.trash.items, isEmpty);
    controller.enableTrash();
    controller.mergePendingTrash();
    expect(controller.trash.items.single.deletedAtUtcMs, 5000);
    expect(controller.library.pendingTrash, isEmpty);
    expect(controller.restoreTrashItem('item-2'), isTrue);
    expect(controller.library.items.single.id, 'item-2');
    controller.dispose();
  });

  test('未解锁回收站时批量移入超过五张，合并后可恢复', () {
    final items = [
      for (var i = 0; i < 8; i++)
        VaultItemRecord(
          id: 'batch-$i', category: MediaCategory.photo, folderId: 'default-photo',
          displayName: '照片$i.jpg', uti: 'public.jpeg', sizeBytes: 5,
          plaintextSha256Hex: List.filled(64, 'd').join(), blobId: 'batch-blob-$i',
          thumbnailBlobId: null, keyEpoch: 1, importedAtUtcMs: 3000,
        ),
    ];
    final library = VaultDefaults.emptyLibrary(vaultId: 'vault-test', nowMs: 1000)
        .copyWith(items: items, revision: 2);
    final controller = LibraryController(
      library: library,
      trash: VaultDefaults.emptyTrash(vaultId: 'vault-test'),
    );
    final ids = [for (final item in items) item.id];
    expect(controller.deleteItems(itemIds: ids, nowMs: 5000), isTrue);
    expect(controller.library.items, isEmpty);
    expect(controller.library.pendingTrash, hasLength(8));
    expect(controller.trash.items, isEmpty);
    final encoded = jsonEncode(controller.library.toJson());
    final decoded = LibraryIndex.fromJson(jsonDecode(encoded) as Map<String, Object?>);
    expect(decoded.pendingTrash, hasLength(8));
    controller.enableTrash();
    controller.mergePendingTrash();
    expect(controller.trash.items, hasLength(8));
    expect(controller.library.pendingTrash, isEmpty);
    controller.dispose();
  });

  test('回收站批量恢复和批量永久删除可一次处理八项', () {
    final items = [
      for (var i = 0; i < 8; i++)
        VaultItemRecord(
          id: 'trash-loop-$i', category: MediaCategory.photo, folderId: 'default-photo',
          displayName: '照片$i.jpg', uti: 'public.jpeg', sizeBytes: 5,
          plaintextSha256Hex: List.filled(64, 'e').join(), blobId: 'trash-loop-blob-$i',
          thumbnailBlobId: null, keyEpoch: 1, importedAtUtcMs: 3000,
        ),
    ];
    final controller = LibraryController(
      library: VaultDefaults.emptyLibrary(vaultId: 'vault-test', nowMs: 1000),
      trash: TrashIndex(
        vaultId: 'vault-test',
        revision: 1,
        items: [for (final item in items) TrashItemRecord(item: item, deletedAtUtcMs: 4000)],
      ),
    );
    controller.enableTrash();
    final ids = [for (final item in items) item.id];
    expect(controller.restoreTrashItems(ids), isTrue);
    expect(controller.library.items, hasLength(8));
    expect(controller.trash.items, isEmpty);
    expect(controller.deleteItems(itemIds: ids, nowMs: 6000), isTrue);
    expect(controller.trash.items, hasLength(8));
    expect(controller.purgeTrashItems(ids), hasLength(8));
    expect(controller.trash.items, isEmpty);
    controller.dispose();
  });

  test('单条永久删除返回被删条目，不存在时给出错误', () {
    final single = VaultItemRecord(
      id: 'item-3', category: MediaCategory.photo, folderId: 'default-photo',
      displayName: '山顶.jpg', uti: 'public.jpeg', sizeBytes: 5,
      plaintextSha256Hex: List.filled(64, 'c').join(), blobId: 'blob-3',
      thumbnailBlobId: null, keyEpoch: 1, importedAtUtcMs: 3000,
    );
    final controller = LibraryController(
      library: VaultDefaults.emptyLibrary(vaultId: 'vault-test', nowMs: 1000)
          .copyWith(items: [single], revision: 2),
      trash: VaultDefaults.emptyTrash(vaultId: 'vault-test'),
    );
    controller.enableTrash();
    expect(controller.deleteItem(itemId: 'item-3', nowMs: 5000), isTrue);
    final removed = controller.purgeTrashItem('item-3');
    expect(removed?.id, 'item-3');
    expect(controller.trash.items, isEmpty);
    expect(controller.purgeTrashItem('item-3'), isNull);
    expect(controller.error, isNotNull);
    controller.dispose();
  });

  test('旧版偏好缺失首次引导字段时只显示一次并保存', () {
    final legacy = VaultPreferences.fromJson({
      'unlock_method': 'pin6',
      'appearance': 'system',
      'trash_retention': 'days7',
      'screenshot_notice_enabled': true,
      'background_privacy_cover_enabled': true,
      'delete_originals_after_import': false,
      'library_layout': 'list',
    });
    expect(legacy.onboardingCompleted, isFalse);
    expect(legacy.libraryLayout, LibraryLayout.list);
    final done = legacy.copyWith(onboardingCompleted: true);
    expect(done.toJson()['onboarding_completed'], isTrue);
    expect(VaultPreferences.fromJson(done.toJson()).onboardingCompleted, isTrue);
  });

  test('原生安全状态按真实字段解析', () {
    final state = VaultSecurityState.fromMap({
      'unlocked': true,
      'trashUnlocked': false,
      'encryptionReady': true,
      'screenshotMonitoring': true,
      'screenCaptured': false,
    });
    expect(state.unlocked, isTrue);
    expect(state.trashUnlocked, isFalse);
    expect(state.encryptionReady, isTrue);
    expect(state.screenshotMonitoring, isTrue);
    expect(state.screenCaptured, isFalse);
  });

  test('错误次数与锁定时长状态解析', () {
    final status = VaultAttemptStatus.fromMap({'failureCount': 5, 'lockRemainingMs': 30000});
    expect(status.failureCount, 5);
    expect(status.lockRemainingMs, 30000);
  });

  test('收藏条目恢复保留收藏状态并回对应分类默认文件夹', () {
    VaultItemRecord fav(String id, MediaCategory cat, String folder, String sha) => VaultItemRecord(
      id: id, category: cat, folderId: folder, displayName: '$id.dat', uti: 'public.data',
      sizeBytes: 1, plaintextSha256Hex: List.filled(64, sha).join(), blobId: 'blob-$id',
      thumbnailBlobId: null, keyEpoch: 1, importedAtUtcMs: 1000, isFavorite: true,
    );
    final items = [
      fav('fp', MediaCategory.photo, 'default-photo', 'a'),
      fav('fv', MediaCategory.video, 'gone-video', 'b'),
      fav('ff', MediaCategory.file, 'default-file', 'c'),
    ];
    final empty = VaultDefaults.emptyLibrary(vaultId: 'vault-test', nowMs: 1000);
    final library = empty.copyWith(
      folders: [
        ...empty.folders,
        FolderRecord(id: 'gone-video', category: MediaCategory.video, name: '临时', sortIndex: 1, isDefault: false, createdAtUtcMs: 1000),
      ],
      items: items,
      revision: 2,
    );
    final controller = LibraryController(
      library: library,
      trash: VaultDefaults.emptyTrash(vaultId: 'vault-test'),
    );
    controller.enableTrash();
    for (final item in items) {
      expect(controller.deleteItem(itemId: item.id, nowMs: 2000), isTrue);
    }
    final folderDeleted = FolderRules.deleteFolder(
      controller.library,
      controller.trash,
      folderId: 'gone-video',
      mode: FolderDeleteMode.moveToDefault,
      nowMs: 2500,
    );
    controller.replaceIndexes(library: folderDeleted.library, trash: folderDeleted.trash);
    final ids = [for (final item in items) item.id];
    expect(controller.restoreTrashItems(ids), isTrue);
    final byId = {for (final item in controller.library.items) item.id: item};
    expect(byId['fp']?.isFavorite, isTrue);
    expect(byId['fp']?.folderId, 'default-photo');
    expect(byId['fv']?.isFavorite, isTrue);
    expect(byId['fv']?.folderId, 'default-video');
    expect(byId['ff']?.isFavorite, isTrue);
    expect(byId['ff']?.folderId, 'default-file');
    controller.dispose();
  });

  test('默认文件夹改名保留默认后缀且不可删除', () {
    final library = VaultDefaults.emptyLibrary(vaultId: 'vault-test', nowMs: 1000);
    final renamed = FolderRules.renameFolder(library, folderId: 'default-photo', name: '我的照片');
    final folder = renamed.folders.firstWhere((f) => f.id == 'default-photo');
    expect(folder.name, '我的照片 (默认)');
    expect(folder.isDefault, isTrue);
    expect(
      () => FolderRules.deleteFolder(
        renamed,
        VaultDefaults.emptyTrash(vaultId: 'vault-test'),
        folderId: 'default-photo',
        mode: FolderDeleteMode.moveToDefault,
        nowMs: 2000,
      ),
      throwsA(isA<FolderRuleError>()),
    );
  });
}
