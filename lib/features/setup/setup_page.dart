import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/vault_bridge.dart';
import '../../ui/widgets/recovery_key_field.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import '../../ui/widgets/vault_glass_surface.dart';
import '../../ui/widgets/vault_numeric_pad.dart';
import 'setup_controller.dart';

enum _SetupStep { master, unlock, trash }

class SetupPage extends StatefulWidget {
  const SetupPage({super.key, required this.bridge, required this.onCreated});

  final VaultBridge bridge;
  final VoidCallback onCreated;

  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> {
  late final SetupController _controller;
  final _master = TextEditingController();
  final _confirm = TextEditingController();
  _SetupStep _step = _SetupStep.master;
  String _unlockPin = '';
  String _trashPin = '';
  String? _localError;
  Timer? _advance;

  @override
  void initState() {
    super.initState();
    _controller = SetupController(widget.bridge);
  }

  @override
  void dispose() {
    _advance?.cancel();
    _controller.dispose();
    _master.dispose();
    _confirm.dispose();
    super.dispose();
  }

  String? get _error => _localError ?? _controller.error;

  void _setStep(_SetupStep next) {
    _advance?.cancel();
    FocusScope.of(context).unfocus();
    if (_controller.error != null) _controller.clearError();
    setState(() {
      _step = next;
      _localError = null;
    });
  }

  void _continueFromMaster() {
    if (_master.text.trim().length < 8) {
      setState(() => _localError = '主密码至少八个字符');
      return;
    }
    _setStep(_SetupStep.unlock);
  }

  String get _activePin => _step == _SetupStep.unlock ? _unlockPin : _trashPin;

  void _append(String digit) {
    if (_controller.busy || _activePin.length >= 6) return;
    setState(() {
      if (_step == _SetupStep.unlock) {
        _unlockPin += digit;
      } else {
        _trashPin += digit;
      }
      _localError = null;
    });
    if (_controller.error != null) _controller.clearError();
    if (_activePin.length == 6) {
      _advance?.cancel();
      _advance = Timer(const Duration(milliseconds: 180), _advanceAfterPin);
    }
  }

  void _backspace() {
    if (_controller.busy || _activePin.isEmpty) return;
    setState(() {
      if (_step == _SetupStep.unlock) {
        _unlockPin = _unlockPin.substring(0, _unlockPin.length - 1);
      } else {
        _trashPin = _trashPin.substring(0, _trashPin.length - 1);
      }
      _localError = null;
    });
  }

  void _goBack() {
    if (_controller.busy) return;
    if (_step == _SetupStep.trash) {
      setState(() {
        _trashPin = '';
        _step = _SetupStep.unlock;
        _localError = null;
      });
      if (_controller.error != null) _controller.clearError();
    } else if (_step == _SetupStep.unlock) {
      setState(() {
        _unlockPin = '';
        _step = _SetupStep.master;
        _localError = null;
      });
      if (_controller.error != null) _controller.clearError();
    }
  }

  void _advanceAfterPin() {
    if (!mounted || _controller.busy) return;
    if (_step == _SetupStep.unlock) {
      setState(() {
        _step = _SetupStep.trash;
        _trashPin = '';
        _localError = null;
      });
      if (_controller.error != null) _controller.clearError();
    } else {
      _create();
    }
  }

  Future<void> _create() async {
    if (_controller.busy) return;
    if (!RegExp(r'^\d{6}$').hasMatch(_unlockPin)) {
      setState(() => _localError = '解锁密码必须是六位数字');
      return;
    }
    if (!RegExp(r'^\d{6}$').hasMatch(_trashPin)) {
      setState(() => _localError = '回收站密码必须是六位数字');
      return;
    }
    if (_unlockPin == _trashPin) {
      setState(() => _localError = '解锁密码和回收站密码不能相同');
      return;
    }
    if (_master.text == _unlockPin || _master.text == _trashPin) {
      setState(() => _localError = '主密码不能与解锁密码或回收站密码相同');
      return;
    }
    FocusScope.of(context).unfocus();
    await _controller.begin(
      masterPassword: _master.text,
      unlockSecret: _unlockPin,
      unlockMethod: 'pin6',
      trashPin: _trashPin,
    );
  }

  Future<void> _confirmRecovery() async {
    if (_controller.busy) return;
    if (_confirm.text.trim().isEmpty) {
      setState(() => _localError = '请重新输入恢复密钥');
      return;
    }
    final ok = await _controller.confirmRecoveryKey(_confirm.text);
    if (ok && mounted) widget.onCreated();
  }

  Future<void> _discard() async {
    _advance?.cancel();
    FocusScope.of(context).unfocus();
    await _controller.discard();
    if (!mounted) return;
    setState(() {
      _step = _SetupStep.master;
      _unlockPin = '';
      _trashPin = '';
      _confirm.clear();
      _localError = null;
    });
  }

  Widget _backButton() {
    return VaultGlassSurface(
      kind: 'circle',
      child: SizedBox(
        width: 44,
        height: 44,
        child: IconButton(
          tooltip: '上一步',
          padding: EdgeInsets.zero,
          onPressed: _controller.busy ? null : _goBack,
          icon: const Icon(Icons.chevron_left_rounded, size: 26),
        ),
      ),
    );
  }

  Widget _pageFrame({
    required String title,
    required String subtitle,
    required Widget child,
    bool showBack = false,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 26),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight - 38),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  if (showBack) _backButton() else const SizedBox(width: 44),
                  Expanded(
                    child: Text(
                      '相匣',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 44),
                ]),
                const SizedBox(height: 28),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant, height: 1.45),
                ),
                const SizedBox(height: 24),
                child,
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _errorText() {
    final message = _error;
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

  Widget _masterStep(bool busy) {
    final theme = Theme.of(context);
    return Column(children: [
      VaultGlassSurface(
        kind: 'card',
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: TextField(
          controller: _master,
          enabled: !busy,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => busy ? null : _continueFromMaster(),
          style: theme.textTheme.titleLarge?.copyWith(letterSpacing: 1.2),
          decoration: const InputDecoration(
            hintText: '输入至少 8 个字符',
            border: InputBorder.none,
            contentPadding: EdgeInsets.symmetric(vertical: 14),
          ),
        ),
      ),
      _errorText(),
      const SizedBox(height: 16),
      VaultGlassButton(label: busy ? '正在处理…' : '继续', onPressed: busy ? null : _continueFromMaster, expanded: true),
    ]);
  }

  Widget _pinStep(bool busy) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final unlockStep = _step == _SetupStep.unlock;
    final pin = unlockStep ? _unlockPin : _trashPin;
    final error = _error;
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
              error ?? (unlockStep ? '请输入六位数字' : '独立于解锁密码的六位数字'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: error != null ? scheme.error : scheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 8),
          VaultNumericPad(onDigit: _append, onBackspace: _backspace, enabled: !busy),
        ]),
      ),
    ]);
  }

  Widget _recoveryStep(bool busy) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 28),
          children: [
            Text('保存恢复密钥', textAlign: TextAlign.center, style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
              '请抄下这组恢复密钥。它只显示这一次，忘记密码时需要它来重建凭据。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant, height: 1.45),
            ),
            const SizedBox(height: 20),
            VaultGlassSurface(
              kind: 'card',
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
              child: SelectableText(
                _controller.recoveryKey ?? '',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 21, height: 1.5, letterSpacing: 1.4, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(height: 18),
            VaultGlassSurface(
              kind: 'card',
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: RecoveryKeyField(controller: _confirm, enabled: !busy),
            ),
            _errorText(),
            const SizedBox(height: 16),
            VaultGlassButton(label: '我已抄写并确认', icon: Icons.verified_rounded, onPressed: busy ? null : _confirmRecovery, expanded: true),
            const SizedBox(height: 10),
            VaultGlassButton(label: '返回修改', onPressed: busy ? null : _discard, expanded: true),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final busy = _controller.busy;
        if (_controller.stage == SetupStage.recovery) return _recoveryStep(busy);
        if (_step == _SetupStep.master) {
          return _pageFrame(
            title: '设置主密码',
            subtitle: '主密码用于保护保险库，至少八个字符，且不要复用其他账户密码。',
            child: _masterStep(busy),
          );
        }
        final unlocking = _step == _SetupStep.unlock;
        return _pageFrame(
          title: unlocking ? '设置解锁密码' : '设置回收站密码',
          subtitle: unlocking
              ? '输入六位数字密码，用于每次打开相匣。'
              : '输入另一组六位数字密码，用于独立解锁回收站。',
          showBack: !busy,
          child: _pinStep(busy),
        );
      },
    );
  }
}
