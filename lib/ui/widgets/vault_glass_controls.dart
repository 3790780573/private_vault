import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'vault_glass_surface.dart';

class VaultGlassDialog extends StatelessWidget {
  const VaultGlassDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
  });

  final Widget title;
  final Widget content;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: VaultGlassSurface(
        kind: 'card',
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 14),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              title,
              const SizedBox(height: 14),
              content,
              const SizedBox(height: 12),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: 8,
                overflowAlignment: OverflowBarAlignment.end,
                children: actions,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class VaultGlassButton extends StatefulWidget {
  const VaultGlassButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.expanded = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool expanded;

  @override
  State<VaultGlassButton> createState() => _VaultGlassButtonState();
}

class _VaultGlassButtonState extends State<VaultGlassButton> with SingleTickerProviderStateMixin {
  late final AnimationController _scale = AnimationController.unbounded(vsync: this, value: 1);

  static final SpringDescription _spring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 340),
    bounce: 0.20,
  );

  @override
  void dispose() {
    _scale.dispose();
    super.dispose();
  }

  void _down() {
    _scale.animateTo(0.96, duration: const Duration(milliseconds: 90), curve: Curves.easeOutCubic);
  }

  void _release() {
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
    final scheme = Theme.of(context).colorScheme;
    final button = FilledButton(
      onPressed: widget.onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: Colors.transparent,
        disabledBackgroundColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        disabledForegroundColor: scheme.onSurface.withAlpha(120),
        elevation: 0,
        shadowColor: Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        shape: const StadiumBorder(),
        side: BorderSide.none,
      ),
      child: Row(
        mainAxisSize: widget.expanded ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (widget.icon != null) Icon(widget.icon, size: 20),
          if (widget.icon != null) const SizedBox(width: 8),
          Flexible(child: Text(widget.label, maxLines: 2, overflow: TextOverflow.ellipsis)),
        ],
      ),
    );
    final glass = VaultGlassSurface(kind: 'capsule', alignment: Alignment.center, child: button);
    final pressable = Listener(
      onPointerDown: widget.onPressed == null ? null : (_) => _down(),
      onPointerUp: widget.onPressed == null ? null : (_) => _release(),
      onPointerCancel: widget.onPressed == null ? null : (_) => _release(),
      child: AnimatedBuilder(
        animation: _scale,
        child: glass,
        builder: (context, child) => Transform.scale(scale: _scale.value, child: child),
      ),
    );
    return widget.expanded ? SizedBox(width: double.infinity, child: pressable) : pressable;
  }
}

/// A glass-track switch with a spring-driven thumb. The track is a native
/// SwiftUI `glassEffect` PlatformView, never a Flutter blur.
class VaultGlassSwitch extends StatefulWidget {
  const VaultGlassSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.label,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? label;

  @override
  State<VaultGlassSwitch> createState() => _VaultGlassSwitchState();
}

class _VaultGlassSwitchState extends State<VaultGlassSwitch> with SingleTickerProviderStateMixin {
  late final AnimationController _thumb = AnimationController.unbounded(
    vsync: this,
    value: widget.value ? 1 : 0,
  );

  static final SpringDescription _spring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 320),
    bounce: 0.18,
  );

  @override
  void didUpdateWidget(covariant VaultGlassSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value == widget.value) return;
    _thumb.animateWith(SpringSimulation(
      _spring,
      _thumb.value,
      widget.value ? 1.0 : 0.0,
      0.0,
      tolerance: const Tolerance(distance: 0.0005, velocity: 0.0005),
      snapToEnd: true,
    ));
  }

  @override
  void dispose() {
    _thumb.dispose();
    super.dispose();
  }

  void _toggle() {
    final onChanged = widget.onChanged;
    if (onChanged != null) onChanged(!widget.value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChanged != null;
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: widget.label,
      button: true,
      enabled: enabled,
      toggled: widget.value,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? _toggle : null,
        child: Opacity(
          opacity: enabled ? 1 : 0.45,
          child: SizedBox(
            width: 58,
            height: 34,
            child: VaultGlassSurface(
              kind: 'capsule',
              child: AnimatedBuilder(
                animation: _thumb,
                builder: (context, _) {
                  final t = _thumb.value.clamp(0.0, 1.0);
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      Positioned.fill(
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Color.lerp(Colors.transparent, scheme.onSurface.withAlpha(28), t),
                              borderRadius: BorderRadius.circular(17),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 4 + 24 * t,
                        child: Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white,
                            boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 5, offset: Offset(0, 1))],
                          ),
                          child: t > 0.5 ? const Icon(Icons.check_rounded, size: 16, color: Color(0xFF1C1C1E)) : null,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
