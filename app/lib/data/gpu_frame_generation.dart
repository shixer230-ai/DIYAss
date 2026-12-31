import '../models/hardware_spec.dart';

/// 倍率含原生渲染帧，仅用于硬件库，不参与跑分、帧率估计和清单备注
enum FrameMode {
  dlss3('DLSS 3', 2),
  dlss4('DLSS 4', 4),
  dlss45('DLSS 4.5', 6),
  enhanced('DLSS 3 / 4 / 4.5', 2),
  fsr31('FSR 3.1', 2),
  fsr4('FSR 4.0.2', 2),
  xess21('XeSS 2.1', 2),
  xess3('XeSS 3', 4),
  afmf('AFMF 2.1', 2, driver: true),
  smooth('Smooth Motion', 2, driver: true);

  const FrameMode(this.label, this.maximum, {this.driver = false});

  final String label;
  final int maximum;
  final bool driver;

  String get steps => [for (var n = 2; n <= maximum; n++) '$n×'].join('、');

  SpecEntry get entry => SpecEntry(driver ? '$label（驱动）' : label, steps);
}

// 厂商资料见 docs/帧生成说明.md，版本指帧生成模块或首次提供该能力的套件
// https://www.nvidia.com/en-us/geforce/news/dlss-4-5-dynamic-multi-frame-generation-6x-mode-released/
// https://gpuopen.com/amd-fsr-framegeneration/
// https://gpuopen.com/learn/amd_fsr_3_1_release/
// https://www.amd.com/en/products/software/adrenalin/afmf.html
// https://www.intel.com/content/www/us/en/developer/topic-technology/gamedev/xess.html
// https://github.com/intel/xess/releases/tag/v2.1.0
enum GpuFrames {
  rtx50([
    FrameMode.dlss45,
    FrameMode.dlss4,
    FrameMode.dlss3,
    FrameMode.fsr31,
    FrameMode.xess21,
    FrameMode.smooth,
  ], 'DLSS 4.5 支持动态多帧生成，仅部分游戏可开 5× 和 6×'),
  rtx40([
    FrameMode.enhanced,
    FrameMode.fsr31,
    FrameMode.xess21,
    FrameMode.smooth,
  ], 'DLSS 3 起支持单帧生成，部分游戏可用 DLSS 4.5 增强模型，仍为 2×'),
  rtx30([
    FrameMode.fsr31,
    FrameMode.xess21,
  ], '此卡支持 DLSS 超分辨率，帧生成需选用游戏内的 FSR 或 XeSS'),
  rtx20([
    FrameMode.fsr31,
    FrameMode.xess21,
  ], '此卡不支持 DLSS 帧生成，XeSS 需 DX12 和 SM 6.4'),
  rx9000([
    FrameMode.fsr4,
    FrameMode.fsr31,
    FrameMode.xess21,
    FrameMode.afmf,
  ], 'FSR 4 机器学习帧生成需游戏或驱动适配，开启 AFMF 前请关闭垂直同步'),
  rx7000([
    FrameMode.fsr31,
    FrameMode.xess21,
    FrameMode.afmf,
  ], 'AFMF 可用无边框全屏模式，需关闭游戏和驱动的垂直同步'),
  rx6000([
    FrameMode.fsr31,
    FrameMode.xess21,
    FrameMode.afmf,
  ], 'AFMF 需独占全屏，并关闭游戏和驱动的垂直同步'),
  rx5000([
    FrameMode.fsr31,
    FrameMode.xess21,
  ], 'XeSS 帧生成需 DX12 和 SM 6.4，建议先将基础帧率调到 60 帧以上'),
  arc([FrameMode.xess3, FrameMode.xess21], 'XeSS 3 多帧需适配驱动和支持帧生成的 DX12 游戏'),
  conditional([FrameMode.xess21], '需 DX12、SM 6.4 和游戏适配，低于 Intel 推荐配置，建议实机确认'),
  legacy([], '未查到这款显卡的官方帧生成档位'),
  unknown([], '暂未核实此型号的帧生成支持情况');

  const GpuFrames(this.modes, this.note);

  final List<FrameMode> modes;
  final String note;

  String? get summary {
    if (this == legacy) return '帧生成暂无官方记录';
    if (modes.isEmpty) return null;
    final main = modes.first;
    if (this == conditional) return 'XeSS 2.1 帧生成 2×（有条件）';
    final name = switch (this) {
      rtx40 => 'DLSS 3',
      rx9000 => 'FSR 4',
      _ => main.label,
    };
    return main.maximum > 2 ? '$name 多帧生成 最高 ${main.maximum}×' : '$name 帧生成 2×';
  }

  String get explanation {
    if (modes.isEmpty) return note;
    final n = modes.first.maximum;
    final unit = '$n× 为每渲染 1 帧补 ${n - 1} 帧，实际增幅看游戏和驱动';
    final limit = modes.any((m) => m.driver) ? '\n游戏内与驱动插帧建议二选一' : '';
    return '$note\n$unit$limit';
  }
}

// 仅匹配已核实的桌面消费卡，避免把 RTX 5000 工作站卡或组合商品归入 50 系
final _spaces = RegExp(r'[\s®™_-]+');
final _prefix = RegExp(r'^(?:NVIDIA|AMD|INTEL|英伟达|英特尔)?(?:GEFORCE|RADEON)?');
final _memory = RegExp(
  r'(?:(?:3|4|6|8|10|11|12|16|20|24|32)GB?|\((?:4|6|8|10|12|16|24|32)GB?\)|GDDR[567]X?)$',
);

final _desktop = <String, GpuFrames>{
  for (final (prefix, family, models) in const [
    (
      'RTX',
      GpuFrames.rtx50,
      '5050 5060 5060TI 5070 5070TI 5080 5090 5090D 5090DV2',
    ),
    (
      'RTX',
      GpuFrames.rtx40,
      '4060 4060TI 4070 4070SUPER 4070TISUPER 4070TI 4080 4080SUPER 4090 4090D',
    ),
    (
      'RTX',
      GpuFrames.rtx30,
      '3050 3060 3060TI 3070 3070TI 3080 3080TI 3090 3090TI',
    ),
    (
      'RTX',
      GpuFrames.rtx20,
      '2060 2060SUPER 2070 2070SUPER 2080 2080SUPER 2080TI',
    ),
    ('RX', GpuFrames.rx9000, '9060 9060XT 9070 9070GRE 9070XT'),
    (
      'RX',
      GpuFrames.rx7000,
      '7600 7600XT 7700XT 7800XT 7900GRE 7900XT 7900XTX',
    ),
    (
      'RX',
      GpuFrames.rx6000,
      '6400 6500XT 6600 6600XT 6650XT 6700 6700XT 6750XT 6750GRE 6800 6800XT 6900XT 6950XT',
    ),
    ('RX', GpuFrames.rx5000, '5500XT 5600XT 5700 5700XT'),
    ('ARC', GpuFrames.arc, 'A310 A380 A580 A750 A770 B570 B580'),
    (
      'GTX',
      GpuFrames.conditional,
      '1050 1050TI 1060 1070 1070TI 1080 1080TI 1630 1650 1650SUPER 1660 1660TI 1660SUPER',
    ),
    ('GT', GpuFrames.legacy, '1030'),
    (
      'GTX',
      GpuFrames.legacy,
      '560TI 570 580 650 660 670 680 750 750TI 760 770 780 780TI 950 960 970 980 980TI',
    ),
    ('HD', GpuFrames.legacy, '7750 7850 7870 7950 7970'),
    ('R9', GpuFrames.legacy, '270X 280X 290 290X 380 380X 390 390X'),
    ('RX', GpuFrames.legacy, '460 470 480 550 560 570 580 590 VEGA56 VEGA64'),
  ])
    for (final model in models.split(' ')) '$prefix$model': family,
};

final _knownFrames = Expando<GpuFrames>();

GpuFrames? frameGenerationFor(HardwareSpec spec) {
  if (spec.category != '显卡') return null;
  return _knownFrames[spec] ??= _lookup(spec);
}

GpuFrames _lookup(HardwareSpec spec) {
  final model = spec.model
      .toUpperCase()
      .replaceAll(_spaces, '')
      .replaceFirst(_prefix, '')
      .replaceFirst(_memory, '');
  final family = _desktop[model];
  if (family == null) return GpuFrames.unknown;
  final brand = spec.brand.trim().toUpperCase();
  if (brand == 'AMD' &&
          !model.startsWith('RX') &&
          !model.startsWith('R9') &&
          !model.startsWith('HD') ||
      brand == 'NVIDIA' &&
          !model.startsWith('RTX') &&
          !model.startsWith('GT') ||
      brand == 'INTEL' && !model.startsWith('ARC')) {
    return GpuFrames.unknown;
  }
  return family;
}

/// 只扩展硬件库的技术名和倍率查询，避免影响全局型号匹配和数字搜索
final _frameQuery = RegExp(
  r'^(dlss|fsr|xess|afmf|smoothmotion)?(\d(?:\.\d+){0,2})?'
  r'(动态多帧生成|多帧生成|帧生成|驱动插帧)?([2-6][x×倍])?$',
);
final _multiplierFirst = RegExp(r'^([2-6][x×倍])帧生成$');

bool Function(HardwareSpec)? frameFilter(String input) {
  final key = input
      .toLowerCase()
      .replaceAll(_spaces, '')
      .replaceFirstMapped(_multiplierFirst, (m) => '帧生成${m[1]}');
  final query = _frameQuery.firstMatch(key);
  if (query == null || key.isEmpty || (query[1] == null && query[2] != null)) {
    return null;
  }
  final feature = query[3];
  final step = int.parse(query[4]?[0] ?? '2');
  final technique = query[1];
  final version = query[2];

  bool matches(FrameMode mode) {
    if (mode.maximum < step) return false;
    if (feature == '驱动插帧' && !mode.driver) return false;
    if (feature == '多帧生成' && mode.maximum <= 2) return false;
    if (feature == '动态多帧生成' && mode != FrameMode.dlss45) return false;
    if (technique == null) return true;
    final name = mode.label.toLowerCase().replaceAll(' ', '');
    if (!name.startsWith(technique)) return false;
    if (version == null) return true;
    if (mode == FrameMode.enhanced) {
      return const {'3', '4', '4.5'}.contains(version);
    }
    final supplied = name.substring(technique.length);
    return supplied == version || supplied.startsWith('$version.');
  }

  return (spec) => frameGenerationFor(spec)?.modes.any(matches) ?? false;
}
