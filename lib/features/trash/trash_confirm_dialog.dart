import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/vault_bridge.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import '../../ui/widgets/vault_motion.dart';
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
  final _pin = TextEditingController();
  bool _busy = false;
  String? _error;
  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }
  Future<void> _confirm() async {
    if (_busy) return;
    if (_pin.text.length != 6) {
      setState(() => _error = '请输入回收站六位密码');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.bridge.unlockTrash(_pin.text);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on VaultBridgeException catch (error) {
      if (!mounted) return;
      final locked = error.code == 'locked' || (error.lockRemainingMs ?? 0) > 0;
      setState(() {
        _busy = false;
        _error = locked ? '错误次数过多，请稍后再试' : '回收站密码不正确';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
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
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.message),
          const SizedBox(height: 12),
          TextField(
            controller: _pin,
            enabled: !_busy,
            obscureText: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(labelText: '回收站六位密码'),
          ),
          if (_error != null)
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ),
      actions: [
        VaultGlassButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          label: '取消',
        ),
        VaultGlassButton(
          onPressed: _busy ? null : _confirm,
          label: widget.confirmLabel,
        ),
      ],
    );
  }
}
