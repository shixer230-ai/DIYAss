part of 'surfaces.dart';

/// 每种材质在局部毫米坐标中绘制，随实体一起透视、旋转并参与遮挡
extension _HardwareSurfaces on _Skin {
  Color get _dark => _Skin.black;
  Color get _silver => _Skin.white;
  Color get _gold => _Skin.gold;

  void _frameBeam() {
    final vertical = h > w;
    _gradient(bounds, [carbon, edge, graphite, carbon], vertical: !vertical);
    final groove = vertical
        ? Rect.fromLTWH(w * 0.39, 0, w * 0.22, h)
        : Rect.fromLTWH(0, h * 0.39, w, h * 0.22);
    canvas.drawRect(groove, _ink(_dark));
    if (math.min(w, h) < 6) return;
    for (final t in [0.025, 0.975]) {
      _bolt(vertical ? w / 2 : w * t, vertical ? h * t : h / 2, 2);
    }
  }

  void _trim() {
    _gradient(bounds, [carbon, alloy, graphite, carbon], vertical: h < w);
    if (h > 200 && w > 40) {
      _disk(w * 0.5, 32, 9, _dark);
      _disk(w * 0.5, 32, 6.5, alloy, 1.2);
      for (final y in [63.0, 84.0]) {
        _rect(w / 2 - 8, y, 16, 6, _dark);
        _rect(w / 2 - 6, y + 2, 12, 1.2, alloy);
      }
      _disk(w * 0.5, 114, 4, _dark);
    }
  }

  void _casePanel(bool mesh) {
    _gradient(bounds, [edge, graphite, carbon], vertical: true);
    if (mesh) {
      _honeycomb(Rect.fromLTWH(8, 8, w - 16, h - 58), 4.2, _dark);
    } else {
      for (var y = 21.0; y < h - 42; y += 8) {
        _rect(6, y, 3, 4, carbon);
        _rect(w - 9, y, 3, 4, carbon);
      }
      _line(13, 8, 13, h - 13, edge, 0.8);
    }
    _disk(w - 29, h - 23, 9, _dark);
    _disk(w - 29, h - 23, 6.3, alloy, 1.4);
    for (var i = 0; i < 2; i++) {
      final dx = 21 + i * 28.0;
      _rect(dx, h - 26, 18, 7, _dark);
      _rect(dx + 2, h - 23, 14, 2, edge);
    }
    _disk(92, h - 23, 4, _dark);
  }

  /// 风扇转子在网罩内层，外层细筋最后绘制
  void frontScreen() {
    canvas.save();
    canvas.clipRect(bounds.deflate(5));
    final screen = Path();
    for (var k = -h; k < w; k += 6.0) {
      screen
        ..moveTo(k, 0)
        ..lineTo(k + h, h)
        ..moveTo(k, h)
        ..lineTo(k + h, 0);
    }
    canvas.drawPath(screen, _ink(_dark.withValues(alpha: 0.37), 0.85));
    canvas.restore();
  }

  void _chipEdge() {
    final horizontal = w > h;
    _gradient(bounds, [alloy, edge, alloy, graphite], vertical: horizontal);
    if (horizontal) {
      _rect(0, 0, w, h * 0.28, _Skin.pcb);
      _line(0, h * 0.35, w, h * 0.35, _dark, 0.24);
      _line(0, h - 0.47, w, h - 0.47, _silver, 0.17);
    } else {
      _rect(w * 0.72, 0, w * 0.28, h, _Skin.pcb);
      _line(w * 0.65, 0, w * 0.65, h, _dark, 0.24);
      _line(0.47, 0, 0.47, h, _silver, 0.17);
    }
  }

  void _capNut() {
    final r = w / 2;
    _disk(r, r, r, carbon);
    _disk(r, r, r - 0.7, alloy);
    _disk(r, r, r - 1.4, edge);
    _disk(r, r, r - 2.2, graphite);
    final recess = Path()
      ..addPolygon([
        for (var i = 0; i < 6; i++)
          Offset(
            r + math.cos(i * math.pi / 3) * r * 0.42,
            r + math.sin(i * math.pi / 3) * r * 0.42,
          ),
      ], true);
    canvas.drawPath(recess, _ink(_dark));
    canvas.drawPath(recess, _ink(alloy, 0.42));
  }

  void _processor(String title, bool am5) {
    _rect(0, 0, w, h, _Skin.pcb);
    final ryzen = title.toUpperCase().startsWith('RYZEN');
    final lid = bounds.deflate(2.15);
    final outline = Path()
      ..addRRect(RRect.fromRectAndRadius(lid, const Radius.circular(1.45)));
    if (am5) {
      outline.fillType = PathFillType.evenOdd;
      for (final side in [0.0, 1.0]) {
        for (final at in [0.28, 0.72]) {
          final x = side == 0 ? lid.left + 1.75 : lid.right - 1.75;
          final y = side == 0 ? lid.top + 1.75 : lid.bottom - 1.75;
          outline.addRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(
                center: Offset(x, h * at),
                width: 3.5,
                height: 4.5,
              ),
              const Radius.circular(0.4),
            ),
          );
          outline.addRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(
                center: Offset(w * at, y),
                width: 4.5,
                height: 3.5,
              ),
              const Radius.circular(0.4),
            ),
          );
          for (final n in [-1.0, 1.0]) {
            _rect(x - 0.9, h * at + n * 0.9, 1.8, 0.7, _gold);
            _rect(w * at + n * 0.9, y - 0.9, 0.7, 1.8, _gold);
          }
        }
      }
    }
    canvas.save();
    canvas.clipPath(outline);
    _gradient(lid, [edge, alloy, Color.lerp(tone, alloy, 0.4)!, edge, tone]);
    for (var y = 3.0; y < h - 2; y += 0.44) {
      _line(2, y, w - 2, y, _silver.withValues(alpha: 0.12), 0.10);
    }
    canvas.restore();
    canvas.drawPath(outline, _ink(carbon, 0.42));
    final ink = tone.computeLuminance() > 0.28 ? _dark : _silver;
    final fields = title.split(' ');
    final hasFamily = fields.length >= 3 && (ryzen || fields.first == 'ULTRA');
    final core = RegExp(r'^i[3579]-', caseSensitive: false).hasMatch(title);
    final line1 = hasFamily
        ? fields.take(2).join(' ')
        : core
        ? 'CORE'
        : '';
    _mark(line1, Rect.fromLTWH(w * 0.24, h * 0.29, w * 0.52, h * 0.105), ink);
    _mark(
      hasFamily ? fields.skip(2).join(' ') : title,
      Rect.fromLTWH(w * 0.16, h * 0.415, w * 0.68, h * 0.16),
      ink,
    );
    final engraving = ink.withValues(alpha: 0.56);
    for (var i = 0; i < 2; i++) {
      final y = h * (0.63 + 0.045 * i);
      final lineWidth = w * (i == 1 ? 0.31 : 0.42);
      for (var j = 0; j < 18; j++) {
        final left = (w - lineWidth) / 2 + j * lineWidth / 18;
        if (j == 5 || j == 13) continue;
        _rect(left, y, lineWidth * 0.039, j % 3 == 2 ? 0.33 : 0.59, engraving);
      }
    }
    for (final at in [0.19, 0.81]) {
      _disk(w * at, h * 0.20, 0.44, carbon);
      _disk(w * at, h * 0.20, 0.28, edge);
    }
    canvas.drawPath(
      Path()
        ..moveTo(0.5, h - 3.6)
        ..lineTo(0.5, h - 0.5)
        ..lineTo(3.6, h - 0.5)
        ..close(),
      _ink(_gold),
    );
  }

  void _contacts() {
    _rect(0, 0, w, h, _Skin.pcb);
    for (var x = 1.8; x < w - 1.4; x += 1.2) {
      for (var y = 1.8; y < h - 1.4; y += 1.2) {
        if ((x - w / 2).abs() < w * 0.2 && (y - h / 2).abs() < h * 0.24) {
          continue;
        }
        _disk(x, y, 0.41, _gold);
      }
    }
    for (var i = -2; i <= 2; i++) {
      for (var j = -2; j <= 2; j++) {
        final x = w / 2 + i * 2.7, y = h / 2 + j * 3.1;
        _rect(x - 0.71, y - 1.3, 1.42, 2.6, alloy);
        _rect(x - 0.71, y - 0.8, 1.42, 1.6, carbon);
      }
    }
  }

  void _stick(String text) {
    final rear = text.startsWith('rear|');
    if (rear) text = text.substring(5);
    _rect(0, 0, w, h, graphite);
    _bolt(rear ? w - 3.1 : 3.1, h / 2, 2.05);
    for (var y = 1.0; y < h - 1; y += 0.78) {
      if ((y - 5.6).abs() > 0.9) {
        _rect(rear ? 0 : w - 3.8, y, 3.8, 0.44, _gold);
      }
    }
    for (var x = 6.0; x < w - 11; x += 15.5) {
      _rect(x, 2, math.min(14, w - 6 - x), h - 4, _dark);
      _line(x + 1.1, 3, x + 1.1, h - 3, edge, 0.3);
    }
    final label = Rect.fromLTWH(7, 3, w - 14, h - 6);
    canvas.drawRect(label, _ink(carbon));
    _rect(label.left + 1, 4, 1.5, h - 8, _gold);
    final fields = text.split('|');
    if (fields.length > 1 && w >= 60) {
      _mark(fields[1], Rect.fromLTWH(11, 4, w - 20, 7.5), _silver);
      _mark(fields.first, Rect.fromLTWH(11, 12, w - 20, 4.8), alloy);
    } else {
      _mark(fields.first, Rect.fromLTWH(11, 5, w - 20, h - 11), alloy);
    }
    _line(11, h - 4, w - 12, h - 4, edge, 0.56);
  }

  void _hardDisk(String text) {
    final plate = bounds.deflate(2.5);
    _gradient(plate, [alloy, edge, alloy], vertical: true);
    canvas.drawRRect(
      RRect.fromRectAndRadius(plate.deflate(4), Radius.circular(h * 0.08)),
      _ink(graphite, 1.3),
    );
    final r = h * 0.38;
    _disk(w - r - 12, h / 2, r, carbon, 1.6);
    _disk(w - r - 12, h / 2, r - 3, edge, 1);
    _disk(w - r - 12, h / 2, 9, graphite);
    _bolt(w - r - 12, h / 2, 4);
    final label = Rect.fromLTWH(14, 13, w * 0.46, h - 26);
    canvas.drawRect(label, _ink(_silver));
    _rect(14, 13, label.width, 12, carbon);
    final fields = text.split('|');
    if (fields.length > 1) {
      _mark(fields[1], Rect.fromLTWH(17, 15, label.width - 6, 8), _silver);
    }
    _mark(
      fields.first,
      Rect.fromLTWH(19, 29, label.width - 10, h * 0.21),
      _dark,
    );
    for (var i = 0; i < 4; i++) {
      final y = h * 0.56 + i * 4.0;
      _line(20, y, 28 + label.width * (0.6 - i * 0.055), y, edge, 1.6);
    }
    _screws(7);
    for (final y in [7.0, h - 7]) {
      _bolt(w * 0.54, y);
    }
  }

  void _solidState(String text) {
    _gradient(bounds, [carbon, graphite, carbon]);
    canvas.drawRRect(
      RRect.fromRectAndRadius(bounds.deflate(6), Radius.circular(h * 0.045)),
      _ink(edge, 0.6),
    );
    _rect(14, h * 0.24, 4, h * 0.52, _gold);
    final fields = text.split('|');
    if (fields.length > 1) {
      _mark(fields[1], Rect.fromLTWH(23, h * 0.27, w - 36, h * 0.12), edge);
    }
    _mark(fields.first, Rect.fromLTWH(24, h * 0.43, w - 40, h * 0.20), alloy);
    _line(26, h * 0.69, w - 18, h * 0.69, edge, 0.8);
    _screws(4);
  }

  void _sataPins() {
    final flip = h > w;
    canvas.save();
    if (flip) {
      canvas.translate(w, 0);
      canvas.rotate(math.pi / 2);
    }
    final span = flip ? h : w;
    final height = flip ? w : h;
    final y = height * 0.5;
    var x = span * 0.2;
    for (final pins in [15, 7]) {
      _rect(x - 2, y - 3, pins * 1.4 + 4, 6, _dark);
      for (var i = 0; i < pins; i++) {
        _rect(x + i * 1.4, y - 0.8, 0.8, 2.5, _gold);
      }
      x += pins * 1.4 + 8;
    }
    canvas.restore();
  }

  void _powerLabel(String text) {
    canvas.save();
    final upright = w < h;
    if (upright) {
      canvas.translate(0, h);
      canvas.rotate(-math.pi / 2);
    }
    final a = upright ? h : w;
    final b = upright ? w : h;
    _rect(8, 8, a - 16, b - 16, _dark);
    _vents(Rect.fromLTWH(12, 14, a * 0.27, b - 28), gap: 4, slant: 11);
    _mark(text, Rect.fromLTWH(a * 0.39, b * 0.24, a * 0.49, b * 0.42), _silver);
    _rect(a * 0.4, b * 0.71, a * 0.47, 2.6, _gold);
    canvas.restore();
    _screws();
  }

  void _radiatorCore() {
    _gradient(bounds, [edge, carbon, graphite, edge], vertical: true);
    _rect(8, 2, w - 16, h - 4, carbon);
    _vents(Rect.fromLTWH(11, 3, w - 22, h - 6), gap: 2.7);
    for (var i = 1; i < w / 119; i++) {
      _rect(9 + i * 120, 1, 4, h - 2, edge);
    }
    _screws(4);
  }

  void _memory(String text) {
    _gradient(bounds, [alloy, graphite, carbon]);
    if (w < 20 || h < 100) return;
    final naked = ramDesign == RamDesign.naked;
    if (naked) _rect(0, 0, w, h, _Skin.pcb);
    const contact = 3.7;
    for (var y = 2.0; y < h - 1.5; y += 0.95) {
      if ((y - h * 0.46).abs() > 1.3) {
        _rect(w - contact, y, contact, 0.49, _gold);
      }
    }
    for (var y = 5.5; y < h - 7; y += 15.3) {
      _rect(w - 19, y, 11.5, 12.4, _dark);
      _line(w - 18.8, y + 0.3, w - 8, y + 0.3, edge, 0.5);
      _line(w - 18.8, y + 0.3, w - 18.8, y + 12, edge, 0.32);
      if (naked) {
        _rect(5, y + 3, 4, 1.7, alloy);
        _rect(6, y + 3, 2, 1.7, carbon);
        for (var j = 0; j < 5; j++) {
          _line(w - 7.5, y + 2 + j * 1.8, w - 4, y + 2 + j * 1.8, edge, 0.32);
        }
      }
    }
    final top = Rect.fromLTWH(1, 2.5, w - 7, h - 5);
    switch (ramDesign) {
      case RamDesign.naked:
        break;
      case RamDesign.armor:
        _gradient(top, [edge, carbon, tone, alloy]);
        for (final y in [9.0, h - 49]) {
          for (var i = 0; i < 4; i++) {
            final dy = y + i * 6;
            _line(w * 0.19, dy, w * 0.71, dy + 11, carbon, 4);
            _line(w * 0.19, dy - 1.5, w * 0.71, dy + 9.5, alloy, 0.8);
          }
        }
      case RamDesign.fin:
        _gradient(top, [edge, graphite, edge], vertical: true);
        for (var y = 5.0; y < h - 4; y += 3.3) {
          _rect(0, y, w - 8, 2.1, carbon);
          _line(1, y + 2.2, w - 7, y + 2.2, alloy, 0.6);
        }
      case RamDesign.prism:
        _gradient(top, [alloy, graphite, edge], vertical: true);
        for (var i = 0; i < 8; i++) {
          final dy = top.height / 8, y = top.top + i * dy;
          final p = Path()
            ..moveTo(1, y)
            ..lineTo(w - 6, y + dy / 2)
            ..lineTo(1, y + dy)
            ..close();
          canvas.drawPath(
            p,
            _ink((i.isEven ? alloy : carbon).withValues(alpha: 0.46)),
          );
          canvas.drawPath(p, _ink(edge, 0.7));
        }
      case RamDesign.walnut:
        _walnut(top, vertical: true);
        for (final y in [7.0, h - 7]) {
          _bolt(w / 2, y, 2.2);
        }
        _rect(2, 4, 1.5, h - 8, _gold);
      case RamDesign.auto:
        _rect(2, 4, 5, h - 8, edge);
        for (var j = 0; j < 9; j++) {
          final y = 14 + j * 12.3;
          _line(3, y, 12, y - 4, carbon, 2.6);
        }
    }
    final fields = text.split('|');
    if (fields.first.isEmpty && fields.length == 1) return;
    canvas.save();
    canvas.translate((w - 5) * 0.5, h * 0.5);
    canvas.rotate(-math.pi / 2);
    final label = Rect.fromCenter(
      center: Offset.zero,
      width: h * (naked ? 0.39 : 0.54),
      height: w * 0.47,
    );
    final ink = naked ? _dark : _silver;
    canvas.drawRect(label, _ink(naked ? _silver : carbon));
    if (fields.length > 1) {
      _mark(
        fields[1],
        Rect.fromLTWH(
          label.left + 2,
          label.top + 1,
          label.width - 4,
          label.height * 0.37,
        ),
        ink.withValues(alpha: 0.82),
      );
      _mark(
        fields.first,
        Rect.fromLTWH(label.left + 1, 0, label.width - 2, label.height * 0.43),
        ink,
      );
    } else {
      _mark(fields.first, label.deflate(1.5), ink);
    }
    canvas.restore();
  }

  void _lightBar(_Light lights) {
    final rim = bounds.deflate(1);
    if (ramDesign == RamDesign.naked || rim.isEmpty) return;
    if (ramDesign == RamDesign.walnut) {
      lights.bar(canvas, Rect.fromLTWH(w * 0.45, 3, w * 0.16, h - 6));
    } else if (ramDesign == RamDesign.armor || ramDesign == RamDesign.fin) {
      final n = ramDesign == RamDesign.armor ? 6 : 16;
      final length = rim.height / n;
      for (var j = 0; j < n; j++) {
        lights.bar(
          canvas,
          Rect.fromLTWH(
            rim.left,
            rim.top + j * length,
            rim.width,
            length - 1.6,
          ),
        );
      }
    } else {
      lights.bar(canvas, rim);
      if (ramDesign == RamDesign.prism) {
        for (var j = 0; j < 15; j++) {
          final y = rim.top + j * rim.height / 16;
          _line(
            1,
            y,
            w - 1,
            y + rim.height / 16,
            _silver.withValues(alpha: lights.level * 0.68),
            1.25,
          );
        }
      }
    }
  }

  void _dial(Offset center, double radius) {
    final x = center.dx, y = center.dy;
    _disk(x, y, radius, _dark);
    _disk(x, y, radius * 0.96, edge, 0.9);
    for (var i = 0; i <= 28; i++) {
      final a = math.pi * (0.78 + i / 28 * 1.44);
      final c = math.cos(a), s = math.sin(a);
      final len = i % 4 == 0 ? 0.64 : 0.76;
      _line(
        x + radius * len * c,
        y + radius * len * s,
        x + radius * 0.87 * c,
        y + radius * 0.87 * s,
        i > 23 ? _gold : _silver,
        i % 4 == 0 ? 1.3 : 0.56,
      );
    }
    _line(x, y, x + radius * 0.48, y - radius * 0.51, _gold, radius * 0.099);
    _disk(x, y, radius * 0.15, alloy);
    _disk(x, y, radius * 0.084, graphite);
    _line(
      x - radius * 0.27,
      y + radius * 0.54,
      x + radius * 0.27,
      y + radius * 0.54,
      edge,
      1,
    );
  }

  void _lowProfileHub() {
    canvas.save();
    final r = math.min(w, h) * 0.117;
    final scale = 2 * r / math.min(w, h);
    canvas.clipPath(
      Path()..addOval(Rect.fromCircle(center: bounds.center, radius: r)),
    );
    canvas.translate(w * (1 - scale) * 0.5, h * (1 - scale) * 0.5);
    canvas.scale(scale);
    _pump();
    canvas.restore();
    _disk(w * 0.5, h * 0.5, r, alloy, 0.86);
  }

  void _pump() {
    final mid = bounds.center;
    final r = math.min(w, h) / 2;
    final x = mid.dx, y = mid.dy;
    final copper = coolerDesign == CoolerDesign.copper;
    final outer = copper ? const Color(0xffbb7543) : edge;
    _gradient(bounds, [outer, carbon, tone, outer]);
    _disk(x, y, r - 1.6, _dark);
    _disk(x, y, r - 2.7, outer, 1.2);
    _disk(x, y, r - 5, graphite);
    _disk(x, y, r - 6.3, _dark);
    switch (coolerDesign) {
      case CoolerDesign.auto:
        _disk(x, y, r * 0.51, graphite);
        _disk(x, y, r * 0.45, carbon);
        _disk(x, y, r * 0.39, edge);
        _disk(x, y, r * 0.34, graphite);
        _disk(x, y, r * 0.31, alloy, 0.82);
        _disk(x, y, r * 0.26, carbon);
      case CoolerDesign.mirror:
        for (var i = 0; i < 7; i++) {
          _disk(
            x,
            y,
            r * 0.72 - i * 3.0,
            edge.withValues(alpha: 0.55 - i * 0.07),
            1.5,
          );
        }
      case CoolerDesign.gauge:
        _dial(mid, r * 0.72);
      case CoolerDesign.brushed:
        _gradient(bounds.deflate(2), [carbon, alloy, edge, graphite]);
        for (var i = 3.0; i < h - 3; i += 0.62) {
          _line(3, i, w - 3, i, _silver.withValues(alpha: 0.24), 0.16);
        }
        _disk(x, y, r * 0.68, carbon);
        _disk(x, y, r * 0.55, graphite);
        for (var i = 0; i < 14; i++) {
          _disk(x, y, 1 + i * 1.16, alloy.withValues(alpha: 0.32), 0.43);
        }
        _screws(5);
      case CoolerDesign.prism:
        for (var i = 0; i < 16; i++) {
          final a = 2 * math.pi * i / 16, b = a + math.pi / 8;
          canvas.drawPath(
            Path()
              ..moveTo(x, y)
              ..lineTo(x + math.cos(a) * r, y + math.sin(a) * r)
              ..lineTo(x + math.cos(b) * r, y + math.sin(b) * r)
              ..close(),
            _ink(
              (i % 3 == 0
                      ? alloy
                      : i.isEven
                      ? edge
                      : carbon)
                  .withValues(alpha: 0.88),
            ),
          );
        }
        _disk(x, y, r * 0.42, _dark);
        _screws(5);
      case CoolerDesign.copper:
        for (var i = 0; i < 13; i++) {
          final q = 1.2 + i * 1.57;
          _disk(x, y, q, outer, 1.22);
          _disk(x, y, q + 0.35, _gold, 0.41);
        }
        _disk(x, y, 5, carbon);
        _disk(x, y, 3.2, _gold);
    }
    canvas.drawArc(
      Rect.fromCircle(center: mid, radius: r * 0.84),
      3.3,
      1.82,
      false,
      _ink(_silver.withValues(alpha: 0.42), 0.8),
    );
  }

  void _pumpLight(_Light lights) {
    final c = bounds.center;
    final r = math.min(w, h) / 2;
    switch (coolerDesign) {
      case CoolerDesign.auto:
        lights.ring(canvas, c, r * 0.69, 3.3);
      case CoolerDesign.mirror:
        lights.ring(canvas, c, r * 0.75, 2.4);
        for (var i = 0; i < 6; i++) {
          final a = lights.level * (0.82 - i * 0.12);
          final ring = Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.54 - i * 0.13
            ..shader = SweepGradient(
              colors: [
                lights.a.withValues(alpha: a),
                lights.b.withValues(alpha: a),
                lights.a.withValues(alpha: a),
              ],
              transform: GradientRotation(
                i * 0.31 + (lights.flow ? lights.phase * math.pi * 2 : 0),
              ),
            ).createShader(bounds);
          canvas.drawCircle(c, r * 0.63 - 3 * i, ring);
        }
      case CoolerDesign.gauge:
        lights.ring(canvas, c, r * 0.79, 1.8);
      case CoolerDesign.brushed:
        lights.ring(canvas, c, r * 0.61, 1.5);
      case CoolerDesign.prism:
        lights.ring(canvas, c, r * 0.39, 2.4);
        for (var i = 0; i < 4; i++) {
          final a = math.pi * (0.25 + i * 0.5);
          _line(
            c.dx + math.cos(a) * 14,
            c.dy + math.sin(a) * 14,
            c.dx + math.cos(a) * 30,
            c.dy + math.sin(a) * 30,
            (i.isEven ? lights.a : lights.b).withValues(alpha: lights.level),
            1.36,
          );
        }
      case CoolerDesign.copper:
        lights.ring(canvas, c, r * 0.71, 1.8);
    }
  }

  void _towerCap() {
    final mid = bounds.center;
    final copper = coolerDesign == CoolerDesign.copper;
    final metal = copper ? const Color(0xffbf8054) : alloy;
    _gradient(bounds, [edge, graphite, carbon, graphite]);
    if (coolerDesign == CoolerDesign.brushed ||
        coolerDesign == CoolerDesign.prism) {
      for (
        var y = 3.0;
        y < h - 2;
        y += coolerDesign == CoolerDesign.brushed ? 0.8 : 7.0
      ) {
        _line(
          1,
          y,
          w - 1,
          math.max(1, y - (coolerDesign == CoolerDesign.brushed ? 0 : 12)),
          metal.withValues(alpha: 0.48),
          coolerDesign == CoolerDesign.brushed ? 0.25 : 1.8,
        );
      }
    }
    final count = w > 45 ? 5 : 6;
    for (final x in [w * 0.21, w * 0.79]) {
      for (var i = 0; i < count; i++) {
        final y = h * (0.12 + 0.76 * i / (count - 1));
        if ((coolerDesign == CoolerDesign.mirror ||
                coolerDesign == CoolerDesign.gauge) &&
            (y - mid.dy).abs() < w * 0.37) {
          continue;
        }
        _disk(x, y, 4.4, _dark);
        _disk(x, y, 3.65, metal);
        _disk(x, y, 2.76, Color.lerp(metal, graphite, 0.55)!);
        _disk(x - 1, y - 1, 1.14, metal);
      }
    }
    if (coolerDesign == CoolerDesign.gauge) {
      _dial(mid, w * 0.39);
    } else if (coolerDesign == CoolerDesign.mirror) {
      _disk(mid.dx, mid.dy, w * 0.41, _dark);
      for (var i = 1; i < 7; i++) {
        _disk(
          mid.dx,
          mid.dy,
          w * 0.061 * i,
          Color.lerp(edge, alloy, i / 7)!,
          0.89,
        );
      }
    } else {
      _line(w / 2, h * 0.08, w / 2, h * 0.92, metal, 1.45);
      if (copper) _line(w / 2 + 3, h * 0.08, w / 2 + 3, h * 0.92, _gold, 0.92);
    }
    _screws(3.5);
  }
}
