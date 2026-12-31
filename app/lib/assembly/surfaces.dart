import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'assembly_style.dart';
import 'geometry.dart';
import 'projection.dart';
import 'rotor_design.dart';

part 'board_surfaces.dart';
part 'card_surfaces.dart';
part 'connector_surfaces.dart';
part 'enclosure_surfaces.dart';
part 'hardware_surfaces.dart';

/// 静态细节按尺寸、材质与造型缓存，灯效与转叶单独合成
class SurfaceLibrary {
  final _pictures =
      <(Finish, Size, String, String), (Color, ui.Picture, Enum?)>{};
  final _rotors = <(String, Enum), (Color, ui.Picture)>{};

  static Vec3? fanEye(
    Finish finish,
    Face face,
    Vec3 eye,
    Vec3 origin,
    Vec3 u,
    Vec3 v,
  ) {
    switch (finish) {
      case Finish.intake:
      case Finish.exhaust:
      case Finish.fanBank:
      case Finish.fan:
      case Finish.radiator:
      case Finish.graphicsFans:
      case Finish.graphicsTop:
        final d = eye - origin;
        final depth = switch (face) {
          Face.side || Face.back => d.z.abs(),
          Face.top || Face.bottom => d.y.abs(),
          Face.front || Face.rear => d.x.abs(),
        };
        return Vec3(d.dot(u), d.dot(v), depth);
      default:
        return null;
    }
  }

  void draw(
    Canvas canvas,
    Finish finish,
    Size size,
    String text,
    String slot,
    AssemblyStyle style,
    double phase, {
    required GpuDesign gpu,
    required BoardDesign board,
    double? fanDiameter,
    Vec3? faceEye,
  }) {
    if (size.isEmpty) return;
    final zone = slot.startsWith('storage') ? 'storage' : slot;
    final color = style.color(zone);
    final key = (finish, size, text, zone);
    final design = switch (zone) {
      'gpu' => gpu,
      'motherboard' => board,
      'ram' => style.ramDesign,
      'cooler' => style.coolerDesign,
      _ => null,
    };
    final verticalBack =
        finish == Finish.graphicsTop &&
        (text == 'vertical' || text.startsWith('vertical|'));
    final insideRear = finish == Finish.exhaust && text.startsWith('inside|');
    if (verticalBack || insideRear) {
      canvas.save();
      canvas.translate(size.width, verticalBack ? size.height : 0);
      canvas.scale(-1, verticalBack ? -1 : 1);
      if (faceEye != null) {
        faceEye = Vec3(
          size.width - faceEye.x,
          verticalBack ? size.height - faceEye.y : faceEye.y,
          faceEye.z,
        );
      }
    }
    try {
      _paintFace(
        canvas,
        key,
        color,
        design,
        style,
        phase,
        gpu,
        board,
        fanDiameter,
        faceEye,
      );
    } finally {
      if (verticalBack || insideRear) canvas.restore();
    }
  }

  void _paintFace(
    Canvas canvas,
    (Finish, Size, String, String) key,
    Color color,
    Enum? design,
    AssemblyStyle style,
    double phase,
    GpuDesign gpu,
    BoardDesign board,
    double? fanDiameter,
    Vec3? faceEye,
  ) {
    final (finish, size, text, zone) = key;
    var cached = _pictures[key];
    if (cached == null || cached.$1 != color || cached.$3 != design) {
      // 连续换件时限制旧型号铭牌与尺寸占用的绘图内存
      if (cached == null && _pictures.length >= 160) {
        _pictures.remove(_pictures.keys.first)!.$2.dispose();
      }
      cached?.$2.dispose();
      final recorder = ui.PictureRecorder();
      _Skin(
        Canvas(recorder),
        size.width,
        size.height,
        color,
        gpu: zone == 'gpu' ? gpu : GpuDesign.auto,
        board: zone == 'motherboard' ? board : BoardDesign.auto,
        coolerDesign: style.coolerDesign,
        ramDesign: style.ramDesign,
      ).draw(finish, text);
      cached = (color, recorder.endRecording(), design);
      _pictures[key] = cached;
    }
    canvas.drawPicture(cached.$2);
    final activeZone = zone == 'case' ? 'fans' : zone;
    final chipset =
        finish == Finish.boardArmor &&
        board == BoardDesign.active &&
        _hasActiveFan(size);
    final fans = switch (finish) {
      Finish.intake || Finish.fanBank => style.fanCount,
      Finish.exhaust || Finish.fan => 1,
      Finish.radiator => int.tryParse(text) ?? (size.width > 300 ? 3 : 2),
      Finish.graphicsFans => gpu.fans,
      Finish.graphicsTop when zone == 'gpu' && gpu == GpuDesign.flow => 1,
      Finish.boardArmor when chipset => 1,
      _ => 0,
    };
    if (fans == 0 &&
        finish != Finish.intake &&
        finish != Finish.light &&
        finish != Finish.graphics &&
        finish != Finish.pump) {
      return;
    }
    final skin = _Skin(
      canvas,
      size.width,
      size.height,
      style.color(activeZone),
      gpu: gpu,
      board: board,
      coolerDesign: style.coolerDesign,
      ramDesign: style.ramDesign,
    );
    final lights = _Light(style, activeZone, phase);
    if (fans > 0) {
      final tint = style.color(activeZone);
      final key = (
        activeZone,
        chipset
            ? board
            : zone == 'gpu'
            ? gpu
            : style.rotorDesign,
      );
      var rotor = _rotors[key];
      if (rotor == null || rotor.$1 != tint) {
        rotor?.$2.dispose();
        final recorder = ui.PictureRecorder();
        final c = Canvas(recorder);
        if (chipset) {
          _Skin(c, 120, 120, tint).rotor(blower: true);
        } else if (zone == 'gpu') {
          _Skin(c, 120, 120, tint, gpu: gpu)._cardRotor();
        } else if (style.rotorDesign != RotorDesign.auto) {
          drawRotor(c, tint, style.rotorDesign);
        } else {
          _Skin(c, 120, 120, tint).rotor();
        }
        rotor = (tint, recorder.endRecording());
        _rotors[key] = rotor;
      }
      if (chipset) {
        canvas.save();
        canvas.translate(size.width / 2, size.height / 2);
        if (style.rotateFans) canvas.rotate(phase * math.pi * 12);
        canvas.scale(size.shortestSide * 0.35 / 60);
        canvas.drawPicture(rotor.$2);
        canvas.restore();
        return;
      }
      skin.drawFans(
        finish,
        fans,
        rotor.$2,
        lights,
        style.rotateFans ? phase * math.pi * 12 : 0,
        fanDiameter,
        faceEye,
      );
      if (finish == Finish.fan && text == 'low') skin._lowProfileHub();
    }
    if (finish == Finish.intake) {
      skin.enclosureScreen(text);
    }
    if (!lights.enabled) return;
    if (finish == Finish.light && zone == 'ram') {
      skin._lightBar(lights);
    } else if (finish == Finish.light) {
      lights.bar(canvas, skin.bounds.deflate(1));
    } else if (finish == Finish.graphics) {
      lights.bar(
        canvas,
        Rect.fromLTWH(10, size.height - 5, size.width - 20, 3),
      );
    } else if (finish == Finish.pump) {
      skin._pumpLight(lights);
    }
  }

  void dispose() {
    for (final p in _pictures.values) {
      p.$2.dispose();
    }
    _pictures.clear();
    for (final part in _rotors.values) {
      part.$2.dispose();
    }
    _rotors.clear();
  }
}

class _Light {
  _Light(AssemblyStyle style, String zone, this.phase)
    : enabled =
          style.mode != GlowMode.off &&
          !style.unlit.contains(zone) &&
          style.intensity > 0,
      a = style.lightColor('lightA', zone),
      b = style.mode == GlowMode.solid
          ? style.lightColor('lightA', zone)
          : style.lightColor('lightB', zone),
      flow = style.mode == GlowMode.flow,
      level =
          style.intensity *
          (style.mode == GlowMode.breathe
              ? 0.62 + 0.38 * math.cos(phase * 2 * math.pi)
              : 1);

  final bool enabled;
  final Color a;
  final Color b;
  final bool flow;
  final double phase;
  final double level;

  List<Color> get palette => [
    a.withValues(alpha: level),
    b.withValues(alpha: level),
    a.withValues(alpha: level),
  ];

  void ring(Canvas canvas, Offset center, double radius, double thickness) {
    if (!enabled) return;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = thickness * 2.6
      ..color = a.withValues(alpha: level * 0.15);
    canvas.drawCircle(center, radius, brush);
    brush
      ..strokeWidth = thickness
      ..color = const Color(0xFFFFFFFF)
      ..shader = SweepGradient(
        colors: palette,
        transform: GradientRotation(flow ? math.pi * 2 * phase : 0.8),
      ).createShader(rect);
    canvas.drawCircle(center, radius, brush);
    brush
      ..strokeWidth = thickness * 0.28
      ..shader = null
      ..color = const Color(0xFFFFFFFF).withValues(alpha: level * 0.68);
    canvas.drawCircle(center, radius, brush);
  }

  void bar(Canvas canvas, Rect rect) {
    final ink = Paint()
      ..shader = LinearGradient(
        begin: rect.width > rect.height
            ? Alignment.centerLeft
            : Alignment.topCenter,
        end: rect.width > rect.height
            ? Alignment.centerRight
            : Alignment.bottomCenter,
        colors: flow
            ? [
                Color.lerp(
                  a,
                  b,
                  0.5 + 0.5 * math.sin(phase * math.pi * 2),
                )!.withValues(alpha: level),
                ...palette,
                b.withValues(alpha: level),
              ]
            : palette,
        transform: flow ? GradientRotation(phase * math.pi * 2) : null,
      ).createShader(rect);
    canvas.drawRect(rect, ink);
  }
}

class _Skin {
  _Skin(
    this.canvas,
    this.w,
    this.h,
    this.tone, {
    this.gpu = GpuDesign.auto,
    this.board = BoardDesign.auto,
    this.coolerDesign = CoolerDesign.auto,
    this.ramDesign = RamDesign.auto,
  });

  final GpuDesign gpu;
  final BoardDesign board;
  final CoolerDesign coolerDesign;
  final RamDesign ramDesign;

  final Canvas canvas;
  final double w;
  final double h;
  final Color tone;
  final _brush = Paint();

  late final graphite = tone;
  late final carbon = Color.lerp(
    tone,
    black,
    tone.computeLuminance() > 0.38 ? 0.16 : 0.49,
  )!;
  static const black = Color(0xFF070B12);
  late final edge = Color.lerp(tone, white, 0.33)!;
  late final alloy = Color.lerp(tone, white, 0.68)!;
  static const white = Color(0xFFF1F8FF);
  static const cyan = Color(0xFF6CF5FF);
  static const gold = Color(0xFFD6A564);
  static const pcb = Color(0xFF163D42);

  Rect get bounds => Rect.fromLTWH(0, 0, w, h);

  Paint _ink(Color color, [double thickness = 0]) => _brush
    ..shader = null
    ..color = color
    ..strokeWidth = thickness
    ..style = thickness > 0 ? PaintingStyle.stroke : PaintingStyle.fill;

  void _rect(double x, double y, double width, double height, Color color) =>
      canvas.drawRect(Rect.fromLTWH(x, y, width, height), _ink(color));

  void _line(
    double x,
    double y,
    double x1,
    double y1,
    Color color, [
    double width = 1,
  ]) => canvas.drawLine(Offset(x, y), Offset(x1, y1), _ink(color, width));

  void _disk(double x, double y, double radius, Color c, [double stroke = 0]) =>
      canvas.drawCircle(Offset(x, y), radius, _ink(c, stroke));

  void _gradient(Rect rect, List<Color> colors, {bool vertical = false}) {
    final gradient = LinearGradient(
      colors: colors,
      begin: Alignment.topLeft,
      end: vertical ? Alignment.bottomLeft : Alignment.bottomRight,
    );
    canvas.drawRect(rect, _ink(white)..shader = gradient.createShader(rect));
  }

  void _mark(String text, Rect rect, Color color) {
    if (text.isEmpty || rect.isEmpty) return;
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: 'Roboto',
          fontWeight: FontWeight.w800,
          color: color,
          letterSpacing: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final k = math.min(rect.width / tp.width, rect.height / tp.height);
    canvas.save();
    canvas.translate(rect.center.dx, rect.center.dy);
    canvas.scale(k);
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
    canvas.restore();
    tp.dispose();
  }

  void _bolt(double x, double y, [double r = 2.5]) {
    _disk(x, y, r + 0.7, black);
    _disk(x, y, r, edge);
    _line(x - r * 0.7, y, x + r * 0.7, y, black, 0.9);
    _line(x, y - r * 0.7, x, y + r * 0.7, black, 0.9);
  }

  void _screws([double inset = 5]) {
    if (math.min(w, h) < 2 * inset + 4) return;
    for (final x in [inset, w - inset]) {
      for (final y in [inset, h - inset]) {
        _bolt(x, y);
      }
    }
  }

  void _vents(Rect rect, {double gap = 6, double slant = 0}) {
    for (var x = rect.left; x <= rect.right - slant; x += gap) {
      _line(x, rect.bottom, x + slant, rect.top, black, gap * 0.52);
    }
  }

  static final _opening = Path()
    ..addOval(const Rect.fromLTWH(-56, -56, 112, 112));

  void drawFans(
    Finish finish,
    int count,
    ui.Picture rotor,
    _Light lights,
    double angle,
    double? fanDiameter,
    Vec3? faceEye,
  ) {
    for (var i = 0; i < count; i++) {
      final graphics =
          finish == Finish.graphicsFans || finish == Finish.graphicsTop;
      final fan = fanPosition(finish, w, h, count, i, diameter: fanDiameter);
      final x = graphics
          ? switch (gpu) {
              GpuDesign.blower || GpuDesign.workstation => w - h * 0.54,
              GpuDesign.flow =>
                finish == Finish.graphicsTop ? w - h * 0.54 : h * 0.54,
              GpuDesign.mini => w * 0.54,
              _ => fan.center.dx,
            }
          : fan.center.dx;
      final r = fan.radius * (graphics ? (gpu.centrifugal ? 0.79 : 0.91) : 1.0);
      if (r <= 0) continue;
      canvas.save();
      canvas.translate(x, fan.center.dy);
      canvas.scale(r / 60);
      if (graphics) {
        _disk(0, 0, 60, black);
        _disk(0, 0, 59, alloy, 2.5);
      } else {
        _rect(-60, -60, 120, 120, carbon);
        for (final a in [-53.0, 53.0]) {
          _bolt(a, -53, 3);
          _bolt(a, 53, 3);
        }
      }
      _disk(0, 0, 56.5, black);
      _disk(0, 0, 56.5, edge, 1.3);
      canvas.save();
      canvas.clipPath(_opening);
      if (faceEye != null) {
        // 叶轮退入风框，在开孔平面投影，框边与点击位置保持一致
        final depth = math.min(r * 0.17, graphics ? 5.4 : 8.0);
        final t = depth / (depth + faceEye.z);
        final shift = t * 60 / r;
        canvas.translate(
          (faceEye.x - x) * shift,
          (faceEye.y - fan.center.dy) * shift,
        );
        canvas.scale(1 - t);
      }
      canvas.save();
      canvas.rotate((graphics && i.isOdd ? -angle : angle) + i * 0.22);
      if (graphics && i.isOdd) canvas.scale(-1, 1);
      canvas.drawPicture(rotor);
      canvas.restore();
      lights.ring(canvas, Offset.zero, 16, 2.8);
      if (graphics && gpu == GpuDesign.walnut) {
        _disk(0, 0, 13, const Color(0xFF703E25));
        _disk(0, 0, 8, gold, 1.7);
      }
      canvas.restore();
      lights.ring(
        canvas,
        Offset.zero,
        52,
        graphics && gpu != GpuDesign.halo ? 3.0 : 5.5,
      );
      if (graphics && gpu == GpuDesign.halo) {
        lights.ring(canvas, Offset.zero, 62, 2.2);
      }
      if (graphics && gpu == GpuDesign.mesh) {
        _disk(0, 0, 58, alloy, 2.4);
        for (var j = 0; j < 3; j++) {
          _line(0, -56, 0, -17, black, 6);
          _line(0, -56, 0, -17, edge, 3.6);
          canvas.rotate(2 * math.pi / 3);
        }
        _disk(0, 0, 13, carbon);
        _honeycomb(const Rect.fromLTWH(-10, -10, 20, 20), 3.3, alloy);
      } else if (graphics && gpu == GpuDesign.walnut) {
        _disk(0, 0, 57.5, gold, 2);
      }
      canvas.restore();
    }
  }

  void rotor({bool blower = false}) {
    if (blower) {
      _disk(0, 0, 58, black);
      _disk(0, 0, 46, carbon);
      for (var i = 0; i < 32; i++) {
        _line(1, -44, 6, -24, edge, 3.2);
        canvas.rotate(math.pi / 16);
      }
      _disk(0, 0, 24, black);
      _disk(0, 0, 20, graphite);
      _disk(0, 0, 9, edge);
      return;
    }
    _disk(0, 0, 58, black);
    const circle = Rect.fromLTWH(-60, -60, 120, 120);
    canvas.drawCircle(
      Offset.zero,
      53,
      _ink(white)
        ..shader = RadialGradient(
          colors: [
            Color.lerp(edge, black, 0.48)!,
            black,
            Color.lerp(tone, black, 0.49)!,
          ],
        ).createShader(circle),
    );
    final blade = Path()
      ..moveTo(0, -10)
      ..cubicTo(16, -12, 39, -27, 34, -36)
      ..quadraticBezierTo(23, -47, 13, -48)
      ..quadraticBezierTo(15, -28, -8, -11)
      ..close();
    final bladePaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          alloy,
          Color.lerp(tone, const Color(0xFF8CA2C6), 0.22)!,
          Color.lerp(carbon, black, 0.4)!,
        ],
      ).createShader(const Rect.fromLTWH(-10, -52, 48, 44));
    for (var i = 0; i < 9; i++) {
      canvas.drawPath(blade, bladePaint);
      canvas.rotate(2 * math.pi / 9);
    }
    _disk(0, 0, 53, edge, 2);
    _disk(0, 0, 14.5, black);
    _disk(0, 0, 11, edge);
    _disk(0, 0, 7.5, black);
    _disk(0, 0, 4, white);
  }

  // 木纹录入静态贴图，转叶和光效重绘时复用
  void _walnut(Rect rect, {bool vertical = false}) {
    canvas.save();
    canvas.translate(rect.left, rect.top);
    if (vertical) {
      canvas.translate(rect.width, 0);
      canvas.rotate(math.pi / 2);
    }
    final width = vertical ? rect.height : rect.width;
    final height = vertical ? rect.width : rect.height;
    final cut = Rect.fromLTWH(0, 0, width, height);
    canvas.clipRect(cut);
    _gradient(cut, const [
      Color(0xFF623420),
      Color(0xFFAE7041),
      Color(0xFF824827),
      Color(0xFF513022),
    ]);
    for (var i = 0; i < height / 2 + 1; i++) {
      final y = i * 2.0;
      final rise = math.sin(i * 0.36) * 3;
      canvas.drawPath(
        Path()
          ..moveTo(0, y)
          ..cubicTo(
            width * 0.36,
            y + rise,
            width * 0.66,
            y - rise * 1.5,
            width,
            y + 0.8,
          ),
        _ink(i.isOdd ? const Color(0x77FDD09C) : const Color(0x88512E18), 0.6),
      );
    }
    for (var y = 0.0; y <= height; y += 9) {
      _line(0, y, width, y, const Color(0xFF372016), 1.5);
      _line(0, y + 1, width, y + 1, const Color(0xFFE2A76E), 0.7);
    }
    canvas.restore();
  }

  void _honeycomb(Rect rect, double radius, Color fill) {
    final holes = Path();
    final pitch = radius * 1.732;
    final r = radius * 0.82;
    for (var i = 0; ; i++) {
      final x = rect.left + radius + i * radius * 1.5;
      if (x + r > rect.right) break;
      final top = rect.top + pitch * (i.isEven ? 0.5 : 1.0);
      for (var y = top; y + r * 0.866 < rect.bottom; y += pitch) {
        holes
          ..moveTo(x - r, y)
          ..lineTo(x - r * 0.5, y - r * 0.866)
          ..lineTo(x + r * 0.5, y - r * 0.866)
          ..lineTo(x + r, y)
          ..lineTo(x + r * 0.5, y + r * 0.866)
          ..lineTo(x - r * 0.5, y + r * 0.866)
          ..close();
      }
    }
    canvas.drawPath(holes, _ink(fill));
  }

  void _copperPipe(Path path, double size) {
    canvas.drawPath(path.shift(const Offset(1.2, 1.5)), _ink(black, size + 1));
    canvas.drawPath(path, _ink(const Color(0xFF70391B), size));
    canvas.drawPath(path, _ink(const Color(0xFFE08C49), size * 0.78));
    canvas.drawPath(
      path.shift(Offset(-size * 0.08, -size * 0.12)),
      _ink(const Color(0xFFFFDA98), size * 0.23),
    );
  }

  void draw(Finish finish, String text) {
    canvas.clipRect(bounds);
    _gradient(bounds, [Color.lerp(tone, white, 0.12)!, graphite, carbon]);
    switch (finish) {
      case Finish.frame:
        if ((gpu != GpuDesign.auto || board != BoardDesign.auto) &&
            math.min(w, h) <= 7) {
          _laminateEdge();
        }
        break;
      case Finish.nameplate:
        _gradient(bounds, [carbon, graphite, carbon], vertical: true);
        _rect(6, 5, w - 12, h - 10, carbon);
        final textColor = carbon.computeLuminance() > 0.32 ? black : white;
        _mark(text, Rect.fromLTWH(18, h * 0.20, w - 36, h * 0.60), textColor);
        _bolt(10, h / 2, 2.5);
        _bolt(w - 10, h / 2, 2.5);
      case Finish.panel:
        _rect(10, 16, w - 20, h - 32, carbon);
        for (var y = 40.0; y < h - 20; y += 31) {
          _line(18, y, w - 21, y, graphite, 1.2);
        }
        for (var i = 0; i < 3; i++) {
          _rect(w - 93, 46 + i * 90.0, 27, 66, black);
          _line(w - 93, 46 + i * 90.0, w - 93, 112 + i * 90.0, edge, 2);
        }
        _screws(9);
      case Finish.mesh:
      case Finish.solidPanel:
        enclosurePanel(text, finish == Finish.mesh);
      case Finish.beam:
        _frameBeam();
      case Finish.chassisTrim:
        _trim();
      case Finish.intake:
      case Finish.fanBank:
        _gradient(bounds, [carbon, graphite]);
        _line(9, 10, 9, h - 10, edge, 2);
        _line(w - 9, 10, w - 9, h - 10, edge, 2);
        _screws(7);
      case Finish.exhaust:
        enclosureRear(text);
      case Finish.roof:
        enclosureRoof(text);
      case Finish.rail:
        if (h > w) {
          _line(w / 2, 4, w / 2, h - 4, black, 1.3);
          _bolt(w / 2, 12);
          _bolt(w / 2, h - 12);
        } else {
          _line(4, h * 0.55, w - 4, h * 0.55, black);
          _bolt(10, h / 2);
          _bolt(w - 10, h / 2);
        }
      case Finish.motherboard:
        _boardFront(text);
      case Finish.boardBack:
        _boardBack(text);
      case Finish.boardArmor:
        _armor();
      case Finish.socket:
        _socket();
      case Finish.chip:
      case Finish.am5Chip:
        _processor(text, finish == Finish.am5Chip);
      case Finish.chipEdge:
        _chipEdge();
      case Finish.capNut:
        _capNut();
      case Finish.contacts:
        _contacts();
      case Finish.metal:
        _gradient(bounds, [alloy, edge, graphite]);
        _line(2, 2, w - 2, 2, white);
        _screws(6);
        if (w > 70 && h > 65) {
          for (var x = 6.0; x < w * 0.53; x += 5) {
            _line(x, h - 14, x + w * 0.37, h - 14 - w * 0.5, carbon, 2);
          }
        }
      case Finish.dimm:
        _expansionSlot();
      case Finish.memory:
        _memory(text);
      case Finish.light:
        _rect(1, 1, w - 2, h - 2, carbon);
      case Finish.m2:
        _stick(text);
      case Finish.hardDrive:
        _hardDisk(text);
      case Finish.solidState:
        _solidState(text);
      case Finish.sataPins:
        _sataPins();
      case Finish.riser:
        _rect(0, 0, w, h, pcb);
        for (var i = 1.0; i < w - 2; i += 1.7) {
          if ((i - w * 0.18).abs() > 2) _rect(i, 0, 1, h * 0.88, gold);
        }
      case Finish.disk:
        _rect(5, 1, w - 10, h - 2, carbon);
        _mark(
          text.split('|').first,
          Rect.fromLTWH(11, h * 0.15, w * 0.6, h * 0.7),
          alloy,
        );
        _bolt(w - 10, h / 2, math.min(2, h / 6));
      case Finish.power:
        _powerLabel(text);
      case Finish.grille when gpu != GpuDesign.auto:
      case Finish.fins when gpu != GpuDesign.auto:
        _cardDuct();
      case Finish.grille:
        if (w > 9 && h > 9) _vents(bounds.deflate(4), gap: 5);
      case Finish.graphics:
        _cardRim(text.split('|').first);
        _retailPrint(text, finish);
      case Finish.graphicsTop:
        _cardBack();
        _retailPrint(text, finish);
      case Finish.graphicsFans:
        _shroud(false);
        _retailPrint(text, finish);
      case Finish.radiator:
        break;
      case Finish.radiatorSide:
        _radiatorCore();
      case Finish.towerCap:
        _towerCap();
      case Finish.fins:
        _gradient(bounds, [edge, graphite]);
        _vents(bounds.deflate(1), gap: 3);
      case Finish.fan:
        break;
      case Finish.pump:
        _pump();
      case Finish.ioHousing:
        _ioHousing();
      case Finish.powerSocket:
        _atxSocket(text);
      case Finish.plug when gpu != GpuDesign.auto || board != BoardDesign.auto:
        _powerWall(text);
      case Finish.plug:
        for (var y = 2.0; y + 2 < h; y += 8) {
          for (var x = 2.0; x + 2 < w; x += 8) {
            _rect(x, y, 5, 5, black);
            _rect(x + 1, y + 1, 2, 2, edge);
          }
        }
      case Finish.port:
        if (gpu != GpuDesign.auto) {
          _cardBracket(text);
        } else if (board != BoardDesign.auto) {
          _boardPorts();
        } else {
          for (var y = 14.0; y < h - 18; y += 20) {
            _rect(w * 0.2, y, w * 0.6, 12, black);
            _rect(w * 0.26, y + 3, w * 0.48, 4, edge);
          }
          _screws();
        }
    }
    canvas.drawRect(bounds.deflate(0.35), _ink(const Color(0xFF111823), 0.7));
    _line(0, 0.7, w, 0.7, const Color(0x707F8FA7), 1);
  }
}
