import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../core/vault_bridge.dart';

enum SetupStage { form, recovery, committed }

class SetupController extends ChangeNotifier {
  SetupController(this.bridge, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final VaultBridge bridge;
  final DateTime Function() _clock;
  SetupStage _stage = SetupStage.form;
  bool _busy = false;
  String? _planId;
  String? _recoveryKey;
  String? _error;
  int? _lockRemainingMs;

  SetupStage get stage => _stage;
  bool get busy => _busy;
  String? get recoveryKey => _recoveryKey;
  String? get error => _error;
  int? get lockRemainingMs => _lockRemainingMs;

  Future<bool> begin({
    required String masterPassword,
    required String unlockSecret,
    required String unlockMethod,
    required String trashPin,
  }) async {
    if (_busy) return false;
    _busy = true;
    _error = null;
    _lockRemainingMs = null;
    notifyListeners();
    try {
      final draft = await bridge.beginCreate(
        masterPassword: masterPassword,
        unlockSecret: unlockSecret,
        unlockMethod: unlockMethod,
        trashPin: trashPin,
        createdAtUtcMs: _clock().millisecondsSinceEpoch,
      );
      _planId = draft.planId;
      _recoveryKey = draft.recoveryKeyDisplay;
      _stage = SetupStage.recovery;
      return true;
    } on VaultBridgeException catch (error) {
      _setError(error);
      return false;
    } catch (_) {
      _error = '创建保险库失败，请重试';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<bool> confirmRecoveryKey(String entered) async {
    final planId = _planId;
    if (_busy || planId == null) return false;
    _busy = true;
    _error = null;
    _lockRemainingMs = null;
    notifyListeners();
    try {
      await bridge.confirmRecoveryKey(planId, entered);
      await bridge.commitPlan(planId);
      _planId = null;
      _recoveryKey = null;
      _stage = SetupStage.committed;
      return true;
    } on VaultBridgeException catch (error) {
      _setError(error);
      return false;
    } catch (_) {
      _error = '保存失败，请重试';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> discard() async {
    final planId = _planId;
    _planId = null;
    if (planId != null) {
      try {
        await bridge.discardPlan(planId);
      } catch (_) {}
    }
    _stage = SetupStage.form;
    _recoveryKey = null;
    _error = null;
    _lockRemainingMs = null;
    notifyListeners();
  }

  void clearError() {
    _error = null;
    _lockRemainingMs = null;
    notifyListeners();
  }

  void _setError(VaultBridgeException error) {
    _lockRemainingMs = error.lockRemainingMs;
    if (error.code == 'locked' || (error.lockRemainingMs ?? 0) > 0) {
      _error = '请等待锁定结束后再试';
    } else {
      _error = error.message.isNotEmpty ? error.message : '操作失败，请重试';
    }
  }

  @override
  void dispose() {
    final planId = _planId;
    if (planId != null) unawaited(bridge.discardPlan(planId));
    super.dispose();
  }
}
