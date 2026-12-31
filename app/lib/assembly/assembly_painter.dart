import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'assembly_style.dart';
import 'chassis.dart';
import 'geometry.dart';
import 'projection.dart';
import 'surfaces.dart';

part 'round_parts.dart';
part 'loom.dart';
part 'contact_shadows.dart';

// 仅复用上一次视角对应的空间计算，颜色和灯效始终取当前帧
class _ProjectedParts {
  List<PlacedSolid>? order;
  List<_Wire>? wires;
  final shadows = <(PlacedSolid, Face), List<_Footprint>>{};
}

class AssemblyPainter extends CustomPainter {
  AssemblyPainter({
    required this.camera,
    required this.geometry,
    required this.visible,
    required this.surfaces,
    required this.scheme,
    required this.selected,
    required this.style,
    this.basePhase = 0,
    this.animation,
    this.guides = true,
    AssemblyPainter? previous,
  }) : _projected =
           previous != null &&
               previous.camera == camera &&
               previous.geometry == geometry &&
               previous.style.cables == style.cables &&
               previous.style.cableDesign == style.cableDesign &&
               setEquals(previous.visible, visible)
           ? previous._projected
           : _ProjectedParts(),
       super(repaint: animation);

  final AssemblyCamera camera;
  final AssemblyGeometry geometry;
  final Set<String> visible;
  final SurfaceLibrary surfaces;
  final ColorScheme scheme;
  final String? selected;
  final AssemblyStyle style;
  final double basePhase;
  final Animation<double>? animation;
  double get phase => animation?.value ?? basePhase;
  final bool guides;
  final _ProjectedParts _projected;
  Map<(PlacedSolid, Face), List<_Footprint>> get _footprints =>
      _projected.shadows;
  late final paintOrder = _projected.order ??= _ordered(
    geometry.place(camera.spread, visible),
  ).toList(growable: false);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    _ground(canvas);
    final bodies = paintOrder;
    if (guides &&
        !visible.contains('case') &&
        geometry.model.plan['case'] == null) {
      _outline(canvas);
    }
    if (guides && camera.spread > 0) _guideLines(canvas);
    for (final body in bodies) {
      _drawBody(canvas, body);
    }
    _paintHarness(canvas, _wirePaths);
    if (camera.spread < 0.3 &&
        visible.contains('case') &&
        !geometry.chassis.open) {
      final c = geometry.chassis;
      if (c.face == Fascia.window && camera.eye.x > c.front) {
        _glass(canvas, front: true);
      }
      if (style.glass &&
          camera.eye.z > c.side &&
          !geometry.gpuOutside &&
          (geometry.model.liquid || geometry.coolerWarning == null)) {
        _glass(canvas);
      }
    }
    canvas.restore();
  }

  void _ground(Canvas canvas) {
    final c = geometry.chassis;
    final center = camera.project(
      Vec3(c.centerX, c.floor - c.rail - c.foot, c.centerZ) +
          geometry.shiftFor('case', camera.spread),
    );
    final scale = camera.scale;
    final shadow = Rect.fromCenter(
      center: center,
      width: c.length * 1.4 * scale,
      height: (c.width * 0.45 + camera.pitch.abs() * 170) * scale,
    );
    if (camera.pitch > -0.12 && visible.contains('case')) {
      final p = Paint()
        ..shader = RadialGradient(
          colors: [
            scheme.shadow.withValues(
              alpha:
                  (0.35 - camera.spread * 0.16) *
                  ((camera.pitch + 0.12) / 0.25).clamp(0.0, 1.0),
            ),
            scheme.shadow.withValues(alpha: 0),
          ],
        ).createShader(const Rect.fromLTRB(-1, -1, 1, 1));
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.scale(shadow.width / 2, shadow.height / 2);
      canvas.drawCircle(Offset.zero, 1, p);
      canvas.restore();
    }
  }

  void _outline(Canvas canvas) {
    final paint = Paint()
      ..color = scheme.onSurface.withValues(alpha: 0.16)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final z in [-99.0, 99.0]) {
      final rectangle = [
        for (final pair in [
          (-210.0, 215.0),
          (210.0, 215.0),
          (210.0, -215.0),
          (-210.0, -215.0),
        ])
          camera.project(Vec3(pair.$1, pair.$2, z)),
      ];
      canvas.drawPath(Path()..addPolygon(rectangle, true), paint);
    }
    for (final x in [-210.0, 210.0]) {
      for (final y in [-215.0, 215.0]) {
        canvas.drawLine(
          camera.project(Vec3(x, y, -99)),
          camera.project(Vec3(x, y, 99)),
          paint,
        );
      }
    }
  }

  void _guideLines(Canvas canvas) {
    final done = <String>{'case'};
    for (final solid in geometry.solids) {
      if (!visible.contains(solid.key) || !done.add(solid.key)) continue;
      final a = camera.project(
        solid.center + geometry.guideOrigin(solid.key, camera.spread, visible),
      );
      final b = camera.project(
        solid.center + geometry.shiftFor(solid.key, camera.spread),
      );
      final delta = b - a;
      final distance = delta.distance;
      if (distance < 1) continue;
      final paint = Paint()
        ..color = (selected == solid.key ? scheme.primary : scheme.onSurface)
            .withValues(
              alpha: (selected == solid.key ? 0.8 : 0.27) * camera.spread,
            )
        ..strokeWidth = 1;
      for (var pos = 0.0; pos < distance; pos += 7) {
        canvas.drawLine(
          a + delta * (pos / distance),
          a + delta * (math.min(distance, pos + 3.5) / distance),
          paint,
        );
      }
      canvas.drawCircle(a, 2.4, paint);
    }
  }

  // 不能按中心深度直接绘制，长显卡会被主板和机箱梁错误遮挡
  Iterable<PlacedSolid> _ordered(List<PlacedSolid> boxes) sync* {
    final n = boxes.length;
    final behind = List.generate(n, (_) => <(int, double)>[]);
    final projected = [for (final b in boxes) camera.projectBox(b.box)];
    final obstructed = List.filled(n, 0.0);
    final inDegree = List.filled(n, 0);
    final depth = [for (final b in boxes) camera.normal.dot(b.box.center)];
    for (var i = 0; i < n; i++) {
      for (var j = i + 1; j < n; j++) {
        final overlap = projected[i].intersect(projected[j]);
        if (overlap.isEmpty) continue;
        final order = _separation(boxes[i].box, boxes[j].box);
        if (order == 0) continue;
        final far = order < 0 ? i : j;
        final near = order < 0 ? j : i;
        final area = overlap.width * overlap.height;
        behind[far].add((near, area));
        obstructed[near] += area;
        inDegree[near]++;
      }
    }
    for (var step = 0; step < n; step++) {
      var next = -1;
      for (var i = 0; i < n; i++) {
        if (inDegree[i] != 0) continue;
        if (next == -1 || depth[i] < depth[next]) next = i;
      }
      if (next == -1) {
        // 长梁可能形成遮挡环，优先解除屏幕上覆盖最少的约束
        for (var i = 0; i < n; i++) {
          if (inDegree[i] < 0) continue;
          if (next == -1 ||
              obstructed[i] < obstructed[next] ||
              (obstructed[i] == obstructed[next] && depth[i] < depth[next])) {
            next = i;
          }
        }
      }
      inDegree[next] = -1;
      for (final (index, area) in behind[next]) {
        if (inDegree[index] > 0) {
          inDegree[index]--;
          obstructed[index] -= area;
        }
      }
      yield boxes[next];
    }
  }

  int _separation(Bounds3 a, Bounds3 b) {
    var order = 0;
    for (var axis = 0; axis < 3; axis++) {
      final eye = camera.eye[axis];
      int direction;
      if (a.high[axis] <= b.low[axis]) {
        direction = eye >= b.low[axis]
            ? -1
            : eye <= a.high[axis]
            ? 1
            : 0;
      } else if (b.high[axis] <= a.low[axis]) {
        direction = eye >= a.low[axis]
            ? 1
            : eye <= b.high[axis]
            ? -1
            : 0;
      } else {
        continue;
      }
      if (direction == 0 || (order != 0 && direction != order)) return 0;
      order = direction;
    }
    return order;
  }

  late final _bracket = geometry.solids
      .where((s) => s.key == 'gpu' && s.faces[Face.rear] == Finish.port)
      .firstOrNull;

  String _inscription(Solid solid) {
    final text = solid.inscription;
    if (solid.faces[Face.back] == Finish.m2) return 'rear|$text';
    if (solid.key != 'case' || !text.contains('|')) return text;
    final fields = text.split('|');
    if (fields.length != 7 ||
        !const {'inside', 'rear', 'tray'}.contains(fields.first)) {
      return text;
    }
    final mounted = camera.spread <= 0.001;
    if (!mounted || geometry.gpuOutside || !visible.contains('gpu')) {
      fields[4] = 'empty';
    }
    if (!mounted || !visible.contains('psu')) fields[5] = 'empty';
    if (!mounted || geometry.boardStaged || !visible.contains('motherboard')) {
      fields[6] = 'empty';
    }
    // 托盘背面沿 -X 展开，机箱尾板沿 +Z 展开，两者均从上边缘向下
    final top = solid.center.y + solid.size.y / 2;
    if (fields.first == 'tray') {
      if (fields[6] == 'io') {
        fields.addAll([
          (solid.center.x + solid.size.x / 2 - geometry.socketX).toString(),
          (top - geometry.socketY).toString(),
        ]);
      }
    } else if (fields[4] != 'empty') {
      final bracket = _bracket;
      if (bracket != null) {
        final rearEdge = solid.center.z - solid.size.z / 2;
        fields.addAll([
          (bracket.center.z - bracket.size.z / 2 - rearEdge).toString(),
          (top - bracket.center.y - bracket.size.y / 2).toString(),
          bracket.size.z.toString(),
          bracket.size.y.toString(),
          style.color('gpu').toARGB32().toString(),
          bracket.inscription,
        ]);
      }
    }
    return fields.join('|');
  }

  void _drawBody(Canvas canvas, PlacedSolid item) {
    final box = item.box;
    final s = box.size;
    final a = box.low;
    final b = box.high;
    final eye = camera.eye;
    const x = Vec3.right;
    const y = Vec3.up;
    const z = Vec3.front;
    final axis = box.axis;
    final inscription = _inscription(item.solid);
    final active = item.key == selected;
    final dim = selected != null && !active;
    void side(
      Face face,
      Vec3 p,
      Vec3 u,
      Vec3 v,
      double width,
      double height,
      double shade,
    ) {
      if (axis != null &&
          switch (axis) {
            RoundAxis.x => face != Face.front && face != Face.rear,
            RoundAxis.y => face != Face.bottom && face != Face.top,
            RoundAxis.z => face != Face.side && face != Face.back,
          }) {
        return;
      }
      final skin = item.solid.faces[face] ?? item.solid.material;
      final size = Size(width, height);
      canvas.save();
      canvas.transform(camera.faceMatrix(p, u, v));
      final rect = Offset.zero & size;
      if (axis != null) canvas.clipPath(Path()..addOval(rect));
      surfaces.draw(
        canvas,
        skin,
        size,
        inscription,
        item.key,
        style,
        phase,
        gpu: geometry.gpuDesign,
        board: geometry.boardDesign,
        fanDiameter: geometry.fanDiameter(skin),
        faceEye: SurfaceLibrary.fanEye(skin, face, eye, p, u, v),
      );
      _grommets(canvas, item, face, skin);
      _shadows(canvas, item, face, skin, p, u, v, rect);
      final overlay = (shade + (dim ? 0.27 : 0)).clamp(0.0, 0.65);
      if (overlay > 0) {
        canvas.drawRect(
          Offset.zero & size,
          Paint()..color = const Color(0xFF000813).withValues(alpha: overlay),
        );
      }
      if (active) {
        canvas.drawRect(
          rect,
          Paint()..color = scheme.primary.withValues(alpha: 0.14),
        );
        canvas.drawRect(
          rect,
          Paint()
            ..color = Color.lerp(scheme.primary, Colors.white, 0.52)!
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6 / camera.scale,
        );
      }
      canvas.restore();
    }

    if (axis != null) _roundWall(canvas, item, axis, active, dim);
    if (eye.x > b.x) {
      side(Face.front, b, -z, -y, s.z, s.y, 0.13);
    } else if (eye.x < a.x) {
      side(Face.rear, Vec3(a.x, b.y, a.z), z, -y, s.z, s.y, 0.26);
    }
    if (eye.y > b.y) {
      side(Face.top, Vec3(a.x, b.y, a.z), x, z, s.x, s.z, 0);
    } else if (eye.y < a.y) {
      side(Face.bottom, Vec3(a.x, a.y, b.z), x, -z, s.x, s.z, 0.22);
    }
    if (eye.z > b.z) {
      side(Face.side, Vec3(a.x, b.y, b.z), x, -y, s.x, s.y, 0.035);
    } else if (eye.z < a.z) {
      side(Face.back, b - z * s.z, -x, -y, s.x, s.y, 0.2);
    }
  }

  void _glass(Canvas canvas, {bool front = false}) {
    final c = geometry.chassis;
    final shift = geometry.shiftFor('case', camera.spread);
    final alpha = 1 - camera.spread / 0.3;
    canvas.save();
    canvas.transform(
      camera.faceMatrix(
        Vec3(front ? c.front + 6 : c.rear, c.roof, c.side) + shift,
        front ? -Vec3.front : Vec3.right,
        -Vec3.up,
      ),
    );
    final panel = Rect.fromLTWH(
      0,
      0,
      front ? c.width - 82 : c.front - c.rear + 6,
      c.roof - c.floor,
    );
    final brush = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0, 0.32, 0.33, 0.42, 0.425, 0.80, 1],
        colors: [
          for (final k in [0.09, 0.21, 0.07, 0.16, 0.04, 0.02, 0.13])
            const Color(0xFFDAF6FF).withValues(alpha: k * alpha),
        ],
      ).createShader(panel);
    canvas.drawRect(panel, brush);
    canvas.drawRect(
      panel.deflate(2),
      Paint()
        ..color = const Color(0xFFCCE7F8).withValues(alpha: 0.4 * alpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    canvas.restore();
  }

  late final _wirePaths = _projected.wires ??= _traceHarness(paintOrder);

  @override
  bool shouldRepaint(AssemblyPainter old) =>
      camera != old.camera ||
      geometry != old.geometry ||
      surfaces != old.surfaces ||
      !setEquals(visible, old.visible) ||
      scheme != old.scheme ||
      selected != old.selected ||
      animation != old.animation ||
      phase != old.phase ||
      guides != old.guides ||
      // 背景由独立图层绘制，硬件造型和铭牌变化已反映在 geometry 上
      (style != old.style &&
          (style.glass != old.style.glass ||
              style.cables != old.style.cables ||
              style.fanCount != old.style.fanCount ||
              style.rotorDesign != old.style.rotorDesign ||
              style.coolerDesign != old.style.coolerDesign ||
              style.ramDesign != old.style.ramDesign ||
              style.cableDesign != old.style.cableDesign ||
              style.rotateFans != old.style.rotateFans ||
              style.mode != old.style.mode ||
              style.intensity != old.style.intensity ||
              !setEquals(style.unlit, old.style.unlit) ||
              !mapEquals(style.colors, old.style.colors)));
}
