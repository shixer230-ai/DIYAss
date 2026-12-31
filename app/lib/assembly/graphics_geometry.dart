part of 'geometry.dart';

extension _GraphicsModel on AssemblyGeometry {
  String _graphicsTag(String raw) {
    final title = RegExp(
      r'\b(RTX|GTX|GT|RX|R[579]|ARC)\s*([AB]?\d{3,4})(?:\s*(TI|XTX|XT|GRE|D\s*V2|D|X))?(?:\s*(SUPER))?\b',
      caseSensitive: false,
    ).firstMatch(raw);
    if (title == null) return raw.trim().isEmpty ? 'GPU' : raw;
    final vram = RegExp(
      r'\b\d{1,2}\s*GB\b',
      caseSensitive: false,
    ).firstMatch(raw);
    return [
      title[1],
      title[2],
      ?title[3],
      ?title[4],
      ?vram?[0],
    ].join(' ').toUpperCase();
  }

  void _graphics() {
    final gpu = model.plan['gpu'];
    if (gpu == null) return;
    const key = 'gpu';
    final card = followGpu ? model.retail : null;
    final series = card == null ? '' : '|${card.caption}';
    final name = '${_graphicsTag(gpu.model)}$series';
    // 厂商尺寸包含挡板和背板，按各自占用量分给外壳和 PCB
    final length = card == null ? gpuDesign.length : card.length - 9;
    final height = card?.height ?? gpuDesign.height;
    final thickness = card == null ? gpuDesign.thickness : card.thickness - 7;
    final cx = -193 + length / 2;
    final c = chassis;
    final aux = card != null || (model.graphicsWatts ?? 100) > 75;
    final ports = [
      if (aux)
        for (var i = 0; i < (card?.ports ?? 1); i++)
          -193 + length * 0.86 - i * 25,
    ];
    final outsideEdge =
        height -
        (aux
            ? 59
            : gpuDesign == GpuDesign.waterBlock
            ? 61
            : 65.5);
    final powerConflict = aux && height - 68 <= c.side && outsideEdge > c.side;
    final blocked =
        !boardStaged &&
        model.plan['case'] != null &&
        (-193 + length >
                front -
                    (model.liquid && radiatorMount == RadiatorMount.front
                        ? 37
                        : 12) ||
            !verticalGpu && outsideEdge > c.side);
    // 只在示意几何确实相交时将部件沿侧板方向移出，保留卡长与厚度
    double clearSide(Bounds3 box) {
      double dz = 0;
      for (final solid in solids) {
        if (solid.key == 'gpu' || (boardStaged && !_onBoard(solid.key))) {
          continue;
        }
        final bounds = Bounds3(solid.center, solid.size);
        if ([0, 1, 2].every(
          (i) =>
              math.min(box.high[i], bounds.high[i]) -
                  math.max(box.low[i], bounds.low[i]) >
              0.1,
        )) {
          dz = math.max(dz, bounds.high.z - box.low.z + 2);
        }
      }
      return dz;
    }

    if (verticalGpu) {
      final base = math.max(c.gpuBase + (bottomRadiator ? 51 : 6), cardY - 85);
      final cy = base + height / 2;
      final inset = c.side - thickness - 12.0;
      final dz = blocked
          ? c.side + 20 - inset
          : [
              clearSide(
                Bounds3(
                  Vec3(cx, cy, inset + thickness / 2),
                  Vec3(length, height, thickness + 7),
                ),
              ),
              clearSide(
                Bounds3(
                  Vec3(-197.5, cy, inset + thickness / 2),
                  Vec3(9, height + 4, thickness + 12),
                ),
              ),
              for (final portX in ports)
                clearSide(
                  Bounds3(
                    Vec3(
                      portX,
                      base + height + 5,
                      inset + 3.5 + thickness * 0.56,
                    ),
                    const Vec3(22, 10, 10),
                  ),
                ),
            ].reduce(math.max);
      final z = inset + dz;
      if (z + thickness + 6 > c.side && !boardStaged) {
        graphicsWarning = '竖装示意超出侧板，请核对支架和散热器空间';
      }
      riserSocket = Vec3(-125, base - 4, z - 7);
      _box(key, -125, base - 4, z, 116, 8, 14, Finish.dimm);
      if (!gpuOutside && model.plan['case'] != null) {
        final bottom = c.lowerBay
            ? c.deckTop
            : c.floor +
                  (bottomRadiator
                      ? 51
                      : c.fans == FanMount.floor
                      ? 21
                      : 0);
        if (c.open) {
          _box(key, -129, bottom - 3, z, 150, 6, 14, Finish.beam);
          _box(
            key,
            c.rear,
            bottom - 3,
            (c.side + z - 12) / 2,
            12,
            6,
            c.side - z - 12,
            Finish.beam,
          );
        }
        final gap = base - 8 - bottom;
        if (gap > 0.1) {
          for (final dx in [-168.0, -81.0]) {
            _box(key, dx, bottom + gap / 2, z, 10, gap, 12, Finish.beam);
          }
        }
      }
      _box(
        key,
        cx,
        cy,
        z,
        length,
        height,
        7,
        Finish.frame,
        text: 'vertical$series',
        sides: const {Face.back: Finish.graphicsTop},
      );
      _box(
        key,
        cx,
        cy,
        z + 3.5 + thickness / 2,
        length,
        height,
        thickness,
        Finish.fins,
        text: name,
        sides: const {
          Face.side: Finish.graphicsFans,
          Face.top: Finish.graphics,
          Face.front: Finish.grille,
        },
      );
      _box(
        key,
        -197.5,
        cy,
        z + thickness / 2,
        9,
        card == null ? height + 4 : height,
        card == null ? thickness + 12 : thickness + 7,
        Finish.metal,
        text: card?.outputs ?? '',
        sides: const {Face.rear: Finish.port},
      );
      for (final portX in ports) {
        _box(
          key,
          portX,
          base + height + 5,
          z + 3.5 + thickness * 0.56,
          22,
          10,
          10,
          Finish.plug,
          text: card?.supply ?? '',
          sides: const {Face.top: Finish.powerSocket},
        );
        gpuConnectors.add(solids.last);
      }
      if (gpuDesign == GpuDesign.waterBlock) {
        for (final u in [0.39, 0.52]) {
          _box(
            key,
            -193 + u * length,
            base + height + 4,
            z + 3.5 + thickness / 2,
            17,
            8,
            17,
            Finish.metal,
            sides: const {Face.top: Finish.capNut},
            axis: RoundAxis.y,
          );
        }
      }
    } else {
      final normal = -69 + height / 2;
      final frontHeight = cardY + 22.5;
      final full = thickness + 7;
      final envelope = Bounds3(
        Vec3(cx, frontHeight - full / 2, normal),
        Vec3(length, full, height),
      );
      final outside = blocked || clearSide(envelope) > 0;
      final shift = outside ? c.side + 88 : 0.0;
      if (outside) {
        graphicsWarning = powerConflict
            ? '供电接头超出侧板，显卡移到箱外示意'
            : '显卡与当前布局有干涉，移到箱外示意';
      }
      final z = normal + shift;
      _box(key, -124, pcieY, -70.5 + shift, 105, 3, 1, Finish.riser);
      _box(
        key,
        cx,
        cardY + 19,
        z,
        length,
        7,
        card == null ? height + 2 : height,
        Finish.frame,
        text: series,
        sides: const {Face.top: Finish.graphicsTop},
      );
      _box(
        key,
        cx,
        cardY + 15.5 - thickness / 2,
        z,
        length,
        thickness,
        height,
        Finish.fins,
        text: name,
        sides: const {
          Face.side: Finish.graphics,
          Face.bottom: Finish.graphicsFans,
          Face.back: Finish.grille,
        },
      );
      _box(
        key,
        -197.5,
        cardY + 19 - thickness / 2,
        z,
        9,
        card == null ? thickness + 12 : thickness + 7,
        card == null ? height + 7 : height,
        Finish.metal,
        text: card?.outputs ?? '',
        sides: const {Face.rear: Finish.port},
      );
      for (final portX in ports) {
        _box(
          key,
          portX,
          cardY + 10,
          height - 64 + shift,
          22,
          10,
          10,
          Finish.plug,
          text: card?.supply ?? '',
          sides: const {Face.side: Finish.powerSocket},
        );
        gpuConnectors.add(solids.last);
      }
      if (gpuDesign == GpuDesign.waterBlock) {
        for (final u in [0.39, 0.52]) {
          _box(
            key,
            -193 + u * length,
            cardY + 15.5 - thickness / 2,
            height - 65 + shift,
            17,
            17,
            8,
            Finish.metal,
            sides: const {Face.side: Finish.capNut},
            axis: RoundAxis.z,
          );
        }
      }
    }
  }
}
