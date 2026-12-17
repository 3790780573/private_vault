import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

/// First-launch story: three reference-art pages with a native-style pager.
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, required this.onStart});

  final VoidCallback onStart;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  late final PageController _pages = PageController();
  int _page = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _changed(int page) {
    if (page == _page) return;
    HapticFeedback.selectionClick();
    setState(() => _page = page);
  }

  Widget _art(int index) {
    if (index == 0) {
      return const _ArtCanvas(
        asset: 'assets/onboarding/page_1.jpg',
        canvasHeight: 1343,
        semanticsLabel: '相匣，只属于你的私人空间',
        overlay: Stack(children: [
          Positioned(
            left: 350,
            top: 555,
            width: 128,
            height: 128,
            child: ClipPath(
              clipper: ShapeBorderClipper(
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.all(Radius.circular(29)),
                ),
              ),
              child: Image(image: AssetImage('assets/images/app_icon.png'), fit: BoxFit.cover),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 696,
            child: Text(
              '相匣',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFFF4F6FA),
                fontSize: 44,
                height: 1.1,
                letterSpacing: 6,
                fontWeight: FontWeight.w500,
                shadows: [Shadow(color: Colors.black54, blurRadius: 18)],
              ),
            ),
          ),
        ]),
      );
    }
    if (index == 1) {
      return const _ArtCanvas(
        asset: 'assets/onboarding/page_2.jpg',
        canvasHeight: 1342,
        semanticsLabel: '有些瞬间，只想留给自己。把珍贵的回忆，好好收藏。',
      );
    }
    return const _ArtCanvas(
      asset: 'assets/onboarding/page_3.jpg',
      canvasHeight: 1345,
      semanticsLabel: '你的照片，你做主。安心存放，只为自己而留。',
    );
  }

  @override
  Widget build(BuildContext context) {
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        PageView.builder(
          controller: _pages,
          physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
          itemCount: 3,
          onPageChanged: _changed,
          itemBuilder: (context, index) => _FadingArtPage(
            controller: _pages,
            index: index,
            child: _art(index),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: safeBottom + 18,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < 3; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: _SpringDot(active: i == _page),
                ),
            ],
          ),
        ),
        if (_page == 2)
          Positioned(
            left: 34,
            right: 34,
            bottom: safeBottom + 64,
            child: _StartButton(onPressed: widget.onStart),
          ),
      ]),
    );
  }
}

class _ArtCanvas extends StatelessWidget {
  const _ArtCanvas({required this.asset, required this.canvasHeight, required this.semanticsLabel, this.overlay});

  final String asset;
  final double canvasHeight;
  final String semanticsLabel;
  final Widget? overlay;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: semanticsLabel,
      child: ClipRect(
        child: ExcludeSemantics(
          child: ColoredBox(
            color: Colors.black,
            child: FittedBox(
              fit: BoxFit.cover,
              alignment: Alignment.center,
              child: SizedBox(
                width: 828,
                height: canvasHeight,
                child: Stack(fit: StackFit.expand, children: [
                  Image.asset(
                    asset,
                    fit: BoxFit.fill,
                    filterQuality: FilterQuality.high,
                    gaplessPlayback: true,
                    excludeFromSemantics: true,
                  ),
                  if (overlay != null) overlay!,
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FadingArtPage extends StatelessWidget {
  const _FadingArtPage({required this.controller, required this.index, required this.child});

  final PageController controller;
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      child: child,
      builder: (context, child) {
        var page = index.toDouble();
        if (controller.hasClients && controller.position.haveDimensions) {
          page = controller.page ?? page;
        }
        final opacity = (1.0 - (page - index).abs() * 0.68).clamp(0.28, 1.0);
        return Opacity(opacity: opacity, child: child);
      },
    );
  }
}

class _SpringDot extends StatefulWidget {
  const _SpringDot({required this.active});

  final bool active;

  @override
  State<_SpringDot> createState() => _SpringDotState();
}

class _SpringDotState extends State<_SpringDot> with SingleTickerProviderStateMixin {
  late final AnimationController _animation = AnimationController.unbounded(
    vsync: this,
    value: widget.active ? 1 : 0,
  );

  static final _spring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 280),
    bounce: 0.12,
  );

  @override
  void didUpdateWidget(covariant _SpringDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active == widget.active) return;
    _animation.animateWith(SpringSimulation(
      _spring,
      _animation.value,
      widget.active ? 1 : 0,
      0,
      tolerance: const Tolerance(distance: 0.001, velocity: 0.001),
      snapToEnd: true,
    ));
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, _) {
        final value = _animation.value.clamp(0.0, 1.0);
        return Semantics(
          label: widget.active ? '当前引导页' : '引导页',
          child: Container(
            width: 6 + value * 2,
            height: 6 + value * 2,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Color.lerp(Colors.white.withAlpha(72), Colors.white, value),
            ),
          ),
        );
      },
    );
  }
}

class _StartButton extends StatelessWidget {
  const _StartButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '开始使用',
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: const Size.fromHeight(56),
        borderRadius: BorderRadius.circular(28),
        color: const Color(0xFF0C4A86),
        pressedOpacity: 0.84,
        onPressed: onPressed,
        child: const SizedBox(
          height: 56,
          child: Center(
            child: Text(
              '开始使用',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
                decoration: TextDecoration.none,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
