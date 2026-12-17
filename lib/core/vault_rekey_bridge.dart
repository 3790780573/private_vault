import 'package:flutter/services.dart';
import 'vault_bridge.dart';

class VaultRekeyPlan {
  const VaultRekeyPlan({required this.planId, required this.recoveryKeyDisplay});

  final String planId;
  final String recoveryKeyDisplay;
}

class VaultRekeyBridge {
  VaultRekeyBridge({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('private_vault/rekey');

  final MethodChannel _channel;

  Future<VaultRekeyPlan> begin({
    required String proof,
    required String currentSecret,
    required String newMasterPassword,
    required String newUnlockSecret,
    required String newUnlockMethod,
    required String newTrashPin,
    required String oldTrashPin,
  }) async {
    final raw = await _invoke<Object?>('rekey.begin', {
      'proof': proof,
      'currentSecret': currentSecret,
      'newMasterPassword': newMasterPassword,
      'newUnlockSecret': newUnlockSecret,
      'newUnlockMethod': newUnlockMethod,
      'newTrashPin': newTrashPin,
      'oldTrashPin': oldTrashPin,
    });
    if (raw is! Map) throw const FormatException('重建计划格式无效');
    final id = raw['planId'];
    final display = raw['recoveryKeyDisplay'];
    if (id is! String || display is! String) throw const FormatException('重建计划格式无效');
    return VaultRekeyPlan(planId: id, recoveryKeyDisplay: display);
  }

  Future<void> confirm(String planId, String entered) => _invoke<void>('rekey.confirm', {
    'planId': planId,
    'entered': entered,
  });

  Future<void> commit(String planId) => _invoke<void>('rekey.commit', {'planId': planId});

  Future<void> discard(String planId) => _invoke<void>('rekey.discard', {'planId': planId});

  Future<void> verifyIdentity({
    required String masterPassword,
    required String recoveryKey,
  }) =>
      _invoke<void>('rekey.verifyIdentity', {
        'masterPassword': masterPassword,
        'recoveryKey': recoveryKey,
      });

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (error) {
      if (error.code == 'vault_wiped') VaultBridge.wipeEvents.value += 1;
      int? remaining;
      final details = error.details;
      if (details is Map && details['lockRemainingMs'] is num) {
        remaining = (details['lockRemainingMs'] as num).toInt();
      }
      throw VaultBridgeException(error.code, error.message ?? '', remaining);
    }
  }
}
