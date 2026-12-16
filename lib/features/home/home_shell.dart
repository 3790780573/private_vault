import 'package:flutter/material.dart';
import '../backup/vault_backup_controller.dart';
import '../../ui/widgets/vault_glass_surface.dart';
import '../../ui/widgets/vault_glass_controls.dart';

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
      await showDialog<void>(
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
      bottomNavigationBar: VaultGlassSurface(
        kind: 'capsule',
        child: NavigationBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          selectedIndex: _index,
          onDestinationSelected: (value) => setState(() => _index = value),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.photo_library_outlined),
              selectedIcon: Icon(Icons.photo_library_rounded),
              label: '库',
            ),
            NavigationDestination(
              icon: Icon(Icons.delete_outline_rounded),
              selectedIcon: Icon(Icons.delete_rounded),
              label: '回收站',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings_rounded),
              label: '设置',
            ),
          ],
        ),
      ),
    );
  }
}
