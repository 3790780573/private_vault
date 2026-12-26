import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// An iOS-style right-to-left page push with an interactive back swipe.
///
/// The route animation is driven by the same duration/bounce spring model
/// SwiftUI uses; the Cupertino back-gesture detector remains intact.
class VaultSpringPageRoute<T> extends CupertinoPageRoute<T> {
  VaultSpringPageRoute({
    required super.builder,
    super.settings,
    super.fullscreenDialog,
  });

  @override
  bool get opaque => true;

  static final SpringDescription _spring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 460),
    bounce: 0.0,
  );

  @override
  Simulation createSimulation({required bool forward}) {
    final controller = this.controller;
    return SpringSimulation(
      _spring,
      controller?.value ?? (forward ? 0.0 : 1.0),
      forward ? 1.0 : 0.0,
      controller?.velocity ?? 0.0,
      tolerance: const Tolerance(distance: 0.0005, velocity: 0.0005),
      snapToEnd: true,
    );
  }
}

/// A glass-shell dialog hosted by Material's reliable modal route.
Future<T?> showVaultDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  return showDialog<T>(
    context: context,
    builder: builder,
    barrierDismissible: barrierDismissible,
    barrierColor: const Color(0x80000000),
  );
}

/// A bottom-anchored glass menu using the Material modal sheet route.
Future<T?> showVaultMenu<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) async {
  final result = await showModalBottomSheet<T>(
    context: context,
    builder: builder,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x99000000),
    elevation: 0,
    isScrollControlled: true,
    useRootNavigator: true,
  );
  // Navigator.pop completes its future as soon as the pop starts. Let the
  // closing route finish before the next dialog or UIKit picker is shown.
  await Future<void>.delayed(const Duration(milliseconds: 500));
  return result;
}
