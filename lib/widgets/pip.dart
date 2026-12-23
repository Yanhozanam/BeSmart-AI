import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// Pip states (design.md section 6). `wake` moves, `oops` is still.
enum PipState { idle, thinking, writing, wake, oops }

/// Pip, the BeSmart mascot, drawn with a [CustomPainter].
///
/// Only [PipState.thinking] and [PipState.writing] move. [PipState.idle] is
/// still, so an open empty chat costs no battery. All motion stops when the
/// phone asks to reduce motion (`MediaQuery.disableAnimations`).
class Pip extends StatefulWidget {
  final PipState state;
  final double size;
  final String? semanticsLabel;

  const Pip({
    super.key,
    this.state = PipState.idle,
    this.size = 32,
    this.semanticsLabel,
  });

  @override
  State<Pip> createState() => _PipState();
}

class _PipState extends State<Pip> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(Pip oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final still =
        widget.state == PipState.idle || widget.state == PipState.oops;
    final shouldMove = !still && !reduceMotion;
    if (shouldMove) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final paint = RepaintBoundary(
      child: CustomPaint(
        size: Size.square(widget.size),
        painter: PipPainter(state: widget.state, progress: _controller),
      ),
    );
    final label = widget.semanticsLabel;
    if (label == null) return ExcludeSemantics(child: paint);
    return Semantics(label: label, image: true, child: paint);
  }
}

class PipPainter extends CustomPainter {
  final PipState state;
  final Animation<double> progress;

  PipPainter({required this.state, required this.progress})
      : super(repaint: progress);

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 32; // drawn on a 32 x 32 grid
    final t = progress.value;
    final fill = Paint()..isAntiAlias = true;

    RRect box(double l, double top, double w, double h, double r) =>
        RRect.fromRectAndRadius(
          Rect.fromLTWH(l * u, top * u, w * u, h * u),
          Radius.circular(r * u),
        );

    // Antenna and status bulb. The bulb breathes while thinking.
    fill.color = PipColors.bodyShade;
    canvas.drawRRect(box(15.25, 3, 1.5, 4, 0.75), fill);
    fill.color = state == PipState.idle || state == PipState.oops
        ? PipColors.bulbIdle
        : PipColors.bulbOn;
    final pulse = state == PipState.thinking || state == PipState.wake
        ? math.sin(t * math.pi) * 0.7
        : 0.0;
    canvas.drawCircle(Offset(16 * u, 3 * u), (2 + pulse) * u, fill);

    // Body and belly pocket.
    fill.color = PipColors.body;
    canvas.drawRRect(box(4, 6, 24, 24, 9), fill);
    fill.color = PipColors.bodyShade;
    canvas.drawRRect(box(11, 23, 10, 4, 2), fill);

    // Face plate.
    fill.color = PipColors.face;
    canvas.drawRRect(box(7, 10, 18, 11, 5), fill);

    // Eyes. While writing they look left and right, like reading a line.
    fill.color = PipColors.eye;
    final shift =
        state == PipState.writing ? math.sin(t * 2 * math.pi) * 1.5 : 0.0;
    if (state == PipState.oops) {
      // Flat, closed eyes.
      canvas.drawRRect(box(10.8, 15, 3.4, 1.2, 0.6), fill);
      canvas.drawRRect(box(17.8, 15, 3.4, 1.2, 0.6), fill);
    } else {
      canvas.drawCircle(Offset((12.5 + shift) * u, 15.5 * u), 1.7 * u, fill);
      canvas.drawCircle(Offset((19.5 + shift) * u, 15.5 * u), 1.7 * u, fill);
    }
  }

  @override
  bool shouldRepaint(PipPainter oldDelegate) => oldDelegate.state != state;
}
