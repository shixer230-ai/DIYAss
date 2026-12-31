part of 'surfaces.dart';

// ITX 没有下方芯片组装甲，小风扇装在后置接口散热罩
bool _hasActiveFan(Size size) =>
    size == const Size(49, 48) || size == const Size(31, 136);

class _BoardLayout {
  _BoardLayout(this.width, String encoded) {
    final fields = encoded.split('|');
    double value(int index, double fallback) => index >= fields.length
        ? fallback
        : double.tryParse(fields[index]) ?? fallback;
    x = value(0, small ? 73 : 96);
    y = value(1, small ? 72 : 79);
    slots = value(2, small ? 2 : 4).round().clamp(0, 8);
    pci = value(3, small ? 163 : 191);
  }

  final double width;
  bool get small => width < 200;
  late final double x, y, pci;
  double get m2Y => small ? 133 : math.min(161.0, pci - 16);
  late final int slots;
  double slotX(int index) =>
      index >= 4 ? 55 - (index - 4) * 11.0 : (small ? 134 : 184) + index * 11.0;
}

extension _BoardSurfaces on _Skin {
  Color get _mask => switch (board) {
    BoardDesign.retro => Color.lerp(tone, const Color(0xFF183455), 0.68)!,
    BoardDesign.open => Color.lerp(tone, const Color(0xFF173A32), 0.69)!,
    BoardDesign.workstation => Color.lerp(tone, _Skin.black, 0.66)!,
    _ => Color.lerp(
      tone,
      const Color(0xFF171A20),
      tone.computeLuminance() < 0.22 ? 0.69 : 0.46,
    )!,
  };

  void _traces(_BoardLayout layout, {bool back = false}) {
    final base = _mask;
    final highlight = Color.lerp(base, _Skin.white, back ? 0.17 : 0.13)!;
    final shade = Color.lerp(base, _Skin.black, 0.38)!;
    _gradient(bounds, [base, shade, base]);
    for (var i = 0; i < 12; i++) {
      final dx = i * 2.6;
      final dy = i * 1.65;
      final path = Path()
        ..moveTo(w - 13 - dx, h - 14)
        ..relativeLineTo(0, -0.18 * h)
        ..relativeLineTo(-w * 0.29, -w * 0.29)
        ..lineTo(w - 13 - dx - w * 0.29, layout.y + 35 + dy);
      final symbol = i % 4 == 0 ? highlight : Color.lerp(base, highlight, 0.6)!;
      canvas.drawPath(path, _ink(symbol, 0.78));
      _disk(w - 13 - dx - w * 0.29, layout.y + 35 + dy, 0.83, edge);
      final leg = Path()
        ..moveTo(4, layout.y + 12 + dx)
        ..lineTo(layout.x - 40 + dy, layout.y + 12 + dx)
        ..relativeLineTo(22, -22)
        ..lineTo(layout.x + 12, layout.y - 10 + dx);
      canvas.drawPath(leg, _ink(symbol, 0.6));
      final via = Path()
        ..moveTo(layout.x + 5 + dx, layout.y + 18)
        ..lineTo(layout.x + 5 + dx, layout.y + 33 + dy)
        ..relativeLineTo(-25, 25)
        ..lineTo(layout.x + dx - 20, layout.pci - 8);
      canvas.drawPath(via, _ink(symbol, 0.65));
      _disk(layout.x + dx - 20, layout.pci - 8, 1.1, symbol);
    }
    final banks = Path();
    for (var i = 0; i < 16; i++) {
      final offset = i * 1.26;
      final start = layout.x + 24;
      final y = layout.y - 14 + offset;
      banks
        ..moveTo(start, y)
        ..relativeLineTo(18, 0)
        ..relativeLineTo(11, -11)
        ..lineTo(layout.slotX(0), y - 11);
      if (!layout.small) {
        banks
          ..moveTo(layout.x - 14, layout.y - 20 + offset)
          ..relativeLineTo(0, 27)
          ..relativeLineTo(-37, 37)
          ..relativeLineTo(0, 28);
      }
    }
    canvas.drawPath(banks, _ink(highlight, 0.6));
    if (back) {
      for (var i = 0; i < 9; i++) {
        final path = Path()
          ..moveTo(41 + 3.3 * i, layout.pci + 4)
          ..relativeLineTo(0, 5.4 * i)
          ..relativeLineTo(20, 20)
          ..lineTo(w - 32, layout.pci + 24 + 5.4 * i);
        canvas.drawPath(path, _ink(highlight, 0.85));
      }
    }
  }

  void _mounts({bool back = false}) {
    for (final x in [7.0, if (w > 200) w * 0.652, w - 8]) {
      for (final y in [8.0, if (h > 200) 144.0, h - 8]) {
        if (x == w * 0.652 && y == 144) continue;
        _disk(x, y, 4.1, alloy);
        _disk(x, y, 3.1, _Skin.black);
        if (!back) _bolt(x, y, 2.1);
      }
    }
  }

  void _boardBack(String text) {
    final layout = _BoardLayout(w, text);
    canvas.save();
    canvas.translate(w, 0);
    canvas.scale(-1, 1);
    _traces(layout, back: true);
    void solder(double x, double y, int rows, int cols, double dx, double dy) {
      final holes = Path();
      final pads = Path();
      for (var r = 0; r < rows; r++) {
        for (var c = 0; c < cols; c++) {
          final center = Offset(x + c * dx, y + r * dy);
          pads.addOval(Rect.fromCircle(center: center, radius: 0.79));
          holes.addOval(Rect.fromCircle(center: center, radius: 0.39));
        }
      }
      canvas.drawPath(pads, _ink(Color.lerp(alloy, _Skin.gold, 0.25)!));
      canvas.drawPath(holes, _ink(_Skin.black));
    }

    for (var i = 0; i < layout.slots; i++) {
      final x = layout.slotX(i);
      _rect(x - 2.3, 16, 4.6, 125, carbon);
      solder(x - 1.2, 18, 56, 2, 2.4, 2.15);
    }
    for (final y in [
      layout.pci,
      if (h > 260) layout.pci + 48,
      if (h > 260 && board == BoardDesign.workstation) layout.pci + 74,
    ]) {
      _rect(13, y - 2.5, 111, 5, carbon);
      solder(15, y - 1.2, 2, 51, 2.12, 2.4);
    }
    for (var i = 0; i < 5; i++) {
      solder(7, 17 + i * 24.0, 4, 5, 2.72, 2.72);
    }
    solder(layout.small ? 160 : 232, 61, 12, 2, 4.2, 4.2);
    final eps = layout.slots == 8
        ? 40.0
        : layout.small
        ? 37.0
        : 50.0;
    solder(eps - 6.3, 4.5, 2, 4, 4.2, 4.2);
    _retainers(layout);
    if (!layout.small) {
      for (var i = 0; i < 4; i++) {
        solder(w - 10, 150.0 + i * 11, 2, 3, 2.5, 2.9);
      }
      for (final x in [187.0, 226.0]) {
        for (final y in [190.0, 228.0]) {
          _disk(x, y, 2.75, alloy);
          _disk(x, y, 1.45, carbon);
        }
      }
      if (board == BoardDesign.active) {
        solder(196, 202, 5, 6, 4, 4);
        _bolt(185, 187, 2.5);
        _bolt(226, 228, 2.5);
      }
      for (final x in [49.0, 93.0, 119.0, w - 58]) {
        solder(x + 2.5, h - 9, 2, x == w - 58 ? 8 : 5, 3, 2.8);
      }
    }
    final center = Offset(layout.x, layout.y);
    final plate = Rect.fromCenter(center: center, width: 63, height: 66);
    _gradient(plate, [alloy, edge, graphite, alloy]);
    canvas.drawRect(plate.deflate(3), _ink(carbon, 2.2));
    final cut = plate.deflate(12);
    _rect(cut.left, cut.top, cut.width, cut.height, _Skin.black);
    _rect(cut.left + 2, cut.top + 2, cut.width - 4, cut.height - 4, _mask);
    for (final move in [-25.0, 25.0]) {
      for (final dy in [-26.0, 26.0]) {
        _bolt(center.dx + move, center.dy + dy, 3.2);
      }
    }
    for (var i = 0; i < 5; i++) {
      _pads(center.dx - 14, center.dy - 13 + 6.0 * i);
    }
    _mounts(back: true);
    canvas.restore();
  }

  void _retainers(_BoardLayout layout) {
    final x = layout.x;
    final y = layout.y;
    final bare =
        board == BoardDesign.open ||
        board == BoardDesign.classic ||
        board == BoardDesign.retro;
    if (bare) {
      for (var i = 0; i < 9; i++) {
        final cy = y - 38 + i * 9.8;
        for (final px in [x - 39.5, x - 36.5]) {
          _disk(px, cy, 1.16, board == BoardDesign.retro ? _Skin.gold : alloy);
          _disk(px, cy, 0.61, _Skin.black);
        }
      }
      return;
    }
    for (final rect in [
      Rect.fromLTWH(x - 34, 15, 68, layout.small ? 16 : 21),
      Rect.fromLTWH(x - 49, y - 35, 14, 72),
    ]) {
      final broad = rect.width > rect.height;
      final ceramic =
          board == BoardDesign.ceramic || board == BoardDesign.creator;
      _gradient(rect, [
        ceramic ? _Skin.white : alloy,
        ceramic ? alloy : edge,
        graphite,
      ]);
      canvas.drawRect(rect, _ink(_Skin.black, 1.2));
      if (board == BoardDesign.mesh) {
        _honeycomb(rect.deflate(2), 3.2, _Skin.black);
      } else if (board == BoardDesign.industrial ||
          board == BoardDesign.workstation) {
        _vents(rect.deflate(2), gap: 3.4);
      } else {
        final accent = switch (board) {
          BoardDesign.walnut || BoardDesign.copper => _Skin.gold,
          BoardDesign.racing => const Color(0xFFD8403B),
          BoardDesign.circuit => _Skin.cyan,
          _ => carbon,
        };
        _line(
          rect.left + 1.4,
          rect.top + 1.4,
          broad ? rect.right - 1.4 : rect.left + 1.4,
          broad ? rect.top + 1.4 : rect.bottom - 1.4,
          accent,
          1,
        );
      }
      for (final t in [-1, 1]) {
        _bolt(
          rect.center.dx + (broad ? t * (rect.width * 0.5 - 6) : 0),
          rect.center.dy + (broad ? 0 : t * (rect.height * 0.5 - 6)),
          2.3,
        );
      }
    }
  }

  void _boardFront(String text) {
    final layout = _BoardLayout(w, text);
    _traces(layout);
    if (board == BoardDesign.creator || board == BoardDesign.ceramic) {
      final ivory = board == BoardDesign.ceramic
          ? Color.lerp(alloy, _Skin.white, 0.6)!
          : alloy;
      _gradient(bounds.deflate(4), [ivory, edge, graphite]);
      if (board == BoardDesign.ceramic) {
        for (var x = -h * 0.6; x < w; x += 38) {
          _line(x, 3, x + h * 0.6, h - 3, carbon, 1.5);
          _line(x + 1, 3, x + h * 0.6 + 1, h - 3, ivory, 1.3);
        }
      } else {
        for (var x = 9.0; x < w; x += 3) {
          _line(x, 4, x, h - 4, carbon.withValues(alpha: 0.14), 0.5);
        }
      }
      _rect(layout.x - 33, layout.y - 34, 66, 68, carbon);
      for (var i = 0; i < layout.slots; i++) {
        _rect(layout.slotX(i) - 4.7, 8, 9.4, 142, carbon);
      }
    } else if (board == BoardDesign.racing) {
      for (var i = 0; i < 4; i++) {
        _line(
          w * 0.5 + i * 8,
          0,
          w * 0.01 + i * 8,
          h,
          i == 0 ? const Color(0xFFC23A42) : edge,
          i == 0 ? 8 : 4,
        );
      }
    } else if (board == BoardDesign.circuit) {
      for (var i = 0; i < 9; i++) {
        final x = 48.0 + i * 9.0;
        _line(x, 0, x, h * 0.52, alloy, 0.8);
        _line(x, h * 0.52, x + 74, h * 0.52 + 74, edge, 1);
        _disk(x + 74, h * 0.52 + 74, 2.2, _Skin.gold);
      }
    }
    _boardComponents(layout);
    _mounts();
    _silkscreen(layout);
  }

  void _silkscreen(_BoardLayout layout) {
    final ink = Color.lerp(alloy, _Skin.white, 0.67)!.withValues(alpha: 0.74);
    for (var i = 0; i < layout.slots; i++) {
      final x = layout.slotX(i);
      final id = String.fromCharCode(65 + i ~/ 2);
      _mark('$id${1 + i % 2}', Rect.fromLTWH(x - 3.5, 3, 7, 4), ink);
      _line(x - 4, 10, x - 4, 147, ink, 0.4);
      _line(x + 4, 10, x + 4, 147, ink, 0.4);
    }
    if (!layout.small) {
      _mark('PCIEX16', Rect.fromLTWH(131, layout.pci - 2, 21, 4.5), ink);
      _mark('M.2', Rect.fromLTWH(158, layout.m2Y - 9, 12, 5), ink);
      _mark('SATA', Rect.fromLTWH(w - 17, 132, 12, 4.2), ink);
      _mark('F_PANEL', Rect.fromLTWH(w - 77, h - 10, 18, 4.3), ink);
      _line(52, layout.m2Y - 12, 154, layout.m2Y - 12, ink, 0.5);
      _line(52, layout.m2Y + 12, 154, layout.m2Y + 12, ink, 0.5);
    }
  }

  void _pads(double x, double y) {
    for (var i = 0; i < 7; i++) {
      final at = x + i * 4.3;
      _rect(at, y, 3.0, 1.7, _Skin.black);
      _rect(at, y, 0.8, 1.7, alloy);
      _rect(at + 2.2, y, 0.8, 1.7, alloy);
    }
  }

  void _boardComponents(_BoardLayout layout) {
    void ic(double x, double y, double size) {
      for (var p = 1.0; p < size; p += 2.4) {
        _rect(x + p, y - 2, 1, size + 4, alloy);
        _rect(x - 2, y + p, size + 4, 1, alloy);
      }
      _rect(x, y, size, size, _Skin.black);
      _disk(x + 2, y + 2, 0.8, _Skin.gold);
      _rect(x + 3, y + size * 0.53, size - 6, 0.8, edge);
    }

    void header(double x, double y, int count, {bool dual = true}) {
      final width = count * 3.0 + 2;
      final height = dual ? 7.2 : 4.8;
      _rect(x, y, width, height, carbon);
      _rect(x + 0.6, y + 0.5, width - 1.2, height - 1, _Skin.black);
      for (var i = 0; i < count; i++) {
        final pin = x + 2 + 3.0 * i;
        _rect(pin, y + 1.5, 1.3, 1.5, _Skin.gold);
        if (dual && i != count - 1) _rect(pin, y + 4.1, 1.3, 1.5, _Skin.gold);
      }
      _line(x, y, x + width, y, edge, 0.75);
    }

    if (!layout.small) {
      header(49, h - 11, 5);
      header(72, h - 11, 4, dual: false);
      header(93, h - 11, 5);
      header(119, h - 11, 5);
      header(w - 58, h - 11, 8);
      header(w - 19, 28, 4, dual: false);
      if (layout.slots == 2) {
        ic(205, 69, 12);
        _pads(192, 106);
        _pads(192, 111);
      }
    }
    if (board != BoardDesign.creator && board != BoardDesign.ceramic) {
      final vrm = layout.x - 38;
      final open = board == BoardDesign.open;
      for (var i = 0; i < 9; i++) {
        final y = layout.y - 38 + i * 9.8;
        final metal = open ? _Skin.gold : alloy;
        _disk(vrm, y + 0.85, 4.4, _Skin.black);
        _disk(vrm, y, 4.0, edge);
        _disk(vrm, y - 0.69, 3.55, metal);
        _disk(vrm, y - 0.69, 2.8, edge, 0.38);
        _line(vrm - 2, y - 0.6, vrm + 2, y - 0.6, carbon, 0.68);
        _line(vrm, y - 2.5, vrm, y + 1.3, carbon, 0.53);
        if (open || board == BoardDesign.classic) {
          _rect(vrm - 14, y - 4, 9, 8, _Skin.black);
          _rect(vrm - 13, y - 3, 7, 6, edge);
          _line(vrm - 12, y - 2, vrm - 7, y - 2, alloy);
        }
      }
      if (open && !layout.small) {
        for (var i = 0; i < 8; i++) {
          final x = layout.x - 30 + i * 8.5;
          _rect(x, layout.y - 45, 7, 8, _Skin.black);
          _rect(x + 1, layout.y - 44, 5, 6, edge);
          _rect(x + 1, layout.y - 41, 5, 1.8, _Skin.gold);
        }
      } else if (!layout.small) {
        for (var i = 0; i < 7; i++) {
          final x = layout.x - 26 + i * 8.5;
          _disk(x, layout.y - 34.2, 3.28, _Skin.black);
          _disk(x, layout.y - 34.6, 2.8, alloy);
          _line(
            x - 1.5,
            layout.y - 34.6,
            x + 1.5,
            layout.y - 34.6,
            carbon,
            0.6,
          );
        }
      }
      final x = layout.x + 37;
      ic(x, 51, 12);
      ic(x, 104, 10);
      for (var i = 0; i < 6; i++) {
        _disk(x + 4, 69 + i * 5.4, 2.45, _Skin.black);
        _disk(x + 4, 68.4 + i * 5.4, 2.1, alloy);
        _rect(x + 9, 67 + i * 5.4, 6, 4, carbon);
      }
      if (!layout.small) {
        for (var i = 0; i < 3; i++) {
          _pads(x - 9, 122 + i * 5.0);
        }
        _pads(layout.x - 28, 115);
        _pads(layout.x - 28, 120);
        if (layout.slots != 8) {
          _pads(147, 35);
          _pads(147, 39);
          ic(157, 83, 12);
          header(159, 50, 4, dual: false);
          header(159, 60, 4, dual: false);
        }
        for (var i = 0; i < 3; i++) {
          _rect(159.0 + i * 7.0, 195, 5, 12, _Skin.black);
          _rect(160.0 + i * 7.0, 196, 3, 6, edge);
          _rect(160.0 + i * 7.0, 203, 3, 2, alloy);
        }
        ic(56, 207, 14);
        _disk(137, 216, 14.4, _Skin.black);
        _disk(137, 216, 12.2, alloy);
        _disk(137, 216, 10.2, edge, 0.8);
        _rect(134, 215, 6, 1, carbon);
        _rect(136.5, 212.5, 1, 6, carbon);
        _pads(84, 220);
        _pads(84, 215);
        if (layout.pci > 185) _pads(156, 180);
        if (h > 260) {
          ic(70, 256, 14);
          _pads(145, 239);
          _pads(145, 244);
          ic(162, 267, 11);
          header(w - 16, h - 43, 3, dual: false);
        }
      }
    }
    for (var i = 0; i < 4; i++) {
      final y = layout.small ? 114.5 + i * 10 : 149.0 + i * 11;
      _rect(w - 9, y, 8, 9, _Skin.black);
      _rect(w - 7, y + 2, 4, 5, edge);
      _line(w - 6.5, y + 3, w - 6.5, y + 6, _Skin.gold, 0.6);
    }
    final mx = layout.small ? 123.0 : 152.0;
    final my = layout.m2Y;
    _rect(mx - 3, my - 10, 6, 20, _Skin.black);
    _rect(mx - 3, my - 9, 1, 18, _Skin.gold);
    for (final d in [30.0, 42.0, 60.0, 80.0]) {
      _disk(mx - d + 2, my, 2.7, alloy);
      _disk(mx - d + 2, my, 1.5, _Skin.black);
    }
    if (h > 260) {
      final port = board == BoardDesign.retro ? const Color(0xFFFFECD2) : edge;
      for (final y in [
        layout.pci + 48,
        if (board == BoardDesign.workstation) layout.pci + 74,
      ]) {
        _rect(12, y - 4, 116, 8, port);
        _rect(15, y - 1.5, 104, 3, _Skin.black);
        _rect(18, y - 0.5, 98, 1, _Skin.gold);
        _rect(123, y - 5, 6, 10, alloy);
      }
    }
  }

  void _armor() {
    final long = w > h;
    canvas.save();
    if (long) {
      canvas.translate(w, 0);
      canvas.rotate(math.pi / 2);
    }
    final a = long ? h : w;
    final b = long ? w : h;
    final face = Rect.fromLTWH(0, 0, a, b);
    _gradient(face, [graphite, edge, carbon]);
    switch (board) {
      case BoardDesign.auto:
      case BoardDesign.classic:
        _vents(face.deflate(4), gap: 4);
      case BoardDesign.open:
        _vents(face.deflate(2), gap: 2.75);
        for (final x in [a * 0.25, a * 0.75]) {
          _line(x, 1, x, b - 1, edge, 2.4);
          _bolt(x, b * 0.5, 1.85);
        }
      case BoardDesign.workstation:
        _rect(2, 2, a - 4, b - 4, _Skin.black);
        final rails = math.max(3, (a / 3.8).floor());
        for (var i = 0; i < rails; i++) {
          final x = 3 + i * (a - 6) / (rails - 1);
          _line(x, 3, x, b - 3, edge, 2.5);
          _line(x, 3, x, b - 3, alloy, 0.6);
        }
        for (final y in [b * 0.21, b * 0.79]) {
          _rect(1, y - 3, a - 2, 6, graphite);
          _line(1, y - 3, a - 1, y - 3, _Skin.gold, 1.1);
          _bolt(a * 0.5, y, 1.7);
        }
      case BoardDesign.ceramic:
        final ceramic = Color.lerp(graphite, _Skin.white, 0.76)!;
        _gradient(face, [edge, ceramic, alloy, ceramic]);
        for (final t in [0.22, 0.51, 0.80]) {
          final offset = t * b;
          _line(0, offset - a * 0.35, a, offset + a * 0.35, graphite, 2.6);
          _line(
            0,
            offset - a * 0.35 + 2,
            a,
            offset + a * 0.35 + 2,
            _Skin.white,
            1.2,
          );
        }
        _line(a * 0.16, 0, a * 0.16, b, _Skin.gold, 1.7);
        _line(a * 0.24, 0, a * 0.24, b, graphite, 0.7);
      case BoardDesign.active:
        _gradient(face, [carbon, edge, carbon]);
        _vents(face.deflate(2), gap: 3.8, slant: math.min(6, a * 0.18));
        if (_hasActiveFan(bounds.size)) {
          final center = face.center;
          final r = a * 0.4;
          _disk(center.dx, center.dy, r, graphite);
          _disk(center.dx, center.dy, r - 1, alloy, 1.7);
          for (final x in [5.0, a - 5]) {
            for (final y in [5.0, b - 5]) {
              _bolt(x, y, 2);
            }
          }
        } else {
          final stripe = Path()
            ..moveTo(a * 0.17, 0)
            ..lineTo(a * 0.31, b * 0.31)
            ..lineTo(a * 0.68, b * 0.61)
            ..lineTo(a * 0.79, b);
          canvas.drawPath(stripe, _ink(graphite, a * 0.25));
          canvas.drawPath(stripe, _ink(alloy, 1.8));
          for (final y in [b * 0.12, b * 0.88]) {
            _line(2, y, a - 2, y, graphite, 4.5);
            _line(2, y - 1.3, a - 2, y - 1.3, edge, 1);
          }
        }
      case BoardDesign.retro:
        _gradient(face, [
          const Color(0xFF9F711F),
          _Skin.gold,
          const Color(0xFFFFECAD),
        ]);
        for (var x = 3.0; x < a - 1; x += 4) {
          _line(x, 2, x, b - 2, const Color(0xFF785318), 2.5);
          _line(x + 1.1, 2, x + 1.1, b - 2, const Color(0xFFFFEFBA), 0.9);
        }
        _rect(2, b * 0.5 - 4, a - 4, 8, _Skin.gold);
        _bolt(5, b * 0.5, 1.7);
        _bolt(a - 5, b * 0.5, 1.7);
      case BoardDesign.armor:
        _gradient(Rect.fromLTWH(0, 0, a, b * 0.62), [edge, graphite, carbon]);
        _vents(Rect.fromLTWH(3, 4, a - 6, b * 0.34), slant: a * 0.16, gap: 3.5);
        for (final (n, c) in [
          (0.44, alloy),
          (0.54, _Skin.black),
          (0.64, edge),
        ]) {
          _line(0, b * n, a, b * n + a * 0.52, c, a * 0.14);
        }
        _line(a * 0.24, b * 0.78, a * 0.24, b * 0.94, alloy, 1.8);
      case BoardDesign.creator:
        _gradient(face, [alloy, edge, graphite], vertical: true);
        for (var i = 0; i < 4; i++) {
          _line(a * 0.56 + i * 2.5, 0, a * 0.56 + i * 2.5, b, carbon, 0.8);
        }
        _line(a * 0.31, 0, a * 0.31, b, _Skin.gold, 2.0);
        _disk(a * 0.31, b * 0.35, a * 0.15, _Skin.gold);
        _disk(a * 0.31, b * 0.35, a * 0.09, carbon);
      case BoardDesign.racing:
        _gradient(face, [carbon, graphite, carbon]);
        for (var i = 0; i < 3; i++) {
          _line(
            a * 0.18 + i * 6,
            b * 0.10,
            a * 0.5 + i * 6,
            b * 0.73,
            i == 0 ? const Color(0xFFF34F44) : alloy,
            4,
          );
        }
        for (var row = 0; row < 3; row++) {
          for (var col = 0; col < 7; col++) {
            if ((row + col).isEven) {
              _rect(col * a / 7, b * 0.8 + row * a / 7, a / 7, a / 7, edge);
            }
          }
        }
      case BoardDesign.industrial:
        _rect(1, 1, a - 2, b - 2, carbon);
        for (var y = 5.0; y < b - 5; y += 5.0) {
          _line(3, y, a - 3, y, alloy, 2.6);
        }
        _rect(a * 0.52, 1, a * 0.21, b - 2, graphite);
        _bolt(a * 0.63, 7, 2.5);
        _bolt(a * 0.63, b - 7, 2.5);
      case BoardDesign.circuit:
        _rect(0, 0, a, b, carbon);
        for (var i = 0; i < 5; i++) {
          final x = a * (0.14 + i * 0.16);
          final y = b * (0.26 + i * 0.11);
          _line(x, 0, x, y, edge, 1.7);
          _line(x, y, 0, y + x, alloy, 1.3);
          _disk(x, y, 2.6, alloy);
        }
      case BoardDesign.walnut:
        _walnut(Rect.fromLTWH(3, 2, a * 0.72, b - 4), vertical: true);
        _line(a * 0.72 + 3, 2, a * 0.72 + 3, b - 2, _Skin.gold, 2);
        for (final y in [6.0, b - 6]) {
          _bolt(a * 0.4, y);
        }
      case BoardDesign.mesh:
        _gradient(face, [edge, graphite, alloy]);
        _honeycomb(face.deflate(2), 4.8, _Skin.black);
        final band = b * 0.59;
        _line(0, band, a, band - a * 0.36, carbon, 13);
        _line(0, band, a, band - a * 0.36, const Color(0xFFFFAC24), 3);
      case BoardDesign.copper:
        _vents(face.deflate(2), gap: 3.7);
        final size = math.min(6.0, a * 0.16);
        final inset = a * 0.25;
        _copperPipe(
          Path()
            ..moveTo(inset, b)
            ..lineTo(inset, a * 0.43)
            ..cubicTo(inset, a * 0.06, a - inset, a * 0.06, a - inset, a * 0.43)
            ..lineTo(a - inset, b),
          size,
        );
        _rect(1, b * 0.66, a - 2, 6, edge);
        _bolt(a * 0.5, b * 0.66 + 3, 1.7);
    }
    _line(1, 0.9, a - 1, 0.9, alloy, 1.0);
    _line(1, b - 1, a - 1, b - 1, carbon, 1.5);
    canvas.restore();
  }
}
