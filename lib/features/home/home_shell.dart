import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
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
    return _SpringTabItem(
      icon: icon,
      selectedIcon: selectedIcon,
      label: label,
      selected: _index == index,
      onTap: () {
        if (_index == index) return;
        HapticFeedback.selectionClick();
        setState(() => _index = index);
      },
    );
  }
}

class _SpringTabItem extends StatefulWidget {
  const _SpringTabItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_SpringTabItem> createState() => _SpringTabItemState();
}

class _SpringTabItemState extends State<_SpringTabItem> with SingleTickerProviderStateMixin {
  late final AnimationController _selection = AnimationController.unbounded(
    vsync: this,
    value: widget.selected ? 1 : 0,
  );

  static final SpringDescription _spring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 320),
    bounce: 0.16,
  );

  @override
  void didUpdateWidget(covariant _SpringTabItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected == widget.selected) return;
    _selection.animateWith(SpringSimulation(
      _spring,
      _selection.value,
      widget.selected ? 1.0 : 0.0,
      0.0,
      tolerance: const Tolerance(distance: 0.0005, velocity: 0.0005),
      snapToEnd: true,
    ));
  }

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Semantics(
        button: true,
        selected: widget.selected,
        label: widget.label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedBuilder(
            animation: _selection,
            builder: (context, _) {
              final t = _selection.value.clamp(0.0, 1.0);
              final color = Color.lerp(scheme.onSurfaceVariant, scheme.primary, t)!;
              return Container(
                padding: const EdgeInsets.symmetric(vertical: 7),
                decoration: BoxDecoration(
                  color: Color.lerp(Colors.transparent, scheme.primary.withAlpha(28), t),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Transform.scale(
                    scale: 1.0 + 0.04 * t,
                    child: Icon(t > 0.5 ? widget.selectedIcon : widget.icon, size: 23, color: color),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    widget.label,
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.lerp(FontWeight.w400, FontWeight.w600, t), color: color),
                  ),
                ]),
              );
            },
          ),
        ),
      ),
    );
  }
}
