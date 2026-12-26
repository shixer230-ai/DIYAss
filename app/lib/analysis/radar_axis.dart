import 'dart:math' as math;

import '../models/build_plan.dart';
import '../models/hardware_spec.dart';
import 'compat_check.dart';
import 'hardware_resolver.dart';
import 'value_index.dart';

/// 雷达图算法版本标识
const String kRadarVersion = 'DIYAss-2.0';

/// 固定十二轴键名顺序（前六为性能六维，后六为场景六维）
const List<String> kRadarAxisKeys = [
  'single',
  'multi',
  'gpu',
  'power',
  'value',
  'compat',
  'aaa',
  'esports',
  'video',
  'general',
  'ai',
  'stability',
];

/// 六维雷达图的一根轴：score 统一为 0..2（1.0 = 本版参考水平），越大越好
/// available=false 表示依赖数据缺失，界面应显示「待测」，绘图占位 0 不参与排名
class RadarAxis {
  final String label; // 轴名（图内显示）
  final double score; // 0..2，缺失时为 0
  final bool available; // 是否有有效数据；false 表示待测
  final String rawText; // 原始值文字（如「21200」「395W」「5 级」「待测」）
  final double? numValue; // 原始数值大小，载入动画时从 0 数到它；非数值轴或缺失为 null
  final double? refScore; // 同等价位均衡配置参考分（0..1），无总价时为 null

  const RadarAxis({
    required this.label,
    required this.score,
    required this.rawText,
    this.available = true,
    this.numValue,
    this.refScore,
  });

  /// 是否超过 100%（与整数百分比显示精度保持一致，避免显示「100%」却高亮）
  bool get over => available && (score * 100).round() > 100;

  /// 相对同价均衡参考的整数百分点差值（> 0 表示领先同价均衡配置）
  int? get deltaVsRef => available && refScore != null
      ? (score * 100).round() - (refScore! * 100).round()
      : null;

  /// 明显领先同价均衡参考（≥ 3 个百分点），用于高亮与识别配置重点
  bool get beatsRef => (deltaVsRef ?? 0) >= 3;

  /// 载入动画中的原始值文字：缺失时返回「待测」；数值轴从 0 数到目标值；非数值轴原样返回
  String animatedRaw(double progress) {
    if (!available) return rawText;
    final v = numValue;
    if (v == null) return rawText;
    final n = v * progress;
    final s = _fmt(n);
    if (label == '功耗') return '${s}W';
    if (label == '性价比') return '综合 ${n.round()}';
    if (label == '单核性能' || label == '多核性能') return '多基准 ${n.round()}';
    return s;
  }
}

/// 兼容性等级结果（1-5 级）
class CompatLevel {
  final int level; // 1-5，越大越好
  final String note; // 一句话结论
  final List<String> issues; // 明显兼容问题文案
  final List<String> bonuses; // 稳定性加分项文案

  const CompatLevel(this.level, this.note, this.issues, this.bonuses);
}

/// 底层纯数值核输出（与外部回归测试一致，保留 null 缺失语义）
class RadarRawResult {
  final Map<String, double?> axes;
  final List<String> notes;
  final double? watts;
  final double? psuTarget;
  final String? backendHint;

  const RadarRawResult(
    this.axes,
    this.notes,
    this.watts,
    this.psuTarget,
    this.backendHint,
  );

  /// 绘图用占位数组（缺失以 0 占位，不可用于均值或排名）
  List<double> get plot => [for (final k in kRadarAxisKeys) axes[k] ?? 0.0];

  Map<String, Object?> toJson() => {
        'version': kRadarVersion,
        'scores': axes,
        'notes': notes,
        'watts': watts,
        'psuTarget': psuTarget,
        'backendHint': backendHint,
      };
}

/// 雷达图完整评估摘要：性能六维 + 场景六维 + 兼容性 + 诊断提示 + 同价参考价位
class RadarSummary {
  final List<RadarAxis> perfAxes;
  final List<RadarAxis> capAxes;
  final CompatLevel compat;
  final List<String> notes;
  final double? watts;
  final double? psuTarget;
  final String? backendHint;
  final double? referencePrice;
  final bool hasEstimated;
  final bool hasNeedsConfirm;

  const RadarSummary({
    required this.perfAxes,
    required this.capAxes,
    required this.compat,
    required this.notes,
    required this.watts,
    required this.psuTarget,
    required this.backendHint,
    this.referencePrice,
    this.hasEstimated = false,
    this.hasNeedsConfirm = false,
  });
}

/// 基于当前价位均衡参考推导出的配置重点结论
class RadarFocus {
  final String headline;
  final List<RadarAxis> highlights;

  const RadarFocus({required this.headline, required this.highlights});
}

/// 同等价位均衡配置参考锚点（按 DIYAss-2.0 对 7 档主流均衡配置实测校准，线性连续插值）
const List<(double price, Map<String, double> scores)> _kPriceRefTiers = [
  (
    2000,
    {
      'single': 0.62,
      'multi': 0.34,
      'gpu': 0.12,
      'power': 0.94,
      'value': 0.90,
      'compat': 0.80,
      'aaa': 0.08,
      'esports': 0.25,
      'video': 0.30,
      'general': 0.32,
      'ai': 0.08,
      'stability': 0.85,
    },
  ),
  (
    3500,
    {
      'single': 0.68,
      'multi': 0.34,
      'gpu': 0.34,
      'power': 0.84,
      'value': 0.72,
      'compat': 0.80,
      'aaa': 0.34,
      'esports': 0.62,
      'video': 0.42,
      'general': 0.40,
      'ai': 0.28,
      'stability': 0.85,
    },
  ),
  (
    5000,
    {
      'single': 0.74,
      'multi': 0.42,
      'gpu': 0.42,
      'power': 0.82,
      'value': 0.60,
      'compat': 0.85,
      'aaa': 0.43,
      'esports': 0.72,
      'video': 0.50,
      'general': 0.48,
      'ai': 0.34,
      'stability': 0.88,
    },
  ),
  (
    7500,
    {
      'single': 0.83,
      'multi': 0.52,
      'gpu': 0.54,
      'power': 0.76,
      'value': 0.52,
      'compat': 0.88,
      'aaa': 0.57,
      'esports': 0.84,
      'video': 0.67,
      'general': 0.62,
      'ai': 0.48,
      'stability': 0.90,
    },
  ),
  (
    10000,
    {
      'single': 0.87,
      'multi': 0.68,
      'gpu': 0.68,
      'power': 0.68,
      'value': 0.46,
      'compat': 0.90,
      'aaa': 0.73,
      'esports': 0.91,
      'video': 0.81,
      'general': 0.74,
      'ai': 0.64,
      'stability': 0.92,
    },
  ),
  (
    15000,
    {
      'single': 0.92,
      'multi': 0.86,
      'gpu': 0.83,
      'power': 0.58,
      'value': 0.37,
      'compat': 0.92,
      'aaa': 0.86,
      'esports': 0.94,
      'video': 0.91,
      'general': 0.86,
      'ai': 0.79,
      'stability': 0.94,
    },
  ),
  (
    22000,
    {
      'single': 0.94,
      'multi': 0.98,
      'gpu': 0.95,
      'power': 0.48,
      'value': 0.28,
      'compat': 0.94,
      'aaa': 0.94,
      'esports': 0.96,
      'video': 0.96,
      'general': 0.94,
      'ai': 0.87,
      'stability': 0.95,
    },
  ),
];

/// 按整机总价连续插值同等价位的均衡参考十二轴（总价 ≤ 0 时返回 null）
Map<String, double>? computePriceReference(double totalPrice) {
  if (!totalPrice.isFinite || totalPrice <= 0) return null;
  if (totalPrice <= _kPriceRefTiers.first.$1) {
    return Map<String, double>.unmodifiable(_kPriceRefTiers.first.$2);
  }
  if (totalPrice >= _kPriceRefTiers.last.$1) {
    return Map<String, double>.unmodifiable(_kPriceRefTiers.last.$2);
  }
  for (var i = 0; i < _kPriceRefTiers.length - 1; i++) {
    final lo = _kPriceRefTiers[i];
    final hi = _kPriceRefTiers[i + 1];
    if (totalPrice <= hi.$1) {
      final t = (totalPrice - lo.$1) / (hi.$1 - lo.$1);
      final out = <String, double>{};
      for (final k in kRadarAxisKeys) {
        final a = lo.$2[k]!;
        final b = hi.$2[k]!;
        out[k] = a + (b - a) * t;
      }
      return Map<String, double>.unmodifiable(out);
    }
  }
  return Map<String, double>.unmodifiable(_kPriceRefTiers.last.$2);
}

/// 识别当前六维中领先同价均衡参考的配置重点
RadarFocus analyzeRadarFocus(List<RadarAxis> axes) {
  final compared = axes.where((a) => a.available && a.refScore != null).toList();
  if (compared.isEmpty) {
    return const RadarFocus(headline: '填写配件价格后可对照同价均衡参考', highlights: []);
  }
  final winners = compared.where((a) => a.beatsRef).toList()
    ..sort((a, b) => (b.deltaVsRef ?? 0).compareTo(a.deltaVsRef ?? 0));
  if (winners.isNotEmpty) {
    final topNames = winners.take(2).map((a) => a.label).join('、');
    return RadarFocus(
      headline: '配置偏重 $topNames',
      highlights: winners.take(3).toList(),
    );
  }
  // 无明显突出项时，判断是否贴近均衡或有明显短板
  final weakest = compared.reduce(
    (a, b) => (a.deltaVsRef ?? 0) <= (b.deltaVsRef ?? 0) ? a : b,
  );
  if ((weakest.deltaVsRef ?? 0) >= -8) {
    return const RadarFocus(headline: '整体接近同价均衡配置', highlights: []);
  }
  return RadarFocus(
    headline: '相对同价均衡偏弱项：${weakest.label}',
    highlights: const [],
  );
}

/// 固定版本基准参考值（新品入库不再拉低已有配置得分，仅随大版本迭代调整）
const double kRefGb6Single = 3168.0;
const double kRefR23Single = 2275.0;
const double kRefCpuzSingle = 940.0;
const double kRefR23Multi = 39800.0;
const double kRefCpuzMulti = 17200.0;
const double kRefTimeSpyGpu = 34000.0;

/// 多核与显卡性能压缩指数（比 0.6 更克制，既照顾中端观感又保留高低端梯度）
const double kPerfCurveExponent = 0.75;

/// 功耗满分区间（W）：≤ 100W 满分，≥ 1000W 记 0 分
const double kPowerFull = 100.0;
const double kPowerCeiling = 1000.0;

/// 平台其余部件（主板/内存/硬盘/风扇）基础估算功耗（W）
const double kPlatformBaseWatts = 50.0;

/// 性价比参考整机价（元）：总价 = 此值时，综合性能直接作为性价比分
const double kValueRefPrice = 6500.0;

/// 电源余量充足 = 额定功率 ≥ 整机估算功耗 × 此比例（用于兼容等级加分）
const double kPsuHeadroomRatio = 1.3;

/// 稳定性供电目标系数：参考目标 T = max(1.25 × 整机估算功耗, 显卡建议电源)
const double kStabilityTargetRatio = 1.25;

/// 主板供电充足 = 供电相数 ≥ 此值（如「12+2+1 相」取 12）
const double kMbPhaseThreshold = 10;

/// 超过 100% 的得分上限（附加分最多记到 200%）
const double kMaxOverScore = 2.0;

/// 单核多基准配置（标签 / 固定参考值 / 权重）
const List<(String label, double ref, double weight)> kSingleBenchConfig = [
  ('Geekbench 6 单核', kRefGb6Single, 0.45),
  ('Cinebench R23 单核', kRefR23Single, 0.35),
  ('CPU-Z 单核', kRefCpuzSingle, 0.20),
];

/// 多核多基准配置（标签 / 固定参考值 / 权重）
const List<(String label, double ref, double weight)> kMultiBenchConfig = [
  ('Cinebench R23 多核', kRefR23Multi, 0.70),
  ('CPU-Z 多核', kRefCpuzMulti, 0.30),
];

/// 十二轴一句话中文说明（与算法完全同步，用于雷达图算法说明卡片）
const Map<String, String> kRadarAxisDescriptions = {
  'single': '综合 GB6（45%）+ R23（35%）+ CPU-Z（20%）单核跑分对比固定基准，缺项按有效权重重算',
  'multi': '以 Cinebench R23 多核（70%）为主、CPU-Z 多核（30%）为辅对比固定基准并平滑映射',
  'gpu': '按 3DMark Time Spy 显卡分对比固定基准（34000）并平滑映射，未选独显或无跑分时显示待测',
  'power': '估算整机功耗（CPU + 显卡 + 50W 平台基础，优先取自定义功耗），100W 以内满分、1000W 记 0 分',
  'value': '比较每元买到的综合性能（参考价 6500 元），缺价或存在兼容问题时暂停推荐',
  'compat': '按 1~5 级换算（每级 20 分）：无问题基础 3 级，电源余量充足与主板 ≥10 相供电各 +1 级',
  'aaa': '按 2K 高画质估算：以显卡为主（调和平均 70%）、CPU 为辅（30%），计入 X3D、内存与显存限制',
  'esports': '按高帧率网游估算：侧重单核与 X3D 大缓存（80%），中端显卡即接近吃满，兼顾内存容量',
  'video': '按 4K 剪辑估算：综合单核、多核、显卡、短板、显存与内存，内存低于 32GB 会明显扣分',
  'general': '30% 单核 + 30% 多核 + 25% 显卡 + 15% 三者最弱项，再乘以内存容量系数',
  'ai': '显卡算力与显存容量调和平均，再乘以系统内存系数，并附对应加速后端核对提示',
  'stability': '综合电源供电余量、兼容等级以及二手/拆机/寨板/矿潮老卡等硬件老化与质保风险评估',
};

/// 识别带 3D V-Cache 后缀的锐龙 X3D / X3D2 型号
final RegExp _x3dRegex = RegExp(r'\d\s*X3D2?(?![A-Z0-9])');

/// 识别常见无核显 F / KF 后缀处理器（含 250KF Plus、12490F、7500F 等）
final RegExp _noIgpuRegex = RegExp(r'\d{3,5}K?F(?:\s|$|\b)');

/// 内置核显估算信息（未选独显时供适配层使用，不改动底层纯数值核）
class IntegratedGpuEstimate {
  final String name;
  final double timeSpy;
  final double vramGb;
  final String brand;

  const IntegratedGpuEstimate({
    required this.name,
    required this.timeSpy,
    required this.vramGb,
    required this.brand,
  });
}

/// 根据 CPU 型号估算内置核显参考性能；明确无核显（F/KF、老锐龙非 G、至强、FX）返回 null
IntegratedGpuEstimate? estimateIntegratedGpu(String cpuModel) {
  final raw = cpuModel.trim();
  if (raw.isEmpty) return null;
  final up = raw.toUpperCase();

  // 明确无核显：至强 / FX / F·KF 后缀
  if (up.contains('至强') || up.contains('XEON') || up.contains('FX-')) {
    return null;
  }
  if (_noIgpuRegex.hasMatch(up)) return null;

  // AMD 锐龙系列
  final isAmd = up.contains('锐龙') || up.contains('RYZEN');
  if (isAmd || RegExp(r'\b[35789]\d{3}(?:G|GT|X|XT|X3D2?)\b').hasMatch(up)) {
    if (up.contains('8700G')) {
      return const IntegratedGpuEstimate(
        name: 'Radeon 780M',
        timeSpy: 3100,
        vramGb: 4,
        brand: 'AMD',
      );
    }
    if (up.contains('8600G')) {
      return const IntegratedGpuEstimate(
        name: 'Radeon 760M',
        timeSpy: 2400,
        vramGb: 4,
        brand: 'AMD',
      );
    }
    if (up.contains('8500G')) {
      return const IntegratedGpuEstimate(
        name: 'Radeon 740M',
        timeSpy: 1400,
        vramGb: 2,
        brand: 'AMD',
      );
    }
    if (up.contains('5700G')) {
      return const IntegratedGpuEstimate(
        name: 'Radeon Vega 8',
        timeSpy: 1500,
        vramGb: 2,
        brand: 'AMD',
      );
    }
    if (up.contains('5600G') || up.contains('5500GT')) {
      return const IntegratedGpuEstimate(
        name: 'Radeon Vega 7',
        timeSpy: 1350,
        vramGb: 2,
        brand: 'AMD',
      );
    }
    if (up.contains('3400G')) {
      return const IntegratedGpuEstimate(
        name: 'Radeon Vega 11',
        timeSpy: 1300,
        vramGb: 2,
        brand: 'AMD',
      );
    }
    if (up.contains('3200G')) {
      return const IntegratedGpuEstimate(
        name: 'Radeon Vega 8',
        timeSpy: 900,
        vramGb: 2,
        brand: 'AMD',
      );
    }
    // 其余带 G/GT 后缀的锐龙 APU
    if (RegExp(r'\d{4}GT?(?![A-Z0-9])').hasMatch(up)) {
      return const IntegratedGpuEstimate(
        name: 'Radeon 核显',
        timeSpy: 1300,
        vramGb: 2,
        brand: 'AMD',
      );
    }
    // 锐龙 7000 / 9000 非 F 桌面全系标配 2CU RDNA2 亮机核显
    if (RegExp(r'(?<![0-9])[79]\d{3}(?:X3D2?|X|XT)?(?![A-Z0-9])').hasMatch(up)) {
      return const IntegratedGpuEstimate(
        name: 'Radeon 亮机核显',
        timeSpy: 600,
        vramGb: 1,
        brand: 'AMD',
      );
    }
    // 锐龙 1000 / 2000 / 3000 / 5000 非 G/GT 明确无核显
    return null;
  }

  // Intel 酷睿 Ultra 200 系列非 F（内置 Xe-LPG 核显）
  if (up.contains('ULTRA')) {
    return const IntegratedGpuEstimate(
      name: 'Intel Xe 核显',
      timeSpy: 1500,
      vramGb: 2,
      brand: 'Intel',
    );
  }

  // Intel 酷睿 i3/i5/i7/i9 非 F
  final coreMatch = RegExp(r'I([3579])[\s\-]*(\d{4,5})').firstMatch(up);
  if (coreMatch != null) {
    final tier = int.parse(coreMatch.group(1)!);
    final numCode = int.parse(coreMatch.group(2)!);
    final gen = numCode ~/ 1000;
    if (gen >= 11) {
      // 11~14 代 i7/i9 及 i5-x500/x600 为 UHD 770，其余为 UHD 730
      final sub = numCode % 1000;
      if (tier >= 7 || (tier == 5 && sub >= 500)) {
        return const IntegratedGpuEstimate(
          name: 'UHD 770 核显',
          timeSpy: 750,
          vramGb: 1,
          brand: 'Intel',
        );
      }
      return const IntegratedGpuEstimate(
        name: 'UHD 730 核显',
        timeSpy: 550,
        vramGb: 1,
        brand: 'Intel',
      );
    }
    if (gen >= 8) {
      return const IntegratedGpuEstimate(
        name: 'UHD 630 核显',
        timeSpy: 450,
        vramGb: 1,
        brand: 'Intel',
      );
    }
    return const IntegratedGpuEstimate(
      name: 'Intel HD 核显',
      timeSpy: 300,
      vramGb: 1,
      brand: 'Intel',
    );
  }

  return null;
}

/// 一次性计算完整双六维雷达图（性能六维 + 场景六维 + 兼容性 + 诊断提示）
/// 适配层优先从硬件库读取规格；库内查不到时从配件型号文字智能解析（内存容量/电源瓦数/显存），
/// 若用户尚未选内存或电源，按合理默认基准优雅降级并给出透明提示，避免整张雷达图大面积显示「待测」
RadarSummary computeRadarSummary(BuildPlan plan, List<HardwareSpec> lib) {
  final compat = computeCompatLevel(plan, lib);
  final cpu = plan['cpu'];
  final gpu = plan['gpu'];
  final ramComp = plan['ram'];
  final psuComp = plan['psu'];
  final mbComp = plan['motherboard'];

  final cpuRes = cpu == null
      ? null
      : resolveHardware('CPU', cpu.model, lib, brand: cpu.brand);
  final gpuRes = gpu == null
      ? null
      : resolveHardware('显卡', gpu.model, lib, brand: gpu.brand);
  final ramRes = ramComp == null
      ? null
      : resolveHardware('内存', ramComp.model, lib, brand: ramComp.brand);
  final psuRes = psuComp == null
      ? null
      : resolveHardware('电源', psuComp.model, lib, brand: psuComp.brand);
  final mbRes = mbComp == null
      ? null
      : resolveHardware('主板', mbComp.model, lib, brand: mbComp.brand);

  // 未选独显时检查 CPU 是否带内置核显（锚点明确无核显时不继承锚点核显）
  final cpuExplicitNoIgpu = cpuRes?.hasIntegratedGpu == false;
  final igpu = gpu == null && cpu != null && !cpuExplicitNoIgpu
      ? estimateIntegratedGpu(
          cpuRes?.catalogSpec?.model ?? expandEcommerceShorthand('CPU', cpu.model),
        )
      : null;
  final usingIgpu = gpu == null && igpu != null;

  final rawTimeSpy = gpuRes?.gpuTimeSpy;
  final rawFireStrike = rawTimeSpy != null ? null : gpuRes?.gpuFireStrike;
  // 老款 DX11 显卡缺 Time Spy 时，按 Fire Strike × 0.37 折算（GTX 970≈3600 / 980Ti≈5000）
  final usedFireStrikeFallback = rawTimeSpy == null && rawFireStrike != null;
  final gpuTimeSpy = usingIgpu
      ? igpu.timeSpy
      : (rawTimeSpy ?? (usedFireStrikeFallback ? rawFireStrike * 0.37 : null));

  // 1) 智能提取内存容量 / 电源额定功率 / 显存：优先结构化解析结果
  final ramExact = ramRes?.ramGb;
  final psuWatts = psuRes?.psuRatedWatts;
  final vramExact = usingIgpu ? igpu.vramGb : gpuRes?.vramGb;

  // 2) 优雅降级：有 CPU+显卡/核显 但未填内存/显存时，按主流 16GB/8GB 兜底估算，避免 6 个场景轴全黑
  final usedFallbackRam = ramExact == null && cpu != null && gpuTimeSpy != null;
  final effectiveRam = ramExact ?? (usedFallbackRam ? 16.0 : null);
  final usedFallbackVram =
      vramExact == null && gpu != null && gpuTimeSpy != null;
  final effectiveVram = vramExact ?? (usedFallbackVram ? 8.0 : null);

  final resolvedCpuModel = cpuRes?.catalogSpec?.model ??
      (cpu == null ? null : expandEcommerceShorthand('CPU', cpu.model));

  final raw = scoreRadarRaw({
    'cpuModel': resolvedCpuModel,
    'gb6': cpuRes?.gb6Single,
    'r23s': cpuRes?.r23Single,
    'zs': cpuRes?.cpuzSingle,
    'r23m': cpuRes?.r23Multi,
    'zm': cpuRes?.cpuzMulti,
    'tdp': cpuRes?.cpuTdp,
    'hasGpu': gpu != null || usingIgpu,
    'isIgpu': usingIgpu,
    'gpuBrand': gpuRes?.gpuBrand ?? gpu?.brand,
    'timeSpy': gpuTimeSpy,
    'vram': effectiveVram,
    'gpuW': usingIgpu ? 0.0 : gpuRes?.gpuWatts,
    'recommendedW': usingIgpu ? null : gpuRes?.gpuRecommendedPsu,
    'ram': effectiveRam,
    'psuW': psuWatts,
    'price': plan.total > 0 ? plan.total : null,
    'customW': plan.customPower,
    'level': compat.level,
  });

  final a = Map<String, double?>.from(raw.axes);
  final notes = List<String>.from(raw.notes);

  if (cpuRes != null && cpuRes.isEstimated && cpuRes.anchorNote != null) {
    notes.insert(0, 'CPU ${cpuRes.anchorNote}，跑分仅供参考');
  } else if (cpuRes != null && cpuRes.isReview) {
    notes.insert(0, 'CPU 疑似魔改或移动版，暂不套用桌面跑分');
  }
  if (gpuRes != null && gpuRes.isEstimated && gpuRes.anchorNote != null) {
    notes.insert(0, '显卡 ${gpuRes.anchorNote}，跑分仅供参考');
  } else if (gpuRes != null && gpuRes.isReview) {
    notes.insert(0, '显卡疑似魔改或移动版，暂不套用桌面跑分');
  } else if (gpuRes != null && gpuRes.needsConfirm && gpuRes.confirmPrompt != null) {
    notes.add('显卡${gpuRes.confirmPrompt}');
  }
  if (mbRes != null && mbRes.needsConfirm && mbRes.confirmPrompt != null) {
    notes.add('主板${mbRes.confirmPrompt}');
  }
  if (psuRes != null && psuRes.psuPeakOnly) {
    notes.add('电源仅标峰值功率，请核对铭牌额定瓦数');
  }

  final hasEstimated =
      (cpuRes?.isEstimated ?? false) || (gpuRes?.isEstimated ?? false);
  final hasNeedsConfirm = (cpuRes?.needsConfirm ?? false) ||
      (gpuRes?.needsConfirm ?? false) ||
      (mbRes?.needsConfirm ?? false) ||
      (psuRes?.needsConfirm ?? false);

  if (usingIgpu) {
    notes.remove('缺显卡建议电源，仅按负载余量估算');
    notes.insert(
      0,
      '未选独显，已按内置核显（${igpu.name}）参考性能估算；大型 3A 与重度 AI 仍建议搭配独显',
    );
  } else if (gpu == null && cpu != null) {
    // 明确无内置核显（F/KF、老锐龙非 G、至强、FX）
    notes.remove('未选独显，无法据此推断核显性能，请核对 CPU 是否支持显示输出');
    notes.remove('疑似 F/KF 处理器，请确认是否需要搭配独立显卡');
    notes.insert(0, '该 CPU 无内置核显且未选独显，无法亮机显示输出，请先添加独立显卡');
  }

  if (usedFireStrikeFallback) {
    notes.add('该显卡缺 Time Spy 跑分，显卡项按 Fire Strike 折算估算');
  }
  if (usedFallbackRam) {
    notes.remove('内存容量未知');
    notes.add('未填内存或未识别容量，场景分暂按 16GB 估算');
  }
  if (usedFallbackVram) {
    notes.remove('显存未知');
    notes.add('未识别显存容量，相关场景暂按 8GB 估算');
  }

  // 3) 电源或功耗缺失导致稳定性为空时，降级按兼容等级保守估算，不让稳定性变待测
  if (a['stability'] == null) {
    const fallbackByLevel = [0.15, 0.35, 0.60, 0.75, 0.85];
    a['stability'] = fallbackByLevel[(compat.level - 1).clamp(0, 4)];
    notes.remove('缺电源额定功率');
    notes.add('未识别电源额定功率，稳定性暂按兼容等级估算');
  }

  // 4) 二手/淘金/寨板/矿潮老卡/裸机架等真实硬件老化与质保风险修正（现代全新件扣分为 0）
  final rel = _hardwareReliabilityPenalty(plan, lib);
  if (rel.penalty > 0 || rel.cap < 1.0) {
    final baseStab = a['stability']!;
    a['stability'] =
        math.min(rel.cap, baseStab - rel.penalty).clamp(0.10, 1.0).toDouble();
    if (rel.reasons.isNotEmpty) {
      notes.add('含${rel.reasons.join('、')}，稳定性已按硬件老化与质保风险下调');
    }
  }

  // 仅在选配了独立显卡时展示 AI 加速后端提示
  final backendHint = gpu != null ? raw.backendHint : null;

  final s = a['single'];
  final m = a['multi'];
  final g = a['gpu'];
  final pw = a['power'];
  final val = a['value'];
  final cmp = a['compat'];
  final gen = a['general'];

  final priceRef = computePriceReference(plan.total);

  RadarAxis buildPerf(
    String key,
    String label,
    double? score, {
    required String Function(double v) rawBuilder,
    double? Function(double v)? numBuilder,
  }) {
    final ref = priceRef?[key];
    if (score == null) {
      return RadarAxis(
        label: label,
        score: 0,
        available: false,
        rawText: '待测',
        refScore: ref,
      );
    }
    return RadarAxis(
      label: label,
      score: score,
      available: true,
      rawText: rawBuilder(score),
      numValue: numBuilder == null ? null : numBuilder(score),
      refScore: ref,
    );
  }

  RadarAxis buildCap(String key, String label, double? score) {
    final ref = priceRef?[key];
    if (score == null) {
      return RadarAxis(
        label: label,
        score: 0,
        available: false,
        rawText: '待测',
        refScore: ref,
      );
    }
    return RadarAxis(
      label: label,
      score: score,
      available: true,
      rawText: '${(score * 100).round()}',
      numValue: score * 100,
      refScore: ref,
    );
  }

  final perfAxes = [
    buildPerf(
      'single',
      '单核性能',
      s,
      rawBuilder: (v) => '多基准 ${(v * 100).round()}',
      numBuilder: (v) => v * 100,
    ),
    buildPerf(
      'multi',
      '多核性能',
      m,
      rawBuilder: (v) => '多基准 ${(v * 100).round()}',
      numBuilder: (v) => v * 100,
    ),
    buildPerf(
      'gpu',
      '显卡性能',
      g,
      rawBuilder: (_) => gpuTimeSpy == null
          ? '待测'
          : (usingIgpu
              ? '核显 ~${_fmt(gpuTimeSpy)}'
              : (usedFireStrikeFallback
                  ? '折算 ${_fmt(gpuTimeSpy)}'
                  : _fmt(gpuTimeSpy))),
      numBuilder: (_) => (usingIgpu || usedFireStrikeFallback) ? null : gpuTimeSpy,
    ),
    buildPerf(
      'power',
      '功耗',
      pw,
      rawBuilder: (_) => raw.watts == null ? '待测' : '${_fmt(raw.watts!)}W',
      numBuilder: (_) => raw.watts,
    ),
    buildPerf(
      'value',
      '性价比',
      val,
      rawBuilder: (_) => gen == null ? '待测' : '综合 ${(gen * 100).round()}',
      numBuilder: (_) => gen == null ? null : gen * 100,
    ),
    buildPerf(
      'compat',
      '兼容性',
      cmp,
      rawBuilder: (_) => '${compat.level} 级',
    ),
  ];

  final capAxes = [
    buildCap('aaa', '3A 游戏', a['aaa']),
    buildCap('esports', '网游', a['esports']),
    buildCap('video', '视频创作', a['video']),
    buildCap('general', '综合性能', a['general']),
    buildCap('ai', 'AI 创作', a['ai']),
    buildCap('stability', '稳定性', a['stability']),
  ];

  return RadarSummary(
    perfAxes: perfAxes,
    capAxes: capAxes,
    compat: compat,
    notes: List.unmodifiable(notes),
    watts: raw.watts,
    psuTarget: raw.psuTarget,
    backendHint: backendHint,
    referencePrice: plan.total > 0 ? plan.total : null,
    hasEstimated: hasEstimated,
    hasNeedsConfirm: hasNeedsConfirm,
  );
}

/// 性能六维雷达图得分（向后兼容入口）
List<RadarAxis> computeRadarScores(BuildPlan plan, List<HardwareSpec> lib) =>
    computeRadarSummary(plan, lib).perfAxes;

/// 场景六维雷达图得分（向后兼容入口）
List<RadarAxis> computeCapabilityScores(BuildPlan plan, List<HardwareSpec> lib) =>
    computeRadarSummary(plan, lib).capAxes;

/// 兼容性等级（1-5 级）：
/// - 有 2 个及以上明显兼容问题 → 1 级；1 个 → 2 级
/// - 无明显问题 → 基础 3 级，电源余量充足 / 主板供电充足 各 +1 级，最高 5 级
CompatLevel computeCompatLevel(BuildPlan plan, List<HardwareSpec> lib) {
  final issues = checkCompatibility(plan, lib);
  final msgs = [for (final i in issues) i.message];
  if (issues.length >= 2) {
    return CompatLevel(1, '多项兼容问题', msgs, const []);
  }
  if (issues.length == 1) {
    return CompatLevel(2, '有兼容问题', msgs, const []);
  }
  final bonuses = <String>[
    if (_psuHeadroomOk(plan, lib)) '电源余量充足',
    if (_mbPowerOk(plan, lib)) '主板供电充足',
  ];
  final note = bonuses.isEmpty ? '无明显问题' : '稳定：${bonuses.join('、')}';
  return CompatLevel(3 + bonuses.length, note, const [], bonuses);
}

/// 纯数值评分核（DIYAss v2.0-rc1）：输入原始跑分与规格，输出十二轴得分与诊断提示
/// 缺失项返回 null，绝不把缺失值当 0 参与加权投票
RadarRawResult scoreRadarRaw(Map<String, Object?> x) {
  final notes = <String>[];
  double? read(String key) => _positive(x[key]);

  final s = _weightedBench(
    [read('gb6'), read('r23s'), read('zs')],
    const [kRefGb6Single, kRefR23Single, kRefCpuzSingle],
    const [0.45, 0.35, 0.20],
    '单核',
    notes,
  );
  final m = _weightedBench(
    [read('r23m'), read('zm')],
    const [kRefR23Multi, kRefCpuzMulti],
    const [0.70, 0.30],
    '多核',
    notes,
  );

  final model = (x['cpuModel'] ?? '').toString().toUpperCase();
  final x3d = _x3dRegex.hasMatch(model);
  if (model.trim().isEmpty) notes.add('缺 CPU 型号，未计缓存加成');

  final selected = x['hasGpu'];
  final card = selected == true;
  final ts = card ? read('timeSpy') : null;
  final vram = card ? read('vram') : null;
  final ram = read('ram');

  if (selected is! bool) {
    notes.add('独显选择状态未知');
  } else if (!card) {
    notes.add('未选独显，无法据此推断核显性能，请核对 CPU 是否支持显示输出');
    if (_noIgpuRegex.hasMatch(model)) {
      notes.add('疑似 F/KF 处理器，请确认是否需要搭配独立显卡');
    }
  } else {
    if (ts == null) notes.add('独显缺 Time Spy 显卡分');
    if (ts != null && ts > kRefTimeSpyGpu * kMaxOverScore) {
      notes.add('显卡跑分超过两倍基准，已截断');
    }
    if (vram == null) notes.add('显存未知');
  }

  final g = ts == null ? null : _limit(ts / kRefTimeSpyGpu);
  if (ram == null) notes.add('内存容量未知');

  final price = read('price');
  final rawLevel = read('level');
  final level = rawLevel != null &&
          rawLevel >= 1 &&
          rawLevel <= 5 &&
          rawLevel == rawLevel.floorToDouble()
      ? rawLevel
      : null;
  if (level == null) notes.add('兼容等级未知或越界');
  if (level != null && level < 3) {
    notes.add('存在兼容问题，性能仅供参考，暂停性价比推荐');
  }
  if (price == null) notes.add('总价无效，性价比暂不可用');

  // 功耗估算：有效正自定义功耗优先；否则 CPU TDP + 显卡功耗 + 50W 平台基础（核显功耗已含在 CPU TDP 中，取 0）
  final isIgpu = x['isIgpu'] == true;
  final tdp = read('tdp');
  final boardPower =
      (selected == false || isIgpu) ? 0.0 : (card ? read('gpuW') : null);
  final estimate =
      tdp != null && boardPower != null ? tdp + boardPower + kPlatformBaseWatts : null;
  final custom = read('customW');
  final w = custom ?? estimate;
  final watts = w != null && w.isFinite ? w : null;
  if (watts == null) notes.add('缺少整机功耗估算依据');
  if (custom != null && estimate != null && custom < estimate * 0.75) {
    notes.add('自定义功耗显著低于估算，请核对是否为整机功耗');
  }

  final psu = read('psuW');
  final rec = card ? read('recommendedW') : null;
  if (card && rec == null) notes.add('缺显卡建议电源，仅按负载余量估算');
  if (psu == null) notes.add('缺电源额定功率');

  final t = watts == null || selected is! bool
      ? null
      : math.max(kStabilityTargetRatio * watts, rec ?? 0.0);
  final target = t != null && t.isFinite && t > 0 ? t : null;
  if (psu != null && target != null && psu < target) {
    notes.add('电源低于模型参考目标（建议 ≥ ${target.round()}W）');
  }

  final brand = (x['gpuBrand'] ?? '').toString().trim().toUpperCase();
  const hints = {'NVIDIA': 'CUDA', 'AMD': 'ROCm', 'INTEL': 'XPU'};
  final backend = card ? hints[brand] : null;

  final axes = _kernel(
    s,
    m,
    g,
    ram,
    vram,
    x3d,
    watts,
    price,
    level,
    psu,
    target,
  );
  return RadarRawResult(
    Map.unmodifiable(axes),
    List.unmodifiable(notes),
    watts,
    target,
    backend == null ? null : 'AI 加速后端参考：$backend（请核对具体型号与软件支持）',
  );
}

/// 核心十二轴数学映射：输入未舍入比值与 GB 容量，仅屏蔽缺失项所依赖的轴
Map<String, double?> _kernel(
  double? s,
  double? m,
  double? g,
  double? ram,
  double? vram,
  bool x3d,
  double? watts,
  double? price,
  double? level,
  double? psu,
  double? target,
) {
  final out = <String, double?>{for (final k in kRadarAxisKeys) k: null};
  final multi = m == null ? null : math.pow(m, kPerfCurveExponent).toDouble();
  final gpu = g == null ? null : math.pow(g, kPerfCurveExponent).toDouble();

  out['single'] = s;
  out['multi'] = multi;
  out['gpu'] = gpu;
  if (watts != null) {
    out['power'] = _unit((kPowerCeiling - watts) / (kPowerCeiling - kPowerFull));
  }
  if (level != null) out['compat'] = level / 5.0;
  if (psu != null && target != null && level != null) {
    final cap = level == 1 ? 0.15 : (level == 2 ? 0.35 : 1.0);
    out['stability'] = math.min(cap, _unit((psu / target - 0.60) / 0.50));
  }

  if (ram == null || gpu == null) return out;
  const rKnots = [8.0, 16.0, 32.0];

  if (vram != null) {
    final capacity = _curve(
      vram,
      const [4.0, 8.0, 12.0, 16.0, 24.0, 32.0],
      const [0.12, 0.40, 0.65, 0.80, 1.00, 1.10],
    );
    final aiRam = _curve(ram, rKnots, const [0.50, 0.75, 1.00]);
    out['ai'] = _limit(_harmonic(gpu, capacity, 0.45) * aiRam);
  }

  if (s == null || m == null || multi == null) return out;
  final memory = _curve(ram, rKnots, const [0.65, 0.92, 1.00]);
  final cpu = (0.75 * s + 0.25 * _unit(m / 0.45)) * (x3d ? 1.14 : 1.0);
  final lightGpu = _unit(gpu / 0.55);
  final onlineRam = _curve(ram, const [8.0, 16.0], const [0.80, 1.00]);
  out['esports'] =
      _limit(math.min(1.15 * lightGpu, _harmonic(cpu, lightGpu, 0.80)) * onlineRam);

  final floor = math.min(s, math.min(multi, gpu));
  final general =
      _limit((0.30 * s + 0.30 * multi + 0.25 * gpu + 0.15 * floor) * memory);
  out['general'] = general;

  if (price != null && level != null && level >= 3) {
    out['value'] = _unit(general * kValueRefPrice / price);
  }

  if (vram == null) return out;
  final gameVram = _curve(vram, const [4.0, 8.0, 12.0], const [0.60, 0.92, 1.00]);
  out['aaa'] =
      _limit(math.min(1.10 * cpu, _harmonic(cpu, gpu, 0.30)) * memory * gameVram);

  final r = _curve(
    ram,
    const [8.0, 16.0, 32.0, 64.0, 96.0],
    const [0.25, 0.60, 1.00, 1.08, 1.12],
  );
  final base = 0.20 * s +
      0.20 * multi +
      0.15 * gpu +
      0.10 * math.min(multi, gpu) +
      0.15 * _unit(vram / 12.0) +
      0.20 * r;
  out['video'] = _limit(base * _unit(0.60 + 0.40 * r));

  return out;
}

double? _positive(Object? v) =>
    v is num && v.isFinite && v > 0 ? v.toDouble() : null;

double _unit(double v) => v.clamp(0.0, 1.0).toDouble();

double _limit(double v) => v.clamp(0.0, kMaxOverScore).toDouble();

/// 多基准加权：只按已有有效项重新分配权重，缺失项绝不计 0 分
double? _weightedBench(
  List<double?> values,
  List<double> refs,
  List<double> weights,
  String label,
  List<String> notes,
) {
  var sum = 0.0;
  var weight = 0.0;
  for (var i = 0; i < values.length; i++) {
    final v = values[i];
    if (v == null) continue;
    final raw = v / refs[i];
    if (raw > kMaxOverScore) {
      notes.add('$label 跑分超出参考值两倍，已截断，请检查单位');
    }
    sum += weights[i] * _limit(raw);
    weight += weights[i];
  }
  if (weight == 0) {
    notes.add('$label 无有效跑分');
    return null;
  }
  if (weight < 0.999999) notes.add('$label 缺项，已按有效权重重算');
  return _limit(sum / weight);
}

/// 从 (0, 0) 起逐段线性插值，超过最后拐点后保持末值不变
double _curve(double x, List<double> xs, List<double> ys) {
  var a = 0.0;
  var b = 0.0;
  for (var i = 0; i < xs.length; i++) {
    if (x <= xs[i]) return b + (ys[i] - b) * ((x - a) / (xs[i] - a));
    a = xs[i];
    b = ys[i];
  }
  return b;
}

/// 加权调和平均：天然放大木桶短板，任一项 ≤ 0 时返回 0
double _harmonic(double a, double b, double w) {
  if (a <= 0 || b <= 0) return 0.0;
  return 1.0 / (w / a + (1.0 - w) / b);
}

/// 整机估算功耗（用于兼容等级电源余量检查，与评分核保持一致）
double? _planPower(BuildPlan plan, List<HardwareSpec> lib) {
  final custom = _positive(plan.customPower);
  if (custom != null) return custom;
  final cpu = plan['cpu'];
  final tdp = cpu == null
      ? null
      : resolveHardware('CPU', cpu.model, lib, brand: cpu.brand).cpuTdp;
  if (tdp == null) return totalPower(plan, lib);
  final gpu = plan['gpu'];
  if (gpu == null) return tdp + kPlatformBaseWatts;
  final gpuW = resolveHardware('显卡', gpu.model, lib, brand: gpu.brand).gpuWatts;
  if (gpuW == null) return null;
  return tdp + gpuW + kPlatformBaseWatts;
}

/// 电源余量是否充足：额定功率 ≥ 显卡建议电源，且 ≥ 整机功耗 × kPsuHeadroomRatio
bool _psuHeadroomOk(BuildPlan plan, List<HardwareSpec> lib) {
  final psuComp = plan['psu'];
  final psuRes = psuComp == null
      ? null
      : resolveHardware('电源', psuComp.model, lib, brand: psuComp.brand);
  final psuW = psuRes?.psuRatedWatts;
  if (psuW == null || psuW <= 0) return false;
  final power = _planPower(plan, lib);
  if (power != null && psuW < power * kPsuHeadroomRatio) return false;
  final gpu = plan['gpu'];
  final gpuSuggest = gpu == null
      ? null
      : resolveHardware('显卡', gpu.model, lib, brand: gpu.brand).gpuRecommendedPsu;
  if (gpuSuggest != null && psuW < gpuSuggest) return false;
  return true;
}

/// 从内存型号字符串提取总容量（GB），如「32GB」「16G×2」「16GB*2」「8G x 2」
double? parseRamGbFromModel(String model) => parseRamAttributes(model).totalGb;

/// 从电源型号字符串提取额定功率（W），如「长城 650W 金牌」「GX-750」「RM850x」，自动过滤峰值虚标
double? parsePsuWattsFromModel(String model) =>
    parsePsuAttributes(model).ratedWatts;

/// 从显卡型号字符串提取显存容量（GB），如「RTX 4060 Ti 16G」「RX 6750 GRE 12GB」
double? parseVramGbFromModel(String model) {
  final text = model.trim();
  if (text.isEmpty) return null;
  final m = RegExp(
    r'(?<![0-9])(\d{1,2})\s*(?:GB|G)(?![A-Za-z0-9])',
    caseSensitive: false,
  ).firstMatch(text);
  if (m == null) return null;
  final gb = double.tryParse(m.group(1)!);
  return gb != null && gb >= 1 && gb <= 64 ? gb : null;
}

/// 主板供电是否充足：供电相数 ≥ kMbPhaseThreshold
bool _mbPowerOk(BuildPlan plan, List<HardwareSpec> lib) {
  final mb = plan['motherboard'];
  if (mb == null) return false;
  final phases = resolveHardware('主板', mb.model, lib, brand: mb.brand).vrmPhases;
  return phases != null && phases >= kMbPhaseThreshold;
}

/// 评估二手/淘金/寨板/矿潮老卡/拆机电源等硬件老化与质保风险对稳定性的折减
({double penalty, double cap, List<String> reasons}) _hardwareReliabilityPenalty(
  BuildPlan plan,
  List<HardwareSpec> lib,
) {
  var penalty = 0.0;
  var cap = 1.0;
  final reasons = <String>[];

  String? specText(HardwareSpec? spec, String label) {
    if (spec == null) return null;
    for (final s in spec.specs) {
      if (s.label == label) return s.value;
    }
    return null;
  }

  int? releaseYearOf(HardwareSpec? spec) {
    final raw = specText(spec, '发行日期');
    if (raw == null) return null;
    final m = RegExp(r'(20\d{2}|19\d{2})').firstMatch(raw);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  bool isSalvageMarked(PlanComponent? comp, HardwareSpec? spec) {
    final cond = specText(spec, '成色') ?? '';
    if (cond.contains('二手') || cond.contains('淘金') || cond.contains('拆机')) {
      return true;
    }
    if (comp == null) return false;
    final text = '${comp.brand} ${comp.model}';
    return RegExp(r'二手|淘金|拆机|清仓|翻新|矿卡|杂牌').hasMatch(text);
  }

  // 1) 二手/拆机电源与峰值虚标电源：电容老化与纹波风险最高，严格限制整机稳定性上限
  final psu = plan['psu'];
  final psuRes = psu == null
      ? null
      : resolveHardware('电源', psu.model, lib, brand: psu.brand);
  final psuSpec = psuRes?.catalogSpec;
  if (isSalvageMarked(psu, psuSpec)) {
    penalty += 0.18;
    cap = math.min(cap, 0.72);
    reasons.add('二手拆机电源');
  } else if (psuRes != null && psuRes.psuPeakOnly) {
    penalty += 0.20;
    cap = math.min(cap, 0.65);
    reasons.add('峰值虚标电源');
  }

  // 2) 寨板 / X99 / 停产十年前老平台主板，以及低端/弱供电板带高功耗 CPU
  final mb = plan['motherboard'];
  final cpu = plan['cpu'];
  final cpuRes = cpu == null
      ? null
      : resolveHardware('CPU', cpu.model, lib, brand: cpu.brand);
  if (mb != null) {
    final mbRes = resolveHardware('主板', mb.model, lib, brand: mb.brand);
    final mbSpec = mbRes.catalogSpec;
    final mbChip = (mbRes.chipset ?? specText(mbSpec, '芯片组') ?? '').toUpperCase();
    final mbSock = (mbRes.socket ?? specText(mbSpec, '插槽') ?? '').toUpperCase();
    final mbYear = mbRes.releaseYear ?? releaseYearOf(mbSpec);
    final mbText = '${mb.brand} ${mb.model} $mbChip';
    if (RegExp(r'寨板|华南|精粤|机械师|X99|X79', caseSensitive: false)
        .hasMatch(mbText)) {
      penalty += 0.15;
      cap = math.min(cap, 0.75);
      reasons.add('X99/寨板平台');
    } else if (isSalvageMarked(mb, mbSpec) ||
        (mbYear != null && mbYear <= 2018) ||
        const {'LGA1155', 'LGA1150', 'LGA2011', 'LGA2011-3', 'AM3+'}
            .contains(mbSock)) {
      penalty += 0.08;
      cap = math.min(cap, 0.85);
      reasons.add('停产老旧主板');
    } else if (cpuRes != null &&
        (cpuRes.cpuTdp ?? 0) >= 120 &&
        (RegExp(r'^(?:H610|H510|H410|A520|A620)$').hasMatch(mbChip) ||
            (mbRes.vrmPhases != null && mbRes.vrmPhases! < 10))) {
      penalty += 0.10;
      cap = math.min(cap, 0.80);
      reasons.add('主板供电偏紧带高功耗处理器');
    }
  }

  // 3) 矿潮高危卡（RTX 3080/3070/3060Ti/3090、RX 580/590/5700 等）、RTX 20/30 系与停产老旧显卡
  final gpu = plan['gpu'];
  if (gpu != null) {
    final gpuRes = resolveHardware('显卡', gpu.model, lib, brand: gpu.brand);
    final gpuSpec = gpuRes.catalogSpec;
    final gpuYear = gpuRes.releaseYear ?? releaseYearOf(gpuSpec);
    final risk = assessGpuReliabilityRisk(gpu.model, releaseYear: gpuYear);
    if (gpuRes.isReview) {
      penalty += 0.25;
      cap = math.min(cap, 0.55);
      reasons.add('魔改/移动版显卡');
    } else if (risk.tier == GpuRiskTier.highMining) {
      penalty += risk.penalty;
      cap = math.min(cap, risk.stabilityCap);
      reasons.add('重度矿潮高危显卡（20/30 系或 580/590 等）');
    } else if (risk.tier == GpuRiskTier.miningRisk || isSalvageMarked(gpu, gpuSpec)) {
      penalty += math.max(risk.penalty, 0.12);
      cap = math.min(cap, math.min(risk.stabilityCap, 0.78));
      reasons.add('矿潮/二手翻新风险显卡');
    } else if (risk.tier == GpuRiskTier.legacy) {
      penalty += risk.penalty;
      cap = math.min(cap, risk.stabilityCap);
      reasons.add('停产老旧显卡');
    }

    // 高瞬时功耗显卡（>=250W，如 3080/3090/4080/5080/7900XTX）若电源额定功率偏紧，下调稳定性上限
    final gpuW = gpuRes.gpuWatts ?? 0;
    final psuW = psuRes?.psuRatedWatts;
    if (gpuW >= 250 && psuW != null && psuW < math.max(gpuW * 2.4, 750)) {
      penalty += 0.08;
      cap = math.min(cap, 0.82);
      reasons.add('高功耗显卡电源瞬时余量偏紧');
    }
  }

  // 4) 洋垃圾至强 / 魔改 CPU / 停产多年老处理器
  if (cpu != null) {
    final cpuSpec = cpuRes?.catalogSpec;
    final cpuYear = cpuRes?.releaseYear ?? releaseYearOf(cpuSpec);
    if (cpuRes != null && cpuRes.isReview) {
      penalty += 0.22;
      cap = math.min(cap, 0.58);
      reasons.add('魔改/工程样片处理器');
    } else if (isSalvageMarked(cpu, cpuSpec) ||
        RegExp(r'至强|XEON|QTJ|魔改', caseSensitive: false).hasMatch(cpu.model) ||
        (cpuYear != null && cpuYear <= 2017)) {
      penalty += 0.06;
      reasons.add('洋垃圾/老旧处理器');
    }
  }

  // 5) 二手清仓固态
  final hasSalvageSsd = plan.storages.any((st) {
    final stSpec = findSpec(st.category, st.model, lib);
    return isSalvageMarked(st, stSpec);
  });
  if (hasSalvageSsd) {
    penalty += 0.06;
    reasons.add('二手固态');
  }

  // 6) 服务器拆机 ECC / DDR3 老内存
  final ram = plan['ram'];
  if (ram != null) {
    final ramSpec = findSpec(ram.category, ram.model, lib);
    final ramUp = ram.model.toUpperCase();
    if (isSalvageMarked(ram, ramSpec) ||
        ramUp.contains('ECC') ||
        ramUp.contains('DDR3')) {
      penalty += 0.03;
      reasons.add('拆机/老代内存');
    }
  }

  // 7) 开放式裸机鞋盒架（防尘防静电与碰撞风险）
  final pcCase = plan['case'];
  if (pcCase != null && RegExp(r'裸机|鞋盒|开放式').hasMatch(pcCase.model)) {
    penalty += 0.06;
    reasons.add('开放式裸机架');
  }

  return (penalty: penalty, cap: cap, reasons: reasons);
}

String _fmt(double p) =>
    p == p.roundToDouble() ? p.toStringAsFixed(0) : p.toStringAsFixed(1);
