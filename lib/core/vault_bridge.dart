import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum GuardPhase {
  normal,
  pending,
  recoveryOpen,
  wiping,
  wiped;

  static GuardPhase fromWire(Object? value) {
    for (final candidate in values) {
      if (candidate.name == value) return candidate;
    }
    throw FormatException('Unknown guard phase: $value');
  }
}

enum SignatureOrigin {
  embeddedProfile('embedded_profile'),
  installEstimate('install_estimate'),
  unknown('unknown');

  const SignatureOrigin(this.wire);
  final String wire;

  static SignatureOrigin fromWire(Object? value) {
    for (final candidate in values) {
      if (candidate.wire == value) return candidate;
    }
    return SignatureOrigin.unknown;
  }
}

class SignatureSnapshot {
  const SignatureSnapshot(this.expiresAtUtcMs, this.origin);

  final int? expiresAtUtcMs;
  final SignatureOrigin origin;

  factory SignatureSnapshot.fromMap(Map<Object?, Object?> map) {
    final rawExpiry = map['expiresAtUtcMs'];
    if (rawExpiry != null && rawExpiry is! num) {
      throw const FormatException('expiresAtUtcMs must be a number');
    }
    return SignatureSnapshot(
      rawExpiry == null ? null : (rawExpiry as num).toInt(),
      SignatureOrigin.fromWire(map['origin']),
    );
  }
}

class VaultPlanDraft {
  const VaultPlanDraft(this.planId, this.recoveryKeyDisplay);

  final String planId;
  final String recoveryKeyDisplay;

  factory VaultPlanDraft.fromMap(Map<Object?, Object?> map) {
    final planId = map['planId'];
    final recoveryKey = map['recoveryKeyDisplay'];
    if (planId is! String || recoveryKey is! String) {
      throw const FormatException('Invalid vault plan');
    }
    return VaultPlanDraft(planId, recoveryKey);
  }
}

class VaultBridgeException implements Exception {
  const VaultBridgeException(this.code, this.message, this.lockRemainingMs);

  final String code;
  final String message;
  final int? lockRemainingMs;

  @override
  String toString() => 'VaultBridgeException($code, $message)';
}

class VaultSecurityState {
  const VaultSecurityState({
    required this.unlocked,
    required this.trashUnlocked,
    required this.encryptionReady,
    required this.screenshotMonitoring,
    required this.screenCaptured,
  });

  final bool unlocked;
  final bool trashUnlocked;
  final bool encryptionReady;
  final bool screenshotMonitoring;
  final bool screenCaptured;

  factory VaultSecurityState.fromMap(Map<Object?, Object?> map) {
    return VaultSecurityState(
      unlocked: map['unlocked'] == true,
      trashUnlocked: map['trashUnlocked'] == true,
      encryptionReady: map['encryptionReady'] == true,
      screenshotMonitoring: map['screenshotMonitoring'] == true,
      screenCaptured: map['screenCaptured'] == true,
    );
  }
}

class VaultAttemptStatus {
  const VaultAttemptStatus(this.failureCount, this.lockRemainingMs);

  final int failureCount;
  final int lockRemainingMs;

  factory VaultAttemptStatus.fromMap(Map<Object?, Object?> map) {
    final failures = map['failureCount'];
    final remaining = map['lockRemainingMs'];
    if (failures is! num || remaining is! num) {
      throw const FormatException('Attempt status is invalid');
    }
    return VaultAttemptStatus(failures.toInt(), remaining.toInt());
  }
}

class VaultBridge {
  VaultBridge({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('private_vault/security');

  final MethodChannel _channel;
  static final ValueNotifier<int> wipeEvents = ValueNotifier<int>(0);

  Future<GuardPhase> phase() async {
    final value = await _invoke<String>('guard.phase');
    return GuardPhase.fromWire(value);
  }

  Future<GuardPhase> foregroundTick() async {
    final value = await _invoke<String>('guard.foregroundTick');
    return GuardPhase.fromWire(value);
  }

  Future<SignatureSnapshot> signatureSnapshot() async {
    final map = await _invokeMap('signature.read');
    return SignatureSnapshot.fromMap(map);
  }

  Future<VaultSecurityState> securityState() async {
    return VaultSecurityState.fromMap(await _invokeMap('security.state'));
  }

  Future<VaultAttemptStatus> unlockAttemptStatus() async {
    return VaultAttemptStatus.fromMap(await _invokeMap('attempt.unlockStatus'));
  }

  Future<VaultAttemptStatus> trashAttemptStatus() async {
    return VaultAttemptStatus.fromMap(await _invokeMap('attempt.trashStatus'));
  }

  Future<VaultPlanDraft> beginCreate({
    required String masterPassword,
    required String unlockSecret,
    required String unlockMethod,
    required String trashPin,
    required int createdAtUtcMs,
  }) async {
    final map = await _invokeMap('vault.create.begin', {
      'masterPassword': masterPassword,
      'unlockSecret': unlockSecret,
      'unlockMethod': unlockMethod,
      'trashPin': trashPin,
      'createdAtUtcMs': createdAtUtcMs,
    });
    return VaultPlanDraft.fromMap(map);
  }

  Future<void> confirmRecoveryKey(String planId, String entered) async {
    await _invoke<Object?>('vault.plan.confirmRecoveryKey', {
      'planId': planId,
      'entered': entered,
    });
  }

  Future<void> commitPlan(String planId) async {
    await _invoke<Object?>('vault.plan.commit', {'planId': planId});
  }

  Future<void> discardPlan(String planId) async {
    await _invoke<Object?>('vault.plan.discard', {'planId': planId});
  }

  Future<void> unlockWithGuardSecret(String secret) =>
      _invoke<Object?>('vault.unlock.secret', {'secret': secret});

  Future<void> unlockWithMasterPassword(String password) =>
      _invoke<Object?>('vault.unlock.master', {'password': password});

  Future<void> unlockWithRecoveryKey(String recoveryKey) =>
      _invoke<Object?>('vault.unlock.recovery', {'recoveryKey': recoveryKey});

  Future<void> unlockTrash(String pin) =>
      _invoke<Object?>('vault.unlock.trash', {'pin': pin});

  Future<void> triggerEmergencyWipe(String masterPassword) =>
      _invoke<Object?>('vault.emergencyWipe.trigger', {
        'masterPassword': masterPassword,
      });

  Future<void> beginNewVaultAfterWipe() =>
      _invoke<Object?>('guard.beginNewVault');

  Future<void> lockSession() => _invoke<Object?>('session.lock');

  Future<void> clearAllData() => _invoke<Object?>('vault.clearAllData');

  Future<T?> _invoke<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (error) {
      if (error.code == 'vault_wiped') wipeEvents.value += 1;
      final details = error.details;
      int? lockRemainingMs;
      if (details is Map && details['lockRemainingMs'] is num) {
        lockRemainingMs = (details['lockRemainingMs'] as num).toInt();
      }
      throw VaultBridgeException(
        error.code,
        error.message ?? '',
        lockRemainingMs,
      );
    }
  }

  Future<Map<Object?, Object?>> _invokeMap(
    String method, [
    Map<String, Object?>? args,
  ]) async {
    final value = await _invoke<Object?>(method, args);
    if (value is Map) return value.cast<Object?, Object?>();
    throw VaultBridgeException('bad_response', '$method returned no map', null);
  }
}
