import 'package:flutter/material.dart';
import '../../core/vault_bridge.dart';
import '../../ui/widgets/recovery_key_field.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import 'setup_controller.dart';

class SetupPage extends StatefulWidget {
  const SetupPage({super.key, required this.bridge, required this.onCreated});

  final VaultBridge bridge;
  final VoidCallback onCreated;

  @override
  State<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends State<SetupPage> {
  late final SetupController _controller;
  final _formKey = GlobalKey<FormState>();
  final _master = TextEditingController();
  final _secret = TextEditingController();
  final _trash = TextEditingController();
  final _confirm = TextEditingController();
  String _method = 'pin6';

  @override
  void initState() {
    super.initState();
    _controller = SetupController(widget.bridge);
  }

  @override
  void dispose() {
    _controller.dispose();
    _master.dispose();
    _secret.dispose();
    _trash.dispose();
    _confirm.dispose();
    super.dispose();
  }

  String? _pin6(String? value) =>
      RegExp(r'^\d{6}$').hasMatch(value ?? '') ? null : '请输入六位数字';

  String? _pattern(String? value) {
    final pattern = value ?? '';
    if (!RegExp(r'^[0-8](-[0-8]){3,8}$').hasMatch(pattern)) return '请连接至少四个节点';
    final nodes = pattern.split('-');
    return nodes.toSet().length == nodes.length ? null : '节点不能重复';
  }

  Future<void> _create() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    await _controller.begin(
      masterPassword: _master.text,
      unlockSecret: _secret.text,
      unlockMethod: _method,
      trashPin: _trash.text,
    );
  }

  Future<void> _confirmRecovery() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final ok = await _controller.confirmRecoveryKey(_confirm.text);
    if (ok && mounted) widget.onCreated();
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required bool enabled,
    bool obscure = false,
    TextInputType? keyboard,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      controller: controller,
      enabled: enabled,
      obscureText: obscure,
      keyboardType: keyboard,
      validator: validator,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final busy = _controller.busy;
        final recovery = _controller.stage == SetupStage.recovery;
        return Scaffold(
          appBar: AppBar(title: const Text('创建保险库')),
          body: SafeArea(
            child: Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.all(24),
                children: recovery
                    ? [
                        const Text('请抄下恢复密钥。它只显示这一次，修改主密码或重建密钥后旧密钥会失效。'),
                        const SizedBox(height: 20),
                        SelectableText(
                          _controller.recoveryKey ?? '',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 22, letterSpacing: 1.5),
                        ),
                        const SizedBox(height: 24),
                        RecoveryKeyField(controller: _confirm, enabled: !busy),
                        if (_controller.error != null)
                          Padding(padding: const EdgeInsets.only(top: 12), child: Text(_controller.error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
                        const SizedBox(height: 16),
                        VaultGlassButton(label: '我已抄写并确认', onPressed: busy ? null : _confirmRecovery, expanded: true),
                        TextButton(onPressed: busy ? null : _controller.discard, child: const Text('返回修改')),
                      ]
                    : [
                        const Text('请设置主密码、解锁密码和回收站密码。主密码至少八个字符，且不要复用苹果账户密码。'),
                        const SizedBox(height: 16),
                        _field(controller: _master, label: '主密码', enabled: !busy, obscure: true,
                          validator: (v) => (v ?? '').trim().length >= 8 ? null : '主密码至少八个字符'),
                        const SizedBox(height: 12),
                        SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(value: 'pin6', label: Text('六位数字')),
                            ButtonSegment(value: 'pattern', label: Text('滑动图案')),
                          ],
                          selected: {_method},
                          onSelectionChanged: busy ? null : (value) => setState(() => _method = value.first),
                        ),
                        const SizedBox(height: 12),
                        _field(controller: _secret, label: _method == 'pin6' ? '六位解锁密码' : '图案，如 0-4-8-2', enabled: !busy,
                          obscure: _method == 'pin6', keyboard: _method == 'pin6' ? TextInputType.number : null,
                          validator: (v) => _method == 'pin6' ? _pin6(v) : _pattern(v)),
                        const SizedBox(height: 12),
                        _field(controller: _trash, label: '回收站六位密码', enabled: !busy, obscure: true,
                          keyboard: TextInputType.number, validator: _pin6),
                        if (_controller.error != null)
                          Padding(padding: const EdgeInsets.only(top: 12), child: Text(_controller.error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
                        const SizedBox(height: 16),
                        VaultGlassButton(label: '生成恢复密钥', onPressed: busy ? null : _create, expanded: true),
                      ],
              ),
            ),
          ),
        );
      },
    );
  }
}
