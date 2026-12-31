part of 'geometry.dart';

extension _MainboardModel on AssemblyGeometry {
  String get _chipText {
    final name = model.plan['cpu']!.model;
    final intel = RegExp(
      r'\bi[3579][ -]?\d{3,5}[a-z]*',
      caseSensitive: false,
    ).firstMatch(name);
    if (intel != null) return intel[0]!.replaceAll(' ', '-');
    final core = RegExp(
      r'Ultra\s*([3579])\s+(\d{3}[a-z]*(?:\s*Plus)?)',
      caseSensitive: false,
    ).firstMatch(name);
    if (core != null) return 'ULTRA ${core[1]} ${core[2]}';
    final ryzen = RegExp(
      r'(?:锐龙|Ryzen)\s*([3579])\s+(\d{4}[a-z0-9]*)',
      caseSensitive: false,
    ).firstMatch(name);
    if (ryzen != null) return 'RYZEN ${ryzen[1]} ${ryzen[2]}';
    return name.trim().isEmpty ? 'CPU' : name;
  }

  void _platform() {
    const mb = 'motherboard';
    final x = socketX;
    final y = socketY;
    final slots = model.memorySlots;
    if (model.plan[mb] != null) {
      final w = boardWidth;
      final h = boardHeight;
      _box(
        mb,
        -194 + w / 2,
        184 - h / 2,
        -84,
        w,
        h,
        6,
        Finish.frame,
        text: '${x + 194}|${184 - y}|$slots|${184 - pcieY}',
        sides: const {
          Face.side: Finish.motherboard,
          Face.back: Finish.boardBack,
        },
      );
      _box(mb, x, y, -78, 60, 60, 6, Finish.socket);
      final bare =
          boardDesign == BoardDesign.classic || boardDesign == BoardDesign.open;
      final creator =
          boardDesign == BoardDesign.creator ||
          boardDesign == BoardDesign.ceramic;
      final fins = boardDesign == BoardDesign.industrial;
      final coverWidth = wideSocket
          ? 16.0
          : mini
          ? 31.0
          : bare
          ? 29.0
          : creator
          ? 54.0
          : 48.0;
      _box(
        mb,
        -194 + coverWidth / 2,
        112,
        -66,
        coverWidth,
        136,
        30,
        Finish.metal,
        sides: {
          Face.front: Finish.fins,
          Face.side: bare ? Finish.ioHousing : Finish.boardArmor,
          Face.rear: Finish.port,
        },
      );
      if (bare) {
        _box(mb, x + 2, 164, -75, mini ? 72 : 96, 16, 12, Finish.fins);
      } else {
        final topWidth = wideSocket
            ? 94.0
            : mini
            ? 75.0
            : creator
            ? 118.0
            : 110.0;
        _box(
          mb,
          mini
              ? -117
              : wideSocket
              ? -76
              : -80,
          creator ? 158 : 158.5,
          -70,
          topWidth,
          creator ? 28 : 27,
          22,
          Finish.fins,
          sides: {
            Face.side: fins ? Finish.fins : Finish.boardArmor,
            Face.top: Finish.metal,
          },
        );
        if (!mini) {
          for (final (low, high) in [(-60.0, pcieY - 7), (pcieY + 7, 40.0)]) {
            if (high - low < 12) continue;
            _box(
              mb,
              -172,
              (high + low) * 0.5,
              -76,
              39,
              high - low,
              10,
              Finish.metal,
              sides: const {Face.side: Finish.boardArmor},
            );
          }
          if (!model.installed.any((p) => p.drive == DriveMount.m2)) {
            _box(
              mb,
              -65,
              22,
              -78,
              139,
              25,
              6,
              Finish.frame,
              sides: const {Face.side: Finish.boardArmor},
            );
          }
          if (!wideSocket &&
              (boardDesign == BoardDesign.racing ||
                  boardDesign == BoardDesign.circuit)) {
            _box(mb, -143, 112, -58, 5, 121, 8, Finish.light);
          }
        }
      }
      for (var i = 0; i < slots; i++) {
        _box(mb, dimmX(i), 105, -76, 7, 138, 10, Finish.dimm);
      }
      _box(mb, -124, pcieY, -76, 118, 8, 10, Finish.dimm);
      if (!mini) {
        _box(
          mb,
          13,
          -25,
          -76,
          49,
          48,
          10,
          Finish.metal,
          sides: {Face.side: bare ? Finish.grille : Finish.boardArmor},
        );
      }
      _box(
        mb,
        boardPlugX,
        100,
        -74,
        10,
        54,
        14,
        Finish.plug,
        sides: const {Face.side: Finish.powerSocket},
      );
      _box(
        mb,
        cpuPowerPort.x,
        cpuPowerPort.y,
        -74,
        20,
        8,
        14,
        Finish.plug,
        sides: const {Face.side: Finish.powerSocket},
      );
    }
    if (model.plan['cpu'] != null) {
      final socket = (model.cpuSocket ?? '').toUpperCase().replaceAll(' ', '');
      final long = socket == 'LGA1700' || socket == 'LGA1851';
      final hedt = socket.contains('2011') || socket.contains('2066');
      _box(
        'cpu',
        x,
        y,
        (cpuFaceZ - 75) / 2,
        long || amdSocket
            ? 37.5
            : hedt
            ? 52
            : 40,
        long
            ? 45
            : hedt
            ? 46
            : amdSocket
            ? 37.5
            : 40,
        75 + cpuFaceZ,
        Finish.chipEdge,
        sides: {
          Face.side: amdSocket ? Finish.am5Chip : Finish.chip,
          Face.back: Finish.contacts,
        },
        text: _chipText,
      );
    }
    if (model.plan['ram'] != null) {
      final count = math.min(slots, model.memorySticks);
      final height = switch (ramDesign) {
        RamDesign.naked => 31.0,
        RamDesign.fin => 48.0,
        RamDesign.armor => 38.0,
        RamDesign.prism => 46.0,
        RamDesign.walnut => 40.0,
        _ => 42.0,
      };
      final profile = model.memoryProfile;
      final family = model.plan['ram']!.model
          .split(RegExp(r'DDR[345]|\d+\s*GB', caseSensitive: false))
          .first
          .trim();
      final caption = [profile, if (family.isNotEmpty) family].join('|');
      for (var i = 0; i < count; i++) {
        final slot = wideSocket && count <= 4
            ? const [1, 5, 3, 7][i]
            : slots == 4 && count <= 2
            ? 1 + 2 * i
            : i;
        final mx = dimmX(slot);
        _box(
          'ram',
          mx,
          105,
          -71 + height / 2,
          ramDesign == RamDesign.naked ? 4 : 8,
          131,
          height,
          Finish.memory,
          text: caption,
          sides: const {Face.side: Finish.light},
        );
      }
    }
  }
}
