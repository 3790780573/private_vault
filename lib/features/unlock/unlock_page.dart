import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/unlock_method_bridge.dart';
import '../../core/vault_bridge.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import '../../ui/widgets/vault_glass_surface.dart';
import '../../ui/widgets/vault_numeric_pad.dart';
import '../../ui/widgets/vault_motion.dart';
import '../settings/vault_rekey_page.dart';

class UnlockPage extends StatefulWidget {
  const UnlockPage({super.key, required this.bridge, required this.onUnlocked, this.onForgot});
  final VaultBridge bridge;
  final VoidCallback onUnlocked;
  final VoidCallback? onForgot;
  @override
  State<UnlockPage> createState() => _UnlockPageState();
}

class _UnlockPageState extends State<UnlockPage> {
  String _pin = '';
  bool _busy = false;
  bool _statusLoading = true;
  int _failedAttempts = 0;
  int _lockSeconds = 0;
  String? _message;
  bool? _legacyPattern;
  Timer? _timer;
  final UnlockMethodBridge _methodBridge = UnlockMethodBridge();

  @override
  void initState() {
    super.initState();
    _loadMethod();
    _loadAttemptStatus();
  }

  Future<void> _loadAttemptStatus() async {
    try {
      final status = await widget.bridge.unlockAttemptStatus();
      if (!mounted) return;
      setState(() {
        _failedAttempts = status.failureCount;
        _statusLoading = false;
      });
      if (status.lockRemainingMs > 0) _startLock(status.lockRemainingMs);
    } catch (_) {
      if (mounted) setState(() => _statusLoading = false);
    }
  }

  Future<void> _loadMethod() async {
    final method = await _methodBridge.read();
    if (mounted) setState(() => _legacyPattern = method == 'pattern');
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _append(String digit) {
    if (_busy || _statusLoading || _lockSeconds > 0 || _pin.length >= 6) return;
    setState(() {
      _pin += digit;
      _message = null;
    });
    if (_pin.length == 6) _submit();
  }

  void _backspace() {
    if (_busy || _lockSeconds > 0 || _pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Future<void> _submit() async {
    setState(() => _busy = true);
    try {
      await widget.bridge.unlockWithGuardSecret(_pin);
      if (!mounted) return;
      setState(() => _busy = false);
      widget.onUnlocked();
    } on VaultBridgeException catch (error) {
      if (!mounted) return;
      if (error.code == 'vault_wiped') {
        setState(() {
          _busy = false;
          _pin = '';
          _message = '已连续输错，所有数据已清空';
        });
        return;
      }
      final lockMs = error.lockRemainingMs ?? 0;
      final locked = error.code == 'locked' || lockMs > 0;
      setState(() {
        _busy = false;
        _pin = '';
        if (!locked) _failedAttempts += 1;
        _message = locked ? '错误次数过多，请稍后再试' : '解锁密码不正确，请重试';
      });
      if (locked) _startLock(lockMs);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _pin = '';
        _message = '暂时无法验证，请重试';
      });
    }
  }

  void _startLock(int milliseconds) {
    _timer?.cancel();
    _lockSeconds = milliseconds <= 0 ? 1 : (milliseconds + 999) ~/ 1000;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _lockSeconds -= 1;
        if (_lockSeconds <= 0) {
          _lockSeconds = 0;
          _message = null;
          timer.cancel();
        }
      });
    });
    setState(() {});
  }

  Future<void> _forgot() async {
    final callback = widget.onForgot;
    if (callback != null) {
      callback();
      return;
    }
    final recovered = await Navigator.of(context).push<bool>(
      VaultSpringPageRoute(builder: (_) => const VaultRekeyPage()),
    );
    if (recovered == true && mounted) widget.onUnlocked();
  }

  Widget _brandIcon() {
    return ClipPath(
      clipper: ShapeBorderClipper(
        shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(16)),
      ),
      child: Image.asset('assets/images/app_icon.png', width: 64, height: 64, fit: BoxFit.cover),
    );
  }

  Widget _scaffoldBody(Widget child) {
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 26),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight - 44),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [child]),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (_legacyPattern == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_legacyPattern == true) {
      return _scaffoldBody(Column(mainAxisSize: MainAxisSize.min, children: [
        _brandIcon(),
        const SizedBox(height: 22),
        Text('图案解锁已停用', textAlign: TextAlign.center, style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        Text(
          '相匣现已统一为六位数字密码。请用恢复密钥重建凭据，之后即可用数字密码解锁。',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant, height: 1.5),
        ),
        const SizedBox(height: 24),
        VaultGlassButton(label: '使用恢复密钥', icon: Icons.key_rounded, onPressed: _forgot, expanded: true),
      ]));
    }
    final editable = !_busy && !_statusLoading && _lockSeconds == 0;
    final showForgot = _failedAttempts >= 4 || _lockSeconds > 0;
    final status = _message ?? (_statusLoading ? '正在读取安全状态…' : (_lockSeconds > 0 ? '请等待 $_lockSeconds 秒后再试' : '请输入六位数字密码'));
    final hasError = _message != null || _lockSeconds > 0;
    return _scaffoldBody(Column(mainAxisSize: MainAxisSize.min, children: [
      _brandIcon(),
      const SizedBox(height: 16),
      Text('输入解锁密码', textAlign: TextAlign.center, style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Text('相匣已锁定', textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
      const SizedBox(height: 22),
      VaultGlassSurface(
        kind: 'card',
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 18),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          VaultPinDots(length: _pin.length, error: hasError),
          const SizedBox(height: 12),
          SizedBox(
            height: 22,
            child: Text(
              status,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: hasError ? scheme.error : scheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 8),
          VaultNumericPad(onDigit: _append, onBackspace: _backspace, enabled: editable),
        ]),
      ),
      if (showForgot) ...[
        const SizedBox(height: 14),
        VaultGlassButton(label: '忘记解锁密码', onPressed: _busy ? null : _forgot),
      ],
    ]));
  }
}
