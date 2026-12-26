import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'vault_glass_surface.dart';

class VaultSecondaryPage extends StatelessWidget {
  const VaultSecondaryPage({super.key, required this.title, required this.child});

  final String title;
  final Widget child;

  Widget _roundButton(BuildContext context, IconData icon, String tooltip, VoidCallback onTap) {
    return _QPressCircle(
      icon: icon,
      tooltip: tooltip,
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.background,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
            child: Row(children: [
              _roundButton(context, Icons.chevron_left_rounded, '返回', () => Navigator.of(context).maybePop()),
              Expanded(
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 44),
            ]),
          ),
          Expanded(child: child),
        ]),
      ),
    );
  }
}

class _QPressCircle extends StatefulWidget {
  const _QPressCircle({required this.icon, required this.tooltip, required this.onTap});

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_QPressCircle> createState() => _QPressCircleState();
}

class _QPressCircleState extends State<_QPressCircle> with SingleTickerProviderStateMixin {
  late final AnimationController _scale = AnimationController.unbounded(vsync: this, value: 1);
  static final SpringDescription _spring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 220),
    bounce: 0.18,
  );

  @override
  void dispose() {
    _scale.dispose();
    super.dispose();
  }

  void _down() => _scale.value = 0.92;
  void _up() {
    _scale.animateWith(SpringSimulation(
      _spring,
      _scale.value,
      1.0,
      0.0,
      tolerance: const Tolerance(distance: 0.0005, velocity: 0.0005),
      snapToEnd: true,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _scale,
      builder: (context, child) => Transform.scale(scale: _scale.value, child: child),
      child: VaultGlassSurface(
        kind: 'circle',
        child: SizedBox(
          width: 44,
          height: 44,
          child: Listener(
            onPointerDown: (_) => _down(),
            onPointerUp: (_) => _up(),
            onPointerCancel: (_) => _up(),
            child: IconButton(
              tooltip: widget.tooltip,
              padding: EdgeInsets.zero,
              onPressed: widget.onTap,
              icon: Icon(widget.icon, size: 22),
            ),
          ),
        ),
      ),
    );
  }
}

class VaultChoiceOption<T> {
  const VaultChoiceOption({required this.value, required this.label, this.subtitle});
  final T value;
  final String label;
  final String? subtitle;
}

class VaultChoicePage<T> extends StatelessWidget {
  const VaultChoicePage({super.key, required this.title, required this.current, required this.options});

  final String title;
  final T current;
  final List<VaultChoiceOption<T>> options;

  @override
  Widget build(BuildContext context) {
    return VaultSecondaryPage(
      title: title,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        children: [
          VaultGlassSurface(
            kind: 'card',
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(children: [
              for (final option in options)
                ListTile(
                  title: Text(option.label),
                  subtitle: option.subtitle == null ? null : Text(option.subtitle!),
                  trailing: option.value == current ? Icon(Icons.check_rounded, color: Theme.of(context).colorScheme.primary) : null,
                  onTap: () => Navigator.of(context).pop(option.value),
                ),
            ]),
          ),
        ],
      ),
    );
  }
}
