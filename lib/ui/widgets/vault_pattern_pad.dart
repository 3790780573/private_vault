import 'package:flutter/material.dart';
import 'vault_glass_surface.dart';

class VaultPatternPad extends StatefulWidget {
  const VaultPatternPad({super.key, required this.onCompleted, this.enabled = true});

  final ValueChanged<String> onCompleted;
  final bool enabled;

  @override
  State<VaultPatternPad> createState() => _VaultPatternPadState();
}

class _VaultPatternPadState extends State<VaultPatternPad> {
  final List<int> _selected = [];
  bool _finished = false;

  int _indexAt(Offset position, double cell) {
    final column = (position.dx / cell).floor().clamp(0, 2).toInt();
    final row = (position.dy / cell).floor().clamp(0, 2).toInt();
    return row * 3 + column;
  }

  void _begin(Offset position, double cell) {
    if (!widget.enabled) return;
    setState(() {
      _selected.clear();
      _finished = false;
      _selected.add(_indexAt(position, cell));
    });
  }

  void _move(Offset position, double cell) {
    if (!widget.enabled || _finished) return;
    final index = _indexAt(position, cell);
    if (!_selected.contains(index)) setState(() => _selected.add(index));
  }

  void _end() {
    if (!widget.enabled || _finished) return;
    if (_selected.length >= 4) {
      _finished = true;
      widget.onCompleted(_selected.join('-'));
    } else {
      setState(_selected.clear);
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return AspectRatio(
      aspectRatio: 1,
      child: LayoutBuilder(builder: (context, constraints) {
        final cell = constraints.maxWidth / 3;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanDown: (details) => _begin(details.localPosition, cell),
          onPanUpdate: (details) => _move(details.localPosition, cell),
          onPanEnd: (_) => _end(),
          onPanCancel: _end,
          child: Stack(children: [
            for (var index = 0; index < 9; index++)
              Positioned(
                left: (index % 3) * cell,
                top: (index ~/ 3) * cell,
                width: cell,
                height: cell,
                child: Center(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 1, end: _selected.contains(index) ? 1.16 : 1),
                    duration: const Duration(milliseconds: 320),
                    curve: Curves.elasticOut,
                    builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
                    child: Stack(alignment: Alignment.center, children: [
                      SizedBox(
                        width: cell * 0.56,
                        height: cell * 0.56,
                        child: VaultGlassSurface(
                          kind: 'circle',
                          padding: const EdgeInsets.all(2),
                          child: const SizedBox.expand(),
                        ),
                      ),
                      if (_selected.contains(index))
                        Container(
                          width: cell * 0.26,
                          height: cell * 0.26,
                          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                        ),
                    ]),
                  ),
                ),
              ),
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(painter: _PatternPainter(List<int>.of(_selected), color, cell)),
              ),
            ),
          ]),
        );
      }),
    );
  }
}

class _PatternPainter extends CustomPainter {
  _PatternPainter(this.selected, this.color, this.cell);

  final List<int> selected;
  final Color color;
  final double cell;

  @override
  void paint(Canvas canvas, Size size) {
    if (selected.isEmpty) return;
    final points = [
      for (final index in selected)
        Offset((index % 3 + 0.5) * cell, (index ~/ 3 + 0.5) * cell),
    ];
    final line = Paint()
      ..color = color.withAlpha(170)
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    for (var index = 1; index < points.length; index++) {
      canvas.drawLine(points[index - 1], points[index], line);
    }
  }

  @override
  bool shouldRepaint(covariant _PatternPainter oldDelegate) =>
      oldDelegate.selected != selected || oldDelegate.color != color || oldDelegate.cell != cell;
}
