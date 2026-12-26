import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uikit_liquid_glass/uikit_liquid_glass.dart';
import '../backup/vault_backup_controller.dart';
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
  final List<bool> _visited = [true, false, false];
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

  void _selectTab(int index) {
    if (_index == index) return;
    HapticFeedback.selectionClick();
    setState(() {
      _index = index;
      _visited[index] = true;
    });
  }

  void _onBackup() {
    final backup = widget.backup;
    final latest = backup?.latest;
    if (!mounted || backup == null || backup.busy) return;
    final timeout = backup.reminderDue;
    final damaged = backup.damagedItems;
    final key = timeout ? 'backup-timeout' : latest?.path;
    if (key == null || !_notified.add(key)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await showVaultDialog<void>(
        context: context,
        builder: (dialogContext) => VaultGlassDialog(
          title: Text('请导出加密备份', style: Theme.of(dialogContext).textTheme.titleLarge),
          content: Text('${timeout
              ? '距上次备份已超过 7 天，建议前往“设置 → 导出加密备份”保存到安全位置。'
              : '签名即将到期，已在应用沙盒生成加密备份。请前往“设置 → 导出加密备份”，用系统选择器保存到安全位置。只放在沙盒仍可能随应用一起丢失。'}'
              '${damaged.isEmpty ? '' : '\n已跳过损坏条目：${damaged.join('、')}'}'),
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
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          widget.library,
          _visited[1] ? widget.trash : const SizedBox.shrink(),
          _visited[2] ? widget.settings : const SizedBox.shrink(),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(0, 0, 0, 0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const VaultTabBlur(height: 6),
            Transform.translate(
              offset: const Offset(0, 12),
              child: GlassTabBar(
                tabs: const [
                  GlassTab(
                    label: '库',
                    symbol: 'square.grid.2x2',
                    selectedSymbol: 'square.grid.2x2.fill',
                    icon: Icons.photo_library_outlined,
                    selectedIcon: Icons.photo_library_rounded,
                  ),
                  GlassTab(
                    label: '回收站',
                    symbol: 'trash',
                    selectedSymbol: 'trash.fill',
                    icon: Icons.delete_outline_rounded,
                    selectedIcon: Icons.delete_rounded,
                  ),
                  GlassTab(
                    label: '设置',
                    symbol: 'gearshape',
                    selectedSymbol: 'gearshape.fill',
                    icon: Icons.settings_outlined,
                    selectedIcon: Icons.settings_rounded,
                  ),
                ],
                selected: _index,
                onSelected: _selectTab,
                tint: scheme.primary,
                brightness: Theme.of(context).brightness,
              ),
            ),
          ],
        ),
      ),
    );
  }

}
