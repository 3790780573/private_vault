import 'package:flutter/material.dart';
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

class VaultGlassButton extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final button = FilledButton(
      onPressed: onPressed,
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
        mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null) Icon(icon, size: 20),
          if (icon != null) const SizedBox(width: 8),
          Flexible(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis)),
        ],
      ),
    );
    final glass = VaultGlassSurface(kind: 'capsule', alignment: Alignment.center, child: button);
    return expanded ? SizedBox(width: double.infinity, child: glass) : glass;
  }
}
