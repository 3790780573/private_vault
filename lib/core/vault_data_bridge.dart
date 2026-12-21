import 'dart:convert';
import 'package:flutter/services.dart';
import '../domain/vault_models.dart';
import 'vault_bridge.dart';

class VaultDataBridge {
  VaultDataBridge({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('private_vault/data') {
    _eventChannel.setMethodCallHandler(_handleEvent);
  }

  final MethodChannel _channel;
  static const _eventChannel = MethodChannel('private_vault/viewer_events');
  static void Function()? _onPrevious;
  static void Function()? _onNext;
  static void Function()? _onDelete;
  static void Function()? _onFavorite;
  static void Function(String itemId)? _onCurrent;

  Future<dynamic> _handleEvent(MethodCall call) async {
    switch (call.method) {
      case 'previous':
        _onPrevious?.call();
      case 'next':
        _onNext?.call();
      case 'delete':
        _onDelete?.call();
      case 'favorite':
        _onFavorite?.call();
      case 'current':
        if (call.arguments is String) _onCurrent?.call(call.arguments as String);
    }
    return null;
  }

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

  Future<bool> openViewer(
    VaultItemRecord item, {
    void Function()? onPrevious,
    void Function()? onNext,
    void Function()? onDelete,
    void Function()? onFavorite,
    void Function(String itemId)? onCurrent,
    List<VaultItemRecord>? items,
    int index = 0,
  }) async {
    _onPrevious = onPrevious;
    _onNext = onNext;
    _onDelete = onDelete;
    _onFavorite = onFavorite;
    _onCurrent = onCurrent;
    try {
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
        'isFavorite': item.isFavorite,
        'items': items == null ? null : [
          for (final entry in items)
            {
              'id': entry.id,
              'blobId': entry.blobId,
              'uti': entry.uti,
              'sha256': entry.plaintextSha256Hex,
              'keyEpoch': entry.keyEpoch,
              'displayName': entry.displayName,
              'category': entry.category.wire,
              'isFavorite': entry.isFavorite,
            },
        ],
        'index': index,
      });
      return value == true;
    } finally {
      _onPrevious = null;
      _onNext = null;
      _onDelete = null;
      _onFavorite = null;
      _onCurrent = null;
    }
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
