import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'vault_glass_surface.dart';

class VaultPinDots extends StatelessWidget {
  const VaultPinDots({
    super.key,
    required this.length,
    this.total = 6,
    this.error = false,
  });

  final int length;
  final int total;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final emptyBorder = error ? scheme.error : scheme.onSurface.withAlpha(100);
    return Semantics(
      label: '已输入 $length 位，共 $total 位',
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < total; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              width: 13,
              height: 13,
              margin: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: i < length ? (error ? scheme.error : scheme.primary) : Colors.transparent,
                border: Border.all(color: i < length ? Colors.transparent : emptyBorder, width: 1.5),
              ),
            ),
        ],
      ),
    );
  }
}

class VaultNumericPad extends StatelessWidget {
  const VaultNumericPad({
    super.key,
    required this.onDigit,
    required this.onBackspace,
    this.enabled = true,
  });

  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;
  final bool enabled;

  static const _keys = [
    '1', '2', '3', '4', '5', '6', '7', '8', '9', '', '0', 'backspace',
  ];

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 296),
        child: GridView.builder(
          padding: EdgeInsets.zero,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _keys.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            childAspectRatio: 1,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
          ),
          itemBuilder: (context, index) {
            final key = _keys[index];
            if (key.isEmpty) return const SizedBox.shrink();
            if (key == 'backspace') {
              return _PadButton(
                semanticsLabel: '删除一位',
                enabled: enabled,
                icon: Icons.backspace_outlined,
                onTap: onBackspace,
              );
            }
            return _PadButton(
              semanticsLabel: key,
              enabled: enabled,
              label: key,
              onTap: () => onDigit(key),
            );
          },
        ),
      ),
    );
  }
}

class _PadButton extends StatefulWidget {
  const _PadButton({
    required this.semanticsLabel,
    required this.enabled,
    required this.onTap,
    this.label,
    this.icon,
  });

  final String semanticsLabel;
  final bool enabled;
  final VoidCallback onTap;
  final String? label;
  final IconData? icon;

  @override
  State<_PadButton> createState() => _PadButtonState();
}

class _PadButtonState extends State<_PadButton> with SingleTickerProviderStateMixin {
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

  void _down() => _scale.value = 0.94;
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: widget.semanticsLabel,
      child: AnimatedBuilder(
        animation: _scale,
        builder: (context, child) => Transform.scale(scale: _scale.value, child: child),
        child: Opacity(
          opacity: widget.enabled ? 1 : 0.4,
          child: Listener(
            onPointerDown: widget.enabled ? (_) => _down() : null,
            onPointerUp: widget.enabled ? (_) => _up() : null,
            onPointerCancel: widget.enabled ? (_) => _up() : null,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const Positioned.fill(
                  child: VaultGlassSurface(kind: 'circle', child: SizedBox.expand()),
                ),
                Material(
                  color: Colors.transparent,
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: widget.enabled
                        ? () {
                            HapticFeedback.selectionClick();
                            widget.onTap();
                          }
                        : null,
                    child: Center(
                      child: widget.icon != null
                          ? Icon(widget.icon, size: 25, color: scheme.onSurface)
                          : Text(
                              widget.label!,
                              style: theme.textTheme.headlineSmall?.copyWith(
                                color: scheme.onSurface,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
