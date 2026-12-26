import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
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

/// Native iOS 26 Liquid Glass switch, with a Cupertino fallback elsewhere.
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

class _VaultGlassSwitchState extends State<VaultGlassSwitch> {
  MethodChannel? _channel;

  void _onCreated(int viewId) {
    final channel = MethodChannel('private_vault/glass_switch/$viewId');
    channel.setMethodCallHandler((call) async {
      if (call.method != 'changed') return;
      final value = call.arguments;
      if (value is bool) widget.onChanged?.call(value);
    });
    _channel = channel;
  }

  @override
  void didUpdateWidget(covariant VaultGlassSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && _channel != null) {
      _channel!.invokeMethod('setValue', widget.value);
    }
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!Platform.isIOS) {
      return Semantics(
        label: widget.label,
        child: CupertinoSwitch(value: widget.value, onChanged: widget.onChanged),
      );
    }
    return Semantics(
      label: widget.label,
      child: SizedBox(
        width: 51,
        height: 31,
        child: UiKitView(
          viewType: 'private_vault/glass_switch',
          creationParams: <String, Object?>{'value': widget.value},
          creationParamsCodec: const StandardMessageCodec(),
          onPlatformViewCreated: _onCreated,
        ),
      ),
    );
  }
}

/// Native iOS segmented control inside the existing glass capsule.
class VaultGlassSegment extends StatefulWidget {
  const VaultGlassSegment({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onChanged,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onChanged;

  @override
  State<VaultGlassSegment> createState() => _VaultGlassSegmentState();
}

/// Native blur strip above the bottom tab bar.
class VaultTabBlur extends StatelessWidget {
  const VaultTabBlur({super.key, this.height = 6});

  final double height;

  @override
  Widget build(BuildContext context) {
    if (!Platform.isIOS) {
      return const SizedBox.shrink();
    }
    return SizedBox(
      height: height,
      width: double.infinity,
      child: const UiKitView(
        viewType: 'private_vault/tab_blur',
      ),
    );
  }
}

/// Native UITabBar (Liquid Glass on iOS 26) with selection callbacks.
class VaultTabBar extends StatefulWidget {
  const VaultTabBar({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onSelected,
  });

  final List<({String title, String symbol, String selectedSymbol})> tabs;
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  State<VaultTabBar> createState() => _VaultTabBarState();
}

class _VaultTabBarState extends State<VaultTabBar> {
  MethodChannel? _channel;

  void _onCreated(int viewId) {
    final channel = MethodChannel('private_vault/tab_bar/$viewId');
    channel.setMethodCallHandler((call) async {
      if (call.method != 'changed') return;
      final index = call.arguments;
      if (index is int) widget.onSelected(index);
    });
    _channel = channel;
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!Platform.isIOS) {
      return BottomNavigationBar(
        currentIndex: widget.selected,
        onTap: widget.onSelected,
        items: [
          for (final tab in widget.tabs)
            BottomNavigationBarItem(
              label: tab.title,
              icon: const Icon(Icons.circle_outlined),
            ),
        ],
      );
    }
    return SizedBox(
      height: 56,
      width: double.infinity,
      child: UiKitView(
        viewType: 'private_vault/tab_bar',
        creationParams: <String, Object?>{
          'tabs': [
            for (final tab in widget.tabs)
              {
                'title': tab.title,
                'symbol': tab.symbol,
                'selectedSymbol': tab.selectedSymbol,
              },
          ],
          'selected': widget.selected,
        },
        creationParamsCodec: const StandardMessageCodec(),
        onPlatformViewCreated: _onCreated,
      ),
    );
  }
}

class _VaultGlassSegmentState extends State<VaultGlassSegment> {
  MethodChannel? _channel;

  void _onCreated(int viewId) {
    final channel = MethodChannel('private_vault/glass_segment/$viewId');
    channel.setMethodCallHandler((call) async {
      if (call.method != 'changed') return;
      final index = call.arguments;
      if (index is int) widget.onChanged(index);
    });
    _channel = channel;
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!Platform.isIOS) {
      return CupertinoSlidingSegmentedControl<int>(
        groupValue: widget.selectedIndex,
        onValueChanged: (value) {
          if (value != null) widget.onChanged(value);
        },
        children: {
          for (var i = 0; i < widget.labels.length; i++)
            i: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Text(widget.labels[i]),
            ),
        },
      );
    }
    return SizedBox(
      height: 34,
      width: double.infinity,
      child: UiKitView(
        key: ValueKey('glass-segment-${widget.selectedIndex}'),
        viewType: 'private_vault/glass_segment',
        creationParams: <String, Object?>{
          'labels': widget.labels,
          'selected': widget.selectedIndex,
        },
        creationParamsCodec: const StandardMessageCodec(),
        onPlatformViewCreated: _onCreated,
      ),
    );
  }
}

/// Spring press feedback wrapper for controls that sit on native glass.
class VaultPressScale extends StatefulWidget {
  const VaultPressScale({super.key, required this.child, this.scale = 0.985});

  final Widget child;
  final double scale;

  @override
  State<VaultPressScale> createState() => _VaultPressScaleState();
}

class _VaultPressScaleState extends State<VaultPressScale> with SingleTickerProviderStateMixin {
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

  void _down() => _scale.value = widget.scale;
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
    return Listener(
      onPointerDown: (_) => _down(),
      onPointerUp: (_) => _up(),
      onPointerCancel: (_) => _up(),
      child: AnimatedBuilder(
        animation: _scale,
        builder: (context, child) => Transform.scale(scale: _scale.value, child: child),
        child: widget.child,
      ),
    );
  }
}
