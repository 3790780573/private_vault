import 'package:flutter/services.dart';
import 'vault_import_bridge.dart';
import 'vault_bridge.dart';

class VaultBackupPickedFile {
  const VaultBackupPickedFile({required this.path, required this.name});

  final String path;
  final String name;
}

class VaultBackupPreview {
  const VaultBackupPreview({
    required this.fileCount,
    required this.totalBytes,
    required this.createdAtUtcMs,
    required this.keyEpoch,
    this.trashItemCount = 0,
  });

  final int fileCount;
  final int totalBytes;
  final int createdAtUtcMs;
  final int keyEpoch;
  final int trashItemCount;

  DateTime get createdAt => DateTime.fromMillisecondsSinceEpoch(createdAtUtcMs);
}

class VaultBackupImportBridge {
  VaultBackupImportBridge({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('private_vault/backup_import');

  final MethodChannel _channel;
  static const _restoreChannel = MethodChannel('private_vault/backup_restore');

  Future<VaultBackupPickedFile?> pick() async {
    final raw = await _invoke<Object?>('backup.pick');
    if (raw == null) return null;
    if (raw is! Map) throw const FormatException('备份选择结果格式无效');
    final path = raw['path'];
    final name = raw['name'];
    if (path is! String || name is! String) {
      throw const FormatException('备份选择结果格式无效');
    }
    return VaultBackupPickedFile(path: path, name: name);
  }

  Future<VaultBackupPreview> inspect({
    required String path,
    required String masterPassword,
    required String recoveryKey,
  }) async {
    final raw = await _invoke<Object?>('backup.inspect', {
      'path': path,
      'masterPassword': masterPassword,
      'recoveryKey': recoveryKey,
    });
    if (raw is! Map) throw const FormatException('备份预览格式无效');
    final count = raw['fileCount'];
    final bytes = raw['totalBytes'];
    final created = raw['createdAtUtcMs'];
    final epoch = raw['keyEpoch'];
    final trashCount = raw['trashItemCount'];
    if (count is! num || bytes is! num || created is! num || epoch is! num) {
      throw const FormatException('备份预览格式无效');
    }
    return VaultBackupPreview(
      fileCount: count.toInt(),
      totalBytes: bytes.toInt(),
      createdAtUtcMs: created.toInt(),
      keyEpoch: epoch.toInt(),
      trashItemCount: trashCount is num ? trashCount.toInt() : 0,
    );
  }

  Future<List<VaultImportedMedia>> restore({
    required String path,
    required String masterPassword,
    required String recoveryKey,
  }) async {
    try {
      final raw = await _restoreChannel.invokeMethod<Object?>('backup.restore', {
        'path': path,
        'masterPassword': masterPassword,
        'recoveryKey': recoveryKey,
      });
      if (raw is! List) throw const FormatException('备份恢复结果格式无效');
      return [
        for (final item in raw)
          VaultImportedMedia.fromMap((item as Map).cast<Object?, Object?>()),
      ];
    } on PlatformException catch (error) {
      throw VaultBridgeException(error.code, error.message ?? '', null);
    }
  }

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (error) {
      throw VaultBridgeException(error.code, error.message ?? '', null);
    }
  }
}
