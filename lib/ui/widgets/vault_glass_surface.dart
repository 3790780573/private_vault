import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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

  static const String viewType = 'private_vault/liquid_glass';

  @override
  Widget build(BuildContext context) {
    final content = Padding(padding: padding, child: child);
    if (!Platform.isIOS) return content;
    return Stack(
      alignment: alignment,
      children: [
        Positioned.fill(
          child: UiKitView(
            viewType: viewType,
            creationParams: {'kind': kind},
            creationParamsCodec: const StandardMessageCodec(),
            gestureRecognizers: const {},
          ),
        ),
        content,
      ],
    );
  }
}
