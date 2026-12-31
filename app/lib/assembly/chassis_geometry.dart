part of 'geometry.dart';

extension _ChassisGeometry on AssemblyGeometry {
  void _buildChassis() {
    if (model.plan['case'] == null) return;
    final c = chassis;
    if (c.open) {
      _openStand();
    } else {
      _enclosure();
    }
    _supportBoard();
    for (final edgeX in [c.rear + 27, front - 28]) {
      for (final edgeZ in [c.back + 24, c.side - 24]) {
        _box(
          'case',
          edgeX,
          c.floor - c.rail - c.foot / 2,
          edgeZ,
          c.slim ? 30 : 44,
          c.foot,
          30,
          Finish.frame,
          axis: c.slim ? RoundAxis.y : null,
        );
      }
    }
    if (nameplate.isNotEmpty) _badge();
  }

  void _openStand() {
    final c = chassis;
    final h = roof - c.floor;
    for (final edgeZ in [c.back + 6, c.side - 6]) {
      for (final edgeY in [c.floor - c.rail / 2, roof + c.rail / 2]) {
        _box(
          'case',
          c.centerX,
          edgeY,
          edgeZ,
          c.length,
          c.rail,
          12,
          Finish.beam,
        );
      }
      for (final edgeX in [c.rear, front]) {
        _box('case', edgeX, c.centerY, edgeZ, 12, h, 12, Finish.beam);
      }
    }
    for (final edgeX in [c.rear + 15, front - 15]) {
      for (final edgeY in [c.floor - c.rail / 2, roof + c.rail / 2]) {
        _box(
          'case',
          edgeX,
          edgeY,
          c.centerZ,
          14,
          c.rail,
          c.width - 24,
          Finish.beam,
        );
      }
    }
    final (right, bottom) = _boardEdge;
    for (final mountY in [bottom, 175.0]) {
      _box(
        'case',
        c.centerX,
        mountY,
        -103,
        front - c.rear - 12,
        10,
        4,
        Finish.beam,
      );
    }
    for (final mountX in [-186.0, right]) {
      _box(
        'case',
        mountX,
        (bottom + 175) / 2,
        -96,
        10,
        185 - bottom,
        10,
        Finish.beam,
      );
    }
    _box('case', -117, c.floor + 1, c.centerZ - 4, 174, 2, 170, Finish.grille);

    if (frameFans == 0) return;
    final length = math.min(h - 12, c.fanDiameter * frameFans + 31);
    for (final sign in [-1, 1]) {
      _box(
        'case',
        front,
        c.centerY + sign * (length / 2 + 3),
        c.centerZ,
        12,
        6,
        c.width - 24,
        Finish.beam,
      );
    }
    _box(
      'case',
      front,
      c.centerY,
      c.centerZ,
      22,
      length,
      c.fanDiameter + 20,
      Finish.frame,
      sides: const {Face.front: Finish.intake, Face.rear: Finish.intake},
    );
  }

  (double, double) get _boardEdge {
    final type = model.boardType;
    final right = mini
        ? -32.0
        : type == 'E-ATX'
        ? 78.0
        : 42.0;
    final bottom = mini
        ? 22.0
        : type == 'ATX' || type == 'E-ATX'
        ? -113.0
        : -52.0;
    return (right, bottom);
  }

  void _supportBoard() {
    final (right, bottom) = _boardEdge;
    final depth = chassis.open ? 4.0 : 5.0;
    for (final x in [-186.0, right]) {
      for (final y in [bottom, 175.0]) {
        if (y < chassis.floor + 4 || x > chassis.front - 13) continue;
        if (!chassis.open && chassis.lowerBay && y < chassis.deckTop + 4) {
          continue;
        }
        if (chassis.bay == PowerBay.rear && x > chassis.front - 154) continue;
        _box(
          'case',
          x,
          y,
          -87 - depth / 2,
          6,
          6,
          depth,
          Finish.metal,
          axis: RoundAxis.z,
        );
      }
    }
  }

  void _enclosure() {
    final c = chassis;
    final h = roof - c.floor;
    final dual = c.bay == PowerBay.rear;
    final wall = c.rear + 4;
    final pocket = c.sfxBracket;
    final nose = pocket
        ? _powerBox.low.x
        : front -
              (dual
                  ? 150
                  : c.fans == FanMount.front
                  ? 11
                  : 7);
    final graphics = model.plan['gpu'] == null
        ? 'empty'
        : verticalGpu
        ? 'upright'
        : 'slot';
    final rearFan =
        c.rearFanDiameter > 0 &&
        !(c.bay == PowerBay.compact && graphics == 'upright');
    final layout = [
      c.bay.name,
      c.headroom,
      roof - pcieY,
      graphics,
      model.plan['psu'] == null || model.powerStaged
          ? 'empty'
          : model.sfxPower
          ? 'sfx'
          : 'psu',
      model.plan['motherboard'] == null ? 'empty' : 'io',
    ].join('|');
    _box(
      'case',
      (wall + nose) / 2,
      c.centerY,
      -96,
      nose - wall,
      h,
      8,
      Finish.frame,
      text: 'tray|$layout',
      sides: const {Face.side: Finish.panel, Face.back: Finish.solidPanel},
    );
    if (pocket) {
      final body = _powerBox;
      for (final (low, high) in [
        (c.floor, body.low.y),
        (body.high.y + 4, roof),
      ]) {
        _box(
          'case',
          (nose + front - 7) / 2,
          (low + high) / 2,
          -96,
          front - 7 - nose,
          high - low,
          8,
          Finish.grille,
        );
      }
    }
    // 内层挡板背对接线口，两侧共用一个排风扇的轴心
    _box(
      'case',
      c.rear - 2,
      c.centerY,
      c.centerZ,
      4,
      h,
      c.width,
      Finish.frame,
      text: 'rear|$layout',
      sides: {Face.rear: rearFan ? Finish.exhaust : Finish.solidPanel},
    );
    _box(
      'case',
      c.rear + 2,
      c.centerY,
      c.centerZ,
      4,
      h,
      c.width,
      Finish.frame,
      text: 'inside|$layout',
      sides: {Face.front: rearFan ? Finish.exhaust : Finish.grille},
    );
    _box('case', wall + 2, c.centerY, c.side - 3, 4, h, 6, Finish.rail);
    _box(
      'case',
      c.centerX,
      roof + c.rail / 2,
      c.centerZ,
      c.length,
      c.rail,
      c.width,
      Finish.frame,
      text: '${c.bay.name}|${c.pattern.name}',
      sides: const {Face.top: Finish.roof, Face.side: Finish.rail},
    );
    _box(
      'case',
      c.centerX,
      c.floor - c.rail / 2,
      c.centerZ,
      c.length,
      c.rail,
      c.width,
      Finish.frame,
      sides: const {Face.bottom: Finish.grille, Face.side: Finish.rail},
    );

    if (dual) {
      _dualChamber();
    } else if (c.fans == FanMount.front) {
      _frontIntake();
    } else {
      _compactIntake();
    }
    if (c.lowerBay) _deck();
    if (c.handle) _carryHandle();
  }

  void _dualChamber() {
    final c = chassis;
    final h = roof - c.floor;
    _box(
      'case',
      front - 88,
      c.centerY,
      -82,
      124,
      h - 36,
      24,
      Finish.frame,
      sides: const {Face.side: Finish.intake, Face.back: Finish.grille},
    );
    _box(
      'case',
      front,
      c.centerY,
      c.back + 41,
      12,
      h,
      82,
      Finish.frame,
      sides: const {Face.front: Finish.chassisTrim},
    );
    _box('case', front, c.centerY, c.side - 5, 10, h, 10, Finish.rail);
    _box('case', front - 16, c.centerY, -96, 20, h, 8, Finish.beam);
    final shelf = _powerBox.low.y - c.floor;
    _box(
      'case',
      _powerBox.center.x,
      c.floor + shelf / 2,
      _powerBox.center.z,
      _powerBox.size.x,
      shelf,
      _powerBox.size.z,
      Finish.grille,
    );
  }

  void _frontIntake() {
    final c = chassis;
    final h = roof - c.floor;
    _box(
      'case',
      front,
      c.centerY,
      c.centerZ,
      22,
      h,
      c.width - 16,
      Finish.frame,
      text: c.pattern.name,
      sides: {
        Face.front: c.face == Fascia.solid ? Finish.solidPanel : Finish.intake,
        Face.rear: Finish.intake,
        Face.side: Finish.rail,
      },
    );
    for (final edge in [c.back + 4, c.side - 4]) {
      _box('case', front, c.centerY, edge, 22, h, 8, Finish.chassisTrim);
    }
    final monolith = c.pattern == FrontPattern.monolith;
    _box(
      'case',
      c.columnX,
      (c.deckTop + roof) / 2,
      -85,
      monolith ? 28 : 33,
      roof - c.deckTop - 12,
      14,
      monolith ? Finish.metal : Finish.rail,
      sides: {Face.side: monolith ? Finish.chassisTrim : Finish.port},
    );
  }

  void _deck() {
    final c = chassis;
    final wall = c.rear + 4;
    final frontMount =
        model.liquid &&
        c.radiatorMount(model.radiatorSize, vertical: verticalGpu) ==
            RadiatorMount.front;
    final end = front - (frontMount ? 42 : 11);
    _box(
      'case',
      (wall + end) / 2,
      c.deckTop - 3,
      (-92 + c.side - 12) / 2,
      end - wall,
      6,
      c.side + 80,
      Finish.frame,
      sides: const {Face.top: Finish.grille, Face.side: Finish.metal},
    );
    final body = _powerBox;
    for (final x in [wall + 12, body.high.x - 12]) {
      _box(
        'case',
        x,
        c.floor + 1,
        c.centerZ - 4,
        12,
        2,
        body.size.z - 12,
        Finish.beam,
      );
    }
    if (c.pattern == FrontPattern.squares) {
      _box(
        'case',
        (wall + 8 + end) / 2,
        c.floor + 46,
        c.side - 6,
        end - wall - 8,
        92,
        2,
        Finish.frame,
        text: 'hybrid',
        sides: const {Face.side: Finish.solidPanel},
      );
    }
  }

  void _compactIntake() {
    final c = chassis;
    final top = c.fans == FanMount.roof;
    _box(
      'case',
      front,
      c.centerY,
      c.centerZ,
      14,
      roof - c.floor,
      c.width,
      Finish.frame,
      text: c.pattern.name,
      sides: {
        Face.front: c.face == Fascia.perforated
            ? Finish.mesh
            : Finish.solidPanel,
        Face.rear: Finish.grille,
        Face.side: Finish.rail,
      },
    );
    const thickness = 21.0;
    final depth = c.fanDiameter + 6;
    final length = math.min(
      front - c.rear - 28,
      c.fanCount * c.fanDiameter + 6,
    );
    _box(
      'case',
      c.handle ? c.rear + 82 : c.centerX,
      top ? roof - thickness / 2 : c.floor + thickness / 2,
      c.side - depth / 2 - (top ? 4 : 6),
      length,
      thickness,
      depth,
      Finish.rail,
      sides: {
        top ? Face.bottom : Face.top: Finish.fanBank,
        Face.side: Finish.chassisTrim,
      },
    );

    final support = _powerBox;
    final limit = c.front - 7;
    _box(
      'case',
      (support.low.x + limit) / 2,
      support.high.y + 2,
      support.center.z,
      limit - support.low.x,
      4,
      support.size.z,
      Finish.grille,
      sides: const {Face.side: Finish.rail},
    );
    if (limit > support.high.x) {
      _box(
        'case',
        (support.high.x + limit) / 2,
        support.center.y,
        support.center.z,
        limit - support.high.x,
        support.size.y,
        support.size.z,
        Finish.beam,
      );
    }
  }

  void _carryHandle() {
    final c = chassis;
    final base = roof + c.rail;
    for (final sign in [-1, 1]) {
      _box(
        'case',
        c.centerX + sign * 67,
        base + 12,
        c.centerZ,
        10,
        24,
        24,
        Finish.chassisTrim,
      );
    }
    _box('case', c.centerX, base + 28, c.centerZ, 144, 8, 24, Finish.beam);
  }

  void _badge() {
    final c = chassis;
    final width = math.min(c.handle ? 90.0 : 178.0, (front - c.rear) * 0.46);
    final left = front - 24 - width;
    final height = c.lowerBay ? 49.0 : 23.0;
    final offset = c.lowerBay ? 23.5 : 0.0;
    if (c.lowerBay && c.pattern != FrontPattern.squares) {
      for (final x in [left + 8, left + width - 8]) {
        _box(
          'case',
          x,
          c.floor + offset / 2,
          c.side - 3,
          5,
          offset,
          4,
          Finish.metal,
        );
      }
    }
    _box(
      'case',
      left + width / 2,
      c.floor + offset + height / 2,
      c.side - (c.lowerBay ? 3 : 1.5),
      width,
      height,
      c.lowerBay ? 4 : 3,
      Finish.frame,
      sides: const {Face.side: Finish.nameplate},
      text: nameplate,
    );
  }

  Bounds3 get _powerBox {
    final c = chassis;
    final sfx = model.sfxPower;
    final length = sfx ? 100.0 : 168.0;
    final width = sfx ? 125.0 : 150.0;
    final height = sfx ? 63.5 : 86.0;
    // 主舱固定靠机尾的安装面，前吊装固定上沿，换短电源时仅移动出线端
    return switch (c.bay) {
      PowerBay.lower => Bounds3(
        Vec3(
          (c.open ? -201 : c.rear + 4) + length / 2,
          c.floor + 2 + height / 2,
          c.centerZ - 4,
        ),
        Vec3(length, height, width),
      ),
      PowerBay.front => Bounds3(
        Vec3(c.front - 16 - height / 2, sfx ? 115 : 95, c.centerZ),
        Vec3(height, sfx ? 100 : 140, width),
      ),
      PowerBay.compact when c.handle => Bounds3(
        Vec3(
          c.front - 7 - height / 2,
          sfx ? 130 : 105,
          sfx ? c.centerZ : c.side - 61,
        ),
        Vec3(height, sfx ? 100 : 150, sfx ? 125 : 120),
      ),
      PowerBay.compact => Bounds3(
        Vec3(c.front - 47.75, 113, -39.5),
        const Vec3(63.5, 100, 125),
      ),
      PowerBay.rear => Bounds3(
        Vec3(c.rear + 4 + length / 2, c.floor + 92, -147),
        Vec3(length, width, height),
      ),
    };
  }

  void _buildPower() {
    if (model.plan['psu'] == null) return;
    final rated = model.ratedWatts;
    final body = powerBounds;
    final upright =
        chassis.bay == PowerBay.front || chassis.bay == PowerBay.compact;
    final behind = chassis.bay == PowerBay.rear;
    if (model.powerStaged) {
      offsets['psu'] = const Vec3(-115, 28, 72);
    } else if (behind) {
      offsets['psu'] = Vec3(
        -115,
        -75,
        offsets['case']!.z + chassis.back - body.high.z - 20,
      );
    } else if (upright) {
      offsets['psu'] = const Vec3(166, 78, 128);
    }
    _box(
      'psu',
      body.center.x,
      body.center.y,
      body.center.z,
      body.size.x,
      body.size.y,
      body.size.z,
      Finish.frame,
      text: rated == null ? 'PSU' : '${rated}W',
      sides: {
        behind ? Face.back : Face.side: Finish.power,
        upright ? Face.bottom : Face.front: Finish.plug,
        upright ? Face.front : Face.top: Finish.grille,
        Face.rear: Finish.grille,
      },
    );
  }
}
