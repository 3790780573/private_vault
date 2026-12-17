import 'package:flutter/material.dart';
import '../backup/vault_backup_controller.dart';
import '../../ui/widgets/vault_glass_surface.dart';
import '../../ui/widgets/vault_glass_controls.dart';
import '../../ui/widgets/vault_motion.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.library,
    required this.trash,
    required this.settings,
    this.backup,
  });

  final Widget library;
  final Widget trash;
  final Widget settings;
  final VaultBackupController? backup;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  final Set<String> _notified = {};

  @override
  void initState() {
    super.initState();
    widget.backup?.addListener(_onBackup);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onBackup());
  }

  @override
  void dispose() {
    widget.backup?.removeListener(_onBackup);
    super.dispose();
  }

  void _onBackup() {
    final backup = widget.backup;
    final latest = backup?.latest;
    if (!mounted || backup == null || latest == null || backup.busy || !_notified.add(latest.path)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await showVaultDialog<void>(
        context: context,
        builder: (dialogContext) => VaultGlassDialog(
          title: Text('请导出加密备份', style: Theme.of(dialogContext).textTheme.titleLarge),
          content: const Text('签名即将到期，已在应用沙盒生成加密备份。请前往“设置 → 导出加密备份”，用系统选择器保存到安全位置。只放在沙盒仍可能随应用一起丢失。'),
          actions: [
            VaultGlassButton(
              onPressed: () => Navigator.pop(dialogContext),
              label: '知道了',
            ),
          ],
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [widget.library, widget.trash, widget.settings],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: VaultGlassSurface(
          kind: 'capsule',
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          child: Row(children: [
            _tabItem(0, Icons.photo_library_outlined, Icons.photo_library_rounded, '库'),
            _tabItem(1, Icons.delete_outline_rounded, Icons.delete_rounded, '回收站'),
            _tabItem(2, Icons.settings_outlined, Icons.settings_rounded, '设置'),
          ]),
        ),
      ),
    );
  }

  Widget _tabItem(int index, IconData icon, IconData selectedIcon, String label) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _index == index;
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _index = index),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutBack,
            padding: const EdgeInsets.symmetric(vertical: 7),
            decoration: BoxDecoration(
              color: selected ? scheme.primary.withAlpha(28) : Colors.transparent,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(selected ? selectedIcon : icon, size: 23, color: selected ? scheme.primary : scheme.onSurfaceVariant),
              const SizedBox(height: 2),
              Text(label, style: TextStyle(fontSize: 11, fontWeight: selected ? FontWeight.w600 : FontWeight.w400, color: selected ? scheme.primary : scheme.onSurfaceVariant)),
            ]),
          ),
        ),
      ),
    );
  }
}
