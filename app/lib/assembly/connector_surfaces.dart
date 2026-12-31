part of 'surfaces.dart';

extension _ConnectorSurfaces on _Skin {
  void _laminateEdge() {
    final tall = h > w;
    final span = tall ? h : w;
    final depth = tall ? w : h;
    canvas.save();
    if (tall) {
      canvas.translate(w, 0);
      canvas.rotate(math.pi / 2);
    }
    _gradient(Rect.fromLTWH(0, 0, span, depth), [
      edge,
      graphite,
      carbon,
      _Skin.black,
    ], vertical: true);
    _line(0, depth * 0.65, span, depth * 0.65, _Skin.black, 1.3);
    _line(0, depth * 0.76, span, depth * 0.76, edge, 0.55);
    for (var x = 10.0; x < span - 8; x += 17.5) {
      _rect(x, depth * 0.25, 4.5, 1.6, _Skin.black);
      _rect(x + 0.5, depth * 0.25, 3.5, 0.5, alloy);
    }
    canvas.restore();
  }

  bool _sensePins(String supply) =>
      supply.startsWith('16-pin') || supply.startsWith('12V-2x6');

  void _atxSocket(String supply) {
    final tall = h > w;
    final span = tall ? h : w;
    final depth = tall ? w : h;
    final sense = _sensePins(supply);
    final header = sense ? 2.3 : 0.0;
    final columns = span > 32
        ? 12
        : sense
        ? 6
        : 4;
    final unit = math.min((span - 2.0) / columns, (depth - header - 1.4) / 2);
    canvas.save();
    if (tall) {
      canvas.translate(w, 0);
      canvas.rotate(math.pi / 2);
    }
    _gradient(Rect.fromLTWH(0, 0, span, depth), [
      edge,
      carbon,
      graphite,
    ], vertical: true);
    final ox = (span - columns * unit) / 2;
    if (sense) {
      _rect(span / 2 - 4.8, 0.5, 9.6, header, _Skin.black);
      for (var i = 0; i < 4; i++) {
        _rect(span / 2 - 3.9 + i * 2.2, 1.0, 1.2, 1.2, _Skin.gold);
      }
    }
    for (var i = 0; i < columns; i++) {
      for (final row in [0, 1]) {
        final x = ox + i * unit + unit * 0.5;
        final y = (depth + header) * 0.5 + (row - 0.5) * unit;
        final r = unit * 0.418;
        final chamfer = (i + row).isEven ? r * 0.64 : 0.0;
        final hole = Path()
          ..moveTo(x - r, y - r)
          ..lineTo(x + r, y - r)
          ..lineTo(x + r, y + r - chamfer)
          ..lineTo(x + r - chamfer, y + r)
          ..lineTo(x - r + chamfer, y + r)
          ..lineTo(x - r, y + r - chamfer)
          ..close();
        canvas.drawPath(hole, _ink(_Skin.black));
        canvas.drawPath(hole, _ink(edge, 0.24));
        _rect(x - 0.58, y - 0.53, 1.16, 1.06, alloy);
        _rect(x - 0.38, y - 0.14, 0.76, 0.41, graphite);
      }
    }
    canvas.restore();
  }

  void _powerWall(String supply) {
    final tall = h > w;
    final span = tall ? h : w;
    final depth = tall ? w : h;
    canvas.save();
    if (tall) {
      canvas.translate(w, 0);
      canvas.rotate(math.pi / 2);
    }
    _gradient(Rect.fromLTWH(0, 0, span, depth), [
      graphite,
      carbon,
      edge,
    ], vertical: true);
    final n = span > 32
        ? 12
        : span > 17
        ? _sensePins(supply)
              ? 6
              : 4
        : 2;
    for (var i = 0; i < n; i++) {
      final x = (i + 0.5) * span / n;
      _line(x, 0, x, depth - 1, carbon, 1.4);
      _line(x - 0.7, 1, x - 0.7, depth - 1, edge, 0.6);
    }
    final lock = math.min(span * 0.45, 8.0);
    _rect((span - lock) * 0.5, depth * 0.33, lock, depth * 0.4, graphite);
    _rect((span - lock) * 0.5, depth * 0.33, lock, 1.2, edge);
    canvas.restore();
  }

  void _ioHousing() {
    _rect(0, 0, w, h, _Skin.black);
    for (final (top, height, fraction) in [
      (3.0, 24.0, 0.98),
      (29.0, 11.0, 0.73),
      (42.0, 21.0, 0.96),
      (67.0, 31.0, 0.91),
      (100.0, 33.0, 0.8),
    ]) {
      final width = w * fraction;
      final sheet = Rect.fromLTWH(1, top, width - 1, height);
      _gradient(sheet, [edge, alloy, edge, graphite]);
      canvas.drawRect(sheet, _ink(carbon, 0.8));
      _line(
        2,
        top + 1,
        width - 1,
        top + 1,
        _Skin.white.withValues(alpha: 0.7),
        0.7,
      );
      _rect(width - 2.5, top + 2, 1.7, height - 4, carbon);
      for (final t in [top + 2.5, top + height - 2.5]) {
        _rect(4, t - 0.65, math.min(8, width * 0.44), 1.3, carbon);
        _rect(5, t - 0.6, math.min(6, width * 0.28), 0.6, alloy);
      }
    }
  }

  void _socket() {
    if (math.min(w, h) < 18) {
      _gradient(bounds, [edge, alloy, edge], vertical: w > h);
      return;
    }
    _gradient(bounds, [edge, alloy, graphite, alloy]);
    _rect(3.5, 4, w - 8, h - 8, carbon);
    _rect(7, 6, w - 15, h - 12, _Skin.black);
    _gradient(Rect.fromLTWH(9, 8, w - 19, h - 16), [
      _Skin.gold,
      const Color(0xFFFFEDBD),
      _Skin.gold,
    ]);
    for (var y = 9.5; y < h - 9; y += 2.1) {
      _line(9, y, w - 10, y, const Color(0xAA704222), 0.85);
    }
    for (var x = 10.0; x < w - 10; x += 2.1) {
      _line(x, 8.5, x, h - 8, const Color(0x99FFF0A9), 0.6);
    }
    _rect(w * 0.36, h * 0.36, w * 0.28, h * 0.28, carbon);
    _rect(10, 1, w - 20, 4, graphite);
    _line(10, 2, w - 10, 2, alloy, 1.4);
    _line(w - 5, 8, w - 5, h - 7, _Skin.black, 3.8);
    _line(w - 5, 8, w - 5, h - 7, _Skin.white, 1.4);
    _rect(w - 7, h - 9, 7, 3, alloy);
    _rect(17, h - 5, w - 34, 4, edge);
    _bolt(w / 2, h - 3, 1.5);
    _screws(4);
  }

  void _expansionSlot() {
    final upright = h > w;
    final length = upright ? h : w;
    final width = upright ? w : h;
    final plastic = board == BoardDesign.retro
        ? upright
              ? const Color(0xFFFFCD43)
              : const Color(0xFFF6EBDA)
        : board == BoardDesign.workstation
        ? alloy
        : edge;
    _rect(0, 0, w, h, plastic);
    if (length < 20) {
      _rect(1.8, 1.8, w - 3.6, h - 3.6, carbon);
      return;
    }
    canvas.save();
    if (upright) {
      canvas.translate(w, 0);
      canvas.rotate(math.pi * 0.5);
    }
    _rect(1, 1, length - 2, width - 2, _Skin.black);
    final strip = width * 0.5;
    _line(4, strip, length - 5, strip, _Skin.gold, 1.1);
    final n = (length - 10) ~/ 2;
    final pads = Path();
    for (var i = 0; i < n; i++) {
      final x = 5 + i * 2.0;
      pads.addRect(Rect.fromLTWH(x, strip - 1.4, 0.8, 2.8));
    }
    canvas.drawPath(pads, _ink(_Skin.gold.withValues(alpha: 0.82)));
    _rect(length * (upright ? 0.45 : 0.15), 1, 2.6, width - 2, plastic);
    for (final x in [if (upright) 1.0, length - 7]) {
      _rect(x, 0, 6, width, plastic);
      _line(x + 1, 0.7, x + 1, width - 1, alloy, 1);
      _line(x + 4.5, 0.7, x + 4.5, width - 1, graphite, 1.3);
    }
    canvas.restore();
  }

  void _boardPorts() {
    _gradient(bounds, [alloy, edge, graphite, alloy]);
    final mid = w / 2;
    final blue = board == BoardDesign.retro
        ? const Color(0xFFE2BF52)
        : const Color(0xFF477FDB);
    void port(double x, double y, double width, double height, Color tab) {
      _rect(
        x - width / 2 - 0.8,
        y - height / 2 - 0.8,
        width + 1.6,
        height + 1.6,
        alloy,
      );
      _rect(x - width / 2, y - height / 2, width, height, _Skin.black);
      _rect(x - width * 0.39, y - height * 0.23, width * 0.78, 1.85, tab);
    }

    for (final y in [12.0, 21.0, 46.0, 55.0, 72.0]) {
      port(mid, y, w * 0.64, 6.2, y < 45 ? edge : blue);
    }
    port(mid, 33, w * 0.7, 5.4, _Skin.gold);
    port(mid, 87, w * 0.67, 13, edge);
    _rect(mid - w * 0.14, 91, w * 0.28, 3, graphite);
    for (var i = 0; i < 6; i++) {
      final x = mid + w * 0.044 * (i - 2.5);
      _rect(x, 84, 0.58, 3.5, _Skin.gold);
    }
    for (final (i, color) in [
      const Color(0xFF669FE1),
      const Color(0xFF75AC7B),
      const Color(0xFFD68787),
    ].indexed) {
      final y = 103.0 + i * 10;
      _disk(mid, y, 4.6, carbon);
      _disk(mid, y, 3.9, color);
      _disk(mid, y, 2.4, _Skin.black);
    }
    _line(0, 64, w, 64, graphite, 1.8);
    _screws(4);
  }

  void _cardBracket(String outputs) {
    final turn = w < h;
    final len = turn ? h : w;
    final depth = turn ? w : h;
    canvas.save();
    if (turn) {
      canvas.translate(0, h);
      canvas.rotate(-math.pi / 2);
    }
    final area = Rect.fromLTWH(0, 0, len, depth);
    _gradient(area, [alloy, edge, alloy, edge], vertical: true);
    _line(1, 1.5, len - 2, 1.5, _Skin.white, 0.8);
    _line(1, depth - 2, len - 2, depth - 2, carbon, 1.4);
    final low = len < 89;
    final ports = RegExp(r'^[DH]{3,5}$').hasMatch(outputs)
        ? outputs
        : low
        ? 'DDH'
        : 'DDDH';
    // 半高挡板只有约 69 mm，四个全尺寸插口分两排，左右留给固定螺丝
    final columns = low && ports.length >= 4
        ? (ports.length + 1) ~/ 2
        : ports.length;
    final cy = math.min(10.5, depth * 0.25 + 1.5);
    final rowPitch = math.min(13.0, depth - cy - 10.0);
    for (var i = 0; i < ports.length; i++) {
      final row = i ~/ columns;
      final count = math.min(columns, ports.length - row * columns);
      final span = math.min((len - 19) / count, 24.0);
      final x = len * 0.5 + (i % columns - (count - 1) / 2) * span;
      final hdmi = ports[i] == 'H';
      final half = hdmi ? 7.3 : 8.5;
      final height = hdmi ? 3.1 : 3.8;
      canvas.save();
      canvas.translate(x, cy + row * rowPitch);
      canvas.scale(math.min(1.0, span * 0.43 / half));
      // HDMI 两侧收口，DP 只在一侧有切角，插座内保留绝缘舌与两排触点
      final rim = Path()
        ..moveTo(-half, -height)
        ..lineTo(half, -height)
        ..lineTo(half, height - 2.45)
        ..lineTo(half - 2.45, height)
        ..lineTo(-half + (hdmi ? 2.45 : 0), height)
        ..lineTo(-half, height - 2.45)
        ..close();
      canvas.drawPath(rim, _ink(carbon, 1.65));
      canvas.drawPath(rim, _ink(_Skin.black));
      canvas.drawPath(rim, _ink(alloy, 0.48));
      _line(-half, -height, half, -height, _Skin.white, 0.48);
      final tongue = half - 1.45;
      final y = hdmi ? 0.0 : -0.75;
      _rect(-tongue, y - 0.85, 2 * tongue, 1.7, const Color(0xFF414852));
      final pitch = (2 * tongue - 1.5) / 9;
      final pins = Path();
      for (var p = 0; p < 10; p++) {
        final tx = -tongue + 0.75 + p * pitch;
        pins
          ..moveTo(tx, y - 0.95)
          ..lineTo(tx, y - 0.22);
        if (hdmi && p == 9) continue;
        final bx = hdmi ? tx + pitch * 0.5 : tx;
        pins
          ..moveTo(bx, y + 0.22)
          ..lineTo(bx, y + 0.95);
      }
      canvas.drawPath(pins, _ink(_Skin.gold, 0.54));
      canvas.restore();
    }
    final lastY = cy + (ports.length > columns ? rowPitch : 0.0);
    final vent = Rect.fromLTRB(9, lastY + 6.5, len - 9, depth - 3);
    if (vent.height > 2) {
      _honeycomb(vent, math.min(4.0, vent.height * 0.35), _Skin.black);
    }
    _bolt(5, cy, 2.1);
    _bolt(len - 5, cy, 2.1);
    canvas.restore();
  }
}
