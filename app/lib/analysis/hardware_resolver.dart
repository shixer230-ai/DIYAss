import '../models/build_plan.dart';
import '../models/hardware_spec.dart';
import 'hardware_matcher.dart';
import 'value_index.dart';

/// 硬件解析来源分级：用于区分实测库内、本地属性推算、安全锚点估算与待确认项
enum ResolveOrigin {
  catalog,
  extracted,
  estimated,
  ambiguous,
  review,
  unresolved,
}

/// 歧义规格的一键轻确认选项（如 5060 Ti 的 8GB / 16GB，B760M 的 DDR4 / DDR5）
class DisambiguationOption {
  const DisambiguationOption({
    required this.label,
    required this.replacementModel,
    this.replacementBrand,
  });

  final String label;
  final String replacementModel;
  final String? replacementBrand;
}

/// 单件硬件的结构化解析结果（字段级可用，兼容未入库型号的属性推算与锚点估算）
class ResolvedHardware {
  const ResolvedHardware({
    required this.category,
    required this.rawModel,
    required this.origin,
    this.catalogSpec,
    this.anchorSpec,
    this.anchorNote,
    this.confirmPrompt,
    this.options = const [],
    this.isEstimated = false,
    this.needsConfirm = false,
    this.socket,
    this.chipset,
    this.formFactor,
    this.vrmPhases,
    this.isDualComboBoard = false,
    this.ddrGen,
    this.ramGb,
    this.ramSticks,
    this.ramMhz,
    this.isEcc = false,
    this.psuRatedWatts,
    this.psuWattsExplicit = false,
    this.psuPeakOnly = false,
    this.ssdCapacityGb,
    this.ssdProtocol,
    this.caseMaxBoard,
    this.vramGb,
    this.gpuTimeSpy,
    this.gpuFireStrike,
    this.gpuWatts,
    this.gpuRecommendedPsu,
    this.gpuBrand,
    this.gb6Single,
    this.r23Single,
    this.r23Multi,
    this.cpuzSingle,
    this.cpuzMulti,
    this.cpuTdp,
    this.hasIntegratedGpu,
    this.releaseYear,
  });

  final String category;
  final String rawModel;
  final ResolveOrigin origin;
  final HardwareSpec? catalogSpec;
  final HardwareSpec? anchorSpec;
  final String? anchorNote;
  final String? confirmPrompt;
  final List<DisambiguationOption> options;
  final bool isEstimated;
  final bool needsConfirm;

  // 平台与非算力属性
  final String? socket;
  final String? chipset;
  final String? formFactor;
  final int? vrmPhases;
  final bool isDualComboBoard;
  final String? ddrGen;
  final double? ramGb;
  final int? ramSticks;
  final int? ramMhz;
  final bool isEcc;
  final double? psuRatedWatts;
  final bool psuWattsExplicit;
  final bool psuPeakOnly;
  final double? ssdCapacityGb;
  final String? ssdProtocol;
  final String? caseMaxBoard;

  // GPU / CPU 算力与功耗属性
  final double? vramGb;
  final double? gpuTimeSpy;
  final double? gpuFireStrike;
  final double? gpuWatts;
  final double? gpuRecommendedPsu;
  final String? gpuBrand;
  final double? gb6Single;
  final double? r23Single;
  final double? r23Multi;
  final double? cpuzSingle;
  final double? cpuzMulti;
  final double? cpuTdp;
  final bool? hasIntegratedGpu;
  final int? releaseYear;

  bool get isCatalogExact => origin == ResolveOrigin.catalog;
  bool get isReview => origin == ResolveOrigin.review;
  bool get canScoreCpu =>
      gb6Single != null ||
      r23Single != null ||
      cpuzSingle != null ||
      r23Multi != null ||
      cpuzMulti != null;
  bool get canScoreGpu => gpuTimeSpy != null || gpuFireStrike != null;

  /// 供单行配件标题旁显示的极简状态标识，正常命中返回 null
  String? get badgeLabel {
    if (origin == ResolveOrigin.review) return '待核对';
    if (needsConfirm) return '待确认';
    if (isEstimated) return '估';
    return null;
  }
}

/// 整套方案的本地解析汇总，供配置单、雷达图与排行榜消费
class PlanResolutionSummary {
  const PlanResolutionSummary({
    required this.bySlot,
    required this.estimatedSlots,
    required this.confirmSlots,
    required this.reviewSlots,
  });

  final Map<String, ResolvedHardware> bySlot;
  final List<String> estimatedSlots;
  final List<String> confirmSlots;
  final List<String> reviewSlots;

  bool get hasEstimated => estimatedSlots.isNotEmpty;
  bool get hasNeedsConfirm => confirmSlots.isNotEmpty;
  bool get hasReview => reviewSlots.isNotEmpty;

  /// 是否允许参与公开性价比排行（任一核心算力件为估算或魔改待核对时排除）
  bool get eligibleForPublicRanking {
    final cpu = bySlot['cpu'];
    final gpu = bySlot['gpu'];
    if (cpu != null && (cpu.isEstimated || cpu.isReview)) return false;
    if (gpu != null && (gpu.isEstimated || gpu.isReview)) return false;
    return true;
  }
}

/// 从电商文本配置单提取出的结构化条目（含未入库主板/内存/电源/硬盘/机箱与标价）
class ParsedTextPart {
  const ParsedTextPart({
    required this.category,
    required this.brand,
    required this.model,
    this.price = 0,
    this.trackHint,
  });

  final String category;
  final String brand;
  final String model;
  final double price;
  final String? trackHint; // 'tray' | 'used' | 'salvage' | null
}

// ---------------------------------------------------------------------------
// 电商黑话缩写展开与高危/魔改硬件红线检测
// ---------------------------------------------------------------------------

final List<(RegExp, String)> _kCpuShorthands = [
  (RegExp(r'(?<![a-z0-9])149ks(?![a-z0-9])', caseSensitive: false), 'i9-14900KS'),
  (RegExp(r'(?<![a-z0-9])149kf(?![a-z0-9])', caseSensitive: false), 'i9-14900KF'),
  (RegExp(r'(?<![a-z0-9])149k(?![a-z0-9])', caseSensitive: false), 'i9-14900K'),
  (RegExp(r'(?<![a-z0-9])149f(?![a-z0-9])', caseSensitive: false), 'i9-14900F'),
  (RegExp(r'(?<![a-z0-9])147kf(?![a-z0-9])', caseSensitive: false), 'i7-14700KF'),
  (RegExp(r'(?<![a-z0-9])147k(?![a-z0-9])', caseSensitive: false), 'i7-14700K'),
  (RegExp(r'(?<![a-z0-9])147f(?![a-z0-9])', caseSensitive: false), 'i7-14700F'),
  (RegExp(r'(?<![a-z0-9])146kf(?![a-z0-9])', caseSensitive: false), 'i5-14600KF'),
  (RegExp(r'(?<![a-z0-9])146k(?![a-z0-9])', caseSensitive: false), 'i5-14600K'),
  (RegExp(r'(?<![a-z0-9])144f(?![a-z0-9])', caseSensitive: false), 'i5-14400F'),
  (RegExp(r'(?<![a-z0-9])141f(?![a-z0-9])', caseSensitive: false), 'i3-14100F'),
  (RegExp(r'(?<![a-z0-9])139kf(?![a-z0-9])', caseSensitive: false), 'i9-13900KF'),
  (RegExp(r'(?<![a-z0-9])139k(?![a-z0-9])', caseSensitive: false), 'i9-13900K'),
  (RegExp(r'(?<![a-z0-9])139f(?![a-z0-9])', caseSensitive: false), 'i9-13900F'),
  (RegExp(r'(?<![a-z0-9])137kf(?![a-z0-9])', caseSensitive: false), 'i7-13700KF'),
  (RegExp(r'(?<![a-z0-9])137k(?![a-z0-9])', caseSensitive: false), 'i7-13700K'),
  (RegExp(r'(?<![a-z0-9])137f(?![a-z0-9])', caseSensitive: false), 'i7-13700F'),
  (RegExp(r'(?<![a-z0-9])136kf(?![a-z0-9])', caseSensitive: false), 'i5-13600KF'),
  (RegExp(r'(?<![a-z0-9])136k(?![a-z0-9])', caseSensitive: false), 'i5-13600K'),
  (RegExp(r'(?<![a-z0-9])134f(?![a-z0-9])', caseSensitive: false), 'i5-13400F'),
  (RegExp(r'(?<![a-z0-9])131f(?![a-z0-9])', caseSensitive: false), 'i3-13100F'),
  (RegExp(r'(?<![a-z0-9])129kf(?![a-z0-9])', caseSensitive: false), 'i9-12900KF'),
  (RegExp(r'(?<![a-z0-9])129k(?![a-z0-9])', caseSensitive: false), 'i9-12900K'),
  (RegExp(r'(?<![a-z0-9])127kf(?![a-z0-9])', caseSensitive: false), 'i7-12700KF'),
  (RegExp(r'(?<![a-z0-9])127k(?![a-z0-9])', caseSensitive: false), 'i7-12700K'),
  (RegExp(r'(?<![a-z0-9])127f(?![a-z0-9])', caseSensitive: false), 'i7-12700F'),
  (RegExp(r'(?<![a-z0-9])126kf(?![a-z0-9])', caseSensitive: false), 'i5-12600KF'),
  (RegExp(r'(?<![a-z0-9])126k(?![a-z0-9])', caseSensitive: false), 'i5-12600K'),
  (RegExp(r'(?<![a-z0-9])124f(?![a-z0-9])', caseSensitive: false), 'i5-12400F'),
  (RegExp(r'(?<![a-z0-9])121f(?![a-z0-9])', caseSensitive: false), 'i3-12100F'),
  (RegExp(r'(?<![a-z0-9])995x3d(?:2|v2)(?![a-z0-9])', caseSensitive: false), '锐龙 9 9950X3D2'),
  (RegExp(r'(?<![a-z0-9])995x3d(?![a-z0-9])', caseSensitive: false), '锐龙 9 9950X3D'),
  (RegExp(r'(?<![a-z0-9])995x(?![a-z0-9])', caseSensitive: false), '锐龙 9 9950X'),
  (RegExp(r'(?<![a-z0-9])99x3d(?![a-z0-9])', caseSensitive: false), '锐龙 9 9900X3D'),
  (RegExp(r'(?<![a-z0-9])99x(?![a-z0-9])', caseSensitive: false), '锐龙 9 9900X'),
  (RegExp(r'(?<![a-z0-9])985x3d(?![a-z0-9])', caseSensitive: false), '锐龙 7 9850X3D'),
  (RegExp(r'(?<![a-z0-9])98x3d(?![a-z0-9])', caseSensitive: false), '锐龙 7 9800X3D'),
  (RegExp(r'(?<![a-z0-9])97x(?![a-z0-9])', caseSensitive: false), '锐龙 7 9700X'),
  (RegExp(r'(?<![a-z0-9])97f(?![a-z0-9])', caseSensitive: false), '锐龙 7 9700F'),
  (RegExp(r'(?<![a-z0-9])96x(?![a-z0-9])', caseSensitive: false), '锐龙 5 9600X'),
  (RegExp(r'(?<![a-z0-9])95f(?![a-z0-9])', caseSensitive: false), '锐龙 5 9500F'),
  (RegExp(r'(?<![a-z0-9])795x3d(?![a-z0-9])', caseSensitive: false), '锐龙 9 7950X3D'),
  (RegExp(r'(?<![a-z0-9])78x3d(?![a-z0-9])', caseSensitive: false), '锐龙 7 7800X3D'),
  (RegExp(r'(?<![a-z0-9])77x(?![a-z0-9])', caseSensitive: false), '锐龙 7 7700X'),
  (RegExp(r'(?<![a-z0-9])76x(?![a-z0-9])', caseSensitive: false), '锐龙 5 7600X'),
  (RegExp(r'(?<![a-z0-9])75f(?![a-z0-9])', caseSensitive: false), '锐龙 5 7500F'),
  (RegExp(r'(?<![a-z0-9])74f(?![a-z0-9])', caseSensitive: false), '锐龙 5 7400F'),
  (RegExp(r'(?<![a-z0-9])58x3d(?![a-z0-9])', caseSensitive: false), '锐龙 7 5800X3D'),
  (RegExp(r'(?<![a-z0-9])57x3d(?![a-z0-9])', caseSensitive: false), '锐龙 7 5700X3D'),
  (RegExp(r'(?<![a-z0-9])57x(?![a-z0-9])', caseSensitive: false), '锐龙 7 5700X'),
  (RegExp(r'(?<![a-z0-9])56x(?![a-z0-9])', caseSensitive: false), '锐龙 5 5600X'),
  (RegExp(r'(?<![a-z0-9])56g(?![a-z0-9])', caseSensitive: false), '锐龙 5 5600G'),
  (RegExp(r'(?<![a-z0-9])u([579])\s*(\d{3}(?:kf?|f)?(?:\s*plus)?)(?![a-z0-9])', caseSensitive: false), 'Ultra \$1 \$2'),
];

final List<(RegExp, String)> _kGpuShorthands = [
  (RegExp(r'(?<![a-z0-9])(?:rtx\s*)?4070\s*ti\s*s(?:uper)?(?![a-z0-9])', caseSensitive: false), 'RTX 4070 Ti Super'),
  (RegExp(r'(?<![a-z0-9])(?:rtx\s*)?4080\s*s(?![a-z0-9])', caseSensitive: false), 'RTX 4080 Super'),
  (RegExp(r'(?<![a-z0-9])(?:rtx\s*)?4070\s*s(?![a-z0-9])', caseSensitive: false), 'RTX 4070 Super'),
  (RegExp(r'(?<![a-z0-9])(?:rtx\s*)?2080\s*s(?![a-z0-9])', caseSensitive: false), 'RTX 2080 Super'),
  (RegExp(r'(?<![a-z0-9])(?:rtx\s*)?2070\s*s(?![a-z0-9])', caseSensitive: false), 'RTX 2070 Super'),
  (RegExp(r'(?<![a-z0-9])(?:rtx\s*)?2060\s*s(?![a-z0-9])', caseSensitive: false), 'RTX 2060 Super'),
  (RegExp(r'(?<![a-z0-9])(?:gtx\s*)?1660\s*s(?![a-z0-9])', caseSensitive: false), 'GTX 1660 Super'),
  (RegExp(r'(?<![a-z0-9])(?:gtx\s*)?1650\s*s(?![a-z0-9])', caseSensitive: false), 'GTX 1650 Super'),
  (RegExp(r'(?<![a-z0-9])(?:rtx\s*)?5090\s*d\s*v2(?![a-z0-9])', caseSensitive: false), 'RTX 5090 D V2'),
  (RegExp(r'(?<![a-z0-9])(?:rtx\s*)?5090\s*d(?![a-z0-9])', caseSensitive: false), 'RTX 5090 D'),
  (RegExp(r'(?<![a-z0-9])(?:rtx\s*)?4090\s*d(?![a-z0-9])', caseSensitive: false), 'RTX 4090 D'),
  (RegExp(r'(?<![a-z0-9])(?:rtx\s*)?(5070|5060|4070|4060|3090|3080|3070|3060)\s*ti(?![a-z0-9])', caseSensitive: false), 'RTX \$1 Ti'),
  (RegExp(r'(?<![a-z0-9])(?:rx\s*)?(9070|9060|7900|7800|7700|7600|6950|6900|6800|6750|6700|6650|6600|6500|5700|5600|5500)\s*(xtx|xt|gre)(?![a-z0-9])', caseSensitive: false), 'RX \$1 \$2'),
];

final RegExp _kBareRtxNumRe = RegExp(
  r'(?<![a-z0-9])(5090|5080|5070|5060|5050|4090|4080|4070|4060|3090|3080|3070|3060|3050|2080|2070|2060)(?![a-z0-9])',
  caseSensitive: false,
);
final RegExp _kBareGtxNumRe = RegExp(
  r'(?<![a-z0-9])(1660|1650|1630|1080|1070|1060|1050)(?![a-z0-9])',
  caseSensitive: false,
);
final RegExp _kBareRxNumRe = RegExp(
  r'(?<![a-z0-9])(9070|7600|6800|6700|6600|6400|5700|590|580|570|560)(?![a-z0-9])',
  caseSensitive: false,
);

/// 显卡矿潮/翻新/老化风险分级（统一驱动雷达图稳定性封顶与配置单高亮提醒）
enum GpuRiskTier {
  none,
  legacy,
  miningRisk,
  highMining,
}

class GpuRiskAssessment {
  const GpuRiskAssessment({
    required this.tier,
    this.badge,
    this.warning,
    this.penalty = 0,
    this.stabilityCap = 1.0,
  });

  final GpuRiskTier tier;
  final String? badge;
  final String? warning;
  final double penalty;
  final double stabilityCap;

  bool get isRisky => tier != GpuRiskTier.none;
}

final RegExp _kHighMiningGpuRe = RegExp(
  r'(?:'
  r'RX\s*(?:470|480|570|580|590|VEGA\s*56|VEGA\s*64|5700)|'
  r'RTX\s*(?:3060\s*TI|3070|3080|3090)|'
  r'P10[246]\b|CMP\s*\d+|矿卡|魔改|笔记本|移动版|LAPTOP\b|MOBILE\b|'
  r'(?:RTX|GTX|RX)\s*\d{3,4}\s*M(?![A-Z])'
  r')',
  caseSensitive: false,
);

final RegExp _kMiningEraGpuRe = RegExp(
  r'(?:'
  r'RTX\s*(?:2060|2070|2080|3050|3060)|'
  r'GTX\s*(?:1060|1070|1080|1660)|'
  r'RX\s*(?:5500|5600|6600|6700|6800|6900)'
  r')',
  caseSensitive: false,
);

/// 评估显卡矿潮/翻新/停产老化风险：重点标记 RTX 20/30 系、RX 580/590/5700 等高危矿卡
GpuRiskAssessment assessGpuReliabilityRisk(
  String rawModel, {
  int? releaseYear,
}) {
  final s = rawModel.trim();
  if (s.isEmpty) return const GpuRiskAssessment(tier: GpuRiskTier.none);
  final expanded = expandEcommerceShorthand('显卡', s);
  if (_kHighMiningGpuRe.hasMatch(s) || _kHighMiningGpuRe.hasMatch(expanded)) {
    return const GpuRiskAssessment(
      tier: GpuRiskTier.highMining,
      badge: '矿潮高危',
      warning: '重度矿潮主力型号，市面多为二手锻炼或翻新卡，留意显存温度与质保',
      penalty: 0.16,
      stabilityCap: 0.68,
    );
  }
  if (_kMiningEraGpuRe.hasMatch(s) || _kMiningEraGpuRe.hasMatch(expanded)) {
    return const GpuRiskAssessment(
      tier: GpuRiskTier.miningRisk,
      badge: '矿潮风险',
      warning: '处于矿潮停产期，二手与翻新比例较高，购买需核实成色与售后',
      penalty: 0.12,
      stabilityCap: 0.78,
    );
  }
  if (releaseYear != null && releaseYear <= 2019) {
    return const GpuRiskAssessment(
      tier: GpuRiskTier.legacy,
      badge: '老旧停产',
      warning: '停产多年的老旧显卡，存在电容老化与无官方质保风险',
      penalty: 0.10,
      stabilityCap: 0.84,
    );
  }
  return const GpuRiskAssessment(tier: GpuRiskTier.none);
}

final RegExp _kNonGpuContextRe = RegExp(
  r'(?:锐龙|ryzen|酷睿|core|至强|xeon|ultra\s*[579]|i[3579][-\s]*\d{4}|r[3579]\s*\d{4}|'
  r'ddr[345]|mhz|cl\d{2}|主板|芯片组|内存|固态|硬盘|ssd|nvme|电源|金牌|铜牌|全模组|机箱|散热|'
  r'[¥￥]\s*\d|\d\s*(?:元|块))',
  caseSensitive: false,
);

/// 展开电商常见简称（如 146kf -> i5-14600KF、75f -> 锐龙 5 7500F、4070s -> RTX 4070 Super）
String expandEcommerceShorthand(String category, String rawModel) {
  var s = rawModel.trim();
  if (s.isEmpty) return s;

  if (category == 'CPU') {
    for (final (re, rep) in _kCpuShorthands) {
      if (rep.contains(r'$1')) {
        s = s.replaceAllMapped(re, (m) {
          var out = rep;
          for (var i = 1; i <= m.groupCount; i++) {
            out = out.replaceAll('\$$i', m.group(i) ?? '');
          }
          return out;
        });
      } else {
        s = s.replaceAll(re, rep);
      }
    }
    return s;
  }

  if (category == '显卡') {
    if (isRiskyOrMobileHardware(category, s)) return s;
    for (final (re, rep) in _kGpuShorthands) {
      if (rep.contains(r'$1')) {
        s = s.replaceAllMapped(re, (m) {
          var out = rep;
          for (var i = 1; i <= m.groupCount; i++) {
            out = out.replaceAll('\$$i', m.group(i) ?? '');
          }
          return out;
        });
      } else {
        s = s.replaceAll(re, rep);
      }
    }
    final hasSeriesPrefix = RegExp(
      r'\b(?:rtx|gtx|gt|rx|arc|radeon|geforce)\b',
      caseSensitive: false,
    ).hasMatch(s);
    // 仅在确认不含 CPU/内存/价格等非显卡语境时，才对裸数字型号补全显卡前缀，防止把 7600/6400/580元 劫持成显卡
    if (!hasSeriesPrefix && !_kNonGpuContextRe.hasMatch(s)) {
      if (_kBareRtxNumRe.hasMatch(s)) {
        s = s.replaceFirstMapped(_kBareRtxNumRe, (m) => 'RTX ${m.group(1)}');
      } else if (_kBareGtxNumRe.hasMatch(s)) {
        s = s.replaceFirstMapped(_kBareGtxNumRe, (m) => 'GTX ${m.group(1)}');
      } else if (_kBareRxNumRe.hasMatch(s)) {
        s = s.replaceFirstMapped(_kBareRxNumRe, (m) => 'RX ${m.group(1)}');
      }
    }
    return s;
  }

  return s;
}

final RegExp _kGpuRiskyRe = RegExp(
  r'(?:魔改|笔记本|移动版|矿卡改|mxm|p10[246]\b|cmp\s*\d+|(?<![a-z0-9])(?:rtx|gtx|rx|arc)?\s*\d{3,4}\s*(?:ti|super|xt)?\s*(?:m(?![a-z])|mobile\b|laptop\b))',
  caseSensitive: false,
);
final RegExp _kCpuRiskyRe = RegExp(
  r'(?:魔改|modt|qtj\d|ql[0-9a-z]{2}|工程样片|es\s*版|qs\s*版|es\s*不显|笔记本|移动版|laptop\b|mobile\b|'
  r'(?<![a-z0-9])i[3579][-\s]*\d{4,5}(?:hx|hk|hs|h|u|p)(?![a-z0-9])|'
  r'(?:锐龙|ryzen|r[3579])\s*\d{4}(?:hx|hs|h|u)(?![a-z0-9]))',
  caseSensitive: false,
);
final RegExp _kMbRiskyRe = RegExp(
  r'(?:魔改板|modt|板载\s*i[3579]|hm[4567]\d0|尔英)',
  caseSensitive: false,
);

/// 识别严禁自动套用桌面跑分的魔改/移动版/工程样片/矿卡改件
bool isRiskyOrMobileHardware(String category, String rawModel) {
  final s = rawModel.trim();
  if (s.isEmpty) return false;
  switch (category) {
    case '显卡':
      return _kGpuRiskyRe.hasMatch(s);
    case 'CPU':
      return _kCpuRiskyRe.hasMatch(s);
    case '主板':
      return _kMbRiskyRe.hasMatch(s);
    default:
      return false;
  }
}

// ---------------------------------------------------------------------------
// 主板芯片组、内存、电源、硬盘、机箱与 CPU 插槽 0-Token 结构化属性解析
// ---------------------------------------------------------------------------

class _ChipsetPolicy {
  const _ChipsetPolicy({
    required this.socket,
    this.fixedDdr,
    this.supportsDualDdr = false,
    this.releaseYear,
  });

  final String socket;
  final String? fixedDdr; // AM5 -> DDR5, AM4 -> DDR4; LGA1700 为 null 且 supportsDualDdr=true
  final bool supportsDualDdr;
  final int? releaseYear;
}

const Map<String, _ChipsetPolicy> _kChipsetPolicies = {
  // Intel LGA1851（仅 DDR5）
  'Z890': _ChipsetPolicy(socket: 'LGA1851', fixedDdr: 'DDR5', releaseYear: 2024),
  'B860': _ChipsetPolicy(socket: 'LGA1851', fixedDdr: 'DDR5', releaseYear: 2025),
  'H810': _ChipsetPolicy(socket: 'LGA1851', fixedDdr: 'DDR5', releaseYear: 2025),
  'W880': _ChipsetPolicy(socket: 'LGA1851', fixedDdr: 'DDR5', releaseYear: 2025),
  // Intel LGA1700（D4 / D5 双版并存，未标明时不从内存反推）
  'Z790': _ChipsetPolicy(socket: 'LGA1700', supportsDualDdr: true, releaseYear: 2022),
  'B760': _ChipsetPolicy(socket: 'LGA1700', supportsDualDdr: true, releaseYear: 2023),
  'H770': _ChipsetPolicy(socket: 'LGA1700', supportsDualDdr: true, releaseYear: 2023),
  'Z690': _ChipsetPolicy(socket: 'LGA1700', supportsDualDdr: true, releaseYear: 2021),
  'B660': _ChipsetPolicy(socket: 'LGA1700', supportsDualDdr: true, releaseYear: 2022),
  'H670': _ChipsetPolicy(socket: 'LGA1700', supportsDualDdr: true, releaseYear: 2022),
  'H610': _ChipsetPolicy(socket: 'LGA1700', supportsDualDdr: true, releaseYear: 2022),
  // Intel LGA1200（DDR4）
  'Z590': _ChipsetPolicy(socket: 'LGA1200', fixedDdr: 'DDR4', releaseYear: 2021),
  'B560': _ChipsetPolicy(socket: 'LGA1200', fixedDdr: 'DDR4', releaseYear: 2021),
  'H570': _ChipsetPolicy(socket: 'LGA1200', fixedDdr: 'DDR4', releaseYear: 2021),
  'H510': _ChipsetPolicy(socket: 'LGA1200', fixedDdr: 'DDR4', releaseYear: 2021),
  'Z490': _ChipsetPolicy(socket: 'LGA1200', fixedDdr: 'DDR4', releaseYear: 2020),
  'B460': _ChipsetPolicy(socket: 'LGA1200', fixedDdr: 'DDR4', releaseYear: 2020),
  'H470': _ChipsetPolicy(socket: 'LGA1200', fixedDdr: 'DDR4', releaseYear: 2020),
  'H410': _ChipsetPolicy(socket: 'LGA1200', fixedDdr: 'DDR4', releaseYear: 2020),
  // Intel LGA1151（DDR4 为主）
  'Z390': _ChipsetPolicy(socket: 'LGA1151', fixedDdr: 'DDR4', releaseYear: 2018),
  'Z370': _ChipsetPolicy(socket: 'LGA1151', fixedDdr: 'DDR4', releaseYear: 2017),
  'B365': _ChipsetPolicy(socket: 'LGA1151', fixedDdr: 'DDR4', releaseYear: 2019),
  'B360': _ChipsetPolicy(socket: 'LGA1151', fixedDdr: 'DDR4', releaseYear: 2018),
  'H370': _ChipsetPolicy(socket: 'LGA1151', fixedDdr: 'DDR4', releaseYear: 2018),
  'H310': _ChipsetPolicy(socket: 'LGA1151', fixedDdr: 'DDR4', releaseYear: 2018),
  'Z270': _ChipsetPolicy(socket: 'LGA1151', fixedDdr: 'DDR4', releaseYear: 2017),
  'B250': _ChipsetPolicy(socket: 'LGA1151', fixedDdr: 'DDR4', releaseYear: 2017),
  'H270': _ChipsetPolicy(socket: 'LGA1151', fixedDdr: 'DDR4', releaseYear: 2017),
  'Z170': _ChipsetPolicy(socket: 'LGA1151', fixedDdr: 'DDR4', releaseYear: 2015),
  'B150': _ChipsetPolicy(socket: 'LGA1151', fixedDdr: 'DDR4', releaseYear: 2015),
  'H170': _ChipsetPolicy(socket: 'LGA1151', fixedDdr: 'DDR4', releaseYear: 2015),
  'H110': _ChipsetPolicy(socket: 'LGA1151', fixedDdr: 'DDR4', releaseYear: 2015),
  // Intel 老平台
  'Z97': _ChipsetPolicy(socket: 'LGA1150', fixedDdr: 'DDR3', releaseYear: 2014),
  'H97': _ChipsetPolicy(socket: 'LGA1150', fixedDdr: 'DDR3', releaseYear: 2014),
  'B85': _ChipsetPolicy(socket: 'LGA1150', fixedDdr: 'DDR3', releaseYear: 2013),
  'Z87': _ChipsetPolicy(socket: 'LGA1150', fixedDdr: 'DDR3', releaseYear: 2013),
  'H87': _ChipsetPolicy(socket: 'LGA1150', fixedDdr: 'DDR3', releaseYear: 2013),
  'H81': _ChipsetPolicy(socket: 'LGA1150', fixedDdr: 'DDR3', releaseYear: 2013),
  'Z77': _ChipsetPolicy(socket: 'LGA1155', fixedDdr: 'DDR3', releaseYear: 2012),
  'B75': _ChipsetPolicy(socket: 'LGA1155', fixedDdr: 'DDR3', releaseYear: 2012),
  'H77': _ChipsetPolicy(socket: 'LGA1155', fixedDdr: 'DDR3', releaseYear: 2012),
  'H61': _ChipsetPolicy(socket: 'LGA1155', fixedDdr: 'DDR3', releaseYear: 2011),
  'Z68': _ChipsetPolicy(socket: 'LGA1155', fixedDdr: 'DDR3', releaseYear: 2011),
  'P67': _ChipsetPolicy(socket: 'LGA1155', fixedDdr: 'DDR3', releaseYear: 2011),
  'X99': _ChipsetPolicy(socket: 'LGA2011-3', fixedDdr: 'DDR4', releaseYear: 2014),
  'X79': _ChipsetPolicy(socket: 'LGA2011', fixedDdr: 'DDR3', releaseYear: 2011),
  // AMD AM5（仅 DDR5）
  'X870E': _ChipsetPolicy(socket: 'AM5', fixedDdr: 'DDR5', releaseYear: 2024),
  'X870': _ChipsetPolicy(socket: 'AM5', fixedDdr: 'DDR5', releaseYear: 2024),
  'B850': _ChipsetPolicy(socket: 'AM5', fixedDdr: 'DDR5', releaseYear: 2025),
  'B840': _ChipsetPolicy(socket: 'AM5', fixedDdr: 'DDR5', releaseYear: 2025),
  'X670E': _ChipsetPolicy(socket: 'AM5', fixedDdr: 'DDR5', releaseYear: 2022),
  'X670': _ChipsetPolicy(socket: 'AM5', fixedDdr: 'DDR5', releaseYear: 2022),
  'B650E': _ChipsetPolicy(socket: 'AM5', fixedDdr: 'DDR5', releaseYear: 2022),
  'B650': _ChipsetPolicy(socket: 'AM5', fixedDdr: 'DDR5', releaseYear: 2022),
  'A620': _ChipsetPolicy(socket: 'AM5', fixedDdr: 'DDR5', releaseYear: 2023),
  // AMD AM4（仅 DDR4）
  'X570': _ChipsetPolicy(socket: 'AM4', fixedDdr: 'DDR4', releaseYear: 2019),
  'B550': _ChipsetPolicy(socket: 'AM4', fixedDdr: 'DDR4', releaseYear: 2020),
  'A520': _ChipsetPolicy(socket: 'AM4', fixedDdr: 'DDR4', releaseYear: 2020),
  'X470': _ChipsetPolicy(socket: 'AM4', fixedDdr: 'DDR4', releaseYear: 2018),
  'B450': _ChipsetPolicy(socket: 'AM4', fixedDdr: 'DDR4', releaseYear: 2018),
  'X370': _ChipsetPolicy(socket: 'AM4', fixedDdr: 'DDR4', releaseYear: 2017),
  'B350': _ChipsetPolicy(socket: 'AM4', fixedDdr: 'DDR4', releaseYear: 2017),
  'A320': _ChipsetPolicy(socket: 'AM4', fixedDdr: 'DDR4', releaseYear: 2017),
  // AMD AM3+（仅 DDR3）
  '990FX': _ChipsetPolicy(socket: 'AM3+', fixedDdr: 'DDR3', releaseYear: 2011),
  '970': _ChipsetPolicy(socket: 'AM3+', fixedDdr: 'DDR3', releaseYear: 2011),
  '760G': _ChipsetPolicy(socket: 'AM3+', fixedDdr: 'DDR3', releaseYear: 2009),
};

final RegExp _kChipsetRe = RegExp(
  r'(?<![a-z0-9])(X870E|X870|X670E|X670|B650E|B850|B840|B650|A620|'
  r'X570|B550|A520|X470|B450|X370|B350|A320|990FX|'
  r'Z890|B860|H810|W880|Z790|B760|H770|Z690|B660|H670|H610|'
  r'Z590|B560|H570|H510|Z490|B460|H470|H410|'
  r'Z390|Z370|B365|B360|H370|H310|Z270|B250|H270|Z170|B150|H170|H110|'
  r'Z97|H97|B85|Z87|H87|H81|Z77|B75|H77|H61|Z68|P67|X99|X79)(?:M|I|A|S)?(?![a-z0-9])',
  caseSensitive: false,
);

/// 从文本提取主板芯片组、板型、DDR 代别与供电相数（不依赖 44 款主板目录）
({
  String? chipset,
  String? socket,
  String? ddrGen,
  bool ddrAmbiguous,
  bool isDualCombo,
  String? formFactor,
  int? vrmPhases,
  int? releaseYear,
}) parseMotherboardAttributes(String rawModel) {
  final s = rawModel.trim();
  final up = s.toUpperCase();
  final chipMatch = _kChipsetRe.firstMatch(up);
  final chipset = chipMatch?.group(1);
  final policy = chipset == null ? null : _kChipsetPolicies[chipset];

  final hasD5 = RegExp(r'(?<![A-Z0-9])(?:DDR5|D5)(?![A-Z0-9])').hasMatch(up);
  final hasD4 = RegExp(r'(?<![A-Z0-9])(?:DDR4|D4)(?![A-Z0-9])').hasMatch(up);
  final hasD3 = RegExp(r'(?<![A-Z0-9])(?:DDR3|D3)(?![A-Z0-9])').hasMatch(up);
  final isDualCombo =
      (hasD4 && hasD5) || (up.contains('COMBO') && (hasD4 || hasD5));

  String? ddrGen;
  var ddrAmbiguous = false;
  if (isDualCombo) {
    ddrGen = null;
    ddrAmbiguous = true;
  } else if (hasD5) {
    ddrGen = 'DDR5';
  } else if (hasD4) {
    ddrGen = 'DDR4';
  } else if (hasD3) {
    ddrGen = 'DDR3';
  } else if (policy?.fixedDdr != null) {
    ddrGen = policy!.fixedDdr;
  } else if (policy != null && policy.supportsDualDdr) {
    ddrAmbiguous = true;
  }

  String? formFactor;
  if (RegExp(r'(?<![A-Z0-9])(?:MINI[-\s]*ITX|ITX)(?![A-Z0-9])').hasMatch(up)) {
    formFactor = 'ITX';
  } else if (RegExp(r'(?<![A-Z0-9])E[-\s]*ATX(?![A-Z0-9])').hasMatch(up)) {
    formFactor = 'E-ATX';
  } else if (RegExp(r'(?<![A-Z0-9])M[-\s]*ATX(?![A-Z0-9])').hasMatch(up) ||
      (chipMatch != null && chipMatch.group(0)!.endsWith('M'))) {
    formFactor = 'M-ATX';
  } else if (RegExp(r'(?<![A-Z0-9])ATX(?![A-Z0-9])').hasMatch(up)) {
    formFactor = 'ATX';
  }

  int? vrmPhases;
  final vrmMatch = RegExp(r'(\d{1,2})\s*\+\s*(\d{1,2})\s*(?:\+\s*\d+\s*)?相').firstMatch(s);
  if (vrmMatch != null) {
    final p1 = int.tryParse(vrmMatch.group(1)!) ?? 0;
    final p2 = int.tryParse(vrmMatch.group(2)!) ?? 0;
    if (p1 >= 3 && p1 + p2 <= 32) vrmPhases = p1 + p2;
  } else {
    final singleVrm = RegExp(r'(?<![0-9])(\d{1,2})\s*相供电').firstMatch(s);
    if (singleVrm != null) {
      final p = int.tryParse(singleVrm.group(1)!) ?? 0;
      if (p >= 4 && p <= 32) vrmPhases = p;
    }
  }

  return (
    chipset: chipset,
    socket: policy?.socket,
    ddrGen: ddrGen,
    ddrAmbiguous: ddrAmbiguous,
    isDualCombo: isDualCombo,
    formFactor: formFactor,
    vrmPhases: vrmPhases,
    releaseYear: policy?.releaseYear,
  );
}

/// 从内存型号解析 DDR 代别、总容量（防 32G(16G×2) 重复乘算）、根数、频率与 ECC
({
  String? ddrGen,
  double? totalGb,
  int? sticks,
  int? mhz,
  bool isEcc,
}) parseRamAttributes(String rawModel) {
  final s = rawModel.trim();
  final up = s.toUpperCase();
  if (s.isEmpty) {
    return (ddrGen: null, totalGb: null, sticks: null, mhz: null, isEcc: false);
  }

  String? ddrGen;
  final ddrMatch = RegExp(r'(?<![A-Z0-9])(?:DDR|D)([345])(?![A-Z0-9])').firstMatch(up);
  if (ddrMatch != null) {
    ddrGen = 'DDR${ddrMatch.group(1)}';
  }

  // 解析总容量：优先括号外总容量，其次套条 16G×2 / 16G+16G，最后任意容量
  double? totalGb;
  int? sticks;
  final outside = s.replaceAll(RegExp(r'[（(][^）)]*[）)]'), ' ');

  final plusKit = RegExp(
    r'(?<![0-9])(\d{1,3})\s*(?:GB|G)\s*\+\s*(\d{1,3})\s*(?:GB|G)(?![A-Za-z0-9])',
    caseSensitive: false,
  ).firstMatch(s);
  if (plusKit != null) {
    final a = double.tryParse(plusKit.group(1)!);
    final b = double.tryParse(plusKit.group(2)!);
    if (a != null && b != null && a + b >= 4 && a + b <= 512) {
      totalGb = a + b;
      sticks = 2;
    }
  }

  final kitRe = RegExp(
    r'(\d{1,3})\s*(?:GB|G)\s*[×xX*]\s*(\d)',
    caseSensitive: false,
  );
  final kitOut = kitRe.firstMatch(outside);
  if (totalGb == null && kitOut != null) {
    final per = double.tryParse(kitOut.group(1)!);
    final cnt = int.tryParse(kitOut.group(2)!);
    if (per != null && cnt != null && per * cnt >= 4 && per * cnt <= 512) {
      totalGb = per * cnt;
      sticks = cnt;
    }
  }

  final gbRe = RegExp(
    r'(?<![0-9])(\d{1,3})\s*(?:GB|G)(?![A-Za-z0-9])',
    caseSensitive: false,
  );
  if (totalGb == null) {
    final outGb = gbRe.firstMatch(outside);
    if (outGb != null) {
      final gb = double.tryParse(outGb.group(1)!);
      if (gb != null && gb >= 4 && gb <= 512) {
        totalGb = gb;
      }
    }
  }

  final kitAny = kitRe.firstMatch(s);
  if (kitAny != null) {
    final per = double.tryParse(kitAny.group(1)!);
    final cnt = int.tryParse(kitAny.group(2)!);
    if (cnt != null && cnt >= 1 && cnt <= 8) sticks ??= cnt;
    if (totalGb == null && per != null && cnt != null && per * cnt >= 4 && per * cnt <= 512) {
      totalGb = per * cnt;
    }
  }

  if (totalGb == null) {
    final anyGb = gbRe.firstMatch(s);
    if (anyGb != null) {
      final gb = double.tryParse(anyGb.group(1)!);
      if (gb != null && gb >= 4 && gb <= 512) totalGb = gb;
    }
  }

  int? mhz;
  final mhzMatch = RegExp(
    r'(?:DDR[345][-\s]*|(?<![0-9]))(1333|1600|1866|2133|2400|2666|2933|3000|3200|3600|4000|4400|4800|5200|5600|6000|6200|6400|6600|6800|7000|7200|7600|8000|8200|8400)(?:\s*MHz)?(?![0-9])',
    caseSensitive: false,
  ).firstMatch(up);
  if (mhzMatch != null) {
    mhz = int.tryParse(mhzMatch.group(1)!);
    // 频率在无明确 DDR 标记时可安全反推代别（>=4800 必为 DDR5）
    if (ddrGen == null && mhz != null) {
      if (mhz >= 4800) {
        ddrGen = 'DDR5';
      } else if (mhz >= 2133 && mhz <= 4400) {
        ddrGen = 'DDR4';
      } else if (mhz <= 1866) {
        ddrGen = 'DDR3';
      }
    }
  }

  final isEcc = RegExp(r'(?<![A-Z])(?:ECC|REG|RECC)(?![A-Z])').hasMatch(up);
  return (
    ddrGen: ddrGen,
    totalGb: totalGb,
    sticks: sticks,
    mhz: mhz,
    isEcc: isEcc,
  );
}

/// 从电源型号解析额定功率：严格区分显式额定功率、峰值虚标与型号编码推算
({
  double? ratedWatts,
  bool isExplicit,
  bool peakOnly,
}) parsePsuAttributes(String rawModel) {
  final s = rawModel.trim();
  if (s.isEmpty) {
    return (ratedWatts: null, isExplicit: false, peakOnly: false);
  }

  // 先检测显式「额定 XXXW」
  final explicitRated = RegExp(
    r'额定\s*(\d{3,4})\s*W?(?![A-Za-z0-9])',
    caseSensitive: false,
  ).firstMatch(s);
  if (explicitRated != null) {
    final w = double.tryParse(explicitRated.group(1)!);
    if (w != null && w >= 200 && w <= 2500) {
      return (ratedWatts: w, isExplicit: true, peakOnly: false);
    }
  }

  // 检测「峰值/最大 XXXW」并剔除，防止虚标电源被当成额定瓦数
  final peakRe = RegExp(
    r'(?:峰值|最大(?:功率)?|最高(?:功率)?)\s*(\d{3,4})\s*W?',
    caseSensitive: false,
  );
  final hasPeak = peakRe.hasMatch(s);
  final strippedPeak = hasPeak ? s.replaceAll(peakRe, ' ') : s;

  final explicitW = RegExp(
    r'(?<![0-9])(\d{3,4})\s*W(?![A-Za-z0-9])',
    caseSensitive: false,
  ).firstMatch(strippedPeak);
  if (explicitW != null) {
    final w = double.tryParse(explicitW.group(1)!);
    if (w != null && w >= 200 && w <= 2500) {
      return (ratedWatts: w, isExplicit: true, peakOnly: false);
    }
  }

  if (hasPeak) {
    return (ratedWatts: null, isExplicit: false, peakOnly: true);
  }

  // 型号编码推算（如 GX-750 / RM850x / A750GL / 玄武 550K）标注为非显式推算
  for (final m in RegExp(r'(?<![0-9])(\d{3,4})(?![0-9])').allMatches(strippedPeak)) {
    final w = double.tryParse(m.group(1)!);
    if (w != null && w >= 300 && w <= 2000 && w % 50 == 0) {
      return (ratedWatts: w, isExplicit: false, peakOnly: false);
    }
  }

  return (ratedWatts: null, isExplicit: false, peakOnly: false);
}

/// 从硬盘型号提取容量（GB）与协议（绝不把 M.2 等同于 NVMe）
({double? capacityGb, String? protocol}) parseSsdAttributes(String rawModel) {
  final s = rawModel.trim();
  if (s.isEmpty) return (capacityGb: null, protocol: null);
  final up = s.toUpperCase();

  double? capGb;
  final tbMatch = RegExp(r'(?<![0-9])(\d+(?:\.\d+)?)\s*T(?:B)?(?![A-Z0-9])').firstMatch(up);
  if (tbMatch != null) {
    final tb = double.tryParse(tbMatch.group(1)!);
    if (tb != null && tb > 0 && tb <= 32) capGb = tb * 1000;
  } else {
    final gbMatch = RegExp(r'(?<![0-9])(\d{2,4})\s*G(?:B)?(?![A-Z0-9])').firstMatch(up);
    if (gbMatch != null) {
      final gb = double.tryParse(gbMatch.group(1)!);
      if (gb != null && gb >= 64 && gb <= 8192) capGb = gb;
    }
  }

  String? proto;
  if (RegExp(r'NVME|PCIE|GEN\s*[345]').hasMatch(up)) {
    proto = 'NVMe';
  } else if (up.contains('SATA')) {
    proto = 'SATA';
  }
  return (capacityGb: capGb, protocol: proto);
}

/// 从未入库 CPU 型号名推导插槽与大致发行年份，保证兼容校验不漏报
({String? socket, int? releaseYear, bool? hasIgpu}) parseCpuPlatformAttributes(
  String rawModel,
) {
  final expanded = expandEcommerceShorthand('CPU', rawModel);
  final up = expanded.toUpperCase();
  if (up.isEmpty) return (socket: null, releaseYear: null, hasIgpu: null);

  final hasF = RegExp(r'\d{3,5}K?F(?:\s|$|\b|PLUS)').hasMatch(up);

  // Intel Core Ultra 200 (LGA1851)
  if (up.contains('ULTRA') && RegExp(r'(?<![0-9])2\d{2}').hasMatch(up)) {
    return (socket: 'LGA1851', releaseYear: 2024, hasIgpu: !hasF);
  }

  // Intel Xeon
  final xeonE5 = RegExp(r'E5[-\s]*26\d{2}\s*V([1-4])').firstMatch(up);
  if (xeonE5 != null) {
    final v = int.parse(xeonE5.group(1)!);
    return (
      socket: v >= 3 ? 'LGA2011-3' : 'LGA2011',
      releaseYear: v >= 4 ? 2016 : (v == 3 ? 2014 : 2013),
      hasIgpu: false,
    );
  }
  if (RegExp(r'E3[-\s]*12\d{2}\s*V3').hasMatch(up)) {
    return (socket: 'LGA1150', releaseYear: 2013, hasIgpu: false);
  }

  // Intel Core i3/i5/i7/i9
  final coreM = RegExp(r'(?:I[3579][-\s]*|(?<![A-Z0-9]))(1[0-4]\d{3}|[2-9]\d{3})([A-Z]{0,2})(?![A-Z0-9])').firstMatch(up);
  if (coreM != null && (up.contains('I3') || up.contains('I5') || up.contains('I7') || up.contains('I9') || up.contains('酷睿') || up.contains('INTEL') || RegExp(r'^1[234]\d{3}[KF]{1,2}').hasMatch(up))) {
    final code = int.tryParse(coreM.group(1)!) ?? 0;
    final gen = code ~/ 1000;
    if (gen == 14) return (socket: 'LGA1700', releaseYear: 2023, hasIgpu: !hasF);
    if (gen == 13) return (socket: 'LGA1700', releaseYear: 2022, hasIgpu: !hasF);
    if (gen == 12) return (socket: 'LGA1700', releaseYear: 2021, hasIgpu: !hasF);
    if (gen == 11) return (socket: 'LGA1200', releaseYear: 2021, hasIgpu: !hasF);
    if (gen == 10) return (socket: 'LGA1200', releaseYear: 2020, hasIgpu: !hasF);
    if (gen == 9) return (socket: 'LGA1151', releaseYear: 2018, hasIgpu: !hasF);
    if (gen == 8) return (socket: 'LGA1151', releaseYear: 2017, hasIgpu: !hasF);
    if (gen == 7) return (socket: 'LGA1151', releaseYear: 2017, hasIgpu: !hasF);
    if (gen == 6) return (socket: 'LGA1151', releaseYear: 2015, hasIgpu: !hasF);
    if (gen == 4) return (socket: 'LGA1150', releaseYear: 2013, hasIgpu: !hasF);
    if (gen == 3 || gen == 2) return (socket: 'LGA1155', releaseYear: 2012, hasIgpu: !hasF);
  }

  // AMD Ryzen（前缀 R3/R5/R7/R9 必须有左词边界，绝不能把 DDR5 6400 里的 R5 6400 误判为锐龙）
  final ryzenM = RegExp(
    r'(?:锐龙|RYZEN|(?<![A-Z0-9])R[3579])\s*(?:[3579]\s*)?([1-9]\d{3})(X3D2?|X3D|XT|GT|GE|G|X|F)?(?![A-Z0-9])',
  ).firstMatch(up);
  if (ryzenM != null) {
    final code = int.tryParse(ryzenM.group(1)!) ?? 0;
    final suffix = ryzenM.group(2) ?? '';
    final series = code ~/ 1000;
    if (series == 9) {
      return (socket: 'AM5', releaseYear: 2024, hasIgpu: suffix != 'F');
    }
    if (series == 8) {
      return (socket: 'AM5', releaseYear: 2024, hasIgpu: suffix.startsWith('G'));
    }
    if (series == 7) {
      return (socket: 'AM5', releaseYear: 2022, hasIgpu: suffix != 'F');
    }
    if (series >= 1 && series <= 5) {
      final yr = series == 5 ? 2021 : (series == 3 ? 2019 : 2018);
      return (socket: 'AM4', releaseYear: yr, hasIgpu: suffix.startsWith('G'));
    }
  }

  if (RegExp(r'FX[-\s]*\d{4}').hasMatch(up)) {
    return (socket: 'AM3+', releaseYear: 2012, hasIgpu: false);
  }

  return (socket: null, releaseYear: null, hasIgpu: null);
}

// ---------------------------------------------------------------------------
// 已知多显存变体清单（防把 5060 Ti 缺显存 / 3060 缺显存静默折叠）
// ---------------------------------------------------------------------------

class _MultiVramFamily {
  const _MultiVramFamily({
    required this.baseNormKey,
    required this.options,
  });

  final String baseNormKey;
  final List<DisambiguationOption> options;
}

const List<_MultiVramFamily> _kMultiVramFamilies = [
  _MultiVramFamily(
    baseNormKey: 'rtx5060ti',
    options: [
      DisambiguationOption(label: '16GB', replacementModel: 'GeForce RTX 5060 Ti', replacementBrand: 'NVIDIA'),
      DisambiguationOption(label: '8GB', replacementModel: 'GeForce RTX 5060 Ti 8GB', replacementBrand: 'NVIDIA'),
    ],
  ),
  _MultiVramFamily(
    baseNormKey: 'rtx4060ti',
    options: [
      DisambiguationOption(label: '8GB', replacementModel: 'GeForce RTX 4060 Ti', replacementBrand: 'NVIDIA'),
      DisambiguationOption(label: '16GB', replacementModel: 'GeForce RTX 4060 Ti 16GB', replacementBrand: 'NVIDIA'),
    ],
  ),
  _MultiVramFamily(
    baseNormKey: 'rtx3060',
    options: [
      DisambiguationOption(label: '12GB', replacementModel: 'GeForce RTX 3060', replacementBrand: 'NVIDIA'),
      DisambiguationOption(label: '8GB', replacementModel: 'GeForce RTX 3060 8GB', replacementBrand: 'NVIDIA'),
    ],
  ),
  _MultiVramFamily(
    baseNormKey: 'rtx3050',
    options: [
      DisambiguationOption(label: '8GB', replacementModel: 'GeForce RTX 3050', replacementBrand: 'NVIDIA'),
      DisambiguationOption(label: '6GB', replacementModel: 'GeForce RTX 3050 6GB', replacementBrand: 'NVIDIA'),
    ],
  ),
  _MultiVramFamily(
    baseNormKey: 'rx6750gre',
    options: [
      DisambiguationOption(label: '12GB', replacementModel: 'Radeon RX 6750 GRE', replacementBrand: 'AMD'),
      DisambiguationOption(label: '10GB', replacementModel: 'Radeon RX 6750 GRE 10GB', replacementBrand: 'AMD'),
    ],
  ),
  _MultiVramFamily(
    baseNormKey: 'rx9060xt',
    options: [
      DisambiguationOption(label: '16GB', replacementModel: 'Radeon RX 9060 XT 16GB', replacementBrand: 'AMD'),
      DisambiguationOption(label: '8GB', replacementModel: 'Radeon RX 9060 XT 8GB', replacementBrand: 'AMD'),
    ],
  ),
  _MultiVramFamily(
    baseNormKey: 'gtx1060',
    options: [
      DisambiguationOption(label: '6GB', replacementModel: 'GeForce GTX 1060 6GB', replacementBrand: 'NVIDIA'),
      DisambiguationOption(label: '3GB', replacementModel: 'GeForce GTX 1060 3GB', replacementBrand: 'NVIDIA'),
    ],
  ),
];

// ---------------------------------------------------------------------------
// 经审计的安全同族锚点白名单（单跳、按指标缩放、不继承核显/功耗/年份）
// ---------------------------------------------------------------------------

class _CpuAnchorRule {
  const _CpuAnchorRule({
    required this.pattern,
    required this.anchorId,
    required this.anchorName,
    required this.singleK,
    required this.multiK,
    required this.socket,
    required this.tdp,
    required this.hasIgpu,
    required this.releaseYear,
  });

  final RegExp pattern;
  final String anchorId;
  final String anchorName;
  final double singleK;
  final double multiK;
  final String socket;
  final double tdp;
  final bool hasIgpu;
  final int releaseYear;
}

class _GpuAnchorRule {
  const _GpuAnchorRule({
    required this.pattern,
    required this.anchorId,
    required this.anchorName,
    required this.timeSpyK,
    required this.vramGb,
    required this.gpuWatts,
    required this.recommendedPsu,
    required this.brand,
    required this.releaseYear,
    this.noteDetail,
  });

  final RegExp pattern;
  final String anchorId;
  final String anchorName;
  final double timeSpyK;
  final double vramGb;
  final double gpuWatts;
  final double recommendedPsu;
  final String brand;
  final int releaseYear;
  final String? noteDetail;
}

final List<_CpuAnchorRule> _kCpuAnchorRules = [
  // 中国特供版（按真实核心拓扑对齐：14790F 为 8P+8E 对齐 13700F，严禁借 14700F 的 8P+12E）
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])14490f(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i5_13490f',
    anchorName: 'i5-13490F',
    singleK: 1.03,
    multiK: 1.03,
    socket: 'LGA1700',
    tdp: 65,
    hasIgpu: false,
    releaseYear: 2024,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])14790f(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i7_13700f',
    anchorName: 'i7-13700F',
    singleK: 1.03,
    multiK: 1.02,
    socket: 'LGA1700',
    tdp: 65,
    hasIgpu: false,
    releaseYear: 2024,
  ),
  // 14 代其余未入库变体
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])14900kf(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i9_14900k',
    anchorName: 'i9-14900K',
    singleK: 1.00,
    multiK: 1.00,
    socket: 'LGA1700',
    tdp: 125,
    hasIgpu: false,
    releaseYear: 2023,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])14900f(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i9_14900k',
    anchorName: 'i9-14900K',
    singleK: 0.97,
    multiK: 0.93,
    socket: 'LGA1700',
    tdp: 65,
    hasIgpu: false,
    releaseYear: 2024,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])(?:i9[-\s]*)?14900(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i9_14900k',
    anchorName: 'i9-14900K',
    singleK: 0.97,
    multiK: 0.93,
    socket: 'LGA1700',
    tdp: 65,
    hasIgpu: true,
    releaseYear: 2024,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])(?:i7[-\s]*)?14700(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i7_14700f',
    anchorName: 'i7-14700F',
    singleK: 1.00,
    multiK: 1.00,
    socket: 'LGA1700',
    tdp: 65,
    hasIgpu: true,
    releaseYear: 2024,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])14100f(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i3_13100f',
    anchorName: 'i3-13100F',
    singleK: 1.04,
    multiK: 1.05,
    socket: 'LGA1700',
    tdp: 58,
    hasIgpu: false,
    releaseYear: 2024,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])(?:i3[-\s]*)?14100(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i3_13100',
    anchorName: 'i3-13100',
    singleK: 1.04,
    multiK: 1.05,
    socket: 'LGA1700',
    tdp: 60,
    hasIgpu: true,
    releaseYear: 2024,
  ),
  // 13 / 12 代未入库变体（注意 12600 非 K 是 6P+0E，对齐 12500 而非 12600K）
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])13900f(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i9_13900',
    anchorName: 'i9-13900',
    singleK: 1.00,
    multiK: 1.00,
    socket: 'LGA1700',
    tdp: 65,
    hasIgpu: false,
    releaseYear: 2023,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])(?:i5[-\s]*)?13400(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i5_13400f',
    anchorName: 'i5-13400F',
    singleK: 1.00,
    multiK: 1.00,
    socket: 'LGA1700',
    tdp: 65,
    hasIgpu: true,
    releaseYear: 2023,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])12900kf(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i9_12900k',
    anchorName: 'i9-12900K',
    singleK: 1.00,
    multiK: 1.00,
    socket: 'LGA1700',
    tdp: 125,
    hasIgpu: false,
    releaseYear: 2021,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])12900f(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i9_12900k',
    anchorName: 'i9-12900K',
    singleK: 0.97,
    multiK: 0.93,
    socket: 'LGA1700',
    tdp: 65,
    hasIgpu: false,
    releaseYear: 2022,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])(?:i9[-\s]*)?12900(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i9_12900k',
    anchorName: 'i9-12900K',
    singleK: 0.97,
    multiK: 0.93,
    socket: 'LGA1700',
    tdp: 65,
    hasIgpu: true,
    releaseYear: 2022,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])(?:i5[-\s]*)?12600(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i5_12500',
    anchorName: 'i5-12500',
    singleK: 1.03,
    multiK: 1.03,
    socket: 'LGA1700',
    tdp: 65,
    hasIgpu: true,
    releaseYear: 2022,
  ),
  // 9~11 代常见 KF / 非 F 变体
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])(?:i5[-\s]*)?11400(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i5_11400f',
    anchorName: 'i5-11400F',
    singleK: 1.00,
    multiK: 1.00,
    socket: 'LGA1200',
    tdp: 65,
    hasIgpu: true,
    releaseYear: 2021,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])11600kf(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i5_11600k',
    anchorName: 'i5-11600K',
    singleK: 1.00,
    multiK: 1.00,
    socket: 'LGA1200',
    tdp: 125,
    hasIgpu: false,
    releaseYear: 2021,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])11700kf(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i7_11700k',
    anchorName: 'i7-11700K',
    singleK: 1.00,
    multiK: 1.00,
    socket: 'LGA1200',
    tdp: 125,
    hasIgpu: false,
    releaseYear: 2021,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])11700f(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i7_11700k',
    anchorName: 'i7-11700K',
    singleK: 0.96,
    multiK: 0.93,
    socket: 'LGA1200',
    tdp: 65,
    hasIgpu: false,
    releaseYear: 2021,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])10600kf(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i5_10600k',
    anchorName: 'i5-10600K',
    singleK: 1.00,
    multiK: 1.00,
    socket: 'LGA1200',
    tdp: 125,
    hasIgpu: false,
    releaseYear: 2020,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])10700kf(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i7_10700k',
    anchorName: 'i7-10700K',
    singleK: 1.00,
    multiK: 1.00,
    socket: 'LGA1200',
    tdp: 125,
    hasIgpu: false,
    releaseYear: 2020,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])10700f(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i7_10700k',
    anchorName: 'i7-10700K',
    singleK: 0.96,
    multiK: 0.94,
    socket: 'LGA1200',
    tdp: 65,
    hasIgpu: false,
    releaseYear: 2020,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])10900kf(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i9_10900k',
    anchorName: 'i9-10900K',
    singleK: 1.00,
    multiK: 1.00,
    socket: 'LGA1200',
    tdp: 125,
    hasIgpu: false,
    releaseYear: 2020,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])9900kf(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i9_9900k',
    anchorName: 'i9-9900K',
    singleK: 1.00,
    multiK: 1.00,
    socket: 'LGA1151',
    tdp: 95,
    hasIgpu: false,
    releaseYear: 2019,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])9700kf(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i7_9700k',
    anchorName: 'i7-9700K',
    singleK: 1.00,
    multiK: 1.00,
    socket: 'LGA1151',
    tdp: 95,
    hasIgpu: false,
    releaseYear: 2019,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])9600kf(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_i5_9600k',
    anchorName: 'i5-9600K',
    singleK: 1.00,
    multiK: 1.00,
    socket: 'LGA1151',
    tdp: 95,
    hasIgpu: false,
    releaseYear: 2019,
  ),
  // Intel Core Ultra 200 非 K / 非 F
  _CpuAnchorRule(
    pattern: RegExp(r'ultra\s*5\s*225(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_u5_225f',
    anchorName: 'Ultra 5 225F',
    singleK: 1.00,
    multiK: 1.00,
    socket: 'LGA1851',
    tdp: 65,
    hasIgpu: true,
    releaseYear: 2025,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'ultra\s*5\s*235f(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_u5_245k',
    anchorName: 'Ultra 5 245K',
    singleK: 0.96,
    multiK: 0.95,
    socket: 'LGA1851',
    tdp: 65,
    hasIgpu: false,
    releaseYear: 2025,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'ultra\s*5\s*235(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_u5_245k',
    anchorName: 'Ultra 5 245K',
    singleK: 0.96,
    multiK: 0.95,
    socket: 'LGA1851',
    tdp: 65,
    hasIgpu: true,
    releaseYear: 2025,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'ultra\s*7\s*265f(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_u7_265k',
    anchorName: 'Ultra 7 265K',
    singleK: 0.98,
    multiK: 0.95,
    socket: 'LGA1851',
    tdp: 65,
    hasIgpu: false,
    releaseYear: 2025,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'ultra\s*7\s*265(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_u7_265k',
    anchorName: 'Ultra 7 265K',
    singleK: 0.98,
    multiK: 0.95,
    socket: 'LGA1851',
    tdp: 65,
    hasIgpu: true,
    releaseYear: 2025,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'ultra\s*9\s*285(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_u9_285k',
    anchorName: 'Ultra 9 285K',
    singleK: 0.98,
    multiK: 0.94,
    socket: 'LGA1851',
    tdp: 65,
    hasIgpu: true,
    releaseYear: 2025,
  ),
  // AMD Ryzen 未入库常见变体（R7 5700 非 X 为 Cezanne 16MB L3，对齐 5700G 而非 5700X；5900XT 为 16 核对齐 5950X）
  _CpuAnchorRule(
    pattern: RegExp(r'(?:锐龙|ryzen|r5)\s*(?:5\s*)?9600(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_r5_9600x',
    anchorName: '锐龙 5 9600X',
    singleK: 0.97,
    multiK: 0.96,
    socket: 'AM5',
    tdp: 65,
    hasIgpu: true,
    releaseYear: 2025,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])9700f(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_r7_9700x',
    anchorName: '锐龙 7 9700X',
    singleK: 0.98,
    multiK: 0.97,
    socket: 'AM5',
    tdp: 65,
    hasIgpu: false,
    releaseYear: 2025,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])8400f(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_r5_8600g',
    anchorName: '锐龙 5 8600G',
    singleK: 0.95,
    multiK: 0.95,
    socket: 'AM5',
    tdp: 65,
    hasIgpu: false,
    releaseYear: 2024,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?:锐龙|ryzen|r5)\s*(?:5\s*)?7500(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_r5_7500f',
    anchorName: '锐龙 5 7500F',
    singleK: 1.00,
    multiK: 1.00,
    socket: 'AM5',
    tdp: 65,
    hasIgpu: true,
    releaseYear: 2024,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])5600xt(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_r5_5600x',
    anchorName: '锐龙 5 5600X',
    singleK: 1.02,
    multiK: 1.02,
    socket: 'AM4',
    tdp: 65,
    hasIgpu: false,
    releaseYear: 2024,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?:锐龙|ryzen|r7)\s*(?:7\s*)?5700(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_r7_5700g',
    anchorName: '锐龙 7 5700G',
    singleK: 1.00,
    multiK: 1.00,
    socket: 'AM4',
    tdp: 65,
    hasIgpu: false,
    releaseYear: 2024,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])5800xt(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_r7_5800x',
    anchorName: '锐龙 7 5800X',
    singleK: 1.02,
    multiK: 1.02,
    socket: 'AM4',
    tdp: 105,
    hasIgpu: false,
    releaseYear: 2024,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])5900xt(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_r9_5950x',
    anchorName: '锐龙 9 5950X',
    singleK: 0.98,
    multiK: 0.97,
    socket: 'AM4',
    tdp: 105,
    hasIgpu: false,
    releaseYear: 2024,
  ),
  _CpuAnchorRule(
    pattern: RegExp(r'(?<![a-z0-9])5500x3d(?![a-z0-9])', caseSensitive: false),
    anchorId: 'cpu_r7_5700x3d',
    anchorName: '锐龙 7 5700X3D',
    singleK: 0.96,
    multiK: 0.76,
    socket: 'AM4',
    tdp: 105,
    hasIgpu: false,
    releaseYear: 2025,
  ),
];

final List<_GpuAnchorRule> _kGpuAnchorRules = [
  // RTX 4070 Ti（库内有 4070 / 4070S / 4070 Ti S，未收 4070 Ti）
  _GpuAnchorRule(
    pattern: RegExp(r'rtx\s*4070\s*ti(?!\s*super)(?![a-z0-9])', caseSensitive: false),
    anchorId: 'gpu_rtx4070super',
    anchorName: 'RTX 4070 Super',
    timeSpyK: 1.08,
    vramGb: 12,
    gpuWatts: 285,
    recommendedPsu: 700,
    brand: 'NVIDIA',
    releaseYear: 2023,
  ),
  // RTX 4060 Ti 16GB（核心与 8GB 相同，保留真实 16GB 显存与 165W 功耗）
  _GpuAnchorRule(
    pattern: RegExp(r'rtx\s*4060\s*ti.*16\s*gb?', caseSensitive: false),
    anchorId: 'gpu_rtx4060ti',
    anchorName: 'RTX 4060 Ti',
    timeSpyK: 1.00,
    vramGb: 16,
    gpuWatts: 165,
    recommendedPsu: 550,
    brand: 'NVIDIA',
    releaseYear: 2023,
    noteDetail: '16GB 显存版',
  ),
  // RTX 3050 6GB（GA107 2304 CUDA / 96bit / 70W，严格区分于 8GB 版）
  _GpuAnchorRule(
    pattern: RegExp(r'rtx\s*3050.*(?<![0-9])6\s*gb?', caseSensitive: false),
    anchorId: 'gpu_rtx3050',
    anchorName: 'RTX 3050',
    timeSpyK: 0.76,
    vramGb: 6,
    gpuWatts: 70,
    recommendedPsu: 300,
    brand: 'NVIDIA',
    releaseYear: 2024,
    noteDetail: '6GB 96bit 精简版',
  ),
  // RX 6750 GRE 10GB（2304 SP / 160bit，对齐同构 RX 6700 而非 12GB 版）
  _GpuAnchorRule(
    pattern: RegExp(r'rx\s*6750\s*gre.*10\s*gb?', caseSensitive: false),
    anchorId: 'gpu_rx6700',
    anchorName: 'RX 6700',
    timeSpyK: 1.04,
    vramGb: 10,
    gpuWatts: 170,
    recommendedPsu: 550,
    brand: 'AMD',
    releaseYear: 2023,
    noteDetail: '10GB 160bit 版',
  ),
  // RX 580 2048SP（实质为 Polaris 20 XL，对齐 RX 570 而非完整 2304SP RX 580）
  _GpuAnchorRule(
    pattern: RegExp(r'rx\s*580.*2048\s*sp', caseSensitive: false),
    anchorId: 'gpu_rx570',
    anchorName: 'RX 570',
    timeSpyK: 1.03,
    vramGb: 8,
    gpuWatts: 150,
    recommendedPsu: 450,
    brand: 'AMD',
    releaseYear: 2018,
    noteDetail: '2048SP 精简核心',
  ),
  // RX 590 GME（实质为 2304SP RX 580 马甲）
  _GpuAnchorRule(
    pattern: RegExp(r'rx\s*590\s*gme', caseSensitive: false),
    anchorId: 'gpu_rx580',
    anchorName: 'RX 580',
    timeSpyK: 1.02,
    vramGb: 8,
    gpuWatts: 175,
    recommendedPsu: 500,
    brand: 'AMD',
    releaseYear: 2020,
  ),
  // RTX 3060 Ti GDDR6X
  _GpuAnchorRule(
    pattern: RegExp(r'rtx\s*3060\s*ti.*(?:gddr6x|g6x)', caseSensitive: false),
    anchorId: 'gpu_rtx3060ti',
    anchorName: 'RTX 3060 Ti',
    timeSpyK: 1.04,
    vramGb: 8,
    gpuWatts: 225,
    recommendedPsu: 650,
    brand: 'NVIDIA',
    releaseYear: 2022,
  ),
  // RTX 4070 GDDR6
  _GpuAnchorRule(
    pattern: RegExp(r'rtx\s*4070(?!\s*(?:ti|super)).*(?:gddr6(?![x])|d6(?![a-z0-9]))', caseSensitive: false),
    anchorId: 'gpu_rtx4070',
    anchorName: 'RTX 4070',
    timeSpyK: 0.98,
    vramGb: 12,
    gpuWatts: 200,
    recommendedPsu: 650,
    brand: 'NVIDIA',
    releaseYear: 2024,
  ),
  // RX 6950 XT
  _GpuAnchorRule(
    pattern: RegExp(r'rx\s*6950\s*xt', caseSensitive: false),
    anchorId: 'gpu_rx6900xt',
    anchorName: 'RX 6900 XT',
    timeSpyK: 1.07,
    vramGb: 16,
    gpuWatts: 335,
    recommendedPsu: 850,
    brand: 'AMD',
    releaseYear: 2022,
  ),
  // GTX 1050 3GB / RX 560D
  _GpuAnchorRule(
    pattern: RegExp(r'gtx\s*1050(?!\s*ti).*(?<![0-9])3\s*gb?', caseSensitive: false),
    anchorId: 'gpu_gtx1050',
    anchorName: 'GTX 1050',
    timeSpyK: 1.05,
    vramGb: 3,
    gpuWatts: 75,
    recommendedPsu: 300,
    brand: 'NVIDIA',
    releaseYear: 2018,
  ),
  _GpuAnchorRule(
    pattern: RegExp(r'rx\s*560\s*d(?![a-z0-9])', caseSensitive: false),
    anchorId: 'gpu_rx560',
    anchorName: 'RX 560',
    timeSpyK: 0.90,
    vramGb: 4,
    gpuWatts: 75,
    recommendedPsu: 350,
    brand: 'AMD',
    releaseYear: 2017,
  ),
];

// ---------------------------------------------------------------------------
// 核心解析入口
// ---------------------------------------------------------------------------

String? _specTextOf(HardwareSpec? spec, String label) {
  if (spec == null) return null;
  for (final s in spec.specs) {
    if (s.label == label) return s.value;
  }
  return null;
}

double? _specNumOf(HardwareSpec? spec, String label) {
  final raw = _specTextOf(spec, label);
  return raw == null ? null : parseBench(raw);
}

double? _benchNumOf(HardwareSpec? spec, String label) {
  if (spec == null) return null;
  for (final b in spec.benchmarks) {
    if (b.label == label) return parseBench(b.value);
  }
  return null;
}

int? _yearOf(String? raw) {
  if (raw == null) return null;
  final m = RegExp(r'(20\d{2}|19\d{2})').firstMatch(raw);
  return m == null ? null : int.tryParse(m.group(1)!);
}

String? _ddrOf(String? raw) {
  if (raw == null) return null;
  return RegExp(r'DDR\d').firstMatch(raw.toUpperCase())?.group(0);
}

HardwareSpec? _findById(List<HardwareSpec> lib, String id) {
  for (final s in lib) {
    if (s.id == id) return s;
  }
  return null;
}

String? _detectGpuBrand(String rawModel, String brandHint) {
  final up = '$brandHint $rawModel'.toUpperCase();
  if (up.contains('NVIDIA') || up.contains('GEFORCE') || up.contains('RTX') || up.contains('GTX')) {
    return 'NVIDIA';
  }
  if (up.contains('AMD') || up.contains('RADEON') || RegExp(r'\bRX\s*\d').hasMatch(up)) {
    return 'AMD';
  }
  if (up.contains('INTEL') || RegExp(r'\bARC\s*[AB]\d').hasMatch(up)) {
    return 'Intel';
  }
  return brandHint.isEmpty ? null : brandHint;
}

double? _extractVramGb(String rawModel) {
  final m = RegExp(
    r'(?<![0-9])(\d{1,2})\s*(?:GB|G)(?![A-Za-z0-9])',
    caseSensitive: false,
  ).firstMatch(rawModel);
  if (m == null) return null;
  final gb = double.tryParse(m.group(1)!);
  return gb != null && gb >= 1 && gb <= 64 ? gb : null;
}

/// 统一硬件解析入口：按 L0 红线拦截 -> L1 库内命中 -> L2 锚点估算 -> L0 属性推算分层求解
ResolvedHardware resolveHardware(
  String category,
  String rawModel,
  List<HardwareSpec> lib, {
  String brand = '',
}) {
  final trimmed = rawModel.trim();
  if (trimmed.isEmpty) {
    return ResolvedHardware(
      category: category,
      rawModel: rawModel,
      origin: ResolveOrigin.unresolved,
    );
  }

  // 1) L0 风险与移动版/魔改硬拦截：先于任何模糊匹配，防止错借桌面跑分
  if (isRiskyOrMobileHardware(category, trimmed)) {
    final vram = category == '显卡' ? _extractVramGb(trimmed) : null;
    final mbAttr = category == '主板' ? parseMotherboardAttributes(trimmed) : null;
    return ResolvedHardware(
      category: category,
      rawModel: trimmed,
      origin: ResolveOrigin.review,
      needsConfirm: true,
      confirmPrompt: '疑似魔改或移动版硬件，暂不套用桌面跑分',
      vramGb: vram,
      gpuBrand: category == '显卡' ? _detectGpuBrand(trimmed, brand) : null,
      chipset: mbAttr?.chipset,
      ddrGen: mbAttr?.ddrGen,
    );
  }

  // 2) 电商黑话展开 + L1 库内命中（先原名再展开名）
  final expanded = expandEcommerceShorthand(category, trimmed);
  HardwareSpec? catalogHit = findSpec(category, trimmed, lib);
  if (catalogHit == null && expanded != trimmed) {
    catalogHit = findSpec(category, expanded, lib);
  }

  if (catalogHit != null) {
    return _fromCatalogHit(
      category: category,
      rawModel: trimmed,
      expanded: expanded,
      spec: catalogHit,
      brandHint: brand,
    );
  }

  // 3) L2 CPU / GPU 经审计的安全锚点映射
  if (category == 'CPU') {
    for (final rule in _kCpuAnchorRules) {
      if (!rule.pattern.hasMatch(expanded)) continue;
      final anchor = _findById(lib, rule.anchorId);
      if (anchor == null) continue;
      double? scale(double? v, double k) => v == null ? null : (v * k).roundToDouble();
      return ResolvedHardware(
        category: category,
        rawModel: trimmed,
        origin: ResolveOrigin.estimated,
        anchorSpec: anchor,
        anchorNote: '参考 ${rule.anchorName} 估算',
        isEstimated: true,
        socket: rule.socket,
        cpuTdp: rule.tdp,
        hasIntegratedGpu: rule.hasIgpu,
        releaseYear: rule.releaseYear,
        gb6Single: scale(_benchNumOf(anchor, 'Geekbench 6 单核'), rule.singleK),
        r23Single: scale(_benchNumOf(anchor, 'Cinebench R23 单核'), rule.singleK),
        cpuzSingle: scale(_benchNumOf(anchor, 'CPU-Z 单核'), rule.singleK),
        r23Multi: scale(_benchNumOf(anchor, 'Cinebench R23 多核'), rule.multiK),
        cpuzMulti: scale(_benchNumOf(anchor, 'CPU-Z 多核'), rule.multiK),
      );
    }

    // 未命中锚点但仍可推导平台插槽与年份，确保主板兼容校验不漏报
    final cpuAttr = parseCpuPlatformAttributes(expanded);
    if (cpuAttr.socket != null) {
      return ResolvedHardware(
        category: category,
        rawModel: trimmed,
        origin: ResolveOrigin.extracted,
        socket: cpuAttr.socket,
        releaseYear: cpuAttr.releaseYear,
        hasIntegratedGpu: cpuAttr.hasIgpu,
      );
    }
    return ResolvedHardware(
      category: category,
      rawModel: trimmed,
      origin: ResolveOrigin.unresolved,
    );
  }

  if (category == '显卡') {
    for (final rule in _kGpuAnchorRules) {
      if (!rule.pattern.hasMatch(expanded)) continue;
      final anchor = _findById(lib, rule.anchorId);
      if (anchor == null) continue;
      final baseTs = _benchNumOf(anchor, '3DMark Time Spy');
      final baseFs = _benchNumOf(anchor, '3DMark Fire Strike');
      final noteSuffix = rule.noteDetail == null ? '' : '（${rule.noteDetail}）';
      return ResolvedHardware(
        category: category,
        rawModel: trimmed,
        origin: ResolveOrigin.estimated,
        anchorSpec: anchor,
        anchorNote: '参考 ${rule.anchorName} 估算$noteSuffix',
        isEstimated: true,
        vramGb: rule.vramGb,
        gpuTimeSpy: baseTs == null ? null : (baseTs * rule.timeSpyK).roundToDouble(),
        gpuFireStrike: baseFs == null ? null : (baseFs * rule.timeSpyK).roundToDouble(),
        gpuWatts: rule.gpuWatts,
        gpuRecommendedPsu: rule.recommendedPsu,
        gpuBrand: rule.brand,
        releaseYear: rule.releaseYear,
      );
    }

    final vram = _extractVramGb(expanded);
    final gpuBrand = _detectGpuBrand(expanded, brand);
    return ResolvedHardware(
      category: category,
      rawModel: trimmed,
      origin: (vram != null || gpuBrand != null)
          ? ResolveOrigin.extracted
          : ResolveOrigin.unresolved,
      vramGb: vram,
      gpuBrand: gpuBrand,
    );
  }

  // 4) L0 非算力件属性优先解析（主板/内存/电源/硬盘/机箱）
  if (category == '主板') {
    final mb = parseMotherboardAttributes(trimmed);
    if (mb.chipset != null || mb.ddrGen != null) {
      final options = mb.ddrAmbiguous && !mb.isDualCombo
          ? [
              DisambiguationOption(
                label: 'DDR4 版',
                replacementModel: '$trimmed DDR4',
              ),
              DisambiguationOption(
                label: 'DDR5 版',
                replacementModel: '$trimmed DDR5',
              ),
            ]
          : const <DisambiguationOption>[];
      return ResolvedHardware(
        category: category,
        rawModel: trimmed,
        origin: mb.ddrAmbiguous ? ResolveOrigin.ambiguous : ResolveOrigin.extracted,
        needsConfirm: mb.ddrAmbiguous,
        confirmPrompt: mb.isDualCombo
            ? '双代槽主板，请勿混插 DDR4 与 DDR5'
            : (mb.ddrAmbiguous ? '未写明内存代别，请确认 DDR4 或 DDR5' : null),
        options: options,
        chipset: mb.chipset,
        socket: mb.socket,
        ddrGen: mb.ddrGen,
        formFactor: mb.formFactor,
        vrmPhases: mb.vrmPhases,
        isDualComboBoard: mb.isDualCombo,
        releaseYear: mb.releaseYear,
      );
    }
    return ResolvedHardware(
      category: category,
      rawModel: trimmed,
      origin: ResolveOrigin.unresolved,
    );
  }

  if (category == '内存') {
    final ram = parseRamAttributes(trimmed);
    if (ram.ddrGen != null || ram.totalGb != null) {
      return ResolvedHardware(
        category: category,
        rawModel: trimmed,
        origin: ResolveOrigin.extracted,
        ddrGen: ram.ddrGen,
        ramGb: ram.totalGb,
        ramSticks: ram.sticks,
        ramMhz: ram.mhz,
        isEcc: ram.isEcc,
      );
    }
    return ResolvedHardware(
      category: category,
      rawModel: trimmed,
      origin: ResolveOrigin.unresolved,
    );
  }

  if (category == '电源') {
    final psu = parsePsuAttributes(trimmed);
    if (psu.peakOnly) {
      return ResolvedHardware(
        category: category,
        rawModel: trimmed,
        origin: ResolveOrigin.ambiguous,
        needsConfirm: true,
        confirmPrompt: '仅标峰值功率，请核对铭牌额定瓦数',
        psuPeakOnly: true,
      );
    }
    if (psu.ratedWatts != null) {
      return ResolvedHardware(
        category: category,
        rawModel: trimmed,
        origin: ResolveOrigin.extracted,
        psuRatedWatts: psu.ratedWatts,
        psuWattsExplicit: psu.isExplicit,
      );
    }
    return ResolvedHardware(
      category: category,
      rawModel: trimmed,
      origin: ResolveOrigin.unresolved,
    );
  }

  if (category == '硬盘') {
    final ssd = parseSsdAttributes(trimmed);
    if (ssd.capacityGb != null || ssd.protocol != null) {
      return ResolvedHardware(
        category: category,
        rawModel: trimmed,
        origin: ResolveOrigin.extracted,
        ssdCapacityGb: ssd.capacityGb,
        ssdProtocol: ssd.protocol,
      );
    }
  }

  if (category == '机箱') {
    final up = trimmed.toUpperCase();
    String? maxBoard;
    if (RegExp(r'E[-\s]*ATX').hasMatch(up)) {
      maxBoard = 'E-ATX';
    } else if (RegExp(r'(?<![A-Z])ATX(?![A-Z])').hasMatch(up)) {
      maxBoard = 'ATX';
    } else if (RegExp(r'M[-\s]*ATX|MATX').hasMatch(up)) {
      maxBoard = 'M-ATX';
    } else if (RegExp(r'ITX').hasMatch(up)) {
      maxBoard = 'ITX';
    }
    if (maxBoard != null) {
      return ResolvedHardware(
        category: category,
        rawModel: trimmed,
        origin: ResolveOrigin.extracted,
        caseMaxBoard: maxBoard,
      );
    }
  }

  return ResolvedHardware(
    category: category,
    rawModel: trimmed,
    origin: ResolveOrigin.unresolved,
  );
}

ResolvedHardware _fromCatalogHit({
  required String category,
  required String rawModel,
  required String expanded,
  required HardwareSpec spec,
  required String brandHint,
}) {
  final normRaw = normalizeHardwareText(rawModel);
  final normSpec = normalizeHardwareText(spec.model);
  final isExactModel = normRaw == normSpec;

  if (category == 'CPU') {
    return ResolvedHardware(
      category: category,
      rawModel: rawModel,
      origin: ResolveOrigin.catalog,
      catalogSpec: spec,
      socket: _specTextOf(spec, '插槽'),
      cpuTdp: _specNumOf(spec, '默认TDP'),
      releaseYear: _yearOf(_specTextOf(spec, '发行日期')),
      gb6Single: _benchNumOf(spec, 'Geekbench 6 单核'),
      r23Single: _benchNumOf(spec, 'Cinebench R23 单核'),
      cpuzSingle: _benchNumOf(spec, 'CPU-Z 单核'),
      r23Multi: _benchNumOf(spec, 'Cinebench R23 多核'),
      cpuzMulti: _benchNumOf(spec, 'CPU-Z 多核'),
    );
  }

  if (category == '显卡') {
    // 非精确目录字符串且缺显存标注时，若命中已知多显存家族，附带一键轻确认选项
    var needsConfirm = false;
    String? confirmPrompt;
    var options = const <DisambiguationOption>[];
    final explicitVram = _extractVramGb(expanded);
    if (!isExactModel && explicitVram == null) {
      final normExpanded = normalizeHardwareText(expanded);
      for (final fam in _kMultiVramFamilies) {
        if (normExpanded.contains(fam.baseNormKey)) {
          // 排除更长后缀（例如 rtx3060 不要误标 rtx3060ti，rtx4070 不要误标 rtx4070ti）
          final afterIdx = normExpanded.indexOf(fam.baseNormKey) + fam.baseNormKey.length;
          final tail = afterIdx < normExpanded.length ? normExpanded.substring(afterIdx) : '';
          final isOtherTier = tail.startsWith('ti') ||
              tail.startsWith('super') ||
              tail.startsWith('xt') ||
              tail.startsWith('xtx') ||
              tail.startsWith('gre');
          if (!isOtherTier) {
            needsConfirm = true;
            confirmPrompt = '未写明显存版本，已暂按主流版本测算';
            options = fam.options;
          }
          break;
        }
      }
    }
    return ResolvedHardware(
      category: category,
      rawModel: rawModel,
      origin: ResolveOrigin.catalog,
      catalogSpec: spec,
      needsConfirm: needsConfirm,
      confirmPrompt: confirmPrompt,
      options: options,
      vramGb: _specNumOf(spec, '显存') ?? explicitVram,
      gpuTimeSpy: _benchNumOf(spec, '3DMark Time Spy'),
      gpuFireStrike: _benchNumOf(spec, '3DMark Fire Strike'),
      gpuWatts: _specNumOf(spec, '功耗'),
      gpuRecommendedPsu: _specNumOf(spec, '建议电源'),
      gpuBrand: spec.brand.isNotEmpty ? spec.brand : _detectGpuBrand(rawModel, brandHint),
      releaseYear: _yearOf(_specTextOf(spec, '发行日期')),
    );
  }

  if (category == '主板') {
    final mbAttr = parseMotherboardAttributes(rawModel);
    // 非精确目录字符串且为未写明 D4/D5 的 LGA1700 主板时，绝不静默折叠成库内 DDR5 版，交给用户一键确认
    if (!isExactModel && mbAttr.ddrAmbiguous) {
      final options = mbAttr.isDualCombo
          ? const <DisambiguationOption>[]
          : [
              DisambiguationOption(
                label: 'DDR4 版',
                replacementModel: '$rawModel DDR4',
              ),
              DisambiguationOption(
                label: 'DDR5 版',
                replacementModel: '$rawModel DDR5',
              ),
            ];
      return ResolvedHardware(
        category: category,
        rawModel: rawModel,
        origin: ResolveOrigin.ambiguous,
        catalogSpec: spec,
        needsConfirm: true,
        confirmPrompt: mbAttr.isDualCombo
            ? '双代槽主板，请勿混插 DDR4 与 DDR5'
            : '未写明内存代别，请确认 DDR4 或 DDR5',
        options: options,
        socket: _specTextOf(spec, '插槽') ?? mbAttr.socket,
        chipset: _specTextOf(spec, '芯片组') ?? mbAttr.chipset,
        ddrGen: null,
        formFactor: _specTextOf(spec, '板型') ?? mbAttr.formFactor,
        vrmPhases: _specNumOf(spec, '供电')?.round() ?? mbAttr.vrmPhases,
        isDualComboBoard: mbAttr.isDualCombo,
        releaseYear: _yearOf(_specTextOf(spec, '发行日期')) ?? mbAttr.releaseYear,
      );
    }
    return ResolvedHardware(
      category: category,
      rawModel: rawModel,
      origin: ResolveOrigin.catalog,
      catalogSpec: spec,
      socket: _specTextOf(spec, '插槽') ?? mbAttr.socket,
      chipset: _specTextOf(spec, '芯片组') ?? mbAttr.chipset,
      ddrGen: _ddrOf(_specTextOf(spec, '内存支持')) ?? mbAttr.ddrGen,
      formFactor: _specTextOf(spec, '板型') ?? mbAttr.formFactor,
      vrmPhases: _specNumOf(spec, '供电')?.round() ?? mbAttr.vrmPhases,
      releaseYear: _yearOf(_specTextOf(spec, '发行日期')) ?? mbAttr.releaseYear,
    );
  }

  if (category == '内存') {
    final ramAttr = parseRamAttributes(rawModel);
    return ResolvedHardware(
      category: category,
      rawModel: rawModel,
      origin: ResolveOrigin.catalog,
      catalogSpec: spec,
      ddrGen: _ddrOf(_specTextOf(spec, '类型')) ?? ramAttr.ddrGen,
      ramGb: _specNumOf(spec, '容量') ?? ramAttr.totalGb,
      ramSticks: ramAttr.sticks,
      ramMhz: ramAttr.mhz,
      isEcc: ramAttr.isEcc || (_specTextOf(spec, '类型')?.toUpperCase().contains('ECC') ?? false),
    );
  }

  if (category == '电源') {
    return ResolvedHardware(
      category: category,
      rawModel: rawModel,
      origin: ResolveOrigin.catalog,
      catalogSpec: spec,
      psuRatedWatts: _specNumOf(spec, '额定功率') ?? parsePsuAttributes(rawModel).ratedWatts,
      psuWattsExplicit: true,
    );
  }

  return ResolvedHardware(
    category: category,
    rawModel: rawModel,
    origin: ResolveOrigin.catalog,
    catalogSpec: spec,
    releaseYear: _yearOf(_specTextOf(spec, '发行日期')),
  );
}

/// 扫描整套配置单，返回按槽位组织的解析摘要
PlanResolutionSummary inspectPlanResolution(
  BuildPlan plan,
  List<HardwareSpec> lib,
) {
  final bySlot = <String, ResolvedHardware>{};
  final estimated = <String>[];
  final confirm = <String>[];
  final review = <String>[];

  void visit(String slotKey, PlanComponent comp) {
    final res = resolveHardware(comp.category, comp.model, lib, brand: comp.brand);
    bySlot[slotKey] = res;
    if (res.isReview) {
      review.add(slotKey);
    } else if (res.needsConfirm) {
      confirm.add(slotKey);
    }
    if (res.isEstimated) {
      estimated.add(slotKey);
    }
  }

  for (final e in plan.components.entries) {
    visit(e.key, e.value);
  }
  for (var i = 0; i < plan.storages.length; i++) {
    visit(i == 0 ? 'storage' : 'storage:$i', plan.storages[i]);
  }

  return PlanResolutionSummary(
    bySlot: bySlot,
    estimatedSlots: estimated,
    confirmSlots: confirm,
    reviewSlots: review,
  );
}

// ---------------------------------------------------------------------------
// 电商板U套装拆分 & 粘贴文本配置单全品类解析（含未入库硬件）
// ---------------------------------------------------------------------------

final RegExp _kSlotPrefixRe = RegExp(
  r'^\s*(?:[-*•\d.、)\]】\s]*)?'
  r'(CPU|处理器|芯片|主板|板子|板U(?:套装)?|套装|显卡|独显|GPU|内存条?|RAM|'
  r'固态(?:硬盘)?|硬盘|SSD|电源|PSU|机箱|散热器?|水冷|风冷)\s*[:：\-—]?\s*(.+)$',
  caseSensitive: false,
);

String? _normalizeSlotPrefix(String rawPrefix) {
  final p = rawPrefix.toUpperCase().trim();
  if (p == 'CPU' || p == '处理器' || p == '芯片') return 'CPU';
  if (p == '主板' || p == '板子') return '主板';
  if (p == '显卡' || p == '独显' || p == 'GPU') return '显卡';
  if (p.startsWith('内存') || p == 'RAM') return '内存';
  if (p.contains('硬盘') || p.contains('固态') || p == 'SSD') return '硬盘';
  if (p == '电源' || p == 'PSU') return '电源';
  if (p == '机箱') return '机箱';
  if (p.contains('散热') || p == '水冷' || p == '风冷') return '散热';
  return null;
}

bool _looksLikeCpuSegment(String s) {
  final expanded = expandEcommerceShorthand('CPU', s);
  if (parseCpuPlatformAttributes(expanded).socket != null) return true;
  if (_kCpuAnchorRules.any((r) => r.pattern.hasMatch(expanded))) return true;
  return RegExp(
    r'(?:酷睿|锐龙|至强|(?<![a-z0-9])(?:core|ryzen|xeon|ultra\s*[579]|i[3579][-\s]*\d{4}|r[3579]\s*\d{4}))',
    caseSensitive: false,
  ).hasMatch(expanded);
}

bool _looksLikeMbSegment(String s) {
  if (parseMotherboardAttributes(s).chipset != null) return true;
  return RegExp(r'主板|迫击炮|终结者|战列舰|重炮手|雪雕|冰雕|雕兄|小雕|战斧导弹|吹雪|猛禽主板').hasMatch(s);
}

bool _looksLikeGpuSegment(String s) {
  final expanded = expandEcommerceShorthand('显卡', s);
  if (_kGpuAnchorRules.any((r) => r.pattern.hasMatch(expanded))) return true;
  return RegExp(
    r'(?:rtx|gtx|gt\s*1030|rx\s*\d{3,4}|arc\s*[ab]\d{3}|显卡|独显)',
    caseSensitive: false,
  ).hasMatch(expanded);
}

bool _looksLikeRamSegment(String s) {
  final ram = parseRamAttributes(s);
  if (ram.ddrGen != null && (ram.totalGb != null || ram.mhz != null)) return true;
  return RegExp(r'内存|套条|马甲条|DDR[345]', caseSensitive: false).hasMatch(s);
}

bool _looksLikePsuSegment(String s) {
  final psu = parsePsuAttributes(s);
  if (RegExp(r'电源|金牌|铜牌|白金|钛金|全模组|半模组|直出|ATX\s*3\.[01]|80\s*PLUS', caseSensitive: false).hasMatch(s)) {
    return true;
  }
  return psu.isExplicit && !RegExp(r'显卡|CPU|主板|散热').hasMatch(s);
}

bool _looksLikeSsdSegment(String s) {
  return RegExp(
    r'(?:固态|硬盘|SSD|NVME|M\.2|PCIE\s*[345]\.0|SN[578]\d0|990\s*PRO|980\s*PRO|TiPlus|Ti600|RC20|GM7|S790)',
    caseSensitive: false,
  ).hasMatch(s);
}

bool _looksLikeCaseSegment(String s) {
  return RegExp(r'机箱|海景房|侧透|中塔|小机箱|平头哥|朱雀|联力|先马.*箱|爱国者.*箱').hasMatch(s);
}

bool _looksLikeCoolerSegment(String s) {
  return RegExp(r'散热器?|水冷|风冷|利民\s*(?:PA|PS|AX|FC|冰封)|瓦尔基里|雅浚|九州风神.*(?:冰|阿萨辛)|猫头鹰').hasMatch(s);
}

String? _inferSegmentCategory(String s, List<HardwareSpec> lib) {
  if (_looksLikeGpuSegment(s)) return '显卡';
  if (_looksLikeMbSegment(s)) return '主板';
  if (_looksLikeCpuSegment(s)) return 'CPU';
  if (_looksLikeRamSegment(s)) return '内存';
  if (_looksLikePsuSegment(s)) return '电源';
  if (_looksLikeSsdSegment(s)) return '硬盘';
  if (_looksLikeCoolerSegment(s)) return '散热';
  if (_looksLikeCaseSegment(s)) return '机箱';
  final hits = extractSpecsFromText(s, lib);
  if (hits.length == 1) return hits.first.category;
  return null;
}

/// 拆分电商单行里的板U/多件套装（如「铭瑄 B760M 终结者 D4 WiFi + 14600KF 板U套装 ¥1799」）
/// 保护 16G+16G、80 PLUS、+200 升级 等非套装加号，绝不误拆
List<({String category, String text, bool fromBundle})> splitEcommerceLine(
  String rawLine,
  List<HardwareSpec> lib,
) {
  final line = rawLine.trim();
  if (line.isEmpty) return const [];

  // 保护 16G+16G 与 +200 升级，只按左右均有独立品类证据的「+ / 搭 / 配」拆分
  final splitCandidate = RegExp(r'\s*(?:\+|搭(?:配)?)\s*');
  if (splitCandidate.hasMatch(line)) {
    final rawParts = line.split(splitCandidate).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (rawParts.length >= 2 && rawParts.length <= 4) {
      final typed = <({String category, String text})>[];
      final seenCats = <String>{};
      var validBundle = true;
      for (final part in rawParts) {
        // 排除 16G+16G 或 +200 升级 32G
        if (RegExp(r'^\d{1,4}\s*(?:元|块|G|GB)?(?:\s*升级|$)', caseSensitive: false).hasMatch(part)) {
          validBundle = false;
          break;
        }
        final cat = _inferSegmentCategory(part, lib);
        if (cat == null || !seenCats.add(cat)) {
          validBundle = false;
          break;
        }
        typed.add((category: cat, text: part));
      }
      if (validBundle && typed.length >= 2) {
        return [
          for (final t in typed)
            (category: t.category, text: t.text, fromBundle: true),
        ];
      }
    }
  }

  return const [];
}

double _extractLinePrice(String line, String modelText) {
  final explicitMoney = RegExp(
    r'(?:[¥￥]\s*([1-9]\d{1,5})(?:\.\d{1,2})?|([1-9]\d{1,5})(?:\.\d{1,2})?\s*(?:元|块))',
  ).firstMatch(line);
  final rawNum = explicitMoney?.group(1) ?? explicitMoney?.group(2);
  if (rawNum != null) {
    final v = double.tryParse(rawNum) ?? 0;
    if (v >= 15 && v <= 100000) return v;
  }
  final tailNum = RegExp(r'[\s:：]+([1-9]\d{1,4})\s*$').firstMatch(line);
  if (tailNum != null) {
    final numToken = tailNum.group(1)!;
    final v = double.tryParse(numToken) ?? 0;
    if (v >= 20 && v <= 50000 && !modelText.contains(numToken)) {
      return v;
    }
  }
  return 0;
}

String? _extractTrackHint(String line, String category) {
  if (line.contains('散片') && category == 'CPU') return 'tray';
  if (line.contains('拆机') || line.contains('洋垃圾')) return 'salvage';
  if (line.contains('二手') || line.contains('闲鱼')) return 'used';
  return null;
}

String _stripTrailingPriceAndFluff(String raw) {
  var s = raw.trim();
  s = s.replaceAll(
    RegExp(r'(?:[¥￥]\s*\d+(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?\s*(?:元|块))'),
    ' ',
  );
  // 仅剥离不紧跟在型号前缀（锐龙 5 / RTX / GTX / RX / DDR5 等）后的行尾纯价格数字
  final tailPrice = RegExp(r'([\s:：]+)(\d{2,5})\s*$').firstMatch(s);
  if (tailPrice != null) {
    final before = s.substring(0, tailPrice.start).trimRight();
    final isModelNumberTail = RegExp(
      r'(?:锐龙\s*[3579]|ryzen\s*[3579]|ultra\s*[579]|r[3579]|u[579]|i[3579]|rtx|gtx|gt|rx|arc\s*[ab]|ddr[345])$',
      caseSensitive: false,
    ).hasMatch(before);
    if (!isModelNumberTail) {
      s = before;
    }
  }
  s = s.replaceAll(RegExp(r'(?:板U套装|套装|散片|盒装|中文盒装|国行|包邮|全新|现货)'), ' ');
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _guessBrand(String category, String model) {
  const brands = [
    ('华硕', '华硕'),
    ('微星', '微星'),
    ('技嘉', '技嘉'),
    ('七彩虹', '七彩虹'),
    ('铭瑄', '铭瑄'),
    ('精粤', '精粤'),
    ('华南金牌', '华南金牌'),
    ('华擎', '华擎'),
    ('影驰', '影驰'),
    ('耕升', '耕升'),
    ('映众', '映众'),
    ('万丽', '万丽'),
    ('盈通', '盈通'),
    ('蓝宝石', '蓝宝石'),
    ('讯景', '讯景'),
    ('瀚铠', '瀚铠'),
    ('金百达', '金百达'),
    ('光威', '光威'),
    ('金士顿', '金士顿'),
    ('芝奇', '芝奇'),
    ('海盗船', '海盗船'),
    ('阿斯加特', '阿斯加特'),
    ('英睿达', '英睿达'),
    ('致态', '致态'),
    ('三星', '三星'),
    ('西数', '西部数据'),
    ('西部数据', '西部数据'),
    ('铠侠', '铠侠'),
    ('梵想', '梵想'),
    ('宏碁', '宏碁'),
    ('海韵', '海韵'),
    ('先马', '先马'),
    ('长城', '长城'),
    ('玄武', '玄武'),
    ('利民', '利民'),
    ('振华', '振华'),
    ('航嘉', '航嘉'),
    ('联力', '联力'),
    ('爱国者', '爱国者'),
    ('九州风神', '九州风神'),
    ('乔思伯', '乔思伯'),
  ];
  for (final (kw, label) in brands) {
    if (model.contains(kw)) return label;
  }
  if (category == 'CPU') {
    final up = model.toUpperCase();
    if (up.contains('锐龙') || up.contains('RYZEN') || up.contains('AMD') || up.contains('FX-')) {
      return 'AMD';
    }
    if (up.contains('酷睿') || up.contains('INTEL') || up.contains('ULTRA') || up.contains('至强') || RegExp(r'\bI[3579]\b').hasMatch(up)) {
      return 'Intel';
    }
  }
  if (category == '显卡') {
    return _detectGpuBrand(model, '') ?? '';
  }
  return '';
}

/// 增强版电商文本配置单解析：兼容库内型号、电商缩写、板U套装以及未入库的主板/内存/电源/硬盘/机箱/散热
List<ParsedTextPart> parseEcommerceConfigLines(
  String rawText,
  List<HardwareSpec> lib,
) {
  final rawLines = rawText
      .split(RegExp(r'[\r\n;；]+'))
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();

  // 单行逗号分隔配置（如「146kf，B760M D4，5060ti 16g，32G DDR5 6000」）自动切为多段
  final lines = <String>[];
  for (final l in rawLines) {
    if (RegExp(r'[,，]').hasMatch(l)) {
      final segs = l
          .split(RegExp(r'[,，]+'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final cats = <String>{};
      for (final seg in segs) {
        final pm = _kSlotPrefixRe.firstMatch(seg);
        final cat = pm != null
            ? _normalizeSlotPrefix(pm.group(1)!)
            : _inferSegmentCategory(seg, lib);
        if (cat != null) cats.add(cat);
      }
      if (cats.length >= 2) {
        lines.addAll(segs);
        continue;
      }
    }
    lines.add(l);
  }

  final results = <ParsedTextPart>[];
  final filledSlots = <String>{};

  void addItem(
    String category,
    String bodyText, {
    required double price,
    String? trackHint,
    bool alreadyCleaned = false,
  }) {
    if (category != '硬盘' && filledSlots.contains(category)) return;
    final cleaned = alreadyCleaned ? bodyText.trim() : _stripTrailingPriceAndFluff(bodyText);
    if (cleaned.length < 2) return;

    final resolved = resolveHardware(category, cleaned, lib);
    final spec = resolved.catalogSpec;
    // 需用户轻确认（如未标明 8G/16G 或 D4/D5）时保留原名，确保卡片能展示一键确认项
    final keepRawForConfirm = resolved.needsConfirm || resolved.isReview;
    final model = (spec != null && !keepRawForConfirm)
        ? spec.model
        : _canonicalDisplayModel(category, cleaned);
    final brand = (spec != null && !keepRawForConfirm)
        ? spec.brand
        : _guessBrand(category, model);
    filledSlots.add(category);
    results.add(
      ParsedTextPart(
        category: category,
        brand: brand,
        model: model,
        price: price,
        trackHint: trackHint,
      ),
    );
  }

  for (final line in lines) {
    // 1) 先尝试拆板U/多件套装（套装总价不重复平摊到子件，子件标价置 0 交由参考行情补全，避免总价翻倍）
    final prefixMatch = _kSlotPrefixRe.firstMatch(line);
    final rawPrefix = prefixMatch?.group(1);
    final explicitCat = rawPrefix == null ? null : _normalizeSlotPrefix(rawPrefix);
    final payload = prefixMatch != null ? prefixMatch.group(2)!.trim() : line;

    final bundleParts = splitEcommerceLine(payload, lib);
    if (bundleParts.length >= 2) {
      for (final bp in bundleParts) {
        addItem(
          bp.category,
          bp.text,
          price: 0,
          trackHint: _extractTrackHint(line, bp.category),
        );
      }
      continue;
    }

    // 2) 有明确品类前缀（如「主板：铭瑄 B760M 终结者 D4 WiFi 599」「电源：先马黑洞 650W 299」）
    if (explicitCat != null) {
      final cleaned = _stripTrailingPriceAndFluff(payload);
      final price = _extractLinePrice(line, cleaned);
      addItem(
        explicitCat,
        payload,
        price: price,
        trackHint: _extractTrackHint(line, explicitCat),
      );
      continue;
    }

    // 3) 无前缀行：先剥离价格并优先判定品类，禁止盲目把 CPU/内存频率/标价改写成显卡，且始终传入清洗后的原文走完整 L0/L1/L2 校验
    final cleanedLine = _stripTrailingPriceAndFluff(line);
    if (cleanedLine.length < 2) continue;
    final price = _extractLinePrice(line, cleanedLine);

    final inferredCat = _inferSegmentCategory(cleanedLine, lib);
    if (inferredCat != null) {
      final res = resolveHardware(inferredCat, cleanedLine, lib);
      final hasSignal = res.origin != ResolveOrigin.unresolved ||
          inferredCat == '散热' ||
          inferredCat == '机箱';
      if (hasSignal) {
        addItem(
          inferredCat,
          cleanedLine,
          price: price,
          trackHint: _extractTrackHint(line, inferredCat),
          alreadyCleaned: true,
        );
        continue;
      }
    }

    // 未被特征规则判出明确品类时，再按安全展开后的文本扫库（仅展开 CPU 缩写，不盲目补裸数字显卡前缀）
    final safeExpanded = expandEcommerceShorthand('CPU', cleanedLine);
    final catalogHits = extractSpecsFromText(safeExpanded, lib);
    if (catalogHits.isNotEmpty) {
      if (catalogHits.length == 1) {
        final cat = catalogHits.first.category;
        addItem(
          cat,
          cleanedLine,
          price: price,
          trackHint: _extractTrackHint(line, cat),
          alreadyCleaned: true,
        );
      } else {
        for (final hit in catalogHits) {
          addItem(
            hit.category,
            hit.model,
            price: 0,
            trackHint: _extractTrackHint(line, hit.category),
            alreadyCleaned: true,
          );
        }
      }
    }
  }

  return results;
}

String _canonicalDisplayModel(String category, String cleaned) {
  if (category == 'CPU' || category == '显卡') {
    final expanded = expandEcommerceShorthand(category, cleaned);
    if (expanded != cleaned) return expanded;
  }
  return cleaned;
}
