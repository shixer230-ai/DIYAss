import 'dart:convert';

import 'assembly_style.dart';

/// 只传递外观，不含方案 ID、硬件、价格和自定义铭牌
/// 第一版字段顺序固定，增删分区时保留原有编码
abstract final class StyleCode {
  static const _legacy = 'DIY3D1-';
  static const _physical = 'DIY3D2-';
  static const _blend = 'DIY3D3-';
  static const _hardware = 'DIY3D4-';
  static const _channels = [
    'case',
    'fans',
    'motherboard',
    'cpu',
    'cooler',
    'ram',
    'gpu',
    'storage',
    'psu',
    'cables',
    'lightA',
    'lightB',
  ];
  static const _zones = ['fans', 'ram', 'gpu', 'cooler'];
  static const _modes = [
    GlowMode.gradient,
    GlowMode.solid,
    GlowMode.breathe,
    GlowMode.flow,
    GlowMode.off,
  ];
  // 不把用户照片和磁盘上的标识写入配色码
  static const _studios = [
    Studio.auto,
    Studio.light,
    Studio.night,
    Studio.aurora,
    Studio.sakura,
    Studio.grid,
    Studio.sunset,
    Studio.workshop,
    Studio.mist,
    Studio.neon,
    Studio.circuit,
    Studio.timber,
    Studio.solid,
    Studio.blend,
  ];
  static const _graphics = [
    GpuDesign.auto,
    GpuDesign.mini,
    GpuDesign.dual,
    GpuDesign.triple,
    GpuDesign.blower,
    GpuDesign.flow,
    GpuDesign.halo,
    GpuDesign.walnut,
    GpuDesign.mesh,
    GpuDesign.copper,
    GpuDesign.lowProfile,
    GpuDesign.workstation,
    GpuDesign.waterBlock,
    GpuDesign.quad,
    GpuDesign.retro,
  ];
  static const _boards = [
    BoardDesign.auto,
    BoardDesign.classic,
    BoardDesign.armor,
    BoardDesign.creator,
    BoardDesign.racing,
    BoardDesign.industrial,
    BoardDesign.circuit,
    BoardDesign.walnut,
    BoardDesign.mesh,
    BoardDesign.copper,
    BoardDesign.workstation,
    BoardDesign.open,
    BoardDesign.ceramic,
    BoardDesign.active,
    BoardDesign.retro,
  ];
  static const _header = 10;

  static final _local = [
    for (final zone in _zones)
      for (final key in ['lightA', 'lightB']) AssemblyStyle.lightKey(key, zone),
  ];

  static String encode(AssemblyStyle style) {
    int mask(List<bool> bits) {
      var out = 0;
      for (var i = 0; i < bits.length; i++) {
        if (bits[i]) out |= 1 << i;
      }
      return out;
    }

    final brightness = (style.intensity * 1000).round();
    final speed = (style.speed * 1000).round();
    final studio = style.studio == Studio.photo ? Studio.auto : style.studio;
    final hardware =
        style.followCaseFans ||
        style.rotorDesign != RotorDesign.auto ||
        style.coolerDesign != CoolerDesign.auto ||
        style.ramDesign != RamDesign.auto ||
        style.cableDesign != CableDesign.auto;
    final blend =
        hardware ||
        studio == Studio.blend ||
        style.backdropEnd != 0xB099EA ||
        style.backdropAngle != 120;
    final extended =
        blend ||
        _studios.indexOf(studio) > 2 ||
        style.gpuDesign != GpuDesign.auto ||
        style.boardDesign != BoardDesign.auto ||
        style.backdrop != 0x35445C;
    final prefix = hardware
        ? _hardware
        : blend
        ? _blend
        : extended
        ? _physical
        : _legacy;
    final bytes = <int>[
      _modes.indexOf(style.mode),
      _studios.indexOf(studio),
      style.fanCount,
      mask([
        style.rotateFans,
        style.cables,
        style.glass,
        style.verticalGpu,
        style.followCaseFans,
      ]),
      mask(_zones.map(style.unlit.contains).toList()),
      mask(_local.map(style.colors.containsKey).toList()),
      brightness >> 8,
      brightness & 255,
      speed >> 8,
      speed & 255,
      if (extended) ...[
        _graphics.indexOf(style.gpuDesign),
        _boards.indexOf(style.boardDesign),
        style.backdrop >> 16,
        (style.backdrop >> 8) & 255,
        style.backdrop & 255,
      ],
      if (blend) ...[
        style.backdropEnd >> 16,
        (style.backdropEnd >> 8) & 255,
        style.backdropEnd & 255,
        style.backdropAngle >> 8,
        style.backdropAngle & 255,
      ],
      if (hardware) ...[
        style.rotorDesign.index | (style.coolerDesign.index << 4),
        style.ramDesign.index | (style.cableDesign.index << 4),
      ],
    ];
    for (final key in [
      ..._channels,
      ..._local.where(style.colors.containsKey),
    ]) {
      final rgb = style.colors[key]!;
      bytes.addAll([rgb >> 16, (rgb >> 8) & 255, rgb & 255]);
    }
    return '$prefix${base64Url.encode(bytes).replaceAll('=', '')}';
  }

  static AssemblyStyle? decode(String raw) {
    final text = raw.trim();
    final hardware = text.startsWith(_hardware);
    final blend = hardware || text.startsWith(_blend);
    final extended = blend || text.startsWith(_physical);
    if ((!extended && !text.startsWith(_legacy)) || text.length > 117) {
      return null;
    }
    final header =
        _header + (extended ? 5 : 0) + (blend ? 5 : 0) + (hardware ? 2 : 0);
    final body = text.substring(_legacy.length);
    if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(body)) return null;
    try {
      final bytes = base64Url.decode(base64Url.normalize(body));
      if (bytes.length < header ||
          (extended &&
              (bytes[10] >= _graphics.length || bytes[11] >= _boards.length)) ||
          bytes[0] >= _modes.length ||
          bytes[1] >=
              (blend
                  ? _studios.length
                  : extended
                  ? 13
                  : 3) ||
          bytes[2] > 3 ||
          bytes[3] > (hardware ? 31 : 15) ||
          bytes[4] > 15) {
        return null;
      }
      final rotor = hardware ? bytes[20] & 15 : 0;
      final cooler = hardware ? bytes[20] >> 4 : 0;
      final ram = hardware ? bytes[21] & 15 : 0;
      final cable = hardware ? bytes[21] >> 4 : 0;
      if (rotor >= RotorDesign.values.length ||
          cooler >= CoolerDesign.values.length ||
          ram >= RamDesign.values.length ||
          cable >= CableDesign.values.length) {
        return null;
      }
      bool on(int byte, int bit) => (bytes[byte] & (1 << bit)) != 0;
      final intensity = ((bytes[6] << 8) | bytes[7]) / 1000;
      final speed = ((bytes[8] << 8) | bytes[9]) / 1000;
      final angle = blend ? (bytes[18] << 8) | bytes[19] : 120;
      if (angle > 360) return null;
      if (intensity > 1 || speed < 0.25 || speed > 3) return null;
      final keys = [
        ..._channels,
        for (var i = 0; i < _local.length; i++)
          if (on(5, i)) _local[i],
      ];
      if (bytes.length != header + keys.length * 3) return null;
      final colors = <String, int>{};
      var offset = header;
      for (final key in keys) {
        colors[key] =
            (bytes[offset] << 16) |
            (bytes[offset + 1] << 8) |
            bytes[offset + 2];
        offset += 3;
      }
      final style = AssemblyStyle(
        colors: colors,
        mode: _modes[bytes[0]],
        studio: _studios[bytes[1]],
        gpuDesign: extended ? _graphics[bytes[10]] : GpuDesign.auto,
        boardDesign: extended ? _boards[bytes[11]] : BoardDesign.auto,
        rotorDesign: RotorDesign.values[rotor],
        coolerDesign: CoolerDesign.values[cooler],
        ramDesign: RamDesign.values[ram],
        cableDesign: CableDesign.values[cable],
        backdrop: extended
            ? (bytes[12] << 16) | (bytes[13] << 8) | bytes[14]
            : 0x35445C,
        backdropEnd: blend
            ? (bytes[15] << 16) | (bytes[16] << 8) | bytes[17]
            : 0xB099EA,
        backdropAngle: angle,
        fanCount: bytes[2],
        followCaseFans: on(3, 4),
        rotateFans: on(3, 0),
        cables: on(3, 1),
        glass: on(3, 2),
        verticalGpu: on(3, 3),
        unlit: {
          for (var i = 0; i < _zones.length; i++)
            if (on(4, i)) _zones[i],
        },
        intensity: intensity,
        speed: speed,
      );
      return encode(style) == text ? style : null;
    } on FormatException {
      return null;
    }
  }
}
