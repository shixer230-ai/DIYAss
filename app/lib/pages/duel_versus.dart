import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 交锋的时钟与每对长条共用，重播和跳过时始终指向同一帧
class DuelVersus extends StatelessWidget {
  const DuelVersus({
    super.key,
    required this.left,
    required this.right,
    required this.animation,
    required this.rounds,
  });

  final Color left, right;
  final Animation<double> animation;
  final int rounds;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final width = (MediaQuery.sizeOf(context).width - 326).clamp(54.0, 70.0);
    return Semantics(
      label: '对战',
      child: RepaintBoundary(
        child: CustomPaint(
          key: const ValueKey('duel-vs'),
          size: Size(width, math.max(58.0, width)),
          painter: _VersusPainter(
            left: left,
            right: right,
            ink: scheme.onSurface,
            paper: scheme.surface,
            animation: reduced ? null : animation,
            rounds: rounds,
          ),
        ),
      ),
    );
  }
}

class _VersusPainter extends CustomPainter {
  _VersusPainter({
    required this.left,
    required this.right,
    required this.ink,
    required this.paper,
    required this.animation,
    required this.rounds,
  }) : super(repaint: animation);

  final Color left, right, ink, paper;
  final Animation<double>? animation;
  final int rounds;

  // 斜切字形共用一道负形闪电，避免系统字体替换改变字距
  static final _v = Path()
    ..moveTo(8, 25)
    ..lineTo(24, 25)
    ..lineTo(27.5, 48)
    ..lineTo(41, 25)
    ..lineTo(56, 25)
    ..lineTo(32, 65)
    ..lineTo(17, 65)
    ..close();
  static final _s = Path()
    ..moveTo(94, 25)
    ..lineTo(87.5, 36)
    ..lineTo(66, 36)
    ..lineTo(63.5, 40)
    ..lineTo(81, 40)
    ..lineTo(86, 46)
    ..lineTo(77, 61)
    ..lineTo(70, 65)
    ..lineTo(38, 65)
    ..lineTo(44.5, 54)
    ..lineTo(66.5, 54)
    ..lineTo(69, 50)
    ..lineTo(52, 50)
    ..lineTo(48, 45)
    ..lineTo(57.5, 29)
    ..lineTo(65, 25)
    ..close();
  static final _cut = Path()
    ..moveTo(41, 20)
    ..lineTo(74, 7)
    ..lineTo(58, 22)
    ..lineTo(66, 18)
    ..lineTo(49, 34)
    ..lineTo(54, 21)
    ..close();
  static final _gleam = Path()
    ..moveTo(0, -14)
    ..quadraticBezierTo(1.4, -1.3, 10, 0)
    ..quadraticBezierTo(1.4, 1.3, 0, 14)
    ..quadraticBezierTo(-1.4, 1.3, -10, 0)
    ..quadraticBezierTo(-1.4, -1.3, 0, -14)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    final t = (animation?.value ?? 0) * rounds;
    final phase = t % 1;
    final pull = math.sin(math.pi * (phase / .42).clamp(0.0, 1.0));
    final impact = ((phase - .39) / .56).clamp(0.0, 1.0);
    final burst = math.sin(math.pi * math.sqrt(impact));
    final scale = size.width / 100 * (1 + .075 * burst - .09 * pull);
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    canvas.rotate(-.10 + .06 * pull - .035 * burst);
    canvas.translate(-50, -45);

    final paint = Paint();
    final light = paper.computeLuminance() > .5 ? paper : ink;
    for (final start in [true, false]) {
      final color = start ? left : right;
      canvas.save();
      if (!start) {
        canvas.translate(100, 90);
        canvas.rotate(math.pi);
      }
      canvas.translate(0, -3 * burst + pull * 4);
      canvas.drawPath(_cut, paint..color = color.withValues(alpha: .8));
      canvas.drawLine(
        const Offset(29, 21),
        Offset(53 + 10 * burst, 15 - 5 * burst),
        paint
          ..strokeWidth = 1.8
          ..color = color.withValues(alpha: .65),
      );
      canvas.restore();
    }

    void letter(Path path, Color color, double dir) {
      canvas.save();
      canvas.translate(dir * (7.5 * pull - burst), -dir * 2.5 * pull);
      canvas.drawPath(
        path.shift(const Offset(0, 3)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.8
          ..strokeJoin = StrokeJoin.round
          ..color = color.withValues(alpha: .32),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2
          ..strokeJoin = StrokeJoin.round
          ..color = paper,
      );
      final face = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color.lerp(color, light, .22 + .22 * burst)!,
          color,
          Color.lerp(color, ink, .29)!,
        ],
        stops: const [0, .48, 1],
      );
      canvas.drawPath(
        path,
        Paint()..shader = face.createShader(path.getBounds()),
      );
      if (burst > 0) {
        canvas.clipPath(path);
        final x = 50 + dir * (impact * 74 - 6);
        canvas.drawLine(
          Offset(x - 15, 68),
          Offset(x + 14, 19),
          Paint()
            ..strokeWidth = 8
            ..color = light.withValues(alpha: burst * .64),
        );
      }
      canvas.restore();
    }

    letter(_v, left, -1);
    letter(_s, right, 1);
    if (burst > 0) {
      canvas.translate(46, 45);
      canvas.scale(burst);
      canvas.rotate(impact * .62);
      canvas.drawPath(_gleam, Paint()..color = light);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_VersusPainter old) =>
      old.left != left ||
      old.right != right ||
      old.paper != paper ||
      old.ink != ink ||
      old.rounds != rounds ||
      old.animation != animation;
}
