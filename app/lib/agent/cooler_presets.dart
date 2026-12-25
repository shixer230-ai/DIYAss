import 'dart:math' as math;

import '../analysis/value_index.dart';
import '../models/build_plan.dart';
import '../models/hardware_spec.dart';

/// 虚拟散热器预设（实库暂未收录独立散热器品类，用 6 档预算预留参与兼容与总价规划）
class CoolerPreset {
  const CoolerPreset({
    required this.id,
    required this.tier,
    required this.model,
    required this.midYuan,
    required this.highYuan,
    required this.heightMm,
    required this.isAio,
  });

  final String id;
  final int tier; // 0..5
  final String model;
  final int midYuan;
  final int highYuan;
  final int heightMm; // 0 表示水冷，按冷排而非风冷限高
  final bool isAio;

  PlanComponent toPlanComponent() => PlanComponent(
        category: '散热',
        brand: '',
        model: model,
        price: midYuan.toDouble(),
        platform: '',
        isRefPrice: midYuan > 0,
      );
}

const List<CoolerPreset> kCoolerPresets = [
  CoolerPreset(
    id: 'C0',
    tier: 0,
    model: '原装散热',
    midYuan: 0,
    highYuan: 0,
    heightMm: 70,
    isAio: false,
  ),
  CoolerPreset(
    id: 'C1',
    tier: 1,
    model: '百元单塔风冷（预算预留）',
    midYuan: 79,
    highYuan: 109,
    heightMm: 155,
    isAio: false,
  ),
  CoolerPreset(
    id: 'C2',
    tier: 2,
    model: '高性能单塔风冷（预算预留）',
    midYuan: 129,
    highYuan: 169,
    heightMm: 158,
    isAio: false,
  ),
  CoolerPreset(
    id: 'C3',
    tier: 3,
    model: '双塔风冷（预算预留）',
    midYuan: 199,
    highYuan: 269,
    heightMm: 160,
    isAio: false,
  ),
  CoolerPreset(
    id: 'C4',
    tier: 4,
    model: '旗舰双塔风冷（预算预留）',
    midYuan: 329,
    highYuan: 429,
    heightMm: 165,
    isAio: false,
  ),
  CoolerPreset(
    id: 'C5',
    tier: 5,
    model: '360 一体水冷（预算预留）',
    midYuan: 459,
    highYuan: 599,
    heightMm: 0,
    isAio: true,
  ),
];

/// 垃圾佬 / 超低预算专用淘金风冷预设（二手四铜管塔式风冷，适配 90~145W 平台如至强 E5）
const CoolerPreset kSalvageCoolerPreset = CoolerPreset(
  id: 'C_SAL',
  tier: 1,
  model: '淘金四铜管风冷（二手预留）',
  midYuan: 25,
  highYuan: 39,
  heightMm: 135,
  isAio: false,
);

/// 垃圾佬低功耗平台下压风冷预设（适配 ≤85W 老款酷睿/至强 E3，如 i5-3470 / i5-4590）
const CoolerPreset kSalvageStockCoolerPreset = CoolerPreset(
  id: 'C_SAL_LITE',
  tier: 0,
  model: '拆机下压风冷（二手预留）',
  midYuan: 5,
  highYuan: 12,
  heightMm: 55,
  isAio: false,
);

/// 确认盒装附送原装散热的 65W 及以下型号（5700X / 7500F 散片不享 C0）
const Set<String> _kConfirmedStockCoolerIds = {
  'cpu_i3_12100f',
  'cpu_i3_12100',
  'cpu_i5_12400f',
  'cpu_i5_12400',
  'cpu_i3_13100f',
  'cpu_i3_13100',
  'cpu_i5_13400f',
  'cpu_i5_14400f',
  'cpu_i5_14400',
  'cpu_r5_5500',
  'cpu_r5_5600',
  'cpu_r5_5600g',
  'cpu_r7_5700g',
  'cpu_r5_7600',
  'cpu_r7_7700',
  'cpu_r5_8500g',
  'cpu_r5_8600g',
  'cpu_r7_8700g',
};

/// 散热分档派生结果
class CoolerSelection {
  const CoolerSelection({
    required this.preset,
    this.warnings = const [],
  });

  final CoolerPreset preset;
  final List<String> warnings;
}

/// 按 CPU 功耗 + 型号覆盖表 + 约束（禁水冷 / 静音 / 重负载）确定性派生散热档位
CoolerSelection deriveCoolerPreset(
  HardwareSpec cpu, {
  bool banAio = false,
  bool preferQuiet = false,
  bool heavyMultiLoad = false,
  int? caseMaxCoolerMm,
  bool salvageMode = false,
}) {
  final warnings = <String>[];
  final tdp = _cpuTdp(cpu);
  final overrideMin = _modelOverrideMinTier(cpu.model, heavyMultiLoad);

  // 垃圾佬 / 超低预算模式：≤85W 用 5 元二手拆机下压风冷，90~145W 用 25 元四铜管塔式风冷
  if (salvageMode && overrideMin == 0 && (tdp == null || tdp <= 145)) {
    final salPreset = (tdp != null && tdp <= 85)
        ? kSalvageStockCoolerPreset
        : kSalvageCoolerPreset;
    if (caseMaxCoolerMm != null &&
        caseMaxCoolerMm > 0 &&
        salPreset.heightMm > caseMaxCoolerMm) {
      warnings.add('所需风冷高度 ${salPreset.heightMm}mm 超过该机箱限高 ${caseMaxCoolerMm}mm');
    }
    return CoolerSelection(preset: salPreset, warnings: warnings);
  }

  int tier;

  if (tdp == null) {
    tier = 2;
    warnings.add('CPU 功耗规格缺失，散热预算按 C2 预留待核实');
  } else if (tdp <= 65) {
    tier = _kConfirmedStockCoolerIds.contains(cpu.id) ? 0 : 1;
  } else if (tdp <= 90) {
    tier = 2;
  } else if (tdp <= 125) {
    tier = 3;
  } else if (tdp <= 170) {
    tier = 4;
  } else {
    tier = 5;
  }

  // 特殊高热/旗舰型号下限覆盖（防止仅看标称 125W TDP 误判 14900K 等）
  tier = math.max(tier, overrideMin);

  if (preferQuiet && tier < 4) {
    tier = math.min(4, tier + 1);
  }

  // 禁止水冷时绝不输出 C5
  if (banAio && tier >= 5) {
    tier = 4;
    warnings.add('高发热处理器禁用一体水冷，重负载散热能力需核实');
  }

  // 若机箱风冷限高不足且未禁水冷，高发热档可自动切 360 水冷；禁水冷时保留所需最低档交由兼容过滤器筛掉过小机箱
  if (caseMaxCoolerMm != null && caseMaxCoolerMm > 0) {
    final preset = kCoolerPresets[tier];
    if (!preset.isAio && preset.heightMm > caseMaxCoolerMm) {
      if (!banAio && tier >= 3) {
        tier = 5;
      } else {
        warnings.add('所需风冷高度 ${preset.heightMm}mm 超过该机箱限高 ${caseMaxCoolerMm}mm');
      }
    }
  }

  return CoolerSelection(
    preset: kCoolerPresets[tier.clamp(0, 5)],
    warnings: warnings,
  );
}

int _modelOverrideMinTier(String model, bool heavyMultiLoad) {
  final m = model.toUpperCase();
  if (RegExp(r'13900K|14900K|9950X3D2').hasMatch(m)) {
    return heavyMultiLoad ? 5 : 4;
  }
  if (RegExp(r'13700K|14700K|7900X|7950X|9950X|285K|265K|270K').hasMatch(m)) {
    return 4;
  }
  if (RegExp(r'7800X3D|9800X3D|9850X3D|13600K|14600K|245K|250K|5800X3D|5700X3D')
      .hasMatch(m)) {
    return 3;
  }
  return 0;
}

double? _cpuTdp(HardwareSpec cpu) {
  for (final s in cpu.specs) {
    if (s.label == '默认TDP') return parseBench(s.value);
  }
  return null;
}
