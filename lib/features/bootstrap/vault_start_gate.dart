import 'dart:async';
import 'dart:io';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../../core/vault_bridge.dart';
import '../../core/vault_blob_bridge.dart';
import '../../core/vault_data_bridge.dart';
import '../../core/vault_preferences_store.dart';
import '../../domain/default_vault.dart';
import '../../domain/vault_models.dart';
import '../backup/vault_backup_controller.dart';
import '../home/home_shell.dart';
import '../library/library_controller.dart';
import '../library/library_import_coordinator.dart';
import '../library/import_source_sheet.dart';
import '../library/library_page.dart';
import '../onboarding/onboarding_page.dart';
import '../settings/settings_page.dart';
import '../settings/vault_rekey_page.dart';
import '../setup/setup_page.dart';
import '../trash/trash_page.dart';
import '../unlock/unlock_page.dart';
import '../../ui/widgets/vault_glass_controls.dart';
Future<bool> _vaultExists() async {
  final container = Directory.systemTemp.parent;
  final bootstrap = File('${container.path}/Library/Application Support/PrivateVault/bootstrap.json');
  return bootstrap.exists();
}
class VaultStartGate extends StatefulWidget {
  const VaultStartGate({
    super.key,
    required this.bridge,
    this.onUnlocked,
    this.onForgot,
  });
  final VaultBridge bridge;
  final VoidCallback? onUnlocked;
  final VoidCallback? onForgot;
  @override
  State<VaultStartGate> createState() => _VaultStartGateState();
}
class _VaultStartGateState extends State<VaultStartGate> with WidgetsBindingObserver {
  static const _autoLockAfter = Duration(minutes: 2);
  GuardPhase? _phase;
  bool? _hasVault;
  Object? _error;
  bool _unlocked = false;
  bool _viewerOpen = false;
  bool _importInProgress = false;
  bool _onboardingCompleted = false;
  LibraryController? _controller;
  final VaultDataBridge _data = VaultDataBridge();
  final VaultBlobBridge _blobs = VaultBlobBridge();
  final LibraryImportCoordinator _importer = LibraryImportCoordinator();
  late final VaultBackupController _backup;
  Timer? _idleTimer;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointerEvent);
    VaultBridge.wipeEvents.addListener(_onVaultWiped);
    _backup = VaultBackupController(auth: widget.bridge);
    _load();
  }
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointerEvent);
    VaultBridge.wipeEvents.removeListener(_onVaultWiped);
    _idleTimer?.cancel();
    _backup.dispose();
    super.dispose();
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.hidden || state == AppLifecycleState.paused) &&
        !_viewerOpen &&
        VaultRekeyPage.activeCount == 0) {
      _lockNow();
    }
  }
  void _armIdleTimer() {
    _idleTimer?.cancel();
    if (!_unlocked || _viewerOpen || _importInProgress) return;
    _idleTimer = Timer(_autoLockAfter, _lockIfIdle);
  }
  void _lockIfIdle() {
    if (_viewerOpen || _importInProgress || VaultRekeyPage.activeCount > 0) return;
    _lockNow();
  }
  void _onPointerEvent(PointerEvent event) {
    if (event is PointerDownEvent && _unlocked) _armIdleTimer();
  }
  void _onVaultWiped() {
    if (!mounted) return;
    VaultPreferencesStore.changes.value = VaultPreferences();
    Navigator.of(context, rootNavigator: true).popUntil((route) => route.isFirst);
    _load();
  }
  void _lockNow() {
    _idleTimer?.cancel();
    _idleTimer = null;
    _viewerOpen = false;
    if (!_unlocked && _controller == null) return;
    if (mounted) {
      Navigator.of(context, rootNavigator: true).popUntil((route) => route.isFirst);
      setState(() { _unlocked = false; _controller = null; });
    }
    widget.bridge.lockSession().catchError((Object _) {});
  }
  void _viewerOpened() {
    _viewerOpen = true;
    _idleTimer?.cancel();
    _idleTimer = null;
  }
  void _viewerClosed(bool background) {
    _viewerOpen = false;
    if (background) {
      _lockNow();
    } else {
      _armIdleTimer();
    }
  }
  Future<void> _load() async {
    try {
      GuardPhase phase;
      try {
        phase = await widget.bridge.phase();
      } catch (_) {
        // Keychain/guard 状态读取失败时，不直接阻止解锁；回退到沙盒状态。
        phase = GuardPhase.normal;
      }
      final hasVault = phase == GuardPhase.normal ? await _vaultExists() : false;
      final preferences = await VaultPreferencesStore().load();
      if (!mounted) return;
      if (!hasVault) {
        _idleTimer?.cancel();
        _idleTimer = null;
        _unlocked = false;
        _controller = null;
      }
      setState(() {
        _phase = phase;
        _hasVault = hasVault;
        _onboardingCompleted = preferences.onboardingCompleted;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error);
    }
  }
  Future<void> _unlockedNow() async {
    try {
      final loaded = await _data.loadLibrary();
      if (_hasVault == true && loaded == null) {
        if (!mounted) return;
        setState(() => _error = '主库索引缺失或损坏，已停止加载以免空库覆盖。请尝试恢复备份或联系支持。');
        return;
      }
      final vaultId = loaded?.vaultId ?? 'local-preview-vault';
      final controller = LibraryController(
        library: loaded ?? VaultDefaults.emptyLibrary(
          vaultId: vaultId,
          nowMs: DateTime.now().millisecondsSinceEpoch,
        ),
        trash: VaultDefaults.emptyTrash(vaultId: vaultId),
      );
      controller.addListener(() {
        _data.saveLibrary(controller.library).ignore();
      });
      if (loaded == null) _data.saveLibrary(controller.library).ignore();
      if (!mounted) return;
      setState(() { _unlocked = true; _controller = controller; _error = null; });
      _armIdleTimer();
      _backup.onUnlocked();
      _backfillThumbnails(controller);
      widget.onUnlocked?.call();
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error);
    }
  }
  Future<void> _chooseImport(VaultImportSource source) async {
    _importInProgress = true;
    _idleTimer?.cancel();
    _idleTimer = null;
    try {
      await _importer.run(context, _controller!, source: source, isLocked: () => !_unlocked);
    } finally {
      _importInProgress = false;
      _armIdleTimer();
    }
  }
  Future<void> _finishOnboarding() async {
    try {
      final store = VaultPreferencesStore();
      final current = await store.load();
      await store.save(current.copyWith(onboardingCompleted: true));
    } catch (_) {}
    if (mounted) setState(() => _onboardingCompleted = true);
  }
  Future<void> _backfillThumbnails(LibraryController controller) async {
    try {
      final updated = await _blobs.backfillThumbnails();
      if (updated <= 0 || !mounted) return;
      final library = await _data.loadLibrary();
      if (library == null) return;
      final trash = controller.trashReady ? await _data.loadTrash() : null;
      controller.replaceIndexes(library: library, trash: trash ?? controller.trash);
    } catch (_) {}
  }
  Widget _notice(String message, {bool retry = false}) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message, textAlign: TextAlign.center),
              if (retry) ...[
                const SizedBox(height: 16),
                VaultGlassButton(label: '重试', onPressed: _load),
              ],
            ],
          ),
        ),
      ),
    );
  }
  @override
  Widget build(BuildContext context) {
    if (_error != null) return _notice('暂时无法读取安全状态。', retry: true);
    final phase = _phase;
    if (phase == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (phase != GuardPhase.normal) {
      return switch (phase) {
        GuardPhase.recoveryOpen => _notice('紧急恢复模式：仅允许输入恢复密钥。'),
        GuardPhase.pending => _notice('保险库已锁定，等待恢复。'),
        GuardPhase.wiping => _notice('正在擦除。'),
        GuardPhase.wiped => _notice('已清空，可重新创建保险库。'),
        GuardPhase.normal => _notice('正在检查保险库。'),
      };
    }
    if (_unlocked) {
      final controller = _controller!;
      return HomeShell(
        backup: _backup,
        library: LibraryPage(
          controller: controller,
          onImport: _chooseImport,
          onViewerOpened: _viewerOpened,
          onViewerClosed: _viewerClosed,
          bridge: widget.bridge,
        ),
        trash: TrashPage(
          bridge: widget.bridge,
          controller: controller,
          onViewerOpened: _viewerOpened,
          onViewerClosed: _viewerClosed,
        ),
        settings: SettingsPage(bridge: widget.bridge, controller: controller),
      );
    }
    final hasVault = _hasVault;
    if (hasVault == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!hasVault) {
      if (!_onboardingCompleted) return OnboardingPage(onStart: _finishOnboarding);
      return SetupPage(bridge: widget.bridge, onCreated: _load);
    }
    return UnlockPage(
      bridge: widget.bridge,
      onUnlocked: _unlockedNow,
      onForgot: widget.onForgot,
    );
  }
}
