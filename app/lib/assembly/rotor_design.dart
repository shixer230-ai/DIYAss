import 'dart:math' as math;
import 'dart:ui';

import 'hardware_options.dart';

/// 轮毂在原点，外框及灯环由宿主绘制，叶轮可以独立旋转
void drawRotor(Canvas canvas, Color tone, RotorDesign design) {
  final (count, sweep, tip, taper) = switch (design) {
    RotorDesign.broad => (5, 0.30, 0.73, 0.68),
    RotorDesign.sweep => (7, 0.78, 0.56, 0.55),
    RotorDesign.ring => (9, 0.41, 0.81, 0.86),
    RotorDesign.reverse => (7, -0.47, 0.67, 0.76),
    RotorDesign.turbo => (15, 0.22, 0.52, 0.59),
    RotorDesign.auto => (9, 0.56, 0.65, 0.58),
  };
  final pitch = 2 * math.pi / count;
  final width = pitch * tip;
  final reverse = sweep < 0;
  final curve = sweep.abs();
  final radius = design == RotorDesign.ring ? 48.0 : 49.0;
  const black = Color(0xff040609);
  const white = Color(0xfffbfdff);
  Color shade(double amount) =>
      Color.lerp(tone, amount > 0 ? white : black, amount.abs())!;
  final ink = Paint();
  final stroke = Paint()..style = PaintingStyle.stroke;
  void disk(double r, Color color) {
    ink
      ..shader = null
      ..color = color;
    canvas.drawCircle(Offset.zero, r, ink);
  }

  void rim(double r, double weight, Color color) {
    stroke
      ..strokeWidth = weight
      ..color = color;
    canvas.drawCircle(Offset.zero, r, stroke);
  }

  canvas.save();
  disk(57.5, shade(-0.72));
  rim(56.3, 1.45, shade(0.46));
  rim(54, 1.4, shade(-0.89));
  ink
    ..color = white
    ..shader = Gradient.radial(
      Offset.zero,
      50.5,
      [shade(-0.76), shade(-0.5), shade(-0.89)],
      const [0, 0.72, 1],
    );
  canvas.drawCircle(Offset.zero, 50.5, ink);
  if (reverse) canvas.scale(-1, 1);
  Offset polar(double r, double angle) =>
      Offset(r * math.sin(angle), -r * math.cos(angle));

  // 前缘和尾缘共用半径，限制叶尖不超过风扇内壁
  final root = polar(11, -pitch * 0.35);
  final lead = polar(radius, curve - width * 0.5);
  final trail = polar(radius, curve + width * 0.5);
  final heel = polar(11, pitch * taper * 0.57);
  final s1 = polar(27, -pitch * 0.25 - curve * 0.12);
  final s2 = polar(42, curve * 0.60 - width * 0.5);
  final s3 = polar(41, curve * 0.73 + width * 0.71);
  final s4 = polar(24, pitch * 0.59 + curve * 0.29);
  final leading = Path()
    ..moveTo(root.dx, root.dy)
    ..cubicTo(s1.dx, s1.dy, s2.dx, s2.dy, lead.dx, lead.dy);
  final blade = Path.from(leading)
    ..arcToPoint(trail, radius: Radius.circular(radius))
    ..cubicTo(s3.dx, s3.dy, s4.dx, s4.dy, heel.dx, heel.dy)
    ..close();
  final bladeInk = Paint()
    ..shader = Gradient.linear(
      polar(33, curve * 0.28 - width * 0.52),
      polar(33, curve * 0.61 + width * 0.56),
      [shade(0.74), shade(0.39), shade(0.12), shade(-0.45), shade(-0.15)],
      const [0, 0.2, 0.5, 0.88, 1],
    );
  final edge = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.85
    ..color = shade(0.79);
  final relief = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.85
    ..color = shade(-0.42);

  canvas.save();
  for (var i = 0; i < count; i++) {
    canvas.drawPath(blade, bladeInk);
    canvas.drawPath(leading, edge);
    if (design == RotorDesign.broad || design == RotorDesign.reverse) {
      for (final r in [38.0, 42.0, 46.0]) {
        canvas.drawArc(
          Rect.fromCircle(center: Offset.zero, radius: r),
          -math.pi / 2 + curve * (r / radius) - width * 0.21,
          width * 0.48,
          false,
          relief,
        );
      }
    }
    canvas.rotate(pitch);
  }
  canvas.restore();
  if (design == RotorDesign.ring) {
    rim(47.7, 4.3, shade(0.31));
    rim(48.8, 0.9, shade(0.81));
    rim(46.3, 0.8, shade(-0.58));
  }

  disk(15.8, shade(-0.8));
  ink
    ..color = white
    ..shader = Gradient.sweep(
      Offset.zero,
      [
        shade(0.62),
        shade(-0.27),
        shade(0.29),
        shade(0.85),
        shade(-0.28),
        shade(0.17),
        shade(0.62),
      ],
      const [0, 0.18, 0.39, 0.5, 0.68, 0.84, 1],
    );
  canvas.drawCircle(Offset.zero, 13.7, ink);
  rim(12.4, 0.8, shade(-0.61));
  rim(9.8, 0.7, shade(0.4));
  disk(6.2, shade(-0.68));
  disk(4, shade(0.55));
  disk(2.2, shade(-0.27));
  canvas.restore();
}
