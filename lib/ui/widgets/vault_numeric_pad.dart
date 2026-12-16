import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'vault_glass_surface.dart';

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
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: _keys.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        childAspectRatio: 1.35,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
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
    );
  }
}

class _PadButton extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      enabled: enabled,
      label: semanticsLabel,
      child: Opacity(
        opacity: enabled ? 1 : 0.4,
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
                onTap: enabled
                    ? () {
                        HapticFeedback.selectionClick();
                        onTap();
                      }
                    : null,
                child: Center(
                  child: icon != null
                      ? Icon(icon, size: 26, color: scheme.onSurface)
                      : Text(
                          label!,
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
    );
  }
}
