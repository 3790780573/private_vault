import 'package:flutter/material.dart';
import '../../core/vault_bridge.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import '../../ui/widgets/vault_motion.dart';
import '../../ui/widgets/vault_numeric_pad.dart';
Future<bool> showTrashPasswordConfirmDialog(
  BuildContext context, {
  required VaultBridge bridge,
  required String title,
  required String message,
  required String confirmLabel,
}) async {
  final result = await showVaultDialog<bool>(
    context: context,
    builder: (dialogContext) => _TrashPasswordConfirmDialog(
      bridge: bridge,
      title: title,
      message: message,
      confirmLabel: confirmLabel,
    ),
  );
  return result ?? false;
}
class _TrashPasswordConfirmDialog extends StatefulWidget {
  const _TrashPasswordConfirmDialog({
    required this.bridge,
    required this.title,
    required this.message,
    required this.confirmLabel,
  });
  final VaultBridge bridge;
  final String title;
  final String message;
  final String confirmLabel;
  @override
  State<_TrashPasswordConfirmDialog> createState() => _TrashPasswordConfirmDialogState();
}
class _TrashPasswordConfirmDialogState extends State<_TrashPasswordConfirmDialog> {
  String _pin = '';
  bool _busy = false;
  String? _error;

  void _append(String digit) {
    if (_busy || _pin.length >= 6) return;
    setState(() {
      _pin += digit;
      _error = null;
    });
    if (_pin.length == 6) _confirm();
  }

  void _backspace() {
    if (_busy || _pin.isEmpty) return;
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  Future<void> _confirm() async {
    if (_busy) return;
    if (_pin.length != 6) {
      setState(() => _error = '请输入回收站六位密码');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.bridge.unlockTrash(_pin);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on VaultBridgeException catch (error) {
      if (!mounted) return;
      final locked = error.code == 'locked' || (error.lockRemainingMs ?? 0) > 0;
      setState(() {
        _busy = false;
        _pin = '';
        _error = locked ? '错误次数过多，请稍后再试' : '回收站密码不正确';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _pin = '';
        _error = '暂时无法验证，请重试';
      });
    }
  }
  @override
  Widget build(BuildContext context) {
    return VaultGlassDialog(
      title: Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.message, textAlign: TextAlign.center),
          const SizedBox(height: 14),
          VaultPinDots(length: _pin.length, error: _error != null),
          const SizedBox(height: 8),
          if (_error != null)
            Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          const SizedBox(height: 8),
          SizedBox(
            width: 240,
            child: VaultNumericPad(
              onDigit: _append,
              onBackspace: _backspace,
              enabled: !_busy,
            ),
          ),
        ],
      ),
      actions: [
        VaultGlassButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          label: '取消',
        ),
      ],
    );
  }
}
