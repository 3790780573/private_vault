import 'dart:io';
import 'package:flutter/material.dart';

class VaultGlassSurface extends StatelessWidget {
  const VaultGlassSurface({
    super.key,
    this.kind = 'capsule',
    this.child = const SizedBox.shrink(),
    this.padding = EdgeInsets.zero,
    this.alignment = Alignment.center,
  });

  final String kind;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final AlignmentGeometry alignment;

  static const String cardViewType = 'private_vault/liquid_glass_card';
  static const String capsuleViewType = 'private_vault/liquid_glass_capsule';
  static const String circleViewType = 'private_vault/liquid_glass_circle';

  String get _viewType => switch (kind) {
    'card' => cardViewType,
    'circle' => circleViewType,
    _ => capsuleViewType,
  };

  @override
  Widget build(BuildContext context) {
    final content = Padding(padding: padding, child: child);
    if (!Platform.isIOS) return content;
    return Stack(
      alignment: alignment,
      children: [
        Positioned.fill(
          child: UiKitView(
            viewType: _viewType,
            gestureRecognizers: const {},
          ),
        ),
        content,
      ],
    );
  }
}
