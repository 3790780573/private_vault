import 'package:flutter/services.dart';
import '../domain/vault_models.dart';
import 'vault_bridge.dart';

class VaultImportedMedia {
  const VaultImportedMedia({
    required this.id,
    required this.category,
    required this.blobId,
    required this.displayName,
    required this.uti,
    required this.sizeBytes,
    required this.plaintextSha256,
    required this.keyEpoch,
    required this.importedAtUtcMs,
    this.thumbnailBlobId,
    this.sourceAssetIdentifier,
    this.sourceFolderName,
    this.restoredToTrash = false,
    this.deletedAtUtcMs,
  });

  final String id;
  final MediaCategory category;
  final String blobId;
  final String displayName;
  final String uti;
  final int sizeBytes;
  final String plaintextSha256;
  final int keyEpoch;
  final int importedAtUtcMs;
  final String? thumbnailBlobId;
  final String? sourceAssetIdentifier;
  final String? sourceFolderName;
  final bool restoredToTrash;
  final int? deletedAtUtcMs;

  factory VaultImportedMedia.fromMap(Map<Object?, Object?> map) {
    final id = map['id'];
    final blobId = map['blobId'];
    final displayName = map['displayName'];
    final uti = map['uti'];
    final sha = map['plaintextSha256'];
    final size = map['sizeBytes'];
    final epoch = map['keyEpoch'];
    final imported = map['importedAtUtcMs'];
    final thumbnail = map['thumbnailBlobId'];
    final assetIdentifier = map['assetIdentifier'];
    final folderName = map['sourceFolderName'];
    final restoredToTrash = map['restoredToTrash'];
    final deletedAt = map['deletedAtUtcMs'];
    if (id is! String || blobId is! String || displayName is! String || uti is! String || sha is! String) {
      throw const FormatException('导入结果缺少文本字段');
    }
    if (thumbnail != null && thumbnail is! String) {
      throw const FormatException('缩略图字段无效');
    }
    if (assetIdentifier != null && assetIdentifier is! String) {
      throw const FormatException('相册标识字段无效');
    }
    if (folderName != null && folderName is! String) {
      throw const FormatException('备份文件夹字段无效');
    }
    if (restoredToTrash != null && restoredToTrash is! bool) {
      throw const FormatException('回收站恢复字段无效');
    }
    if (deletedAt != null && deletedAt is! num) {
      throw const FormatException('回收站删除时间字段无效');
    }
    if (size is! num || epoch is! num || imported is! num) {
      throw const FormatException('导入结果缺少数字字段');
    }
    return VaultImportedMedia(
      id: id,
      category: MediaCategory.fromWire(map['category']),
      blobId: blobId,
      displayName: displayName,
      uti: uti,
      sizeBytes: size.toInt(),
      plaintextSha256: sha,
      keyEpoch: epoch.toInt(),
      importedAtUtcMs: imported.toInt(),
      thumbnailBlobId: thumbnail as String?,
      sourceAssetIdentifier: assetIdentifier as String?,
      sourceFolderName: folderName as String?,
      restoredToTrash: restoredToTrash as bool? ?? false,
      deletedAtUtcMs: (deletedAt as num?)?.toInt(),
    );
  }

  VaultItemRecord toRecord({required String folderId}) {
    return VaultItemRecord(
      id: id,
      category: category,
      folderId: folderId,
      displayName: displayName,
      uti: uti,
      sizeBytes: sizeBytes,
      plaintextSha256Hex: plaintextSha256,
      blobId: blobId,
      thumbnailBlobId: thumbnailBlobId,
      keyEpoch: keyEpoch,
      importedAtUtcMs: importedAtUtcMs,
    );
  }
}

class VaultImportBridge {
  VaultImportBridge({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('private_vault/import');

  final MethodChannel _channel;

  Future<List<VaultImportedMedia>> pickPhotos({required String kind}) =>
      _pick('import.pickPhotos', {'kind': kind});
  Future<List<VaultImportedMedia>> pickFiles({bool? darkMode}) =>
      _pick('import.pickFiles', darkMode == null ? null : {'darkMode': darkMode});

  Future<int> deleteOriginals(Iterable<String> assetIdentifiers) async {
    final ids = assetIdentifiers.toList(growable: false);
    if (ids.isEmpty) return 0;
    try {
      final raw = await _channel.invokeMethod<Object?>('import.deleteOriginals', {
        'assetIdentifiers': ids,
      });
      if (raw is! Map || raw['deleted'] is! num) {
        throw const FormatException('删除相册原件结果格式无效');
      }
      return (raw['deleted'] as num).toInt();
    } on PlatformException catch (error) {
      throw VaultBridgeException(error.code, error.message ?? '', null);
    }
  }

  Future<List<VaultImportedMedia>> _pick(String method, [Map<String, Object?>? args]) async {
    try {
      final raw = await _channel.invokeMethod<Object?>(method, args);
      if (raw == null) return const [];
      if (raw is! List) throw const FormatException('导入结果格式无效');
      return [
        for (final item in raw)
          VaultImportedMedia.fromMap((item as Map).cast<Object?, Object?>()),
      ];
    } on PlatformException catch (error) {
      throw VaultBridgeException(error.code, error.message ?? '', null);
    }
  }
}
