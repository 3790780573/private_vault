import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/vault_preferences_store.dart';
import '../../core/vault_bridge.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import '../../ui/widgets/vault_motion.dart';
import '../settings/vault_rekey_page.dart';

class VaultLifecycleGuard extends StatefulWidget {
  const VaultLifecycleGuard({super.key, required this.bridge, required this.child});

  final VaultBridge bridge;
  final Widget child;

  @override
  State<VaultLifecycleGuard> createState() => _VaultLifecycleGuardState();
}

class _VaultLifecycleGuardState extends State<VaultLifecycleGuard> with WidgetsBindingObserver {
  static const _privacyChannel = MethodChannel('private_vault/privacy_notice');
  GuardPhase? _phase;
  String? _message;
  Timer? _timer;
  bool _checking = false;
  bool _busyAction = false;
  bool _screenshotNotice = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _privacyChannel.setMethodCallHandler(_onPrivacyCall);
    VaultPreferencesStore.changes.addListener(_onPreferencesChanged);
    VaultBridge.wipeEvents.addListener(_onVaultWiped);
    _onPreferencesChanged();
    _tick();
  }

  void _onPreferencesChanged() {
    final preferences = VaultPreferencesStore.changes.value;
    _screenshotNotice = preferences.screenshotNoticeEnabled;
    _privacyChannel.invokeMethod<void>('setBackgroundCover', {
      'enabled': preferences.backgroundPrivacyCoverEnabled,
    }).catchError((Object _) {});
  }

  Future<void> _onPrivacyCall(MethodCall call) async {
    if (call.method != 'captureDetected') return;
    if (!_screenshotNotice) return;
    final arguments = call.arguments;
    final kind = arguments is Map ? arguments['kind'] : null;
    if (kind is! String) return;
    try {
      await _privacyChannel.invokeMethod<void>('showNotice', {'kind': kind});
    } on PlatformException {}
  }

  Future<void> _recover() async {
    final done = await Navigator.of(context).push<bool>(
      VaultSpringPageRoute(builder: (_) => const VaultRekeyPage()),
    );
    if (done == true && mounted) await _tick();
  }

  Future<void> _restartAfterWipe() async {
    try {
      await widget.bridge.beginNewVaultAfterWipe();
      if (mounted) await _tick();
    } catch (_) {
      if (mounted) setState(() => _message = '无法开始新保险库，请重试');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    VaultPreferencesStore.changes.removeListener(_onPreferencesChanged);
    VaultBridge.wipeEvents.removeListener(_onVaultWiped);
    _privacyChannel.setMethodCallHandler(null);
    _timer?.cancel();
    super.dispose();
  }

  void _onVaultWiped() {
    if (!mounted) return;
    _timer?.cancel();
    _timer = null;
    setState(() {
      _phase = GuardPhase.normal;
      _message = null;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _tick();
  }

  void _syncTimer() {
    _timer?.cancel();
    _timer = null;
    final phase = _phase;
    if (_message == null && (phase == GuardPhase.pending || phase == GuardPhase.recoveryOpen)) {
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _tick());
    }
  }

  Future<void> _tick() async {
    if (_checking) return;
    _checking = true;
    try {
      final phase = await widget.bridge.foregroundTick();
      if (!mounted) return;
      setState(() {
        _phase = phase;
        if (phase == GuardPhase.normal) _message = null;
      });
      _syncTimer();
    } catch (_) {
      if (!mounted) return;
      _timer?.cancel();
      _timer = null;
      setState(() => _message = '无法确认安全状态，请重新打开应用');
    } finally {
      _checking = false;
    }
  }

  Widget _blocked(String message) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(message, textAlign: TextAlign.center),
        ),
      ),
    );
  }

  Widget _actionScreen(String title, String message, String action, Future<void> Function() onPressed) {
    return Scaffold(
      body: Center(child: Padding(padding: const EdgeInsets.all(28), child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 24),
          VaultGlassButton(label: action, onPressed: _busyAction ? null : () { setState(() => _busyAction = true); onPressed().whenComplete(() { if (mounted) setState(() => _busyAction = false); }); }, expanded: true),
        ],
      ))),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_message != null) return _blocked(_message!);
    final phase = _phase;
    if (phase == GuardPhase.recoveryOpen) {
      return _actionScreen('紧急恢复模式', '此前已触发紧急清空。请用当前恢复密钥重建凭据；完成后才能解除待清空状态。超过三小时、重启或尝试恢复失败或再次冷启动都会清空保险库。', '用恢复密钥重建保险库', _recover);
    }
    if (phase == GuardPhase.wiped) {
      return _actionScreen('保险库已清空', '旧内容已不可恢复，可以在这台设备上创建一个全新的保险库。', '重新创建保险库', _restartAfterWipe);
    }
    if (phase != null && phase != GuardPhase.normal) {
      return _blocked(switch (phase) {
        GuardPhase.pending => '保险库已锁定，等待恢复。',
        GuardPhase.wiping => '正在擦除。',
        GuardPhase.recoveryOpen => '紧急恢复模式。',
        GuardPhase.wiped => '已清空，可重新创建保险库。',
        GuardPhase.normal => '正在检查安全状态。',
      });
    }
    return widget.child;
  }
}
