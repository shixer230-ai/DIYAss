part of 'surfaces.dart';

extension _EnclosureSurfaces on _Skin {
  void enclosureRoof(String text) {
    final ports = text.startsWith('lower|') || text == 'compact|plain';
    final cavity = Rect.fromLTRB(13, 12, w - (ports ? 65 : 13), h - 12);
    _gradient(bounds, [edge, graphite, carbon], vertical: true);
    canvas.drawRect(cavity.inflate(2), _ink(_Skin.black));
    _gradient(cavity, [carbon, graphite, carbon]);
    final mesh = cavity.deflate(6);
    if (text.endsWith('|monolith')) {
      final center = Offset(mesh.left + 76, mesh.center.dy);
      final cut = Path()..addOval(Rect.fromCircle(center: center, radius: 71));
      canvas.save();
      canvas.clipPath(cut);
      _honeycomb(cut.getBounds(), 4.2, _Skin.black);
      canvas.restore();
      _disk(center.dx, center.dy, 71, edge, 1.4);
    } else {
      _honeycomb(mesh, 4.3, _Skin.black.withValues(alpha: 0.8));
    }
    for (final y in [cavity.top + 6, cavity.bottom - 6]) {
      for (
        var x = cavity.left + 18;
        x < cavity.right - 7;
        x += math.min(60.0, cavity.width / 5)
      ) {
        _rect(x - 8, y - 2, 15, 4, carbon);
        _line(x - 7, y + 2, x + 6, y + 2, edge, 0.7);
        _bolt(x - 3, y, 1.8);
      }
    }
    if (ports) {
      final x = w - 33;
      _line(w - 56, 8, w - 56, h - 8, carbon);
      _line(w - 55, 8, w - 55, h - 8, edge, 0.8);
      _disk(x, h - 33, 13, _Skin.black);
      _disk(x, h - 33, 10, graphite);
      _disk(x, h - 33, 9, alloy, 1.4);
      _disk(x, h - 33, 6, carbon, 0.85);
      _line(x, h - 41, x, h - 34, graphite, 4);
      _line(x, h - 41, x, h - 34, alloy, 1.15);
      for (final y in [24.0, 44.0]) {
        _usbA(x - 8, y);
      }
      _rect(x - 6, 65, 12, 5, _Skin.black);
      _line(x - 4, 67.5, x + 4, 67.5, alloy, 1.1);
      _disk(x, 86, 5.5, alloy);
      _disk(x, 86, 4, _Skin.black);
    }
    _screws(6);
  }

  void _usbA(double x, double y) {
    _rect(x - 1, y - 1, 18, 9, alloy);
    _rect(x, y, 16, 7, _Skin.black);
    _rect(x + 1.5, y + 3.5, 13, 2.5, Color.lerp(_Skin.pcb, alloy, 0.26)!);
    for (var pin = 0; pin < 4; pin++) {
      _rect(x + 3 + 3.0 * pin, y + 4.0, 1.4, 1.3, _Skin.gold);
    }
  }

  void _backTray(List<String> data) {
    final bay = data[1];
    final top = double.parse(data[2]);
    final boardX = data.length >= 9 ? double.parse(data[7]) : w - 108;
    final boardY = data.length >= 9 ? double.parse(data[8]) : top + 79;
    final compact = bay == 'front' || bay == 'compact';
    _gradient(bounds, [graphite, carbon, graphite], vertical: true);
    final edgeBox = bounds.deflate(8);
    canvas.drawRect(edgeBox, _ink(_Skin.black, 2.3));
    canvas.drawRect(edgeBox.deflate(2), _ink(edge, 0.9));
    final mounting = Rect.fromCenter(
      center: Offset(boardX, boardY),
      width: 128,
      height: 112,
    );
    _gradient(mounting.inflate(5), [carbon, edge, carbon]);
    canvas.drawRect(mounting, _ink(_Skin.black));
    if (data[6] == 'io') {
      _gradient(mounting.deflate(3), [carbon, graphite]);
      final plate = mounting.deflate(14);
      _gradient(plate, [edge, graphite, carbon]);
      _rect(boardX - 35, boardY - 31, 70, 62, carbon);
      _rect(boardX - 32, boardY - 28, 64, 56, _Skin.black);
      for (final x in [-40.0, 40.0]) {
        for (final y in [-34.0, 34.0]) {
          _bolt(boardX + x, boardY + y);
        }
      }
    }
    final column = math.max(34.0, mounting.left - 41);
    if (column < mounting.left - 10) {
      for (final dx in [-21.0, 21.0]) {
        _line(column + dx, 16, column + dx, h - 16, carbon, 4.0);
        _line(column + dx + 1.5, 16, column + dx + 1.5, h - 16, edge, 0.8);
      }
      for (var y = 43.0; y < h - 30; y += 73) {
        _rect(column - 16, y - 5, 32, 10, _Skin.black);
        _rect(column - 13, y - 6, 26, 9, edge);
        _rect(column - 12, y - 5, 24, 7, graphite);
      }
    }
    if (compact && column > 85) {
      _honeycomb(Rect.fromLTWH(17, 16, column - 44, h - 32), 4.3, _Skin.black);
    }
    final lower = h - mounting.bottom;
    if (lower >= 125) {
      final y = mounting.bottom + 18;
      for (final x in [w - 99, w - 185]) {
        if (x < column + 26) continue;
        _rect(x, y, 76, 104, carbon);
        _rect(x + 3, y + 3, 70, 98, graphite);
        for (final dx in [7.0, 69.0]) {
          _bolt(x + dx, y + 8, 1.7);
          _bolt(x + dx, y + 96, 1.7);
        }
        _vents(Rect.fromLTWH(x + 13, y + 16, 50, 72), gap: 8, slant: 9);
      }
    }
    for (final y in [20.0, h - 20]) {
      for (var x = 28.0; x < w - 24; x += 87) {
        _line(x, y, x + 20, y, _Skin.black, 3);
      }
    }
    _screws(6);
  }

  void enclosureRear(String text) {
    final data = text.split('|');
    if (data.length < 7) {
      _vents(bounds.deflate(8), gap: 8);
      return;
    }
    final bay = data[1];
    final lower = bay == 'lower';
    final rear = bay == 'rear';
    final offset = rear ? 90.0 : 0.0;
    final ioTop = double.parse(data[2]) + 5;
    final first = double.parse(data[3]) - 7;
    final upright = data[4] == 'upright';
    final bracket = data.length >= 12 && data[4] != 'empty'
        ? Rect.fromLTWH(
            double.parse(data[7]),
            double.parse(data[8]),
            double.parse(data[9]),
            double.parse(data[10]),
          )
        : null;
    final slotsEnd = h - (lower ? 92 : 8);
    final left = offset + 23;
    final panelRight = upright && bracket != null ? bracket.left - 4 : w - 15;
    _gradient(bounds, [graphite, carbon, graphite], vertical: true);
    if (data[0] == 'inside') {
      _rect(offset + 10, ioTop, 49, 139, _Skin.black);
      _gradient(Rect.fromLTWH(offset + 12, ioTop + 2, 45, 135), [
        edge,
        graphite,
        carbon,
      ]);
      for (final x in [offset + 17, offset + 52]) {
        _line(x, ioTop + 8, x, ioTop + 130, carbon, 1.6);
        _line(x + 1, ioTop + 8, x + 1, ioTop + 130, edge, 0.65);
      }
      for (var y = first; y + 16 < slotsEnd; y += 20) {
        _slot(left, y, panelRight - left);
      }
      _screws(6);
      return;
    }
    if (rear) {
      _line(93, 0, 93, h, _Skin.black, 1.7);
      _honeycomb(Rect.fromLTRB(9, 11, 82, h - 190), 4, carbon);
      _honeycomb(
        Rect.fromLTRB(165, ioTop, w - 12, first - 18),
        4.3,
        _Skin.black,
      );
    }
    if (bay == 'compact' && upright) {
      _vents(Rect.fromLTWH(w - 88, 28, 73, 105), gap: 7);
    }
    _rect(offset + 10, ioTop, 49, 139, _Skin.black);
    if (data[6] == 'io') _ioShield(offset + 12, ioTop + 2);
    if (data[5] != 'empty') {
      final sfx = data[5] == 'sfx';
      final length = sfx ? 125.0 : 150.0;
      final height = sfx ? 63.5 : 86.0;
      if (lower || rear) {
        canvas.save();
        if (rear) {
          canvas.translate(48 - height / 2, h - 92 + length / 2);
          canvas.rotate(-math.pi / 2);
        } else {
          canvas.translate((w - length) / 2 - 4, h - 2 - height);
        }
        _mains(length, height);
        canvas.restore();
      } else {
        _powerSocket(w - 44, 4);
      }
    }
    final slotCount = ((slotsEnd - first) / 20).floor().clamp(0, 8);
    for (var i = 0; i < slotCount; i++) {
      final y = first + 20 * i;
      _slot(left, y, panelRight - left);
    }
    if (bracket != null && !bracket.isEmpty) {
      canvas.save();
      canvas.drawRect(bracket.inflate(1.3), _ink(_Skin.black));
      canvas.translate(bracket.left, bracket.top);
      canvas.clipRect(Offset.zero & bracket.size);
      _Skin(
        canvas,
        bracket.width,
        bracket.height,
        Color(int.parse(data[11])),
      )._cardBracket(data.length > 12 ? data[12] : '');
      canvas.restore();
    }
    _screws(6);
  }

  void _ioShield(double x, double y) {
    canvas.save();
    canvas.translate(x, y);
    _gradient(const Rect.fromLTWH(0, 0, 45, 135), [edge, carbon, alloy]);
    _rect(2, 2, 41, 131, carbon);
    for (final x in [5.0, 24.0]) {
      _usbA(x, 8);
      _usbA(x, 46);
      _usbA(x, 59);
      _usbA(x, 86);
    }
    _rect(5, 23, 21, 7, _Skin.black);
    _rect(7, 26, 17, 1.3, alloy);
    _rect(5, 34, 21, 7, _Skin.black);
    _rect(7, 37, 17, 1.3, _Skin.gold);
    _disk(34, 30, 5, edge);
    _disk(34, 30, 3.2, _Skin.black);
    _rect(24, 69, 16, 14, alloy);
    _rect(25, 70, 14, 10, _Skin.black);
    _rect(29, 80, 6, 2, _Skin.black);
    for (var i = 0; i < 6; i++) {
      _rect(26.5 + 2 * i, 70, 0.8, 4, _Skin.gold);
    }
    _rect(6, 71, 14, 9, _Skin.black);
    _line(8, 75, 18, 75, alloy, 1.35);
    for (final x in [12.0, 33.0]) {
      _disk(x, 103, 5, _Skin.gold);
      _disk(x, 103, 3, carbon);
      _disk(x, 103, 1.5, _Skin.gold);
    }
    for (var i = 0; i < 3; i++) {
      final x = 9.5 + 13 * i;
      _disk(x, 120, 5.5, edge);
      _disk(x, 120, 4, alloy);
      _disk(x, 120, 3.2, _Skin.black);
    }
    canvas.restore();
  }

  void _powerSocket(double x, double y) {
    final port = Path()
      ..moveTo(x, y + 7)
      ..lineTo(x + 6, y + 1)
      ..lineTo(x + 22, y + 1)
      ..lineTo(x + 28, y + 7)
      ..lineTo(x + 28, y + 21)
      ..lineTo(x, y + 21)
      ..close();
    canvas.drawPath(port, _ink(edge, 2.7));
    canvas.drawPath(port, _ink(_Skin.black));
    for (var i = 0; i < 3; i++) {
      _rect(x + 5 + 8.0 * i, y + (i.isOdd ? 5 : 10), 2, 6, alloy);
    }
  }

  void _mains(double width, double height) {
    _gradient(Rect.fromLTWH(0, 0, width, height), [graphite, edge, carbon]);
    _honeycomb(Rect.fromLTRB(3, 3, width - 45, height - 3), 3.5, _Skin.black);
    final x = width - 36;
    _powerSocket(x, height / 2 - 23);
    _rect(x + 3, height / 2 + 4, 22, 16, _Skin.black);
    _rect(x + 5, height / 2 + 6, 18, 12, carbon);
    _line(x + 10, height / 2 + 9, x + 10, height / 2 + 15, alloy);
    _disk(x + 18, height / 2 + 12, 2.25, alloy, 0.85);
    for (final y in [5.0, height - 5]) {
      _bolt(6, y, 2.3);
      _bolt(width - 6, y, 2.3);
    }
  }

  void _slot(double x, double y, double length) {
    if (length < 34) return;
    _rect(x - 1, y - 1, length + 2, 19, _Skin.black);
    _rect(x, y, length, 17, graphite);
    _bolt(x + 6, y + 8, 2);
    _vents(Rect.fromLTWH(x + 15, y + 4, length - 20, 9), gap: 5, slant: 4);
  }

  // 风扇每帧转动，罩网只需为每种尺寸生成一次
  static final _meshPaths = <(String, Size), Path>{};

  Path _woven(String pattern) {
    final key = (pattern, bounds.size);
    final existing = _meshPaths[key];
    if (existing != null) return existing;
    if (_meshPaths.length >= 24) _meshPaths.remove(_meshPaths.keys.first);
    final lines = Path();
    switch (pattern) {
      case 'triangles':
        const pitch = 16.0;
        const rise = 13.8564;
        final span = h / 1.73205;
        for (var x = -span; x < w + span; x += pitch) {
          lines
            ..moveTo(x, 0)
            ..lineTo(x + span, h)
            ..moveTo(x, 0)
            ..lineTo(x - span, h);
        }
        for (var y = 0.0; y < h; y += rise) {
          lines
            ..moveTo(0, y)
            ..lineTo(w, y);
        }
      case 'squares':
        for (var x = w / 2 % 11; x < w; x += 11) {
          lines
            ..moveTo(x, 0)
            ..lineTo(x, h);
        }
        for (var y = h / 2 % 11; y < h; y += 11) {
          lines
            ..moveTo(0, y)
            ..lineTo(w, y);
        }
      case 'slats':
        for (var x = w / 2 % 8; x < w; x += 8) {
          lines
            ..moveTo(x, 0)
            ..lineTo(x, h);
        }
      case 'holes':
        for (var y = 9.0; y < h; y += 9) {
          for (var x = w / 2 % 9; x < w; x += 9) {
            lines.addOval(Rect.fromCircle(center: Offset(x, y), radius: 2.7));
          }
        }
      default:
        final pitch = pattern == 'fine' ? 4.0 : 6.0;
        for (var x = -h; x < w; x += pitch) {
          lines
            ..moveTo(x, 0)
            ..lineTo(x + h, h)
            ..moveTo(x, h)
            ..lineTo(x + h, 0);
        }
    }
    return _meshPaths[key] = lines;
  }

  void enclosureScreen(String pattern) {
    if (pattern.isEmpty ||
        pattern == 'plain' ||
        pattern == 'monolith' ||
        pattern == 'brushed' ||
        pattern == 'bays') {
      return;
    }
    if (pattern == 'mesh') {
      frontScreen();
      return;
    }
    final rim = bounds.deflate(6);
    final screen = _woven(pattern);
    final (opacity, gauge) = switch (pattern) {
      'triangles' => (0.60, 2.3),
      'squares' => (0.57, 2.2),
      'slats' => (0.7, 4.2),
      'fine' => (0.34, 0.7),
      'holes' => (0.56, 2.7),
      _ => (0.36, 0.9),
    };
    canvas.save();
    canvas.clipRect(rim);
    canvas.drawPath(
      screen,
      _ink(_Skin.black.withValues(alpha: opacity), gauge),
    );
    if (pattern == 'slats' || pattern == 'triangles' || pattern == 'squares') {
      canvas.save();
      canvas.translate(gauge * 0.49, gauge * 0.42);
      canvas.drawPath(screen, _ink(_Skin.white.withValues(alpha: 0.22), 0.72));
      canvas.restore();
    }
    if (pattern == 'prism') _facets();
    canvas.restore();
    canvas.drawRect(rim, _ink(_Skin.black.withValues(alpha: 0.58), 2.6));
    canvas.drawRect(
      rim.deflate(2),
      _ink(_Skin.white.withValues(alpha: 0.24), 0.72),
    );
  }

  void _facets() {
    final p = Offset(w * 0.32, h * 0.29);
    final q = Offset(w * 0.71, h * 0.68);
    final left = Offset(0, h * 0.55);
    final right = Offset(w, h * 0.42);
    void plane(Offset a, Offset b, Offset c, double shade) {
      final path = Path()..addPolygon([a, b, c], true);
      canvas.drawPath(
        path,
        _ink(
          (shade < 0 ? _Skin.black : _Skin.white).withValues(
            alpha: shade.abs(),
          ),
        ),
      );
      canvas.drawPath(path, _ink(_Skin.white.withValues(alpha: 0.25), 1.25));
    }

    plane(bounds.topLeft, bounds.topRight, p, 0.14);
    plane(bounds.topRight, right, p, -0.18);
    plane(p, right, q, 0.09);
    plane(left, p, q, -0.08);
    plane(left, q, bounds.bottomLeft, 0.12);
    plane(bounds.bottomLeft, q, bounds.bottomRight, -0.20);
    plane(bounds.bottomRight, q, right, 0.07);
  }

  void enclosurePanel(String pattern, bool mesh) {
    if (pattern == 'hybrid') {
      _gradient(bounds, [graphite, carbon]);
      final grille = Path();
      for (var x = 8.0; x < w - 6; x += 9) {
        for (var y = 8.0; y < h - 6; y += 9) {
          grille.addRect(Rect.fromLTWH(x - 3, y - 3, 6, 6));
        }
      }
      canvas.drawPath(grille, _ink(_Skin.black));
      _line(2, 1, w - 2, 1, edge, 1.3);
      return;
    }
    if (pattern.startsWith('tray|')) {
      _backTray(pattern.split('|'));
      return;
    }
    if (pattern.startsWith('rear|')) {
      enclosureRear(pattern);
      return;
    }
    if (mesh && pattern == 'holes') {
      _gradient(bounds, [edge, graphite, carbon]);
      canvas.save();
      canvas.clipRect(bounds.deflate(10));
      canvas.drawPath(_woven(pattern), _ink(_Skin.black));
      canvas.restore();
      _screws(5);
      return;
    }
    switch (pattern) {
      case 'monolith':
        _gradient(bounds, [edge, graphite, graphite, carbon]);
        for (var y = 15.0; y < h - 12; y += 6) {
          _rect(w - 8, y, 4, 2.6, carbon);
        }
        _line(w - 13, 0, w - 13, h, carbon, 1.8);
        _line(w - 14, 0, w - 14, h, edge, 0.8);
      case 'brushed':
      case 'portable':
        _gradient(bounds, [carbon, edge, graphite, edge, carbon]);
        final grain = Path();
        for (var i = 0; i < w; i += 2) {
          final x = i + 0.32 * math.sin(i * 73);
          grain
            ..moveTo(x, 0)
            ..lineTo(x, h);
        }
        canvas.drawPath(grain, _ink(_Skin.black.withValues(alpha: 0.13), 0.66));
        final portable = pattern == 'portable';
        final x = portable ? w / 2 : 26.0;
        final y = portable ? h * 0.27 : h - 30;
        _disk(x, y, 10, _Skin.black);
        _disk(x, y, 8, graphite);
        _disk(x, y, 7.6, alloy, 1.3);
        for (var i = 0; i < 2; i++) {
          final dx = portable ? x - 21 + 24 * i : x + 26 + 26 * i;
          _rect(dx, h - 30, i == 0 ? 17 : 13, 7, _Skin.black);
          _rect(dx + 2, h - 28, i == 0 ? 13 : 9, 1.8, edge);
        }
      case 'smoked':
        _gradient(bounds, [graphite, carbon, _Skin.black]);
        _gradient(bounds.deflate(7), [_Skin.black, carbon, _Skin.black]);
        final reflection = Path()
          ..moveTo(8, 8)
          ..lineTo(w - 8, 8)
          ..lineTo(w - 8, h * 0.23)
          ..lineTo(8, h * 0.65)
          ..close();
        canvas.drawPath(reflection, _ink(_Skin.white.withValues(alpha: 0.09)));
        _screws(4);
      case 'bays':
        _gradient(bounds, [edge, graphite, carbon]);
        for (var y = 17.0; y <= 60; y += 43) {
          _rect(15, y, w - 30, 42, _Skin.black);
          _rect(17, y + 2, w - 34, 38, graphite);
          _line(20, y + 4, w - 20, y + 4, edge);
        }
        _disk(w - 27, 126, 10, carbon);
        _disk(w - 27, 126, 7, alloy, 1.25);
        _vents(Rect.fromLTWH(16, h * 0.50, w - 32, h * 0.45), gap: 6);
      default:
        _casePanel(mesh);
    }
  }
}
