part of 'assembly_painter.dart';

class _Footprint {
  _Footprint(this.rect, this.shade);
  final Rect rect;
  final Paint shade;
}

extension _ContactShadows on AssemblyPainter {
  void _shadows(
    Canvas canvas,
    PlacedSolid receiver,
    Face face,
    Finish material,
    Vec3 start,
    Vec3 u,
    Vec3 v,
    Rect bounds,
  ) {
    if (camera.spread >= 0.35 ||
        bounds.shortestSide < 28 ||
        paintOrder.length < 2) {
      return;
    }
    if (face != Face.top &&
        face != Face.side &&
        face != Face.back &&
        face != Face.rear) {
      return;
    }
    if (receiver.key == 'case') {
      if (face == Face.top && material == Finish.roof) return;
      if (face != Face.top &&
          material != Finish.panel &&
          !(face == Face.back &&
              receiver.solid.inscription.startsWith('tray|')) &&
          face != Face.rear) {
        return;
      }
    } else if (material != Finish.motherboard &&
        material != Finish.boardBack &&
        material != Finish.graphicsTop &&
        material != Finish.socket &&
        material != Finish.boardArmor &&
        material != Finish.grille &&
        material != Finish.power) {
      return;
    }
    final shadows = _footprints.putIfAbsent((receiver, face), () {
      final (axis, side) = switch (face) {
        Face.top => (1, 1.0),
        Face.side => (2, 1.0),
        Face.back => (2, -1.0),
        _ => (0, -1.0),
      };
      final shapes = <_Footprint>[];
      for (final other in paintOrder) {
        if (other == receiver || other.key == 'case') continue;
        final b = other.box;
        final front = side > 0 ? b.low[axis] : b.high[axis];
        final gap = (front - start[axis]) * side;
        if (gap < -0.01 || gap > 135) continue;
        final w = b.size.dot(u).abs(), h = b.size.dot(v).abs();
        if (w * h < 76 || math.min(w, h) < 3.2) continue;
        final falloff = 1 - gap / 142;
        final normal = face == Face.top
            ? const Vec3(0.24, 0, -0.35)
            : face == Face.rear
            ? const Vec3(0, -0.36, -0.15)
            : const Vec3(0.21, -0.45, 0);
        final delta =
            b.center -
            start +
            normal * (gap + math.min(b.size[axis] * 0.3, 14.0));
        final radius = math.min(29.0, 4 + gap * 0.35 + math.min(w, h) * 0.05);
        final r = Rect.fromCenter(
          center: Offset(delta.dot(u), delta.dot(v)),
          width: w * 1.21 + 2 * radius,
          height: h * 1.21 + 2 * radius,
        );
        if (!bounds.overlaps(r)) continue;
        final opacity =
            (camera.spread <= 0 ? 1 : 1 - camera.spread / 0.35) *
            falloff *
            (other.key == receiver.key ? 0.33 : 0.48);
        const ink = Color(0xff02040b);
        final inner = (math.min(w, h) / (math.min(w, h) + radius * 2)).clamp(
          0.29,
          0.76,
        );
        final paint = Paint()
          ..shader = ui.Gradient.radial(
            Offset.zero,
            1,
            [
              ink.withValues(alpha: opacity),
              ink.withValues(alpha: opacity * 0.81),
              ink.withValues(alpha: 0),
            ],
            [0, inner, 1],
          );
        shapes.add(_Footprint(r, paint));
      }
      return shapes;
    });
    if (shadows.isEmpty) return;
    canvas.save();
    canvas.clipRect(bounds);
    for (final shadow in shadows) {
      final r = shadow.rect;
      canvas.save();
      canvas.translate(r.center.dx, r.center.dy);
      canvas.scale(r.width * 0.5, r.height * 0.5);
      canvas.drawCircle(Offset.zero, 1, shadow.shade);
      canvas.restore();
    }
    canvas.restore();
  }
}
