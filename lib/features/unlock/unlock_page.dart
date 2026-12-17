import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/unlock_method_bridge.dart';
import '../../core/vault_bridge.dart';
import '../../ui/widgets/vault_numeric_pad.dart';
import '../../ui/widgets/vault_pattern_pad.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import '../../ui/widgets/vault_glass_surface.dart';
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
  int _failedAttempts = 0;
  int _lockSeconds = 0;
  String? _message;
  String? _method;
  int _patternRound = 0;
  Timer? _timer;
  final UnlockMethodBridge _methodBridge = UnlockMethodBridge();
  bool get _patternMode => _method == 'pattern';

  @override
  void initState() {
    super.initState();
    _loadMethod();
  }

  Future<void> _loadMethod() async {
    final method = await _methodBridge.read();
    if (mounted) setState(() => _method = method);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _append(String digit) {
    if (_busy || _lockSeconds > 0 || _pin.length >= 6) return;
    setState(() { _pin += digit; _message = null; });
    if (_pin.length == 6) _submit();
  }

  void _backspace() {
    if (_busy || _lockSeconds > 0 || _pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  void _submitPattern(String pattern) {
    if (_busy || _lockSeconds > 0) return;
    _pin = pattern;
    _submit();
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
      final lockMs = error.lockRemainingMs ?? 0;
      final locked = error.code == 'locked' || lockMs > 0;
      setState(() {
        _busy = false; _pin = ''; if (_patternMode) _patternRound++;
        if (!locked) _failedAttempts += 1;
        _message = locked ? '错误次数过多，请稍后再试' : '解锁密码不正确';
      });
      if (locked) _startLock(lockMs);
    } catch (_) {
      if (!mounted) return;
      setState(() { _busy = false; _pin = ''; _message = '暂时无法验证，请重试'; if (_patternMode) _patternRound++; });
    }
  }

  void _startLock(int milliseconds) {
    _timer?.cancel();
    _lockSeconds = milliseconds <= 0 ? 1 : (milliseconds + 999) ~/ 1000;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) { timer.cancel(); return; }
      setState(() {
        _lockSeconds -= 1;
        if (_lockSeconds <= 0) { _lockSeconds = 0; _message = null; timer.cancel(); }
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
      MaterialPageRoute(builder: (_) => const VaultRekeyPage()),
    );
    if (recovered == true && mounted) widget.onUnlocked();
  }

  Widget _pinDots(ColorScheme scheme) => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
    for (var i = 0; i < 6; i++) Container(width: 14, height: 14, margin: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(shape: BoxShape.circle, color: i < _pin.length ? scheme.primary : Colors.transparent,
        border: Border.all(color: scheme.outline, width: 1.5))),
  ]);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final editable = !_busy && _lockSeconds == 0;
    final showForgot = _failedAttempts >= 4 || _lockSeconds > 0;
    final status = _message ?? (_lockSeconds > 0 ? '请等待 $_lockSeconds 秒后再试' : '');
    return Scaffold(body: SafeArea(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
      child: VaultGlassSurface(
        kind: 'card',
        padding: const EdgeInsets.fromLTRB(20, 26, 20, 20),
        child: Column(children: [
        Icon(Icons.lock_rounded, size: 56, color: scheme.primary),
        const SizedBox(height: 14),
        Text(_patternMode ? '连接解锁图案' : '输入解锁密码', textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
        const SizedBox(height: 22),
        if (_method == null)
          const SizedBox(height: 180, child: Center(child: CircularProgressIndicator()))
        else if (_patternMode) ...[
          Text(status, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.error)),
          const SizedBox(height: 8),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 40), child: VaultPatternPad(
            key: ValueKey('pattern-$_patternRound'), enabled: editable, onCompleted: _submitPattern,
          )),
        ] else ...[
          _pinDots(scheme),
          const SizedBox(height: 18),
          SizedBox(height: 24, child: Text(status, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.error))),
          const SizedBox(height: 12),
          VaultNumericPad(onDigit: _append, onBackspace: _backspace, enabled: editable),
        ],
        if (showForgot) ...[
          const SizedBox(height: 8),
          VaultGlassButton(label: '忘记解锁密码', onPressed: _busy ? null : _forgot),
        ],
        ]),
      ),
    ))));
  }
}
