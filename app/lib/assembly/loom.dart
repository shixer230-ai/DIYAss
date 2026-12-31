part of 'assembly_painter.dart';

enum _Harness { power, hose, riser, drive }

class _Wire {
  _Wire(
    this.path,
    this.diameter,
    this.alpha,
    this.kind,
    this.index, {
    this.weave,
    this.clips,
  });
  final Path path;
  final double diameter;
  final double alpha;
  final _Harness kind;
  final int index;
  final Path? weave;
  final Path? clips;
}

extension _Wiring on AssemblyPainter {
  bool get _showCables =>
      style.cables &&
      !geometry.boardStaged &&
      camera.spread <= 0.001 &&
      visible.length > 1;

  bool get _connected =>
      _showCables && !geometry.model.powerStaged && visible.contains('psu');

  Vec3 _deckPass(Solid plug) {
    final c = geometry.chassis;
    final end =
        c.front -
        (geometry.model.liquid && geometry.radiatorMount == RadiatorMount.front
            ? 61
            : 34);
    final x = geometry.verticalGpu
        ? math.min(end, geometry.cardLength - 167)
        : math.min(end, plug.center.x + 15);
    final z = geometry.verticalGpu
        ? plug.center.z
        : math.min(c.side - 28, plug.center.z + 2);
    final delta = geometry.verticalGpu
        ? 24.0 * geometry.gpuConnectors.indexOf(plug)
        : 0.0;
    return Vec3(x, c.deckTop, z - delta);
  }

  void _grommets(Canvas canvas, PlacedSolid item, Face face, Finish finish) {
    if (!_connected || item.key != 'case' || geometry.chassis.open) return;
    final c = geometry.chassis;
    final box = item.box;
    final bead = Paint();
    void port(Offset center, double w, double h) {
      final r = Rect.fromCenter(center: center, width: w, height: h);
      if (r.left < 0 ||
          r.top < 0 ||
          r.right > box.size.x ||
          r.bottom > (face == Face.top ? box.size.z : box.size.y)) {
        return;
      }
      final opacity = (1 - camera.spread / 0.22);
      final lip = RRect.fromRectAndRadius(
        r,
        Radius.circular(math.min(w, h) * 0.42),
      );
      canvas.drawRRect(
        lip,
        bead..color = const Color(0xff777f8b).withValues(alpha: opacity * 0.85),
      );
      canvas.drawRRect(
        lip.deflate(1.15),
        bead..color = const Color(0xff10151d).withValues(alpha: opacity),
      );
      canvas.drawRRect(
        lip.deflate(3.1),
        bead..color = const Color(0xff010408).withValues(alpha: opacity),
      );
    }

    final origin = item.solid.center - box.size * 0.5;
    if (face == Face.top &&
        finish == Finish.grille &&
        c.lowerBay &&
        (item.solid.center.y + box.size.y / 2 - c.deckTop).abs() < 0.1 &&
        !geometry.gpuOutside &&
        visible.contains('gpu')) {
      for (final gpu in geometry.gpuConnectors) {
        final p = _deckPass(gpu) - origin;
        port(Offset(p.x, p.z), geometry.gpuConnectors.length > 1 ? 23 : 34, 18);
      }
    }
    if ((face == Face.side || face == Face.back) &&
        item.solid.inscription.startsWith('tray|')) {
      Offset local(double x, double y) => Offset(
        face == Face.back ? box.size.x + origin.x - x : x - origin.x,
        box.size.y + origin.y - y,
      );
      if (visible.contains('motherboard')) {
        port(local(geometry.boardCablePassX, 100), 17, 51);
        final cpu = geometry.cpuPowerPort;
        port(local(cpu.x, cpu.y + 14), 31, 10);
        if (c.bay != PowerBay.rear) {
          port(local(_powerEntry.x, _powerEntry.y), 46, 20);
        }
      }
      if (c.bay == PowerBay.rear &&
          geometry.gpuConnectors.isNotEmpty &&
          visible.contains('gpu') &&
          !geometry.gpuOutside) {
        port(
          local(geometry.gpuConnectors.length > 1 ? 21 : 33, c.floor + 39),
          geometry.gpuConnectors.length > 1 ? 51 : 30,
          18,
        );
      }
    }
  }

  Vec3 get _powerEntry {
    final source = geometry.powerBounds;
    final c = geometry.chassis;
    return c.lowerBay
        ? Vec3(source.high.x + 29, c.floor + 43, -100)
        : Vec3(source.center.x, source.low.y - 12, -100);
  }

  void _paintHarness(Canvas canvas, List<_Wire> wires) {
    if (wires.isEmpty) return;
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    const black = Color(0xff03070a);
    const silver = Color(0xffe1edf7);
    final cable = style.color('cables');
    final accent = style.lightColor('lightA', 'gpu');
    final option = style.cableDesign;
    for (final item in wires) {
      final power = item.kind == _Harness.power;
      final scale = item.diameter * camera.scale;
      final base = switch (item.kind) {
        _Harness.riser => const Color(0xff313946),
        _Harness.hose => Color.lerp(cable, black, 0.25)!,
        _Harness.drive => Color.lerp(cable, black, 0.2)!,
        _Harness.power =>
          option == CableDesign.stripe && item.index.isOdd ? accent : cable,
      };
      final sheen = power && option == CableDesign.flat ? 0.10 : 0.35;
      void trace(double k, Color c) {
        canvas.drawPath(
          item.path,
          brush
            ..strokeWidth = k * scale
            ..color = c.withValues(alpha: item.alpha),
        );
      }

      trace(1.0, Color.lerp(base, black, 0.7)!);
      trace(item.kind == _Harness.riser ? 0.81 : 0.74, base);
      trace(0.29, Color.lerp(base, silver, sheen)!);
      if (item.weave != null) {
        canvas.drawPath(
          item.weave!,
          brush
            ..strokeWidth = math.max(0.45, scale * 0.12)
            ..color = silver.withValues(alpha: item.alpha * 0.48),
        );
      }
    }
    for (final wire in wires) {
      if (wire.clips == null) continue;
      canvas.drawPath(
        wire.clips!,
        brush
          ..strokeWidth = 7.1 * camera.scale
          ..color = black.withValues(alpha: wire.alpha),
      );
      canvas.drawPath(
        wire.clips!,
        brush
          ..strokeWidth = 4.8 * camera.scale
          ..color = Color.lerp(
            cable,
            silver,
            0.61,
          )!.withValues(alpha: wire.alpha),
      );
      canvas.drawPath(
        wire.clips!,
        brush
          ..strokeWidth = 2.5 * camera.scale
          ..color = Color.lerp(
            cable,
            black,
            0.35,
          )!.withValues(alpha: wire.alpha),
      );
    }
  }

  List<_Wire> _traceHarness(List<PlacedSolid> bodies) {
    if (camera.spread > 0.001 &&
        (geometry.hoses.isEmpty || !visible.contains('cooler'))) {
      return const [];
    }
    final wires = <_Wire>[];
    final c = geometry.chassis;
    final projected = [
      for (final item in bodies)
        (camera.projectBox(item.box).inflate(0.01), item.box),
    ];
    final eye = camera.eye;
    final option = style.cableDesign;
    final visibleBodies = projected
        .where((p) => p.$1.overlaps(Offset.zero & camera.size))
        .toList();
    bool show(Vec3 point) {
      final pos = camera.project(point);
      final ray = point - eye;
      for (final (rect, box) in visibleBodies) {
        if (!rect.contains(pos)) continue;
        final t = box.intersect(eye, ray);
        if (t != null && t < 0.9998) return false;
      }
      return true;
    }

    void tube(
      List<Vec3> points,
      double diameter, {
      _Harness type = _Harness.power,
      int strand = 0,
      Vec3? clampSpan,
    }) {
      final hose = type == _Harness.hose;
      final alpha = hose ? 1.0 : 1 - camera.spread / 0.22;
      final offset = hose
          ? geometry.shiftFor('cooler', camera.spread)
          : type == _Harness.riser
          ? geometry.shiftFor('gpu', camera.spread)
          : Vec3.zero;
      final path = Path();
      final clips =
          type == _Harness.power &&
              clampSpan != null &&
              option == CableDesign.comb
          ? Path()
          : null;
      final length = List.generate(
        3,
        (i) => camera.project(points[i]) - camera.project(points[i + 1]),
      ).fold<double>(0, (sum, segment) => sum + segment.distance);
      final segments = (length / 5).ceil().clamp(hose ? 38 : 16, 100);
      var drawing = false;
      Vec3? last;
      var hasPath = false;
      for (var i = 0; i <= segments; i++) {
        final t = i / segments;
        final s = 1 - t;
        final p =
            points[0] * (s * s * s) +
            points[1] * (3 * s * s * t) +
            points[2] * (3 * s * t * t) +
            points[3] * (t * t * t) +
            offset;
        final current = show(p);
        if (last != null && current != drawing) {
          var a = last, b = p;
          for (var j = 0; j < 4; j++) {
            final mid = (a + b) * 0.5;
            if (show(mid) == current) {
              b = mid;
            } else {
              a = mid;
            }
          }
          final xy = camera.project(b);
          if (current) {
            path.moveTo(xy.dx, xy.dy);
          } else {
            path.lineTo(xy.dx, xy.dy);
          }
        }
        if (current) {
          final pt = camera.project(p);
          if (last == null) {
            path.moveTo(pt.dx, pt.dy);
          } else {
            path.lineTo(pt.dx, pt.dy);
          }
          hasPath = true;
          if (clips != null &&
              clampSpan != null &&
              (i == segments ~/ 3 || i == 2 * segments ~/ 3) &&
              show(p + clampSpan) &&
              show(p + clampSpan * 0.5)) {
            final end = camera.project(p + clampSpan);
            clips
              ..moveTo(pt.dx, pt.dy)
              ..lineTo(end.dx, end.dy);
          }
        }
        drawing = current;
        last = p;
      }
      if (!hasPath) return;
      Path? weave;
      if (type == _Harness.power && option == CableDesign.braid) {
        weave = Path();
        final width = camera.scale * diameter;
        for (final metric in path.computeMetrics()) {
          for (
            var at = width;
            at < metric.length - width / 2;
            at += math.max(width * 0.74, 1.8)
          ) {
            final v = metric.getTangentForOffset(at);
            if (v == null) continue;
            final a = v.position, dir = v.vector;
            final perp = Offset(-dir.dy, dir.dx) * width * 0.34;
            final start = a - perp - dir * width * 0.22,
                end = a + perp + dir * width * 0.22;
            weave
              ..moveTo(start.dx, start.dy)
              ..lineTo(end.dx, end.dy);
          }
        }
      }
      wires.add(
        _Wire(path, diameter, alpha, type, strand, weave: weave, clips: clips),
      );
    }

    final riser = geometry.riserSocket;
    if (camera.spread <= 0.001 &&
        riser != null &&
        geometry.graphicsWarning == null &&
        visible.contains('gpu') &&
        visible.contains('motherboard')) {
      for (var i = -5; i <= 5; i++) {
        final start = Vec3(-125 + i * 9.0, geometry.pcieY, -71);
        final end = riser + Vec3.right * (i * 9.0);
        tube(
          [
            start,
            start + const Vec3(0, 0, 35),
            end - const Vec3(0, 0, 46),
            end,
          ],
          8.8,
          type: _Harness.riser,
        );
      }
    }
    final power = _connected;
    final dataCables = _showCables && visible.contains('motherboard');
    if (power || dataCables && geometry.driveConnectors.isNotEmpty) {
      final upFront = geometry.powerFacesDown;
      final origin = geometry.powerCableOrigin;
      final outgoing = geometry.powerCableExit;
      final spacing = option == CableDesign.flat ? 3.7 : 5.0;
      final width = option == CableDesign.flat ? 4.5 : 5.0;
      if (power && visible.contains('motherboard')) {
        for (var i = 0; i < 6; i++) {
          final k = (i - 2.5) * spacing;
          final plug = origin + (upFront ? Vec3(k, 0, -28) : Vec3(0, k, -26));
          final lead = geometry.boardCableTurn(k);
          final mid = lead.last;
          tube(
            lead,
            width,
            strand: i,
            clampSpan: i == 0 ? Vec3.up * (5 * spacing) : null,
          );
          if (c.bay == PowerBay.rear) {
            tube(
              [
                mid,
                mid - const Vec3(0, 0, 38),
                plug + outgoing + Vec3(0, 39, -4),
                plug,
              ],
              width,
              strand: i,
            );
          } else {
            final back = mid - const Vec3(0, 0, 17);
            final hole = _powerEntry + Vec3(k, 0, 0);
            tube(
              [
                mid,
                mid - const Vec3(0, 0, 11),
                back + const Vec3(0, 8, 0),
                back,
              ],
              width,
              strand: i,
            );
            tube(
              [
                back,
                back - const Vec3(0, 46, 0),
                hole + const Vec3(0, 29, -15),
                hole,
              ],
              width,
              strand: i,
            );
            tube(
              [hole, hole + const Vec3(0, 0, 31), plug + outgoing * 0.6, plug],
              width,
              strand: i,
            );
          }
        }
        for (var i = 0; i < 3; i++) {
          final k = (i - 1) * spacing;
          final port = geometry.cpuPowerPort + Vec3.right * k;
          final pass = Vec3(port.x, port.y + 14, -92);
          tube(
            [
              port,
              port + const Vec3(0, 0, 24),
              pass + const Vec3(0, 0, 44),
              pass,
            ],
            4.2,
            strand: i,
          );
          final plug = origin + (upFront ? Vec3(k, 0, -36) : Vec3(0, k, -38));
          final back = pass - const Vec3(0, 0, 18);
          final spine = Vec3(
            c.bay == PowerBay.rear ? 10 + k : _powerEntry.x - 15 + k,
            port.y - 16,
            -111,
          );
          tube(
            [
              pass,
              pass - const Vec3(0, 0, 10),
              back - const Vec3(4, 0, 0),
              back,
            ],
            4.2,
            strand: i,
          );
          tube(
            [back, back + Vec3(46, k, 0), spine + Vec3(0, 27 + k, 0), spine],
            4.2,
            strand: i,
          );
          if (c.bay == PowerBay.rear) {
            tube(
              [spine, spine - const Vec3(0, 65, 0), plug + outgoing, plug],
              4.2,
              strand: i,
            );
          } else {
            final hole = _powerEntry + Vec3(-15 + k, 0, 0);
            tube(
              [
                spine,
                spine - const Vec3(0, 48, 0),
                hole + const Vec3(0, 36, -17),
                hole,
              ],
              4.2,
              strand: i,
            );
            tube(
              [hole, hole + const Vec3(0, 0, 19), plug + outgoing * 0.36, plug],
              4.2,
              strand: i,
            );
          }
        }
      }
      for (final (port, gpu) in geometry.gpuConnectors.indexed) {
        if (!power || !visible.contains('gpu') || geometry.gpuOutside) break;
        final vertical = geometry.verticalGpu;
        for (var i = 0; i < 3; i++) {
          final k = (i - 1) * spacing;
          final from = gpu.center + Vec3(k, vertical ? 5 : 0, vertical ? 0 : 5);
          final to =
              origin +
              (upFront
                  ? Vec3(k, 0, 22 - port * 17.0)
                  : Vec3(0, k, 25 - port * 17.0));
          final lead = vertical
              ? const Vec3(0, 25, 0)
              : Vec3(0, 0, math.max(10.0, math.min(34.0, c.side - from.z - 5)));
          final clamp = i == 0 ? Vec3.right * (2 * spacing) : null;
          if (upFront) {
            final outlet = to + Vec3(0, -29, k);
            tube(
              [
                from,
                from + lead,
                outlet + Vec3(-21, vertical ? 16 : 0, 7),
                outlet,
              ],
              width,
              strand: i,
              clampSpan: clamp,
            );
            tube(
              [
                outlet,
                outlet + const Vec3(14, 0, 0),
                to + const Vec3(0, -15, 0),
                to,
              ],
              width,
              strand: i,
            );
          } else if (c.lowerBay) {
            final hole = _deckPass(gpu) + Vec3.right * k;
            if (vertical) {
              final turn = Vec3(hole.x, from.y + 7, from.z);
              tube(
                [from, from + lead, turn + const Vec3(-5, 11, 0), turn],
                width,
                strand: i,
                clampSpan: clamp,
              );
              tube(
                [
                  turn,
                  turn - const Vec3(0, 31, 0),
                  hole + const Vec3(0, 24, 0),
                  hole,
                ],
                width,
                strand: i,
                clampSpan: clamp,
              );
            } else {
              tube(
                [from, from + lead, hole + Vec3(0, 24, lead.z), hole],
                width,
                strand: i,
                clampSpan: clamp,
              );
            }
            tube(
              [hole, hole - const Vec3(0, 36, 0), to + outgoing, to],
              width,
              strand: i,
            );
          } else {
            final pass = Vec3(33 + k - 22 * port, c.floor + 39, -93);
            final swing = Vec3(from.x + 10, c.floor + 51, from.z + 2);
            tube(
              [from, from + lead, swing + const Vec3(0, 42, 0), swing],
              width,
              strand: i,
              clampSpan: clamp,
            );
            tube(
              [
                swing,
                swing - const Vec3(0, 16, 31),
                pass + const Vec3(0, -12, 45),
                pass,
              ],
              width,
              strand: i,
              clampSpan: clamp,
            );
            tube(
              [pass, pass - const Vec3(0, 0, 50), to + outgoing, to],
              width,
              strand: i,
            );
          }
        }
      }
      for (final entry in geometry.driveCables.entries) {
        if (!visible.contains(entry.key)) continue;
        if (power) {
          for (final curve in entry.value.power) {
            tube(curve, 4, type: _Harness.drive);
          }
        }
        if (dataCables) {
          for (final curve in entry.value.data) {
            tube(curve, 3.4, type: _Harness.drive);
          }
        }
      }
    }
    if (visible.contains('cooler')) {
      for (final curve in geometry.hoses) {
        tube(curve, 10.5, type: _Harness.hose);
      }
    }
    return wires;
  }
}
