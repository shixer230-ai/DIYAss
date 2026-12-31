part of 'assembly_painter.dart';

// 只画相机能看见的圆柱弧面，两条切线与实体端盖使用同一组世界坐标
extension _TurnedParts on AssemblyPainter {
  void _roundWall(
    Canvas canvas,
    PlacedSolid part,
    RoundAxis axis,
    bool active,
    bool dim,
  ) {
    final box = part.box;
    const axes = [Vec3.right, Vec3.up, Vec3.front];
    final i = axis.index;
    final u = axes[(i + 1) % 3], v = axes[(i + 2) % 3];
    final normal = axes[i];
    final r = box.size[(i + 1) % 3] * 0.5;
    final delta = camera.eye - box.center;
    final du = delta.dot(u), dv = delta.dot(v);
    final d = math.sqrt(du * du + dv * dv);
    if (d <= r) return;
    final azimuth = math.atan2(dv, du);
    final limit = math.acos(r / d);
    final half = normal * (box.size[i] * 0.5);
    final n = (math.sqrt(r * camera.scale) * 3.5).ceil().clamp(6, 42);
    final lo = <Offset>[], hi = <Offset>[];
    for (var j = 0; j <= n; j++) {
      final theta = azimuth + limit * (j * 2 / n - 1);
      final center =
          box.center + u * (r * math.cos(theta)) + v * (r * math.sin(theta));
      lo.add(camera.project(center - half));
      hi.add(camera.project(center + half));
    }
    final path = Path()..addPolygon([...lo, ...hi.reversed], true);
    final start = Offset.lerp(lo.first, hi.first, 0.5)!;
    final end = Offset.lerp(lo.last, hi.last, 0.5)!;
    final raw = style.color(part.key);
    final metal = part.solid.material == Finish.metal;
    final tone = Color.lerp(raw, const Color(0xffcbd2de), metal ? 0.53 : 0.04)!;
    final dark = Color.lerp(tone, const Color(0xff04080d), 0.7)!;
    final light = Color.lerp(
      tone,
      const Color(0xfff1f7fc),
      metal ? 0.82 : 0.32,
    )!;
    final paint = Paint()
      ..shader = ui.Gradient.linear(
        start,
        end,
        [dark, tone, light, tone, dark, tone, dark],
        const [0.0, 0.12, 0.24, 0.36, 0.68, 0.91, 1.0],
      );
    canvas.drawPath(path, paint);
    paint.shader = null;
    if (dim || active) {
      paint.color = active
          ? scheme.primary.withValues(alpha: 0.14)
          : const Color(0x45000813);
      canvas.drawPath(path, paint);
    }
    paint
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.min(1.4, camera.scale * 0.65);
    if (active) {
      canvas.drawPath(path, paint..color = scheme.primary);
    } else {
      canvas.drawPath(
        Path()
          ..addPolygon(lo, false)
          ..addPolygon(hi, false),
        paint..color = light.withValues(alpha: 0.52),
      );
    }
  }
}
