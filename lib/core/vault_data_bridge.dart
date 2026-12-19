import 'dart:convert';
import 'package:flutter/services.dart';
import '../domain/vault_models.dart';
import 'vault_bridge.dart';

class VaultDataBridge {
  VaultDataBridge({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('private_vault/data');

  final MethodChannel _channel;

  Future<LibraryIndex?> loadLibrary() async {
    final text = await _invoke<String?>('library.load');
    if (text == null) return null;
    return LibraryIndex.fromJson(_decodeObject(text));
  }

  Future<void> saveLibrary(LibraryIndex index) async {
    await _invoke<Object?>('library.save', {'json': jsonEncode(index.toJson())});
  }

  Future<TrashIndex?> loadTrash() async {
    final text = await _invoke<String?>('trash.load');
    if (text == null) return null;
    return TrashIndex.fromJson(_decodeObject(text));
  }

  Future<void> saveTrash(TrashIndex index) async {
    await _invoke<Object?>('trash.save', {'json': jsonEncode(index.toJson())});
  }

  Future<bool> openViewer(VaultItemRecord item) async {
    final value = await _invoke<Object?>('viewer.open', {
      'itemId': item.id,
      'blobId': item.blobId,
      'displayName': item.displayName,
      'uti': item.uti,
      'sha256': item.plaintextSha256Hex,
      'keyEpoch': item.keyEpoch,
      'category': item.category.wire,
      'sizeBytes': item.sizeBytes,
      'importedAtUtcMs': item.importedAtUtcMs,
    });
    return value == true;
  }

  Map<String, Object?> _decodeObject(String text) {
    final value = jsonDecode(text);
    if (value is! Map) throw const FormatException('索引数据格式无效');
    return value.cast<String, Object?>();
  }

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (error) {
      throw VaultBridgeException(error.code, error.message ?? '', null);
    }
  }
}
