import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import '../../core/vault_bridge.dart';
import '../../core/vault_data_bridge.dart';
import '../../core/vault_rekey_bridge.dart';
import '../../domain/vault_models.dart';
import '../../ui/widgets/recovery_key_field.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import '../../ui/widgets/vault_glass_surface.dart';
import '../../ui/widgets/vault_numeric_pad.dart';
import '../../ui/widgets/vault_secondary_page.dart';
import '../library/library_controller.dart';

enum _RekeyStep { proof, newMaster, newUnlock, oldTrash, newTrash }

class VaultRekeyPage extends StatefulWidget {
  const VaultRekeyPage({super.key, this.controller, this.bridge});

  static int activeCount = 0;

  final LibraryController? controller;
  final VaultRekeyBridge? bridge;

  @override
  State<VaultRekeyPage> createState() => _VaultRekeyPageState();
}

class _VaultRekeyPageState extends State<VaultRekeyPage> {
  final _current = TextEditingController();
  final _newMaster = TextEditingController();
  final _newUnlock = TextEditingController();
  final _oldTrash = TextEditingController();
  final _newTrash = TextEditingController();
  final _recoveryConfirm = TextEditingController();
  final _recoveryMaster = TextEditingController();
  late final VaultRekeyBridge _bridge;
  String _proof = 'master';
  _RekeyStep _step = _RekeyStep.proof;
  VaultRekeyPlan? _plan;
  String? _error;
  String? _localError;
  bool _busy = false;
  bool _done = false;
  bool _reloadFailed = false;
  Timer? _advance;

  @override
  void initState() {
    super.initState();
    VaultRekeyPage.activeCount += 1;
    _bridge = widget.bridge ?? VaultRekeyBridge();
    if (widget.controller == null) _proof = 'recovery';
  }

  @override
  void dispose() {
    _advance?.cancel();
    if (VaultRekeyPage.activeCount > 0) VaultRekeyPage.activeCount -= 1;
    final plan = _plan;
    if (plan != null) _bridge.discard(plan.planId).ignore();
    _current.dispose();
    _newMaster.dispose();
    _newUnlock.dispose();
    _oldTrash.dispose();
    _newTrash.dispose();
    _recoveryConfirm.dispose();
    _recoveryMaster.dispose();
    super.dispose();
  }

  bool _isPin(String value) => RegExp(r'^\d{6}$').hasMatch(value);

  String _message(Object error) {
    if (error is VaultBridgeException) {
      if (error.code == 'invalid_credential') return '当前主密码或恢复密钥不正确';
      if (error.code == 'invalid_master_password') return '主密码错误';
      if (error.code == 'invalid_recovery_key') return '恢复密钥错误';
      if (error.code == 'locked') return '尝试次数过多，请稍后再试';
      if (error.code == 'recovery_key_mismatch') return '新恢复密钥输入不一致';
      if (error.code == 'rekey_stale_plan') return '计划已失效，请重新开始';
      if (error.code == 'password_reused') return error.message.isNotEmpty ? error.message : '新密码不能与当前密码相同或重复';
      if (error.code == 'vault_wiped') return '已连续输错，所有数据已清空';
      if (error.code == 'not_unlocked') return '保险库已锁定，请重新解锁';
      if (error.code == 'rekey_plan_missing' || error.code == 'rekey_plan_not_confirmed') {
        return '计划已失效，请重新开始';
      }
    }
    return '重建失败，请重试';
  }

  String? get _visibleError => _localError ?? _error;

  void _clearError() {
    _error = null;
    _localError = null;
  }

  void _go(_RekeyStep next) {
    _advance?.cancel();
    FocusScope.of(context).unfocus();
    setState(() {
      _step = next;
      _clearError();
    });
  }

  void _restartNewCredentials(_RekeyStep step, String message) {
    _advance?.cancel();
    FocusScope.of(context).unfocus();
    switch (step) {
      case _RekeyStep.newMaster:
        _newMaster.clear();
        _newUnlock.clear();
        _oldTrash.clear();
        _newTrash.clear();
      case _RekeyStep.newUnlock:
        _newUnlock.clear();
        _oldTrash.clear();
        _newTrash.clear();
      case _RekeyStep.newTrash:
        _newTrash.clear();
      default:
        break;
    }
    setState(() {
      _step = step;
      _localError = message;
      _error = null;
    });
  }

  void _switchProof(String proof) {
    if (_busy || _proof == proof) return;
    setState(() {
      _proof = proof;
      _current.clear();
      _recoveryMaster.clear();
      _clearError();
    });
  }

  Future<void> _continueProof() async {
    if (_busy) return;
    final value = _current.text.trim();
    if (_proof == 'recovery') {
      final master = _recoveryMaster.text;
      if (!isValidRecoveryKey(value)) {
        setState(() => _localError = value.isEmpty ? '请输入当前恢复密钥' : '恢复密钥错误');
        return;
      }
      if (master.trim().length < 8) {
        setState(() => _localError = '请输入当前主密码');
        return;
      }
      setState(() { _busy = true; _clearError(); });
      try {
        await _bridge.verifyIdentity(masterPassword: master, recoveryKey: value);
        if (!mounted) return;
        setState(() => _busy = false);
        _go(_RekeyStep.newMaster);
      } catch (error) {
        if (!mounted) return;
        final code = error is VaultBridgeException ? error.code : '';
        setState(() {
          _busy = false;
          _error = _message(error);
          if (code == 'invalid_recovery_key') _current.clear();
          if (code == 'invalid_master_password') _recoveryMaster.clear();
        });
      }
      return;
    }
    if (value.isEmpty) {
      setState(() => _localError = '请输入当前主密码');
      return;
    }
    _go(_RekeyStep.newMaster);
  }

  void _continueNewMaster() {
    if (_busy) return;
    if (_newMaster.text.trim().length < 8) {
      setState(() => _localError = '新主密码至少八个字符');
      return;
    }
    final oldMaster = _proof == 'master' ? _current.text.trim() : _recoveryMaster.text;
    if (oldMaster.isNotEmpty && _newMaster.text == oldMaster) {
      _restartNewCredentials(_RekeyStep.newMaster, '新主密码不能与当前主密码相同');
      return;
    }
    _go(_RekeyStep.newUnlock);
  }

  String get _activePin => switch (_step) {
    _RekeyStep.newUnlock => _newUnlock.text,
    _RekeyStep.oldTrash => _oldTrash.text,
    _RekeyStep.newTrash => _newTrash.text,
    _ => '',
  };
  TextEditingController get _activeController => switch (_step) {
    _RekeyStep.newUnlock => _newUnlock,
    _RekeyStep.oldTrash => _oldTrash,
    _RekeyStep.newTrash => _newTrash,
    _ => _newUnlock,
  };

  void _append(String digit) {
    if (_busy || _activePin.length >= 6) return;
    final controller = _activeController;
    controller.text = '${controller.text}$digit';
    controller.selection = TextSelection.collapsed(offset: controller.text.length);
    setState(_clearError);
    if (controller.text.length == 6) {
      _advance?.cancel();
      _advance = Timer(const Duration(milliseconds: 180), _advanceAfterPin);
    }
  }

  void _backspace() {
    if (_busy || _activePin.isEmpty) return;
    final controller = _activeController;
    controller.text = controller.text.substring(0, controller.text.length - 1);
    controller.selection = TextSelection.collapsed(offset: controller.text.length);
    setState(_clearError);
  }

  void _advanceAfterPin() {
    if (!mounted || _busy) return;
    switch (_step) {
      case _RekeyStep.newUnlock:
        setState(() { _step = _RekeyStep.oldTrash; _clearError(); });
      case _RekeyStep.oldTrash:
        _newTrash.clear();
        setState(() { _step = _RekeyStep.newTrash; _clearError(); });
      case _RekeyStep.newTrash:
        _begin();
      case _RekeyStep.proof:
      case _RekeyStep.newMaster:
        break;
    }
  }

  Future<void> _begin() async {
    if (_busy) return;
    final currentSecret = _current.text.trim();
    final newMaster = _newMaster.text;
    final newUnlock = _newUnlock.text;
    final oldTrash = _oldTrash.text;
    final newTrash = _newTrash.text;
    String? error;
    _RekeyStep? retryStep;
    if (currentSecret.isEmpty) {
      error = _proof == 'master' ? '请输入当前主密码' : '请输入当前恢复密钥';
    } else if (newMaster.trim().length < 8) {
      error = '新主密码至少八个字符';
    } else if (!_isPin(newUnlock)) {
      error = '新解锁密码必须是六位数字';
    } else if (!_isPin(oldTrash) || !_isPin(newTrash)) {
      error = '旧回收站密码和新回收站密码都必须是六位数字';
    } else if (newMaster == (_proof == 'master' ? currentSecret : _recoveryMaster.text)) {
      error = '新主密码不能与当前主密码相同';
      retryStep = _RekeyStep.newMaster;
    } else if (newMaster == newUnlock || newMaster == newTrash) {
      error = '主密码不能与解锁密码或回收站密码相同';
      retryStep = _RekeyStep.newMaster;
    } else if (newUnlock == newTrash) {
      error = '解锁密码和回收站密码不能相同';
      retryStep = _RekeyStep.newTrash;
    } else if (newTrash == oldTrash) {
      error = '新回收站密码不能与当前回收站密码相同';
      retryStep = _RekeyStep.newTrash;
    }
    if (error != null) {
      if (retryStep != null) {
        _restartNewCredentials(retryStep, error);
      } else {
        setState(() => _localError = error);
      }
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() { _busy = true; _clearError(); _done = false; });
    try {
      final plan = await _bridge.begin(
        proof: _proof,
        currentSecret: currentSecret,
        newMasterPassword: newMaster,
        newUnlockSecret: newUnlock,
        newUnlockMethod: 'pin6',
        newTrashPin: newTrash,
        oldTrashPin: oldTrash,
      );
      if (mounted) setState(() => _plan = plan);
    } catch (error) {
      if (!mounted) return;
      final code = error is VaultBridgeException ? error.code : '';
      if (code == 'password_reused') {
        _restartNewCredentials(_RekeyStep.newUnlock, '新解锁密码不能与当前解锁密码相同');
      } else if (code == 'invalid_credential' || code == 'locked') {
        setState(() {
          _step = _RekeyStep.proof;
          _current.clear();
          _recoveryMaster.clear();
          _error = _message(error);
        });
      } else {
        setState(() => _error = _message(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    final plan = _plan;
    if (plan == null || _busy) return;
    try {
      await _bridge.discard(plan.planId);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _plan = null;
      _recoveryConfirm.clear();
      _recoveryMaster.clear();
      _current.clear();
      _newMaster.clear();
      _newUnlock.clear();
      _oldTrash.clear();
      _newTrash.clear();
      _proof = widget.controller == null ? 'recovery' : 'master';
      _step = _RekeyStep.proof;
      _clearError();
    });
  }

  Future<void> _confirmAndCommit() async {
    final plan = _plan;
    if (plan == null || _busy) return;
    final entered = _recoveryConfirm.text.trim();
    if (entered.isEmpty) {
      setState(() => _localError = '请输入新的恢复密钥');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() { _busy = true; _clearError(); });
    var reloadFailed = false;
    try {
      await _bridge.confirm(plan.planId, entered);
      await _bridge.commit(plan.planId);
      final controller = widget.controller;
      if (controller != null) {
        try {
          final data = VaultDataBridge();
          final library = await data.loadLibrary();
          if (library == null) throw StateError('missing library');
          final trash = await data.loadTrash() ??
              TrashIndex(vaultId: library.vaultId, revision: 1, items: const []);
          controller.replaceIndexes(library: library, trash: trash);
        } catch (_) {
          reloadFailed = true;
        }
      }
      if (!mounted) return;
      if (controller == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('密钥重建完成，请使用新的解锁方式继续。')),
        );
        Navigator.of(context).pop(true);
        return;
      }
      setState(() {
        _plan = null;
        _recoveryConfirm.clear();
        _current.clear();
        _newMaster.clear();
        _newUnlock.clear();
        _oldTrash.clear();
        _newTrash.clear();
        _done = true;
        _reloadFailed = reloadFailed;
      });
    } catch (error) {
      if (!mounted) return;
      final code = error is VaultBridgeException ? error.code : '';
      setState(() {
        _error = _message(error);
        if (code == 'recovery_key_mismatch') _recoveryConfirm.clear();
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _errorText(BuildContext context) {
    final message = _visibleError;
    if (message == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: TextStyle(color: Theme.of(context).colorScheme.error, height: 1.35),
      ),
    );
  }

  Widget _heading(String title, String subtitle) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(children: [
        Text(title, textAlign: TextAlign.center, style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.45),
        ),
      ]),
    );
  }

  Widget _glassField({
    required TextEditingController controller,
    required String label,
    String? hint,
    bool obscure = false,
    ValueChanged<String>? onSubmitted,
  }) {
    return VaultGlassSurface(
      kind: 'card',
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: TextField(
        controller: controller,
        enabled: !_busy,
        obscureText: obscure,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.done,
        onSubmitted: onSubmitted,
        decoration: InputDecoration(labelText: label, hintText: hint, border: InputBorder.none),
      ),
    );
  }

  Widget _pinPane() {
    final scheme = Theme.of(context).colorScheme;
    final pin = _activePin;
    final error = _visibleError;
    final hint = switch (_step) {
      _RekeyStep.newUnlock => '六位数字，之后用它解锁相匣',
      _RekeyStep.oldTrash => '请输入当前回收站密码',
      _RekeyStep.newTrash => '新的六位回收站密码',
      _ => '',
    };
    return Column(children: [
      VaultGlassSurface(
        kind: 'card',
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 18),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          VaultPinDots(length: pin.length, error: error != null),
          const SizedBox(height: 12),
          SizedBox(
            height: 22,
            child: Text(
              error ?? hint,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: error != null ? scheme.error : scheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 8),
          VaultNumericPad(onDigit: _append, onBackspace: _backspace, enabled: !_busy),
        ]),
      ),
    ]);
  }

  Widget _proofContent() {
    final recovery = _proof == 'recovery';
    return AnimatedBuilder(
      animation: Listenable.merge([_current, _recoveryMaster]),
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final recoveryValue = _current.text.trim();
        final recoveryFormatOk = isValidRecoveryKey(recoveryValue);
        final canSubmit = recovery
            ? recoveryFormatOk && _recoveryMaster.text.trim().length >= 8 && !_busy
            : recoveryValue.isNotEmpty && !_busy;
        return Column(children: [
          if (widget.controller != null) ...[
            _proofSelector(),
            const SizedBox(height: 14),
          ],
          if (recovery) ...[
            VaultGlassSurface(
              kind: 'card',
              padding: const EdgeInsets.all(12),
              child: RecoveryKeyField(controller: _current, enabled: !_busy, label: '当前恢复密钥'),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  recoveryValue.isEmpty
                      ? '请输入 16 位恢复密钥'
                      : (recoveryFormatOk ? '恢复密钥格式正确' : '恢复密钥格式或长度不正确'),
                  style: TextStyle(fontSize: 12, color: recoveryFormatOk ? scheme.primary : scheme.error),
                ),
              ),
            ),
            const SizedBox(height: 10),
            _glassField(
              controller: _recoveryMaster,
              label: '当前主密码',
              obscure: true,
              onSubmitted: (_) {
                if (canSubmit) _continueProof();
              },
            ),
          ] else
            _glassField(
              controller: _current,
              label: '当前主密码',
              obscure: true,
              onSubmitted: (_) {
                if (canSubmit) _continueProof();
              },
            ),
          _errorText(context),
          const SizedBox(height: 16),
          VaultGlassButton(
            label: _busy ? '正在验证…' : (recovery ? '验证身份' : '继续'),
            onPressed: canSubmit ? _continueProof : null,
            expanded: true,
          ),
        ]);
      },
    );
  }

  Widget _proofSelector() {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: double.infinity,
      child: VaultGlassSurface(
        kind: 'capsule',
        padding: const EdgeInsets.all(3),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final itemWidth = constraints.maxWidth / 2;
            return SizedBox(
              height: 44,
              child: Stack(children: [
                _ProofSlider(index: _proof == 'master' ? 0 : 1, itemWidth: itemWidth, scheme: scheme),
                Row(children: [
                  _proofOption('master', '当前主密码', scheme),
                  _proofOption('recovery', '当前恢复密钥', scheme),
                ]),
              ]),
            );
          },
        ),
      ),
    );
  }

  Widget _proofOption(String value, String label, ColorScheme scheme) {
    final selected = _proof == value;
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _busy ? null : () => _switchProof(value),
          child: SizedBox(
            height: 44,
            child: Center(
              child: AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
                ),
                child: Text(label),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _form() {
    final (title, subtitle) = switch (_step) {
      _RekeyStep.proof => (
          _proof == 'master' ? '验证当前身份' : '验证当前身份',
          _proof == 'master' ? '输入当前主密码，确认是你本人在操作。' : '输入当前主密码和恢复密钥，两项都通过后才能重设解锁密码。',
        ),
      _RekeyStep.newMaster => ('设置新主密码', '至少八个字符，不要复用其他账户密码。'),
      _RekeyStep.newUnlock => ('设置新解锁密码', '统一使用六位数字密码。'),
      _RekeyStep.oldTrash => ('验证当前回收站密码', '回收站使用独立密码，请输入当前六位密码。'),
      _RekeyStep.newTrash => ('设置新回收站密码', '再设置一组独立于解锁密码的六位数字密码。'),
    };
    final Widget content = switch (_step) {
      _RekeyStep.proof => _proofContent(),
      _RekeyStep.newMaster => Column(children: [
          _glassField(
            controller: _newMaster,
            label: '新主密码（至少八位）',
            obscure: true,
            onSubmitted: (_) => _busy ? null : _continueNewMaster(),
          ),
          _errorText(context),
          const SizedBox(height: 16),
          VaultGlassButton(label: '继续', onPressed: _busy ? null : _continueNewMaster, expanded: true),
        ]),
      _RekeyStep.newUnlock || _RekeyStep.oldTrash || _RekeyStep.newTrash => _pinPane(),
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_heading(title, subtitle), content]);
  }

  Widget _recoveryContent(VaultRekeyPlan plan) {
    return Column(children: [
      const Icon(Icons.key_rounded, size: 40),
      const SizedBox(height: 12),
      Text('保存新的恢复密钥', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      const Text('它只显示这一次，旧恢复密钥将在完成后失效。请先抄写，再重新输入以确认。', textAlign: TextAlign.center),
      const SizedBox(height: 16),
      VaultGlassSurface(
        kind: 'card',
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
        child: SelectableText(
          plan.recoveryKeyDisplay,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 21, height: 1.5, letterSpacing: 1.4, fontWeight: FontWeight.w600),
        ),
      ),
      const SizedBox(height: 16),
      VaultGlassSurface(
        kind: 'card',
        padding: const EdgeInsets.all(12),
        child: RecoveryKeyField(controller: _recoveryConfirm, enabled: !_busy),
      ),
      _errorText(context),
      const SizedBox(height: 14),
      VaultGlassButton(
        label: _busy ? '正在重加密…' : '我已抄写，确认并重加密',
        onPressed: _busy ? null : _confirmAndCommit,
        expanded: true,
      ),
      const SizedBox(height: 10),
      VaultGlassButton(label: '取消这次重建', onPressed: _busy ? null : _cancel, expanded: true),
    ]);
  }

  Widget _successContent() {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 28),
      children: [
        Icon(_reloadFailed ? Icons.warning_amber_rounded : Icons.verified_user_rounded, size: 68, color: theme.colorScheme.primary),
        const SizedBox(height: 18),
        Text('密钥已重建', textAlign: TextAlign.center, style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        Text(
          _reloadFailed
              ? '密钥已重建，但刷新主库失败，请立即完全退出并重新打开应用。'
              : '主库与回收站内容已重新加密。旧备份不能再用新凭据打开，请立即导出新备份。',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(height: 1.5, color: _reloadFailed ? theme.colorScheme.error : null),
        ),
        const SizedBox(height: 24),
        VaultGlassButton(label: '完成', onPressed: () => Navigator.of(context).pop(true), expanded: true),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_done) {
      return VaultSecondaryPage(title: '密钥已重建', child: _successContent());
    }
    final plan = _plan;
    return VaultSecondaryPage(
      title: '重建保险库密钥',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 16, 22, 26),
        children: plan == null
            ? [const Text('这会重新生成保险库密钥，并重新加密全部主库和回收站内容。旧备份不能再使用新凭据打开，完成后请立即导出新备份。', textAlign: TextAlign.center), const SizedBox(height: 22), _form()]
            : [_recoveryContent(plan)],
      ),
    );
  }
}

class _ProofSlider extends StatefulWidget {
  const _ProofSlider({required this.index, required this.itemWidth, required this.scheme});

  final int index;
  final double itemWidth;
  final ColorScheme scheme;

  @override
  State<_ProofSlider> createState() => _ProofSliderState();
}

class _ProofSliderState extends State<_ProofSlider> with SingleTickerProviderStateMixin {
  late final AnimationController _position = AnimationController.unbounded(
    vsync: this,
    value: widget.index.toDouble(),
  );

  static final SpringDescription _spring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 340),
    bounce: 0.16,
  );

  @override
  void didUpdateWidget(covariant _ProofSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    _position.animateWith(SpringSimulation(
      _spring,
      _position.value,
      widget.index.toDouble(),
      0.0,
      tolerance: const Tolerance(distance: 0.0005, velocity: 0.0005),
      snapToEnd: true,
    ));
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _position,
      builder: (context, _) {
        final index = _position.value.clamp(0.0, 1.0);
        return Positioned(
          left: index * widget.itemWidth + 2,
          top: 2,
          bottom: 2,
          width: widget.itemWidth - 4,
          child: IgnorePointer(
            child: VaultGlassSurface(
              kind: 'capsule',
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: widget.scheme.primary.withAlpha(18),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        );
      },
    );
  }
}
