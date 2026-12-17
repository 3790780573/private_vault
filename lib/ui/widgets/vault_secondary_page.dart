import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'vault_glass_surface.dart';

class VaultSecondaryPage extends StatelessWidget {
  const VaultSecondaryPage({super.key, required this.title, required this.child});

  final String title;
  final Widget child;

  Widget _roundButton(BuildContext context, IconData icon, String tooltip, VoidCallback onTap) {
    return VaultGlassSurface(
      kind: 'circle',
      child: SizedBox(
        width: 44,
        height: 44,
        child: IconButton(
          tooltip: tooltip,
          padding: EdgeInsets.zero,
          onPressed: onTap,
          icon: Icon(icon, size: 22),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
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
              _roundButton(context, Icons.close_rounded, '关闭', () => Navigator.of(context).maybePop()),
            ]),
          ),
          Expanded(child: child),
        ]),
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
            padding: const EdgeInsets.symmetric(vertical: 4),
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
