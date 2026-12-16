import 'package:flutter/services.dart';
import 'dart:typed_data';
import 'vault_bridge.dart';

class VaultBlobDeletion {
  const VaultBlobDeletion(this.deleted, this.failed);
  final int deleted;
  final int failed;
}

class VaultBlobBridge {
  VaultBlobBridge({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('private_vault/blobs');

  final MethodChannel _channel;

  Future<VaultBlobDeletion> deleteMany(Iterable<String> blobIds) async {
    final ids = blobIds.toList(growable: false);
    if (ids.isEmpty) return const VaultBlobDeletion(0, 0);
    try {
      final raw = await _channel.invokeMethod<Object?>('blobs.delete', {'blobIds': ids});
      if (raw is! Map) throw const FormatException('密文清理结果格式无效');
      final deleted = raw['deleted'];
      final failed = raw['failed'];
      if (deleted is! num || failed is! num) {
        throw const FormatException('密文清理结果格式无效');
      }
      return VaultBlobDeletion(deleted.toInt(), failed.toInt());
    } on PlatformException catch (error) {
      throw VaultBridgeException(error.code, error.message ?? '', null);
    }
  }

  Future<Uint8List?> loadThumbnail(String blobId, int keyEpoch) async {
    try {
      return await _channel.invokeMethod<Uint8List>('thumbnail.load', {
        'blobId': blobId,
        'keyEpoch': keyEpoch,
      });
    } on PlatformException catch (error) {
      throw VaultBridgeException(error.code, error.message ?? '', null);
    }
  }

  Future<int> backfillThumbnails() async {
    try {
      final raw = await _channel.invokeMethod<Object?>('thumbnails.backfill');
      if (raw is! Map || raw['updated'] is! num) {
        throw const FormatException('缩略图补生成结果格式无效');
      }
      return (raw['updated'] as num).toInt();
    } on PlatformException catch (error) {
      throw VaultBridgeException(error.code, error.message ?? '', null);
    }
  }
}
