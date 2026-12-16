import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/vault_bridge.dart';
import '../../ui/widgets/vault_numeric_pad.dart';

class TrashPinGate extends StatefulWidget {
  const TrashPinGate({super.key, required this.bridge, required this.onUnlocked});

  final VaultBridge bridge;
  final VoidCallback onUnlocked;

  @override
  State<TrashPinGate> createState() => _TrashPinGateState();
}

class _TrashPinGateState extends State<TrashPinGate> {
  String _pin = '';
  bool _busy = false;
  int _lockSeconds = 0;
  String? _message;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _append(String digit) {
    if (_busy || _lockSeconds > 0 || _pin.length >= 6) return;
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
      await widget.bridge.unlockTrash(_pin);
      if (!mounted) return;
      setState(() => _busy = false);
      widget.onUnlocked();
    } on VaultBridgeException catch (error) {
      if (!mounted) return;
      final lockMs = error.lockRemainingMs ?? 0;
      final locked = error.code == 'locked' || lockMs > 0;
      setState(() {
        _busy = false;
        _pin = '';
        _message = locked ? '错误次数过多，请稍后再试' : '回收站密码不正确';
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
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final editable = !_busy && _lockSeconds == 0;
    return Scaffold(
      appBar: AppBar(title: const Text('回收站')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(28, 28, 28, 24),
          children: [
            Icon(Icons.delete_outline_rounded, size: 52, color: scheme.primary),
            const SizedBox(height: 12),
            Text('输入回收站密码', textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
            const SizedBox(height: 14),
            Text(
              _message ?? (_lockSeconds > 0 ? '请等待 $_lockSeconds 秒后再试' : '回收站密码与解锁密码相互独立'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: _message != null ? scheme.error : null),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < 6; i++)
                  Container(
                    width: 12, height: 12,
                    margin: const EdgeInsets.symmetric(horizontal: 7),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i < _pin.length ? scheme.primary : Colors.transparent,
                      border: Border.all(color: scheme.outline, width: 1.5),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            VaultNumericPad(onDigit: _append, onBackspace: _backspace, enabled: editable),
          ],
        ),
      ),
    );
  }
}
