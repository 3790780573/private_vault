import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/vault_bridge.dart';
import '../../ui/widgets/vault_glass_surface.dart';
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
  bool _statusLoading = true;
  int _lockSeconds = 0;
  String? _message;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _loadAttemptStatus();
  }

  Future<void> _loadAttemptStatus() async {
    try {
      final status = await widget.bridge.trashAttemptStatus();
      if (!mounted) return;
      setState(() => _statusLoading = false);
      if (status.lockRemainingMs > 0) _startLock(status.lockRemainingMs);
    } catch (_) {
      if (mounted) setState(() => _statusLoading = false);
    }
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
      await widget.bridge.unlockTrash(_pin);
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
    final editable = !_busy && !_statusLoading && _lockSeconds == 0;
    final status = _message ?? (_statusLoading ? '正在读取安全状态…' : (_lockSeconds > 0 ? '请等待 $_lockSeconds 秒后再试' : '回收站密码与解锁密码相互独立'));
    final hasError = _message != null || _lockSeconds > 0;
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 26),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight - 44),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.delete_outline_rounded, size: 52, color: scheme.primary),
                const SizedBox(height: 16),
                Text('解锁回收站', textAlign: TextAlign.center, style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text('请输入独立的六位数字密码', textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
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
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
