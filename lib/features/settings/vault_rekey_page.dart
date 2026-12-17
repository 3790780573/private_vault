import 'package:flutter/material.dart';
import '../../core/vault_bridge.dart';
import '../../core/vault_data_bridge.dart';
import '../../core/vault_rekey_bridge.dart';
import '../../domain/vault_models.dart';
import '../../ui/widgets/recovery_key_field.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import '../../ui/widgets/vault_secondary_page.dart';
import '../library/library_controller.dart';

class VaultRekeyPage extends StatefulWidget {
  const VaultRekeyPage({super.key, this.controller, this.bridge});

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
  late final VaultRekeyBridge _bridge;
  String _proof = 'master';
  String _method = 'pin6';
  VaultRekeyPlan? _plan;
  String? _error;
  bool _busy = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _bridge = widget.bridge ?? VaultRekeyBridge();
    if (widget.controller == null) _proof = 'recovery';
  }

  @override
  void dispose() {
    final plan = _plan;
    if (plan != null) _bridge.discard(plan.planId).ignore();
    _current.dispose();
    _newMaster.dispose();
    _newUnlock.dispose();
    _oldTrash.dispose();
    _newTrash.dispose();
    _recoveryConfirm.dispose();
    super.dispose();
  }

  bool _isPin(String value) => RegExp(r'^\d{6}$').hasMatch(value);

  bool _isPattern(String value) {
    if (!RegExp(r'^[0-8](-[0-8]){3,8}$').hasMatch(value)) return false;
    final nodes = value.split('-');
    return nodes.toSet().length == nodes.length;
  }

  String _message(Object error) {
    if (error is VaultBridgeException) {
      if (error.code == 'invalid_credential') return '当前主密码或恢复密钥不正确';
      if (error.code == 'locked') return '尝试次数过多，请稍后再试';
      if (error.code == 'recovery_key_mismatch') return '新恢复密钥输入不一致';
      if (error.code == 'rekey_stale_plan') return '计划已失效，请重新开始';
      if (error.code == 'not_unlocked') return '保险库已锁定，请重新解锁';
      if (error.code == 'rekey_plan_missing' || error.code == 'rekey_plan_not_confirmed') {
        return '计划已失效，请重新开始';
      }
    }
    return '重建失败，请重试';
  }

  Future<void> _begin() async {
    if (_busy) return;
    final currentSecret = _current.text.trim();
    final newMaster = _newMaster.text;
    final newUnlock = _newUnlock.text;
    final oldTrash = _oldTrash.text;
    final newTrash = _newTrash.text;
    String? error;
    if (widget.controller == null && _proof != 'recovery') {
      error = '从锁屏找回时请选择“当前恢复密钥”';
    } else if (currentSecret.isEmpty) {
      error = _proof == 'master' ? '请输入当前主密码' : '请输入当前恢复密钥';
    } else if (newMaster.trim().length < 8) {
      error = '新主密码至少八个字符';
    } else if (!(_method == 'pin6' ? _isPin(newUnlock) : _isPattern(newUnlock))) {
      error = _method == 'pin6' ? '新解锁密码必须是六位数字' : '请填写至少四个不重复节点的图案，如 0-4-8-2';
    } else if (!_isPin(oldTrash) || !_isPin(newTrash)) {
      error = '旧回收站密码和新回收站密码都必须是六位数字';
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() { _busy = true; _error = null; _done = false; });
    try {
      final plan = await _bridge.begin(
        proof: _proof,
        currentSecret: currentSecret,
        newMasterPassword: newMaster,
        newUnlockSecret: newUnlock,
        newUnlockMethod: _method,
        newTrashPin: newTrash,
        oldTrashPin: oldTrash,
      );
      if (mounted) setState(() => _plan = plan);
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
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
    setState(() { _plan = null; _recoveryConfirm.clear(); _error = null; });
  }

  Future<void> _confirmAndCommit() async {
    final plan = _plan;
    if (plan == null || _busy) return;
    final entered = _recoveryConfirm.text.trim();
    if (entered.isEmpty) {
      setState(() => _error = '请输入新的恢复密钥');
      return;
    }
    setState(() { _busy = true; _error = null; });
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
        _done = !reloadFailed;
        if (reloadFailed) _error = '密钥已重建，但刷新主库失败，请立即完全退出并重新打开应用。';
      });
      if (!reloadFailed) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('密钥重建完成。旧备份不能再用新凭据打开，请立即导出新备份。')),
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 6),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );

  Widget _field(TextEditingController controller, String label, {bool obscure = false}) => TextField(
    controller: controller,
    enabled: !_busy,
    obscureText: obscure,
    decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
  );

  Widget _errorText(BuildContext context) => Text(
    _error ?? '',
    style: TextStyle(color: Theme.of(context).colorScheme.error),
  );

  Widget _form(bool recoveryStage) {
    final plan = _plan;
    if (recoveryStage && plan != null) return Column(children: [
      const Text('请抄下新的恢复密钥。它只显示这一次，旧恢复密钥将在完成后失效。'),
      const SizedBox(height: 16),
      SelectableText(plan.recoveryKeyDisplay, textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 22, letterSpacing: 1.5)),
      const SizedBox(height: 20),
      RecoveryKeyField(controller: _recoveryConfirm, enabled: !_busy),
      if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: _errorText(context)),
      const SizedBox(height: 12),
      VaultGlassButton(label: _busy ? '正在重加密…' : '我已抄写，确认并重加密',
        onPressed: _busy ? null : _confirmAndCommit, expanded: true),
      TextButton(onPressed: _busy ? null : _cancel, child: const Text('取消这次重建')),
    ]);
    return Column(children: [
      if (_done) Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text('密钥重建完成，主库内容已重新加密。', style: TextStyle(color: Theme.of(context).colorScheme.primary)),
      ),
      _heading('先验证当前身份'),
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'master', label: Text('当前主密码')),
          ButtonSegment(value: 'recovery', label: Text('当前恢复密钥')),
        ],
        selected: {_proof},
        onSelectionChanged: _busy ? null : (value) => setState(() { _proof = value.first; _current.clear(); _error = null; }),
      ),
      const SizedBox(height: 8),
      _field(_current, _proof == 'master' ? '当前主密码' : '当前恢复密钥', obscure: _proof == 'master'),
      _heading('设置全新凭据'),
      _field(_newMaster, '新主密码（至少八位）', obscure: true),
      const SizedBox(height: 8),
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'pin6', label: Text('六位数字')),
          ButtonSegment(value: 'pattern', label: Text('滑动图案')),
        ],
        selected: {_method},
        onSelectionChanged: _busy ? null : (value) => setState(() { _method = value.first; _newUnlock.clear(); }),
      ),
      const SizedBox(height: 8),
      _field(_newUnlock, _method == 'pin6' ? '新六位解锁密码' : '新图案，如 0-4-8-2', obscure: _method == 'pin6'),
      const SizedBox(height: 8),
      _field(_oldTrash, '当前回收站六位密码', obscure: true),
      const SizedBox(height: 8),
      _field(_newTrash, '新回收站六位密码', obscure: true),
      if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: _errorText(context)),
      const SizedBox(height: 12),
      VaultGlassButton(label: _busy ? '正在处理…' : '生成新的恢复密钥',
        onPressed: _busy ? null : _begin, expanded: true),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return VaultSecondaryPage(
      title: '重建保险库密钥',
      child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
        const Text('这会重新生成保险库密钥，并重新加密全部主库和回收站内容。旧备份不能再使用新凭据打开，完成后请立即导出新备份。'),
        const SizedBox(height: 10),
        _form(_plan != null),
      ]),
    );
  }
}
