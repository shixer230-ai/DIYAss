import '../models/build_plan.dart';
import '../models/hardware_spec.dart';
import 'radar_axis.dart';
import 'workload_evidence.dart';
import 'workload_hardware.dart';
import 'workload_references.dart';

class WorkloadReport {
  final String headline;
  final String hint;
  final List<String> checks;
  final List<WorkloadNote> games;
  final List<WorkloadNote> measurements;
  final List<WorkloadNote> creative;
  final String? chip;
  const WorkloadReport(
    this.headline,
    this.hint, {
    this.checks = const [],
    this.games = const [],
    this.measurements = const [],
    this.creative = const [],
    this.chip,
  });
}

class _Target {
  final String preset;
  final int single, multi, geforce, radeon, gb;
  final String reference;

  const _Target(
    this.preset,
    this.single,
    this.multi,
    this.geforce,
    this.radeon,
    this.gb,
    this.reference,
  );

  bool cpuOk(WorkloadHardware hw) => hw.cpuAt(single, multi);
  bool gpuOk(WorkloadHardware hw) =>
      hw.gpuAt(hw.isRadeon ? radeon : geforce, gb);
}

// 取内置库中官方参照件的 CPU-Z 单核、多核与 Time Spy 作保守分档，不作帧率插值
const _highGpu = 'RTX 3070 或 RX 6800';
const _topGpu = 'RTX 4080 或 RX 7900 XT';
const _ghost = [
  _Target(
    '1080p 中画质',
    490,
    3900,
    7600,
    7600,
    6,
    'R5 3600，RTX 2060 或 RX 5600 XT',
  ),
  _Target('1440p 高画质', 620, 4800, 13600, 15000, 8, 'R5 5600，$_highGpu'),
  _Target('4K 极高画质', 620, 4800, 28200, 26000, 16, 'R5 5600，$_topGpu'),
];
const _horizon = [
  _Target('1080p 中画质', 490, 3900, 8800, 8500, 8, 'R5 3600，RTX 3060 或 RX 5700'),
  _Target('1440p 高画质', 520, 5600, 13600, 15000, 8, 'R7 3700X，$_highGpu'),
  _Target('4K 极高画质', 640, 6500, 28200, 26000, 16, 'R7 5700X，$_topGpu'),
];

WorkloadNote _adventure(WorkloadHardware hw, TestSource source) {
  final ghost = source == TestSource.ghost;
  final name = ghost ? '对马岛之魂' : '地平线 西之绝境';
  final tiers = ghost ? _ghost : _horizon;
  final space = ghost ? 75 : 150;
  final disk = hw.drive;
  final shortage =
      disk.hasSsd && disk.capacity != null && disk.capacity! < space;
  final storage = 'SSD 需留出 $space GB';
  final missing = <String>[
    if (hw.memory < 16) '把内存补至 16 GB',
    if (!disk.hasSsd) '确认有 SSD',
    if (shortage) '换容量更大的 SSD',
  ];
  final tier = tiers.lastIndexWhere((t) => t.cpuOk(hw) && t.gpuOk(hw));
  final basis = tiers[tier < 0 ? 0 : tier];
  final details =
      '官方 ${basis.preset} 平均 60 帧档\n${basis.reference}，16 GB 内存，$storage';
  if (missing.isNotEmpty) {
    return WorkloadNote(name, '先${missing.join('，再')}', details, [source]);
  }
  if (tier < 0) {
    final reasons = [
      if (!basis.cpuOk(hw)) '处理器',
      if (!basis.gpuOk(hw)) '显卡或显存',
    ].join('和');
    return WorkloadNote(
      name,
      '$reasons低于本地 60 帧参考档，先从 1080p 低画质试起',
      '$details\n\n先用固定路线复测，画质调低后也要观察低帧',
      [source],
    );
  }
  final next = tier == tiers.length - 1 ? null : tiers[tier + 1];
  String action;
  if (next == null) {
    action = '4K 转动镜头掉帧时，先降阴影和反射，再降分辨率';
  } else if (!next.gpuOk(hw) && next.cpuOk(hw)) {
    action = '想上${next.preset}，优先看显卡，先降低渲染比例试试';
  } else if (!next.cpuOk(hw) && next.gpuOk(hw)) {
    action = '上一级的显卡余量够，处理器未达本地对照档，先在人群密集处看低帧';
  } else {
    action = '再升一档需要同时看处理器和显卡，先减少阴影和人群细节';
  }
  return WorkloadNote(name, '${basis.preset}，目标均帧 60', '$details\n\n$action', [
    source,
  ], meetsTarget: true);
}

WorkloadNote _valorant(WorkloadHardware hw) {
  final cpuOk = hw.cpuAt(500, 3800) || hw.cpuAt(480, 4400);
  final gpuOk = hw.gpuAt(2400, 1);
  final fast = cpuOk && gpuOk;
  final aim = fast
      ? '可试 144 帧档，团战时复测低帧'
      : (!cpuOk && gpuOk ? '先实测团战低帧，再决定是否追求高刷' : '从低画质试起，先看对局中的最低表现');
  final note = fast ? '画质调低后若帧率几乎不变，先查处理器、后台负载和帧率上限' : '降低分辨率后若均帧明显回升，优先下调图形细节';
  return WorkloadNote(
    '无畏契约',
    aim,
    '官方 144 帧档列出 i5-9400F 或 R5 2600X，显卡示例为 GTX 1050 Ti，未指定分辨率和画质\n\n$note',
    const [TestSource.riot],
  );
}

List<WorkloadNote> _creator(WorkloadHardware hw) {
  final memory = hw.memory;
  final vram = hw.vram;
  final cores = hw.cores;
  final try4k =
      memory >= 32 && vram >= 8 && hw.drive.hasSsd && hw.cpuAt(490, 3900);
  final intelF =
      hw.cpu?.catalogSpec?.brand == 'Intel' &&
      RegExp(
        r'F(?:\s*Plus)?$',
        caseSensitive: false,
      ).hasMatch(hw.cpu!.catalogSpec!.model);
  final hd = memory < 16
      ? '先补到 16 GB 再做高清剪辑'
      : (vram < 4
            ? '显存不足 4 GB，先核对软件最低要求'
            : (try4k ? '可从 4K 单轨粗剪试起，多机位先建代理' : '先剪 1080p，4K 素材用低分辨率代理'));
  final advice = [
    '当前 $memory GB 内存、$vram GB 显存',
    'Adobe 对高清建议 16 GB 内存，4K 建议至少 32 GB，推荐 8 GB 显存和高速 SSD 缓存',
    if (intelF) '这颗 F 系列处理器没有核显，检查独显能否硬解素材编码，预览卡顿时用代理',
    if (!intelF) '10 位长 GOP 素材要看硬件解码支持，拖动时间线卡顿时先转代理',
    if (!hw.drive.hasSsd) '先确认缓存盘为高速 SSD',
  ].join('\n\n');
  final gaps = [
    if (cores == null) '核对处理器核数' else if (cores < 8) '$cores 核处理器',
    if (memory < 32) '$memory GB 内存',
    if (vram < 8) '$vram GB 显存',
  ];
  return [
    WorkloadNote('Premiere', hd, advice, const [TestSource.premiere]),
    WorkloadNote(
      'Blender',
      gaps.isEmpty ? '可试复杂装配和材质预览，渲染前检查显存峰值' : '先做单体建模，场景变大时降低细分和贴图分辨率',
      [
        'Blender 建议 8 核、32 GB 内存、8 GB 显存',
        if (gaps.isEmpty)
          '这三项都达到建议值，渲染速度还取决于采样数和渲染后端'
        else
          '重点看${gaps.join('、')}，还需核对驱动支持',
        '先用一帧试渲染，显存吃紧时优先缩小远景贴图',
      ].join('\n\n'),
      const [TestSource.blender],
    ),
    WorkloadNote(
      'Lightroom AI 降噪',
      memory >= 16 && vram >= 8
          ? '可试单张 RAW 降噪，再按处理时间决定批量大小'
          : '先做调色和裁切，AI 降噪从单张开始测试',
      [
        '当前 $memory GB 内存、$vram GB 独立显存',
        'Windows 版建议 16 GB 内存，完整 GPU 加速和 AI 功能建议 8 GB 独立显存，需支持 DirectX 12',
        '相同设置下比较原片和降噪后的细节，批处理前先看显存峰值',
      ].join('\n\n'),
      const [TestSource.lightroom],
    ),
  ];
}

WorkloadReport describeWorkloads(
  BuildPlan plan,
  List<HardwareSpec> library, {
  RadarSummary? summary,
}) {
  final hw = WorkloadHardware.read(plan, library);
  final radar = summary ?? computeRadarSummary(plan, library);
  if (radar.compat.issues.isNotEmpty) {
    return WorkloadReport(
      '先核对装机兼容性',
      radar.compat.issues.first,
      checks: radar.compat.issues.skip(1).toList(),
    );
  }
  if (hw.missing.isNotEmpty) {
    return WorkloadReport(
      '还需确认${hw.missing.length}项配置',
      hw.missing.join('，'),
      checks: const ['写全型号和容量后，再按实际硬件判断画质'],
    );
  }
  final psu = hw.psu;
  final watts = psu?.psuRatedWatts;
  final target = radar.psuTarget;
  final limits = <String>[
    if (watts == null ||
        psu == null ||
        psu.psuPeakOnly ||
        !(psu.isCatalogExact || psu.psuWattsExplicit))
      '满载前先确认电源额定功率'
    else if (target != null && watts < target)
      '电源额定 ${watts.round()} W，低于建议的 ${target.ceil()} W，先核对余量',
    if (!hw.drive.hasStorage)
      '方案未列硬盘，需另备足够的 SSD 空间'
    else if (!hw.drive.hasSsd)
      '核对游戏安装盘，建议确认有足够空间的 SSD',
    if (hw.ram?.ramSticks == 1) '只列出一条内存，核对通道配置，尤其留意游戏低帧',
    if (hw.memory < 16) '内存仅 ${hw.memory} GB，后台程序可能挤占游戏空间',
  ];
  if (hw.memory < 4) {
    return WorkloadReport(
      '先补内存',
      '只有 ${hw.memory} GB，暂不判断游戏帧率',
      checks: limits,
    );
  }

  if (hw.integrated != null) {
    final example = integratedEvidence(hw.cpu?.catalogSpec?.id);
    return WorkloadReport(
      '${hw.integrated} 共享系统内存',
      example == null
          ? '办公和视频播放先试核显，游戏从低画质开始实测'
          : '同款核显参考　${example.title}，${example.advice}',
      chip: hw.integrated,
      measurements: [?example],
      checks: [...limits, '优先核对双通道和内存速度，独显的测试成绩不适用于这套方案'],
    );
  }

  final card = hw.card!;
  if (hw.gpu!.gpuTimeSpy == null ||
      !hw.gpu!.gpuTimeSpy!.isFinite ||
      hw.gpu!.gpuTimeSpy! <= 0) {
    return WorkloadReport(
      '先核对显卡支持的游戏版本',
      '没有可对照的 Time Spy 成绩，建议先查游戏所需的 DirectX 版本',
      checks: limits,
    );
  }
  final examples = evidenceFor(card);
  final ghost = _adventure(hw, TestSource.ghost);
  final horizon = _adventure(hw, TestSource.horizon);
  final esports = _valorant(hw);
  final suitable = ghost.meetsTarget;
  final headline = suitable
      ? '《${ghost.title}》可试 ${ghost.advice}'
      : '《${esports.title}》${esports.advice}';
  final hint = limits.isNotEmpty
      ? limits.first
      : (examples.firstOrNull?.highlight ??
            (suitable
                ? '《${esports.title}》${esports.advice}'
                : '《${ghost.title}》${ghost.advice}'));
  return WorkloadReport(
    headline,
    hint,
    checks: limits,
    chip:
        '${hw.gpu!.catalogSpec!.model.replaceFirst(RegExp(r'^(GeForce|Radeon) '), '').replaceFirst(RegExp(r'\s*\d+\s*GB$', caseSensitive: false), '')} ${hw.vram} GB',
    games: [esports, ghost, horizon],
    measurements: examples,
    creative: _creator(hw),
  );
}
