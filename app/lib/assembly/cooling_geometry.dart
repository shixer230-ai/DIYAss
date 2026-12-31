part of 'geometry.dart';

extension _CoolingGeometry on AssemblyGeometry {
  void _buildCooler() {
    final cooler = model.part('cooler').component;
    if (cooler == null) return;
    const key = 'cooler';
    final x = socketX, y = socketY;
    if (model.liquid) {
      _box(key, x, y, cpuFaceZ + 3, 49, 49, 6, Finish.metal);
      final circular =
          coolerDesign != CoolerDesign.prism &&
          coolerDesign != CoolerDesign.brushed;
      final axis = circular ? RoundAxis.z : null;
      _box(key, x, y, cpuFaceZ + 10, 64, 64, 8, Finish.metal, axis: axis);
      _box(key, x, y, cpuFaceZ + 32, 62, 62, 36, Finish.frame, axis: axis);
      _box(key, x, y, cpuFaceZ + 52, 66, 66, 4, Finish.metal, axis: axis);
      _box(
        key,
        x,
        y,
        cpuFaceZ + 58,
        65,
        65,
        8,
        Finish.frame,
        axis: axis,
        sides: const {Face.side: Finish.pump},
      );
      _radiator();
    } else if (model.stockCooler) {
      _box(
        key,
        x,
        y,
        cpuFaceZ + 11,
        46,
        46,
        22,
        Finish.metal,
        axis: RoundAxis.z,
      );
      _box(
        key,
        x,
        y,
        cpuFaceZ + 31,
        90,
        90,
        18,
        Finish.fins,
        axis: RoundAxis.z,
      );
      _box(
        key,
        x,
        y,
        cpuFaceZ + 52,
        95,
        95,
        24,
        Finish.frame,
        axis: RoundAxis.z,
        sides: const {Face.side: Finish.fan},
      );
    } else {
      final compact = cooler.model.contains('下压');
      final dual = cooler.model.contains('双塔');
      final extra = dual && cooler.model.contains('三扇');
      _box(key, x, y, cpuFaceZ + 5, 46, 46, 10, Finish.metal);
      // 热管从底座穿出，鳍片和进气扇共用安装基准
      final short = cooler.model.contains('92mm');
      final finBase = cpuFaceZ + 24;
      final pipes = compact
          ? 4
          : dual
          ? 6
          : 5;
      for (final sign in [-1.0, 1.0]) {
        final lead =
            sign *
            (compact
                ? 28.0
                : dual
                ? 27.0
                : 16.0);
        for (var i = 0; i < pipes; i++) {
          final dy = (i - (pipes - 1) / 2) * 6.9;
          if (lead.abs() > 23) {
            _box(
              key,
              x + sign * 22,
              y + dy,
              cpuFaceZ + 6,
              (lead.abs() - 20) * 2,
              5,
              5,
              Finish.metal,
              axis: RoundAxis.x,
            );
          }
          _box(
            key,
            x + lead,
            y + dy,
            cpuFaceZ + 15,
            5,
            5,
            18,
            Finish.metal,
            axis: RoundAxis.z,
          );
        }
      }
      if (compact) {
        _box(
          key,
          x,
          y,
          finBase + 14,
          100,
          100,
          28,
          Finish.fins,
          sides: const {Face.side: Finish.towerCap},
        );
        _box(
          key,
          x,
          y,
          finBase + 38,
          92,
          92,
          20,
          Finish.frame,
          text: 'low',
          sides: const {Face.side: Finish.fan, Face.front: Finish.light},
        );
        return;
      }
      final depth = short
          ? 92.0
          : dual
          ? 120.0
          : 114.0;
      void tower(double dx, double width) {
        _box(
          key,
          x + dx,
          y,
          finBase + depth / 2,
          width,
          short ? 90 : 117,
          depth,
          Finish.fins,
          sides: const {Face.side: Finish.towerCap, Face.top: Finish.metal},
        );
      }

      void fan(double dx, double width) {
        // 大散热器跨过左侧内存时抬高风扇，保留内存灯条的净空
        final hitRam = solids.where(
          (s) =>
              s.key == 'ram' &&
              (s.center.x - x - dx).abs() < (s.size.x + width) / 2,
        );
        final inner = hitRam.fold(
          finBase,
          (double z, s) => math.max(z, s.center.z + s.size.z / 2 + 1),
        );
        final diameter = short ? 92.0 : 120.0;
        _box(
          key,
          x + dx,
          y,
          inner + diameter / 2,
          width,
          diameter,
          diameter,
          Finish.frame,
          sides: const {Face.front: Finish.fan, Face.side: Finish.light},
        );
      }

      if (dual) {
        if (extra) fan(-63, 20);
        tower(-35, 34);
        fan(-8, 20);
        tower(17, 30);
        fan(44, 24);
      } else {
        tower(-8, short ? 56 : 76);
        fan(short ? 29 : 42, short ? 18 : 24);
      }
    }
  }

  void _radiator() {
    final c = chassis;
    final size = model.radiatorSize.toDouble();
    final diameter = size % 140 == 0 ? 140.0 : 120.0;
    final count = (size / diameter).round();
    final side = radiatorMount == RadiatorMount.side;
    final frontFit = radiatorMount == RadiatorMount.front;
    final detached = radiatorMount == RadiatorMount.outside;
    final top = !side && !frontFit && !bottomRadiator;
    final x = frontFit
        ? c.frontRadiatorX
        : detached
        ? c.centerX
        : c.rear + (side ? 8 : 14) + size / 2 + 11;
    final z = frontFit
        ? c.centerZ
        : side
        ? c.side - 40
        : c.side - diameter / 2 - 3;
    final y = frontFit
        ? c.frontRadiatorY(model.radiatorSize)
        : side
        ? math.min(103.0, roof - 25 - diameter / 2)
        : bottomRadiator
        ? c.floor + 14
        : detached
        ? roof + c.rail + (c.handle ? 85 : 72)
        : roof - 14;
    const key = 'cooler';
    if (frontFit) {
      _box(
        key,
        x,
        y,
        z,
        26,
        size + 22,
        diameter,
        Finish.fins,
        sides: const {Face.side: Finish.radiatorSide, Face.rear: Finish.grille},
      );
    } else {
      _box(
        key,
        x,
        y,
        z,
        size + 22,
        side ? diameter : 26,
        side ? 26 : diameter,
        Finish.fins,
        sides: const {Face.side: Finish.radiatorSide},
      );
      final face = side
          ? Face.side
          : top
          ? Face.bottom
          : Face.top;
      final fanDepth =
          top &&
              !detached &&
              (c.headroom < 38 || diameter > 120 && c.headroom < 47)
          ? 15.0
          : 24.0;
      final step = 13 + fanDepth / 2;
      _box(
        key,
        x,
        y +
            (side
                ? 0
                : top
                ? -step
                : step),
        z + (side ? step : 0),
        size,
        side ? diameter : fanDepth,
        side ? fanDepth : diameter,
        Finish.rail,
        sides: {face: Finish.radiator},
        text: count.toString(),
      );
    }
    final returnLeft = side && size >= 280;
    final end = x + (size / 2 + 5.5) * (returnLeft ? -1 : 1);
    final reach = math.min(88.0, c.side - 12);
    final frontY = y + size / 2 + 4;
    for (final d in [-10.0, 10.0]) {
      final start = Vec3(socketX + 45, socketY + d, cpuFaceZ + 39);
      _box(
        key,
        start.x - 9,
        start.y,
        start.z,
        18,
        13,
        13,
        Finish.metal,
        axis: RoundAxis.x,
      );
      _box(
        key,
        start.x - 2.5,
        start.y,
        start.z,
        5,
        14.8,
        14.8,
        Finish.frame,
        axis: RoundAxis.x,
      );
      final plug = frontFit
          ? Vec3(x - 25, frontY, z + d)
          : side
          ? Vec3(end, y + d, z - 25)
          : Vec3(end, y + (top ? -25 : 25), z + d);
      final entry = frontFit
          ? Vec3.right
          : side
          ? Vec3.front
          : top
          ? Vec3.up
          : -Vec3.up;
      final axis = frontFit
          ? RoundAxis.x
          : side
          ? RoundAxis.z
          : RoundAxis.y;
      final seat = plug + entry * 6;
      _box(key, seat.x, seat.y, seat.z, 12, 12, 12, Finish.metal, axis: axis);
      final lip = plug + entry * 2;
      _box(
        key,
        lip.x,
        lip.y,
        lip.z,
        frontFit ? 4 : 14,
        (!side && !frontFit) ? 4 : 14,
        side ? 4 : 14,
        Finish.frame,
        axis: axis,
      );
      if (returnLeft) {
        hoses.add([
          start,
          start + Vec3(42, -89 + d, 19),
          plug + Vec3(29, -88 + d, -15),
          plug,
        ]);
      } else if (side) {
        hoses.add([
          start,
          start + Vec3(27, -37 + d * 0.45, 14),
          plug + Vec3(-32, -22 + d * 0.52, -26),
          plug,
        ]);
      } else if (frontFit) {
        hoses.add([
          start,
          start + Vec3(31, -53 + d, reach),
          plug + Vec3(-70, -78 + 1.1 * d, 37),
          plug,
        ]);
      } else {
        final bow = bottomRadiator ? socketY + 8 + d : socketY - 56 + d * 1.65;
        hoses.add([
          start,
          Vec3(start.x + 32, bow, reach - 8),
          Vec3(end - 10 + d, bow, reach + d),
          plug,
        ]);
      }
    }
  }
}
