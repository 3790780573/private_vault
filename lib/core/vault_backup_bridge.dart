import 'package:flutter/services.dart';
import 'vault_bridge.dart';

class VaultBackupCreation {
  const VaultBackupCreation({
    required this.path,
    required this.fileCount,
    required this.totalDataBytes,
    this.damagedItems = const [],
  });

  final String path;
  final int fileCount;
  final int totalDataBytes;
  final List<String> damagedItems;

  factory VaultBackupCreation.fromMap(Map<Object?, Object?> map) {
    final path = map['path'];
    final count = map['fileCount'];
    final bytes = map['totalDataBytes'];
    if (path is! String || count is! num || bytes is! num) {
      throw const FormatException('备份结果格式无效');
    }
    return VaultBackupCreation(
      path: path,
      fileCount: count.toInt(),
      totalDataBytes: bytes.toInt(),
      damagedItems: [
        if (map['damagedItems'] is List)
          for (final entry in map['damagedItems'] as List)
            if (entry is Map && entry['name'] is String) entry['name'] as String,
      ],
    );
  }
}

class VaultBackupBridge {
  VaultBackupBridge({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('private_vault/backup');

  final MethodChannel _channel;
  static const _actions = MethodChannel('private_vault/backup_actions');

  Future<VaultBackupCreation> createBackup() async {
    try {
      final raw = await _channel.invokeMethod<Object?>('backup.create');
      if (raw is! Map) throw const FormatException('备份结果格式无效');
      return VaultBackupCreation.fromMap(raw.cast<Object?, Object?>());
    } on PlatformException catch (error) {
      throw VaultBridgeException(error.code, error.message ?? '', null);
    }
  }

  Future<bool> exportBackup(String path) => _actionBool('backup.export', path);
  Future<bool> shareBackup(String path) => _actionBool('backup.share', path);

  Future<String?> copyEncryptedText(String path) async {
    try {
      return await _actions.invokeMethod<String>('backup.copyText', {'path': path});
    } on PlatformException catch (error) {
      throw VaultBridgeException(error.code, error.message ?? '', null);
    }
  }

  Future<bool> _actionBool(String method, String path) async {
    try {
      return await _actions.invokeMethod<bool>(method, {'path': path}) ?? false;
    } on PlatformException catch (error) {
      throw VaultBridgeException(error.code, error.message ?? '', null);
    }
  }
}
