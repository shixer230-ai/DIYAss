part of 'surfaces.dart';

extension _CardSurfaces on _Skin {
  void _retailPrint(String data, Finish face) {
    final fields = data.split('|');
    if (fields.length < 2 || fields[1].trim().isEmpty) return;
    final tag = fields[1].trim();
    final accent = switch (tag) {
      _ when tag.contains('PULSE') || tag.contains('GAMING') => const Color(
        0xFFDA5255,
      ),
      _ when tag.contains('SUPRIM') => _Skin.gold,
      _ when tag.contains('PURE') => _Skin.white,
      _ when tag.contains('NITRO') => const Color(0xFF60D7F8),
      _ when tag.contains('SHADOW') => edge,
      _ => alloy,
    };
    void stencil(Rect box, {bool inverted = false}) {
      canvas.save();
      canvas.translate(box.center.dx, box.center.dy);
      if (inverted) canvas.rotate(math.pi);
      final plaque = Rect.fromCenter(
        center: Offset.zero,
        width: box.width,
        height: box.height,
      );
      final padding = math.min(box.height * 0.12, 1.5);
      final pad = Color.lerp(carbon, _Skin.black, 0.52)!;
      _gradient(plaque, [
        pad,
        Color.lerp(graphite, _Skin.black, 0.56)!,
        pad,
      ], vertical: true);
      _line(
        plaque.left,
        plaque.top + padding,
        plaque.left,
        plaque.bottom - padding,
        accent,
        1.7,
      );
      _mark(tag, plaque.deflate(padding), _Skin.white);
      canvas.restore();
    }

    if (face == Finish.graphics) {
      if (h >= 28 && w > 150) {
        final span = w * 0.20;
        stencil(
          Rect.fromCenter(
            center: Offset(w * 0.132, h * 0.47),
            width: span,
            height: math.min(11, h * 0.27),
          ),
        );
      }
      return;
    }
    if (face == Finish.graphicsTop) {
      final bar = Rect.fromLTWH(w * 0.085, h * 0.061, w * 0.41, h * 0.123);
      stencil(bar, inverted: fields.first == 'vertical');
      for (var i = 0; i < 3; i++) {
        final x = w * (0.53 + i * 0.028);
        _line(x, h * 0.86, x + 6, h * 0.75, accent, 2.6);
      }
      return;
    }
    if (gpu == GpuDesign.mini) {
      canvas.save();
      canvas.translate(17, h * 0.5);
      canvas.rotate(-math.pi / 2);
      stencil(
        Rect.fromCenter(center: Offset.zero, width: h * 0.73, height: 14),
      );
      canvas.restore();
      return;
    }
    final radius =
        math.min((w - 6) / math.max(1, gpu.fans) / 2, (h - 6) / 2) *
        (gpu == GpuDesign.halo ? 0.985 : 0.935);
    final rim = (h * 0.5 - radius - 1).clamp(4.7, 14.0);
    final width = math.min(w * 0.49, math.max(56.0, tag.length * rim * 0.61));
    stencil(
      Rect.fromCenter(
        center: Offset(w / 2, 0.8 + rim / 2),
        width: width,
        height: rim,
      ),
    );
    if (tag.contains('PULSE')) {
      final y = h - 3.2;
      final pulse = Path()
        ..moveTo(9, y)
        ..lineTo(w * 0.44, y)
        ..lineTo(w * 0.482, y - 3)
        ..lineTo(w * 0.496, y + 1)
        ..lineTo(w * 0.511, y - 6)
        ..lineTo(w * 0.54, y)
        ..lineTo(w - 9, y);
      canvas.drawPath(pulse, _ink(accent, 1.4));
    } else if (tag.contains('NITRO')) {
      _honeycomb(Rect.fromLTWH(10, h - rim, w - 20, rim - 0.5), 2.4, accent);
    } else {
      for (final sign in [-1, 1]) {
        for (var i = 0; i < 3; i++) {
          final x = w / 2 + sign * (width / 2 + 6 + 4 * i);
          _line(x, rim, x + sign * rim * 0.33, 2, accent, 1.7);
        }
        _line(
          w / 2 + sign * 15,
          h - 2.7,
          w / 2 + sign * (w * 0.5 - 11),
          h - 2.7,
          accent,
          1.4,
        );
      }
    }
  }

  Color get _cream => Color.lerp(tone, const Color(0xFFFAE6BD), 0.77)!;
  static const _bronze = Color(0xFF815237);

  void _cardRotor() {
    if (gpu.centrifugal) {
      final count = gpu == GpuDesign.workstation ? 41 : 33;
      _disk(0, 0, 58, _Skin.black);
      _disk(0, 0, 49, carbon);
      final vane = Path()
        ..moveTo(-1, -22)
        ..quadraticBezierTo(0, -36, 8, -47)
        ..lineTo(11, -46)
        ..quadraticBezierTo(4, -36, 2, -22)
        ..close();
      for (var i = 0; i < count; i++) {
        canvas.drawPath(vane, _ink(edge));
        _line(8, -46, 11, -46, alloy, 1);
        canvas.rotate(2 * math.pi / count);
      }
      _disk(0, 0, 23, _Skin.black);
      _disk(0, 0, 21, graphite);
      _disk(0, 0, 18, gpu == GpuDesign.workstation ? _Skin.gold : alloy, 1);
      _disk(0, 0, 8, carbon);
      _disk(0, 0, 4, edge);
      return;
    }
    final vintage = gpu == GpuDesign.retro;
    final blades = switch (gpu) {
      GpuDesign.walnut || GpuDesign.retro => 7,
      GpuDesign.flow || GpuDesign.quad => 11,
      GpuDesign.lowProfile => 13,
      _ => 9,
    };
    const disk = Rect.fromLTWH(-60, -60, 120, 120);
    _disk(0, 0, 58, _Skin.black);
    _disk(0, 0, 56, edge, 1.8);
    canvas.drawCircle(
      Offset.zero,
      51,
      _ink(_Skin.white)
        ..shader = RadialGradient(
          colors: [carbon, _Skin.black, Color.lerp(carbon, _Skin.black, 0.35)!],
        ).createShader(disk),
    );
    final sweep = 53 * math.pi * 2 / blades;
    final blade = Path()
      ..moveTo(-4, -11)
      ..cubicTo(5, -17, sweep * 0.45, -28, sweep * 0.27, -49)
      ..quadraticBezierTo(-1, -54, -sweep * 0.46, -47)
      ..cubicTo(-sweep * 0.16, -31, -sweep * 0.39, -22, -9, -12)
      ..close();
    final highlight = Path()
      ..moveTo(0, -17)
      ..quadraticBezierTo(sweep * 0.33, -30, sweep * 0.26, -48);
    final bladePaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: vintage
            ? [_bronze, _cream, _bronze]
            : [carbon, alloy, graphite, edge],
      ).createShader(Rect.fromLTWH(-sweep * 0.5, -52, sweep * 0.9, 48));
    for (var i = 0; i < blades; i++) {
      canvas.drawPath(blade, bladePaint);
      canvas.drawPath(
        highlight,
        _ink(_Skin.white.withValues(alpha: 0.38), 1.1),
      );
      canvas.rotate(2 * math.pi / blades);
    }
    _disk(0, 0, 52, edge, 1.8);
    _disk(0, 0, 16, _Skin.black);
    _disk(0, 0, 13.4, vintage ? _cream : alloy);
    _disk(0, 0, 11.7, vintage ? _bronze : carbon);
    _disk(0, 0, 9.2, vintage ? _cream : edge, 1);
    _disk(0, 0, 4.2, vintage ? _cream : alloy);
  }

  void _retroFrame() {
    _gradient(bounds, [_cream, _bronze, _cream], vertical: true);
    _rect(4, 4, w - 8, h - 8, _bronze);
    for (var i = 0; i < 2; i++) {
      final x = (0.25 + i * 0.5) * w;
      final frame = Rect.fromCenter(
        center: Offset(x, h / 2),
        width: w / 2 - 11,
        height: h - 10,
      );
      _gradient(frame, [_cream, Color.lerp(_cream, _bronze, 0.15)!, _cream]);
      _disk(x, h / 2, h * 0.453, _bronze);
      _disk(x, h / 2, h * 0.434, _Skin.gold, 1.8);
      for (final a in [-1, 1]) {
        for (final b in [-1, 1]) {
          final u = x + a * frame.width * 0.421,
              v = h / 2 + b * frame.height * 0.42;
          _disk(u, v, 6.4, _bronze);
          _bolt(u, v, 2.6);
        }
      }
    }
    for (final x in [w * 0.5 - 1, w * 0.5 + 1]) {
      _line(x, 9, x, h - 9, _Skin.gold, 0.8);
    }
  }

  void _waterBlock() {
    _gradient(bounds, [alloy, edge, graphite, alloy]);
    _rect(6, 6, w - 12, h - 12, carbon);
    for (var i = 0; i < 6; i++) {
      final y = 18.0 + 14 * i;
      _rect(8, y, 11, 10, _Skin.black);
      _rect(9, y + 1, 9, 8, graphite);
      _rect(w - 34, y, 15, 10, _Skin.black);
      _rect(w - 33, y + 1, 13, 8, edge);
    }
    final plate = Rect.fromLTWH(w * 0.24, h * 0.24, w * 0.44, h * 0.56);
    _gradient(plate, [
      const Color(0xFFE78B4E),
      const Color(0xFFFFE0B2),
      const Color(0xFF9B562D),
    ]);
    _vents(plate.deflate(5), gap: 2.2);
    final coolant = Color.lerp(tone, _Skin.cyan, 0.6)!;
    final manifold = Rect.fromLTRB(w * 0.39 + 1, 43, w * 0.52 - 1, 61);
    _gradient(manifold, [edge, alloy, edge], vertical: true);
    _gradient(manifold.deflate(2), [carbon, coolant, carbon], vertical: true);
    for (final sign in [-1, 1]) {
      final x = (sign < 0 ? 0.39 : 0.52) * w;
      final port = x + sign * 55;
      final path = Path()
        ..moveTo(x, 0)
        ..lineTo(x, 15)
        ..quadraticBezierTo(x, 22, x + sign * 10, 22)
        ..lineTo(port, 22)
        ..quadraticBezierTo(port + sign * 10, 22, port + sign * 10, 31)
        ..lineTo(port + sign * 10, 83)
        ..quadraticBezierTo(port + sign * 10, 96, port, 96)
        ..lineTo(x, 96)
        ..quadraticBezierTo(x - sign * 8, 96, x - sign * 8, 84)
        ..lineTo(x - sign * 8, 52);
      canvas.drawPath(path, _ink(_Skin.black, 14));
      canvas.drawPath(path, _ink(alloy, 11.5));
      canvas.drawPath(path, _ink(carbon, 9));
      canvas.drawPath(path, _ink(coolant.withValues(alpha: 0.69), 6));
      canvas.drawPath(
        path.shift(const Offset(-1, -1)),
        _ink(_Skin.white.withValues(alpha: 0.54), 1.2),
      );
      _disk(x, 11, 9.2, _Skin.black);
      _disk(x, 11, 7.2, alloy, 2.1);
      _disk(x, 11, 4.7, coolant);
    }
    for (var x = manifold.left + 4; x < manifold.right - 3; x += 2.3) {
      _line(x, manifold.top + 1, x, manifold.bottom - 1, _Skin.gold, 0.8);
    }
    _gradient(bounds.deflate(4), [
      _Skin.white.withValues(alpha: 0.28),
      _Skin.white.withValues(alpha: 0.03),
      _Skin.white.withValues(alpha: 0.2),
      _Skin.white.withValues(alpha: 0.07),
    ]);
    canvas.drawRect(
      bounds.deflate(4),
      _ink(_Skin.white.withValues(alpha: 0.65), 1.2),
    );
    final glare = Path()
      ..moveTo(w * 0.66, 4)
      ..lineTo(w * 0.83, 4)
      ..lineTo(w * 0.42, h - 4)
      ..lineTo(w * 0.25, h - 4)
      ..close();
    canvas.drawPath(glare, _ink(_Skin.white.withValues(alpha: 0.08)));
    for (final x in [w * 0.22, w * 0.7]) {
      for (final y in [h * 0.32, h * 0.74]) {
        _bolt(x, y);
      }
    }
  }

  void _passiveSink() {
    _gradient(bounds, [edge, graphite, carbon]);
    _vents(bounds.deflate(4), gap: 4);
    for (final flip in [false, true]) {
      canvas.save();
      if (flip) {
        canvas.translate(w, h);
        canvas.rotate(math.pi);
      }
      for (var i = 0; i < 3; i++) {
        final y = 12.0 + i * 11;
        final x = 18.0 + i * 23;
        _copperPipe(
          Path()
            ..moveTo(x, 2)
            ..lineTo(x, y - 6)
            ..quadraticBezierTo(x, y, x + 8, y)
            ..lineTo(w - x * 0.72 - 10, y)
            ..relativeQuadraticBezierTo(10, 0, 10, 9)
            ..lineTo(w - x * 0.72, h / 2),
          7.6,
        );
      }
      canvas.restore();
    }
    _gradient(Rect.fromLTWH(4, h / 2 - 11, w - 8, 22), [
      _Skin.black,
      Color.lerp(carbon, _Skin.black, 0.65)!,
      _Skin.black,
    ]);
    _mark('PASSIVE', Rect.fromLTWH(15, h / 2 - 6, w - 30, 12), _Skin.gold);
    _bolt(13, h / 2);
    _bolt(w - 13, h / 2);
  }

  void _shroud(bool back) {
    _gradient(bounds, [edge, graphite, carbon]);
    switch (gpu) {
      case GpuDesign.auto:
      case GpuDesign.dual:
        for (final x in [w * 0.12, w * 0.61]) {
          _line(x, 0, x - h * 0.42, h, carbon, 21);
          _line(x + 12, 0, x - h * 0.42 + 12, h, alloy, 3);
        }
      case GpuDesign.mini:
        _vents(Rect.fromLTWH(6, 9, 24, h - 18), gap: 4);
        _rect(w - 16, 7, 5, h - 14, alloy);
      case GpuDesign.triple:
        final span = w / 3;
        final inset = math.min(19.0, h * 0.145);
        for (var i = 0; i < 3; i++) {
          final x = (i + 0.5) * span;
          for (final b in [0.0, h]) {
            final sign = b == 0 ? 1 : -1;
            canvas.drawPath(
              Path()
                ..moveTo(x - span * 0.49, b)
                ..lineTo(x - span * 0.24, b + sign * inset)
                ..lineTo(x + span * 0.21, b + sign * inset)
                ..lineTo(x + span * 0.49, b)
                ..close(),
              _ink(edge),
            );
            _line(
              x - span * 0.33,
              b + sign * inset * 0.27,
              x + span * 0.33,
              b + sign * inset * 0.27,
              carbon,
              inset * 0.26,
            );
          }
        }
      case GpuDesign.blower:
        _rect(6, 6, w - h - 6, h - 12, carbon);
        _vents(Rect.fromLTWH(12, 14, w - h - 20, h - 28), gap: 5, slant: 21);
        _line(10, h * 0.55, w - h, h * 0.55, graphite, 15);
        _line(10, h * 0.55, w - h, h * 0.55, alloy, 2.5);
        _disk(w - h * 0.54, h / 2, h * 0.465, edge);
      case GpuDesign.flow:
        _rect(0, 0, w, h, carbon);
        _vents(bounds.deflate(6), gap: 3.5);
        for (final y in [0.0, h]) {
          _line(w * 0.27, y, w * 0.73, h - y, alloy, 12);
          _line(0, y == 0 ? 4 : h - 4, w, y == 0 ? 4 : h - 4, alloy, 7);
        }
        _disk(back ? w - h * 0.54 : h * 0.54, h * 0.5, h * 0.49, edge);
      case GpuDesign.halo:
        _gradient(bounds, [carbon, edge, carbon], vertical: true);
        for (var i = 0; i < 3; i++) {
          _disk((i + 0.5) * w / 3, h / 2, w / 6 - 1.5, alloy, 2.6);
        }
      case GpuDesign.walnut:
        _walnut(bounds.deflate(3));
        for (final y in [3.0, h - 3]) {
          _line(3, y, w - 3, y, _Skin.gold, 1.8);
        }
        for (final x in [w * 0.25, w * 0.75]) {
          _disk(x, h / 2, h * 0.456, _Skin.gold);
        }
      case GpuDesign.mesh:
        _gradient(bounds, [alloy, graphite, edge]);
        _honeycomb(bounds.deflate(3), 5.7, _Skin.black);
        for (var i = 0; i < 3; i++) {
          _disk((i + 0.5) * w / 3, h / 2, w / 6 - 2, graphite);
        }
      case GpuDesign.copper:
        _passiveSink();
      case GpuDesign.lowProfile:
        _vents(bounds.deflate(4), gap: 3.8);
        for (final x in [w * 0.25, w * 0.75]) {
          _disk(x, h / 2, h * 0.487, alloy);
          _disk(x, h / 2, h * 0.45, carbon);
        }
        _rect(w * 0.5 - 8, 1, 16, h - 2, graphite);
        for (var i = -1; i < 2; i++) {
          _line(
            w * 0.5 - 6,
            h * 0.6 + i * 7,
            w * 0.5 + 6,
            h * 0.4 + i * 7,
            alloy,
            3.3,
          );
        }
      case GpuDesign.workstation:
        _gradient(bounds.deflate(3), [carbon, graphite, edge], vertical: true);
        final center = w - h * 0.54;
        _rect(6, 8, 14, h - 16, carbon);
        _vents(Rect.fromLTWH(9, 11, 10, h - 22), gap: 2.5);
        for (final y in [16.0, h - 18]) {
          _line(18, y, center, y, _Skin.black, 4);
          _line(18, y, center, y, alloy, 1);
        }
        _line(22, h - 16, center, h - 16, _Skin.gold, 1.8);
        _disk(center, h / 2, h * 0.454, _Skin.black);
        _disk(center, h / 2, h * 0.442, _Skin.gold, 2);
        _disk(center, h / 2, h * 0.418, alloy, 1.5);
        _mark('PRO', Rect.fromLTWH(27, h * 0.41, w * 0.22, h * 0.18), alloy);
      case GpuDesign.waterBlock:
        _waterBlock();
      case GpuDesign.quad:
        _gradient(bounds, [
          carbon,
          edge,
          graphite,
          edge,
          carbon,
        ], vertical: true);
        _vents(bounds.deflate(3), gap: 4.3);
        for (final y in [0.0, h - 17]) {
          _gradient(Rect.fromLTWH(0, y, w, 17), [graphite, edge, graphite]);
          _line(3, y + 7, w - 3, y + 7, carbon, 4);
          _line(3, y + 11, w - 3, y + 11, alloy, 1.5);
        }
        for (var i = 0; i < 4; i++) {
          final x = (i + 0.5) * w / 4;
          for (final s in [-1, 1]) {
            _line(x - 24, h / 2 + s * 52, x + 24, h / 2 + s * 52, alloy, 4);
            _line(x - 25, h / 2 + s * 51, x + 25, h / 2 + s * 51, graphite, 2);
          }
          _disk(x, h / 2, w / 8, graphite);
          _disk(x, h / 2, w / 8 - 1, alloy, 1.8);
        }
      case GpuDesign.retro:
        _retroFrame();
    }
    _screws(5);
  }

  void _cardDuct() {
    final tall = h > w;
    final span = tall ? h : w;
    final depth = tall ? w : h;
    canvas.save();
    if (tall) {
      canvas.translate(0, h);
      canvas.rotate(-math.pi / 2);
    }
    final face = Rect.fromLTWH(0, 0, span, depth);
    _gradient(face, [edge, graphite, carbon], vertical: true);
    final core = face.deflate(4);
    if (gpu == GpuDesign.waterBlock) {
      _gradient(face, [edge, alloy, carbon, alloy, graphite], vertical: true);
      _line(0, depth * 0.32, span, depth * 0.32, _Skin.black, 1.5);
      _line(
        0,
        depth * 0.58,
        span,
        depth * 0.58,
        Color.lerp(tone, _Skin.cyan, 0.56)!,
        2.5,
      );
      _line(0, depth * 0.65, span, depth * 0.65, _Skin.white, 0.75);
    } else if (gpu.centrifugal) {
      _gradient(core, [graphite, carbon, graphite]);
      _line(4, depth * 0.68, span - 4, depth * 0.68, edge, 1.25);
      if (gpu == GpuDesign.workstation) {
        _line(4, depth * 0.76, span - 4, depth * 0.76, _Skin.gold, 0.9);
      }
    } else {
      _gradient(core, [edge, alloy, edge], vertical: true);
      if (gpu == GpuDesign.mesh) {
        _honeycomb(core, 4.5, _Skin.black);
      } else {
        _vents(core, gap: 3.1);
      }
      if (gpu == GpuDesign.retro || gpu == GpuDesign.walnut) {
        _rect(1, 1, span - 2, 3, gpu == GpuDesign.retro ? _cream : _bronze);
        _rect(
          1,
          depth - 4,
          span - 2,
          3,
          gpu == GpuDesign.retro ? _cream : _bronze,
        );
      }
      if (span <= 146 && gpu != GpuDesign.mesh) {
        final pipes = depth > 38 ? 5 : 3;
        for (var i = 0; i < pipes; i++) {
          final x = (i + 1) * span / (pipes + 1);
          final y = depth * (i.isEven ? 0.44 : 0.6);
          _disk(x, y, 4.65, _Skin.black);
          _disk(x, y, 3.85, _bronze);
          _disk(x - 0.4, y - 0.4, 3.15, _Skin.gold);
          _disk(x, y, 1.8, _bronze);
          _line(x - 1.2, y - 1.8, x + 1.2, y - 1.8, _cream, 0.8);
        }
      }
    }
    _bolt(5, depth * 0.5, 1.95);
    _bolt(span - 5, depth * 0.5, 1.95);
    canvas.restore();
  }

  void _cardRim(String text) {
    _gradient(bounds, [edge, carbon, graphite], vertical: true);
    final left = Rect.fromLTWH(5, 4, w * 0.225, h - 11);
    final right = Rect.fromLTWH(w * 0.75, 4, w * 0.225, h - 11);
    for (final rect in [left, right]) {
      _gradient(rect, [carbon, edge, graphite]);
      switch (gpu) {
        case GpuDesign.walnut:
          _walnut(rect);
          _line(
            rect.left,
            rect.bottom,
            rect.right,
            rect.bottom,
            _Skin.gold,
            1.5,
          );
        case GpuDesign.mesh:
          _honeycomb(rect, 4.5, _Skin.black);
          _line(
            rect.left,
            rect.top,
            rect.right,
            rect.top,
            const Color(0xFFFFAC24),
            2.2,
          );
        case GpuDesign.copper:
          _vents(rect, gap: 3);
          for (final y in [9.0, h - 14]) {
            _copperPipe(
              Path()
                ..moveTo(rect.left, y)
                ..lineTo(rect.right, y),
              5.6,
            );
          }
        case GpuDesign.flow:
          _vents(rect, gap: 3);
          for (final y in [1.0, h - 3]) {
            _line(rect.left, y, rect.right, h - y, alloy, 5.5);
          }
        case GpuDesign.halo:
          _vents(rect, gap: 3);
          for (final x in [0.19, 0.5, 0.81]) {
            _disk(
              rect.left + x * rect.width,
              rect.center.dy,
              h * 0.137,
              alloy,
              2.4,
            );
          }
        case GpuDesign.waterBlock:
          _gradient(rect, [alloy, graphite, alloy], vertical: true);
          _line(
            rect.left,
            rect.center.dy,
            rect.right,
            rect.center.dy,
            Color.lerp(tone, _Skin.cyan, 0.63)!,
            3,
          );
        case GpuDesign.retro:
          _rect(rect.left, rect.top, rect.width, rect.height, _cream);
          for (var offset = 3.0; offset < rect.width - 5; offset += 6) {
            _line(
              rect.left + offset,
              rect.bottom - 1,
              rect.left + offset + 3,
              rect.top + 1,
              _bronze,
              3.5,
            );
          }
        case GpuDesign.workstation:
          _line(
            rect.left,
            rect.center.dy,
            rect.right,
            rect.center.dy,
            _Skin.gold,
            1.5,
          );
        default:
          _vents(
            rect,
            gap: gpu == GpuDesign.quad ? 3 : 4,
            slant: gpu.centrifugal || gpu == GpuDesign.lowProfile ? 0 : 10,
          );
          if (gpu == GpuDesign.triple || gpu == GpuDesign.quad) {
            _line(rect.left, rect.bottom, rect.left + 10, rect.top, alloy, 2.2);
            _line(
              rect.right - 10,
              rect.bottom,
              rect.right,
              rect.top,
              alloy,
              2.2,
            );
          }
          if (gpu == GpuDesign.mini || gpu == GpuDesign.lowProfile) {
            _line(
              rect.left,
              rect.center.dy,
              rect.right,
              rect.center.dy,
              edge,
              2,
            );
          }
      }
    }
    final label = gpu == GpuDesign.waterBlock
        ? Rect.fromLTRB(9, 2, w * 0.34, h - 6)
        : Rect.fromLTRB(w * 0.253, 2, w * 0.74, h - 6);
    final cut = math.min(8.0, label.height * 0.30);
    final panel = Path()
      ..moveTo(label.left + cut, label.top)
      ..lineTo(label.right, label.top)
      ..lineTo(label.right - cut, label.bottom)
      ..lineTo(label.left, label.bottom)
      ..close();
    canvas.drawPath(panel, _ink(carbon));
    canvas.drawPath(panel, _ink(edge, 1));
    _mark(
      text,
      Rect.fromLTRB(
        label.left + cut,
        label.top + 1.2,
        label.right - cut,
        label.bottom - 1.2,
      ),
      carbon.computeLuminance() > 0.28 ? _Skin.black : _Skin.white,
    );
    _line(2, 1.4, w - 2, 1.4, alloy, 0.8);
    _screws(5);
  }

  void _cardBack() {
    _gradient(bounds, [edge, graphite, carbon]);
    if (gpu == GpuDesign.flow) {
      _shroud(true);
      return;
    }
    if (gpu == GpuDesign.copper) {
      _vents(bounds.deflate(5), gap: 4.6);
      for (final y in [h * 0.2, h * 0.48, h * 0.76]) {
        _copperPipe(
          Path()
            ..moveTo(8, y)
            ..lineTo(w - 8, y),
          6,
        );
      }
      _screws();
      return;
    }
    final cut = Rect.fromLTWH(w * 0.64, h * 0.13, w * 0.317, h * 0.74);
    _gradient(cut, [carbon, edge, graphite]);
    switch (gpu) {
      case GpuDesign.mesh:
        _honeycomb(cut, 6, _Skin.black);
        _line(w * 0.58, 0, w * 0.46, h, const Color(0xFFFFAC24), 7);
      case GpuDesign.workstation:
        _gradient(cut, [graphite, carbon]);
        _line(18, h - 10, w - 11, h - 10, _Skin.gold, 2);
        _vents(cut.deflate(10), gap: 3.5);
      case GpuDesign.waterBlock:
        _gradient(cut, [graphite, edge, alloy]);
        for (final y in [0.18, 0.34, 0.5, 0.66, 0.82]) {
          _line(
            cut.left,
            cut.top + cut.height * y,
            cut.right,
            cut.top + cut.height * y,
            graphite,
            1.7,
          );
        }
        for (final x in [w * 0.39, w * 0.52]) {
          _disk(x, h - 13, 8, _Skin.black);
          _disk(x, h - 13, 6.5, alloy, 1.8);
          _bolt(x, h - 13, 4.5);
        }
      case GpuDesign.retro:
        _gradient(cut, [_bronze, _cream, _bronze]);
        _vents(cut, gap: 4.4);
        for (final y in [6.0, h - 12]) {
          _rect(10, y, w - 20, 5.5, _cream);
          _line(10, y + 4, w - 10, y + 4, _bronze, 2.5);
        }
      case GpuDesign.lowProfile:
        _vents(cut, gap: 3.5);
        _rect(9, 11, w * 0.56, h - 22, _Skin.pcb);
        for (var x = 16.0; x < w * 0.57; x += 7.5) {
          _rect(x, h - 17, 4.2, 2.3, alloy);
          _rect(x, 15, 3.7, 2.2, alloy);
        }
      case GpuDesign.walnut:
        for (final y in [3.0, h - 18]) {
          _walnut(Rect.fromLTWH(3, y, w - 6, 15));
        }
        _vents(cut.deflate(3), gap: 4);
      default:
        _vents(cut, gap: 4, slant: gpu == GpuDesign.mini ? 0 : 12);
        if (gpu == GpuDesign.triple || gpu == GpuDesign.quad) {
          _line(w * 0.12, 0, w * 0.51, h, alloy, 5);
          _line(w * 0.19, 0, w * 0.58, h, carbon, 11);
          if (gpu == GpuDesign.quad) {
            _honeycomb(Rect.fromLTWH(10, 10, w * 0.13, h - 20), 5, _Skin.black);
          }
        } else if (gpu == GpuDesign.halo) {
          for (final x in [0.13, 0.34, 0.55]) {
            _disk(w * x, h / 2, w * 0.092, edge, 3.2);
            _disk(w * x, h / 2, w * 0.084, alloy, 0.8);
          }
        } else if (gpu == GpuDesign.blower) {
          _disk(cut.center.dx, cut.center.dy, h * 0.2, alloy, 3);
        } else if (gpu == GpuDesign.dual) {
          _line(w * 0.53, 0, w * 0.4, h, edge, 6);
          _line(w * 0.59, 0, w * 0.46, h, alloy, 2);
        }
    }
    final center = Offset(math.min(w * 0.338, 103), h / 2);
    final span = math.min(h * 0.253, 30.0);
    final die = Rect.fromCenter(
      center: center,
      width: span * 1.47,
      height: span * 1.47,
    );
    _gradient(die, [_Skin.black, _Skin.pcb, _Skin.black]);
    for (var i = -1; i <= 1; i++) {
      for (var j = -1; j <= 1; j++) {
        final x = center.dx + i * span * 0.36, y = center.dy + j * span * 0.33;
        _rect(x - 3.6, y - 2.6, 7.2, 5.2, alloy);
        _rect(x - 2.8, y - 2.6, 5.6, 5.2, _Skin.black);
      }
    }
    canvas.drawRect(die, _ink(edge, 1.5));
    for (final dx in [-span, span]) {
      for (final dy in [-span, span]) {
        _bolt(center.dx + dx, center.dy + dy, 2.7);
      }
    }
    _screws();
  }
}
