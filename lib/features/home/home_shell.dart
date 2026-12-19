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

class _HomeShellState extends State<HomeShell> with SingleTickerProviderStateMixin {
  int _index = 0;
  final List<bool> _visited = [true, false, false];
  final Set<String> _notified = {};
  late final AnimationController _tabPosition = AnimationController.unbounded(vsync: this, value: 0);

  static final SpringDescription _tabSpring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 360),
    bounce: 0.12,
  );

  @override
  void initState() {
    super.initState();
    widget.backup?.addListener(_onBackup);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onBackup());
  }

  @override
  void dispose() {
    widget.backup?.removeListener(_onBackup);
    _tabPosition.dispose();
    super.dispose();
  }

  void _selectTab(int index) {
    if (_index == index) return;
    HapticFeedback.selectionClick();
    setState(() {
      _index = index;
      _visited[index] = true;
    });
    _tabPosition.animateWith(SpringSimulation(
      _tabSpring,
      _tabPosition.value,
      index.toDouble(),
      0.0,
      tolerance: const Tolerance(distance: 0.0005, velocity: 0.0005),
      snapToEnd: true,
    ));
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
        minimum: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: VaultGlassSurface(
          kind: 'capsule',
          padding: const EdgeInsets.all(4),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final tabWidth = constraints.maxWidth / 3;
              return SizedBox(
                height: 56,
                child: Stack(children: [
                  AnimatedBuilder(
                    animation: _tabPosition,
                    builder: (context, _) {
                      final position = _tabPosition.value.clamp(0.0, 2.0);
                      return Positioned(
                        left: tabWidth * position + 2,
                        top: 2,
                        bottom: 2,
                        width: tabWidth - 4,
                        child: IgnorePointer(
                          child: VaultGlassSurface(
                            kind: 'capsule',
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: scheme.primary.withAlpha(18),
                                borderRadius: BorderRadius.circular(26),
                              ),
                              child: const SizedBox.expand(),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  Row(children: [
                    _tabItem(0, Icons.photo_library_outlined, Icons.photo_library_rounded, '库'),
                    _tabItem(1, Icons.delete_outline_rounded, Icons.delete_rounded, '回收站'),
                    _tabItem(2, Icons.settings_outlined, Icons.settings_rounded, '设置'),
                  ]),
                ]),
              );
            },
          ),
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
      onTap: () => _selectTab(index),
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
  late final AnimationController _press = AnimationController.unbounded(vsync: this, value: 1);

  static final SpringDescription _spring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 320),
    bounce: 0.16,
  );

  @override
  void initState() {
    super.initState();
    _press.value = 1;
  }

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
    _press.dispose();
    super.dispose();
  }

  void _down() => _press.value = 0.94;
  void _up() {
    _press.animateWith(SpringSimulation(
      _spring,
      _press.value,
      1.0,
      0.0,
      tolerance: const Tolerance(distance: 0.0005, velocity: 0.0005),
      snapToEnd: true,
    ));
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
          onTapDown: (_) => _down(),
          onTapUp: (_) => _up(),
          onTapCancel: _up,
          child: AnimatedBuilder(
            animation: _press,
            builder: (context, child) => Transform.scale(scale: _press.value, child: child),
            child: AnimatedBuilder(
              animation: _selection,
              builder: (context, _) {
                final t = _selection.value.clamp(0.0, 1.0);
                final color = Color.lerp(scheme.onSurfaceVariant, scheme.primary, t)!;
                return Container(
                  padding: const EdgeInsets.symmetric(vertical: 5),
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
      ),
    );
  }
}
