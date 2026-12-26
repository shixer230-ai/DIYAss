import '../models/build_plan.dart';
import '../models/hardware_spec.dart';
import 'hardware_resolver.dart';
import 'value_index.dart';

/// 一条兼容性问题（只提醒，不强制）
class CompatIssue {
  const CompatIssue(this.message);

  final String message;
}

/// 检查兼容性：CPU↔主板插槽、内存类型↔主板、电源功率↔整机功耗、CPU↔显卡发行代差
/// 未入库配件自动走本地属性与芯片组规则解析，无法确定的字段跳过（不误报）
List<CompatIssue> checkCompatibility(BuildPlan plan, List<HardwareSpec> lib) {
  final issues = <CompatIssue>[];

  final cpuRes = _resolve(plan['cpu'], 'CPU', lib);
  final mbRes = _resolve(plan['motherboard'], '主板', lib);
  final ramRes = _resolve(plan['ram'], '内存', lib);
  final gpuRes = _resolve(plan['gpu'], '显卡', lib);

  // 1) CPU 插槽 vs 主板插槽（支持未入库主板的芯片组推导与未入库 CPU 平台推导）
  final cpuSocket = cpuRes?.socket;
  final mbSocket = mbRes?.socket;
  if (cpuSocket != null && mbSocket != null && cpuSocket != mbSocket) {
    issues.add(CompatIssue('CPU 是 $cpuSocket，主板是 $mbSocket，插槽不兼容'));
  }

  // 2) 内存类型 vs 主板内存支持（LGA1700 未写明 D4/D5 时不反推，避免掩盖商家配错）
  final ramType = ramRes?.ddrGen;
  final mbMem = mbRes?.ddrGen;
  if (mbRes != null && mbRes.isDualComboBoard) {
    issues.add(const CompatIssue('主板含双代内存插槽，DDR4 与 DDR5 不可混插'));
  } else if (ramType != null && mbMem != null && ramType != mbMem) {
    issues.add(CompatIssue('内存是 $ramType，但主板支持 $mbMem，不兼容'));
  }

  // 3) 电源额定功率 vs 整机功耗（仅采信库内或显式标明的额定瓦数，峰值虚标不冒充额定）
  final psuRes = _resolve(plan['psu'], '电源', lib);
  final psuPower = (psuRes != null && (psuRes.isCatalogExact || psuRes.psuWattsExplicit))
      ? psuRes.psuRatedWatts
      : null;
  final sysPower = totalPower(plan, lib);
  if (psuPower != null && sysPower != null && psuPower < sysPower) {
    issues.add(CompatIssue(
        '整机功耗约 ${sysPower.toStringAsFixed(0)}W，但电源额定功率仅 ${psuPower.toStringAsFixed(0)}W，可能不够'));
  }

  // 4) CPU 与显卡发行年份差距：超过 10 年提示代差过大，兼容性下降
  final cpuYear = cpuRes?.releaseYear;
  final gpuYear = gpuRes?.releaseYear;
  if (cpuYear != null && gpuYear != null) {
    final gap = (cpuYear - gpuYear).abs();
    if (gap > 10) {
      issues.add(CompatIssue(
          'CPU（$cpuYear 年）与显卡（$gpuYear 年）发行相差 $gap 年，代差过大，兼容性下降'));
    }
  }

  return issues;
}

ResolvedHardware? _resolve(
  PlanComponent? comp,
  String category,
  List<HardwareSpec> lib,
) {
  if (comp == null) return null;
  return resolveHardware(category, comp.model, lib, brand: comp.brand);
}
