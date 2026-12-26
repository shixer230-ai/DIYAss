import 'dart:math' as math;

import '../analysis/radar_axis.dart';
import '../models/build_plan.dart';
import 'agent_models.dart';
import 'compat_filter.dart';
import 'cooler_presets.dart';
import 'price_engine.dart';

/// 分级排序：A > B > C > D > F，禁止高 J 分抵消硬约束或超预算
enum FeasibilityGrade { a, b, c, d, f }

/// 单套候选配置的完整评估与排序结果
class RankedPlan {
  const RankedPlan({
    required this.planKey,
    required this.plan,
    required this.cpu,
    this.gpu,
    required this.motherboard,
    required this.ram,
    required this.storage,
    required this.psu,
    required this.pcCase,
    required this.cooler,
    required this.radar,
    required this.focus,
    required this.compat,
    required this.grade,
    required this.jScore,
    required this.jBeforeBalance,
    required this.balancePenaltyValue,
    required this.prefScore,
    required this.useScore,
    required this.priceRisk,
    required this.priceConfidence,
    required this.midTotalFen,
    required this.highTotalFen,
    required this.lowTotalFen,
    required this.hasEstimatedPrice,
    required this.hasCoreEstimatedPrice,
    required this.hasPsuShortfall,
    required this.requiredPsuWatts,
    required this.hasUnknownPrice,
    required this.label,
    required this.warnings,
    this.partMeta = const {},
  });

  final String planKey;
  final BuildPlan plan;
  final IndexedPart cpu;
  final IndexedPart? gpu;
  final IndexedPart motherboard;
  final IndexedPart ram;
  final IndexedPart storage;
  final IndexedPart psu;
  final IndexedPart pcCase;
  final CoolerSelection cooler;
  final RadarSummary radar;
  final RadarFocus focus;
  final CompatCheckResult compat;
  final FeasibilityGrade grade;
  final double jScore;
  final double jBeforeBalance;
  final double balancePenaltyValue;
  final double prefScore;
  final double useScore;
  final double priceRisk;
  final double priceConfidence;
  final int midTotalFen;
  final int highTotalFen;
  final int lowTotalFen;
  final bool hasEstimatedPrice;
  final bool hasCoreEstimatedPrice;
  final bool hasPsuShortfall;
  final int requiredPsuWatts;
  final bool hasUnknownPrice;
  final String label;
  final List<String> warnings;
  final Map<String, AgentPartPriceMeta> partMeta;

  double get midTotalYuan => midTotalFen / 100.0;
  double get highTotalYuan => highTotalFen / 100.0;
  double get lowTotalYuan => lowTotalFen / 100.0;

  bool get isFeasible =>
      grade == FeasibilityGrade.a ||
      grade == FeasibilityGrade.b ||
      grade == FeasibilityGrade.c;

  /// 按 1e-9 精度量化后的整数排序键，确保比较器严格可传递与可复现
  int get quantizedJ => (jScore * 1e9).round();

  RankedPlan withLabel(String newLabel) => RankedPlan(
        planKey: planKey,
        plan: plan,
        cpu: cpu,
        gpu: gpu,
        motherboard: motherboard,
        ram: ram,
        storage: storage,
        psu: psu,
        pcCase: pcCase,
        cooler: cooler,
        radar: radar,
        focus: focus,
        compat: compat,
        grade: grade,
        jScore: jScore,
        jBeforeBalance: jBeforeBalance,
        balancePenaltyValue: balancePenaltyValue,
        prefScore: prefScore,
        useScore: useScore,
        priceRisk: priceRisk,
        priceConfidence: priceConfidence,
        midTotalFen: midTotalFen,
        highTotalFen: highTotalFen,
        lowTotalFen: lowTotalFen,
        hasEstimatedPrice: hasEstimatedPrice,
        hasCoreEstimatedPrice: hasCoreEstimatedPrice,
        hasPsuShortfall: hasPsuShortfall,
        requiredPsuWatts: requiredPsuWatts,
        hasUnknownPrice: hasUnknownPrice,
        label: newLabel,
        warnings: warnings,
        partMeta: partMeta,
      );
}

/// 独立排序引擎：在冻结的 DIYAss-2.0 上层实现先分级、后 J 目标函数、再 Pareto 多方案筛选
class PlanRanker {
  const PlanRanker._();

  /// 计算一套完整配置的等级与 J 目标分（DIYAss-2.0 原始公式零修改）
  static RankedPlan evaluateAndRank({
    required IndexedPart cpu,
    IndexedPart? gpu,
    required IndexedPart motherboard,
    required IndexedPart ram,
    required IndexedPart storage,
    required IndexedPart psu,
    required IndexedPart pcCase,
    required CoolerSelection cooler,
    required AgentRequest req,
    required PriceEngine priceEngine,
    required RadarSummary radar,
    Map<String, String> lockedPartIds = const {},
    Map<String, String> previousPartIds = const {},
    Map<String, double>? frozenRefP90,
    bool disableValueWeight = false,
  }) {
    final planKey = buildPlanKey(
      cpuId: cpu.id,
      gpuId: gpu?.id,
      mbId: motherboard.id,
      ramId: ram.id,
      ssdId: storage.id,
      psuId: psu.id,
      caseId: pcCase.id,
      coolerId: cooler.preset.id,
    );

    final compat = checkCandidateCompatibility(
      cpu: cpu,
      gpu: gpu,
      motherboard: motherboard,
      ram: ram,
      storage: storage,
      psu: psu,
      pcCase: pcCase,
      cooler: cooler,
      req: req,
      lockedPartIds: lockedPartIds,
    );

    final parts = [
      ('cpu', cpu),
      if (gpu != null) ('gpu', gpu),
      ('motherboard', motherboard),
      ('ram', ram),
      ('storage', storage),
      ('psu', psu),
      ('case', pcCase),
    ];

    var lowFen = cooler.preset.midYuan * 100;
    var midFen = cooler.preset.midYuan * 100;
    var highFen = cooler.preset.highYuan * 100;
    var weightedConf = (cooler.preset.midYuan * 100) * 0.50;
    var hasEstimated = false;
    var hasUnknown = false;
    var hasUsedOrSalvageTrack = false;
    final partMeta = <String, AgentPartPriceMeta>{};
    final slotQuotes = <String, PriceQuote>{};

    for (final (slot, part) in parts) {
      final q = priceEngine.quoteFor(
        part.id,
        allowedTracks: req.allowedTracksForSlot(slot),
      );
      slotQuotes[slot] = q;
      if (req.own.contains(slot)) {
        partMeta[slot] = AgentPartPriceMeta.fromQuote(q, owned: true);
        continue; // 用户已有配件不计采购金额
      }
      if (!q.isKnown) {
        hasUnknown = true;
      } else {
        lowFen += q.lowFen;
        midFen += q.midFen;
        highFen += q.highFen;
        weightedConf += q.midFen * q.confidence;
        if (q.estimated) hasEstimated = true;
        if (q.track == PriceTrack.used || q.track == PriceTrack.salvage) {
          hasUsedOrSalvageTrack = true;
        }
        partMeta[slot] = AgentPartPriceMeta.fromQuote(q);
      }
    }

    final confidence = midFen > 0 ? (weightedConf / midFen).clamp(0.0, 1.0) : 0.0;
    final capFen = req.maxBudget * 100;
    final priceRisk = capFen > 0
        ? ((highFen - capFen) / (0.10 * capFen)).clamp(0.0, 1.0)
        : 0.0;

    // 从冻结的 DIYAss-2.0 取出原始浮点分数（禁止提前取整）
    final byKey = <String, RadarAxis>{};
    for (var i = 0; i < 6 && i < radar.perfAxes.length; i++) {
      byKey[kRadarAxisKeys[i]] = radar.perfAxes[i];
    }
    for (var i = 0; i < 6 && i < radar.capAxes.length; i++) {
      byKey[kRadarAxisKeys[6 + i]] = radar.capAxes[i];
    }

    // 用途适配分 U（核显办公走独立分段饱和 OfficeFit，不把缺失独显轴当 0）
    final sVal = byKey['single']?.available == true ? byKey['single']!.score : 0.0;
    final mVal = byKey['multi']?.available == true ? byKey['multi']!.score : 0.0;
    final gVal = byKey['gpu']?.available == true ? byKey['gpu']!.score : 0.0;

    double useScore;
    var missingRequiredScene = false;
    if (req.isBootGoal) {
      final pwr = byKey['power']?.available == true ? byKey['power']!.score : 0.7;
      useScore = basicDisplayFit(
        s: sVal,
        m: mVal,
        ramGb: ram.ramGb ?? 8,
        ssdGb: storage.ssdGb ?? 128,
        confidence: confidence,
        power: pwr,
      );
    } else if (req.isOfficeIgpu) {
      final pwr = byKey['power']?.available == true ? byKey['power']!.score : 0.7;
      useScore = officeFit(
        s: sVal,
        m: mVal,
        ramGb: ram.ramGb ?? 16,
        ssdGb: storage.ssdGb ?? 500,
        power: pwr,
      );
    } else {
      useScore = 0.0;
      const useToAxis = {
        'aaa': 'aaa',
        'es': 'esports',
        'vid': 'video',
        'gen': 'general',
        'ai': 'ai',
        'off': 'general',
      };
      for (final e in req.weights.entries) {
        if (e.value <= 0) continue;
        final axisKey = useToAxis[e.key] ?? 'general';
        final axis = byKey[axisKey];
        if (axis == null || !axis.available) {
          missingRequiredScene = true;
        } else {
          useScore += e.value * axis.score;
        }
      }
      if (req.preferGpuFocus && gpu != null) {
        useScore = 0.50 * useScore + 0.50 * gVal;
      } else if (req.preferCpuFocus) {
        useScore = 0.50 * useScore + 0.50 * (0.55 * sVal + 0.45 * mVal);
      }
    }

    final stability =
        byKey['stability']?.available == true ? byKey['stability']!.score : 0.7;
    final valueAxis = byKey['value'];
    final aggressive = req.isAggressive;
    final useValue = !aggressive &&
        !disableValueWeight &&
        !hasEstimated &&
        !hasUnknown &&
        valueAxis != null &&
        valueAxis.available;

    // 软偏好满足度（无软偏好时统一移除权重）
    final prefEval = _preferenceRatio(req, cpu, gpu, motherboard, pcCase, cooler);
    final hasPref = prefEval != null;

    var rewardNum = aggressive
        ? (0.90 * useScore + 0.01 * stability + 0.02 * confidence)
        : (0.76 * useScore + 0.05 * stability + 0.05 * confidence);
    var rewardDen = aggressive ? (0.90 + 0.01 + 0.02) : (0.76 + 0.05 + 0.05);
    if (useValue) {
      rewardNum += 0.07 * valueAxis.score;
      rewardDen += 0.07;
    }
    if (hasPref) {
      rewardNum += 0.07 * prefEval;
      rewardDen += 0.07;
    }
    final reward = rewardNum / rewardDen;

    // 同价场景短板 Gap（依赖冻结外部 P90，不随单次评价动态变化）
    var gap = 0.0;
    if (frozenRefP90 != null && frozenRefP90.isNotEmpty && !req.isOfficeIgpu) {
      const useToAxis = {
        'aaa': 'aaa',
        'es': 'esports',
        'vid': 'video',
        'gen': 'general',
        'ai': 'ai',
      };
      for (final e in req.weights.entries) {
        final axisKey = useToAxis[e.key];
        if (axisKey == null) continue;
        final ref = frozenRefP90[axisKey];
        final axis = byKey[axisKey];
        if (ref != null && ref > 0.01 && axis != null && axis.available) {
          final g = math.max(0.0, ref - axis.score) / ref;
          gap += e.value * g;
        }
      }
    }

    // 追问更换成本 ChangeCost（初次装机为 0）
    final changeCost = _changeCost(
      previousPartIds: previousPartIds,
      currentPartIds: {
        'cpu': cpu.id,
        if (gpu != null) 'gpu': gpu.id,
        'motherboard': motherboard.id,
        'ram': ram.id,
        'storage': storage.id,
        'psu': psu.id,
        'case': pcCase.id,
      },
      req: req,
    );

    final priceRiskWeight = aggressive ? 0.0 : 0.10;
    final jBeforeBalance =
        reward - 0.10 * gap - priceRiskWeight * priceRisk - 0.05 * changeCost;
    final rawBalPen = req.isBootGoal
        ? 0.0
        : balancePenalty(
            s: sVal,
            m: mVal,
            g: gVal,
            usage: req.weights,
            hasGpu: gpu != null,
            is4K: req.res == 2160,
            cpuLocked: req.lock.contains('cpu') || req.own.contains('cpu'),
            gpuLocked: req.lock.contains('gpu') || req.own.contains('gpu'),
          );
    final balPen = aggressive ? rawBalPen * 0.25 : rawBalPen;
    final jScore = jBeforeBalance - balPen;

    // 供电/稳定性风控检查：取 DIYAss-2.0 建议目标与显卡官方建议电源的较高者
    final warnings = <String>[...compat.warnings];
    final targetWatts = math.max(
      radar.psuTarget?.round() ?? 0,
      gpu?.gpuRecPsuWatts ?? 0,
    );
    final psuShortfall = targetWatts > 0 &&
        psu.psuWatts != null &&
        psu.psuWatts! < targetWatts;
    if (psuShortfall) {
      warnings.add(
        '当前 ${psu.psuWatts}W 电源低于 ${targetWatts}W 建议余量',
      );
    }
    // 极限垃圾佬激进模式下，只要电源额定大于满载峰值功耗 1.15 倍，仅保留风险告警而不强制降权
    final peakWatts = (cpu.tdpWatts ?? 65) + (gpu?.tdpWatts ?? 0) + 55;
    final effectivePsuShortfall = (aggressive && req.allowSalvage)
        ? (psu.psuWatts != null && psu.psuWatts! < (peakWatts * 1.15).round())
        : psuShortfall;
    if (pcCase.id == 'case_salvage_openframe') {
      warnings.add('采用开放式裸机架，防尘与防静电需自行注意');
    }

    // 判定可行等级 A > B > C > D > F
    final cpuQ = slotQuotes['cpu'] ??
        priceEngine.quoteFor(
          cpu.id,
          allowedTracks: req.allowedTracksForSlot('cpu'),
        );
    final gpuQ = gpu == null
        ? null
        : (slotQuotes['gpu'] ??
            priceEngine.quoteFor(
              gpu.id,
              allowedTracks: req.allowedTracksForSlot('gpu'),
            ));
    final coreReady = (req.own.contains('cpu') || cpuQ.isCoreReady) &&
        (gpu == null || req.own.contains('gpu') || gpuQ!.isCoreReady);
    final coreEstimated = (!req.own.contains('cpu') && cpuQ.estimated) ||
        (gpu != null && !req.own.contains('gpu') && gpuQ!.estimated);

    FeasibilityGrade grade;
    if (compat.isHardFail || missingRequiredScene || hasUnknown) {
      grade = FeasibilityGrade.f;
    } else if (capFen > 0 && midFen > capFen) {
      grade = FeasibilityGrade.d;
    } else if (!coreReady || hasEstimated || compat.state == CheckState.unknown) {
      grade = FeasibilityGrade.c;
    } else if (capFen > 0 && highFen <= capFen && !psuShortfall && radar.compat.level >= 4) {
      grade = FeasibilityGrade.a;
    } else {
      grade = FeasibilityGrade.b;
    }

    if (grade == FeasibilityGrade.c) {
      warnings.add('含参考估价或待核实项，采购前建议核对实价');
    } else if (grade == FeasibilityGrade.b && capFen > 0 && highFen > capFen) {
      warnings.add('按近期上沿报价约 ¥${(highFen / 100).round()}，价格波动可能略超预算');
    }
    if (hasUsedOrSalvageTrack &&
        !warnings.any((w) => w.contains('二手') || w.contains('拆机'))) {
      warnings.add('含二手或拆机行情参考件，采购前建议核实成色与保修');
    }

    final plan = assembleBuildPlan(
      name: _suggestPlanName(req, midFen ~/ 100),
      cpu: cpu,
      gpu: gpu,
      motherboard: motherboard,
      ram: ram,
      storage: storage,
      psu: psu,
      pcCase: pcCase,
      cooler: cooler,
      priceEngine: priceEngine,
      ownedSlots: req.own,
      req: req,
    );
    final capFocus = analyzeRadarFocus(radar.capAxes);
    final focus = capFocus.highlights.isNotEmpty
        ? capFocus
        : analyzeRadarFocus(radar.perfAxes);

    return RankedPlan(
      planKey: planKey,
      plan: plan,
      cpu: cpu,
      gpu: gpu,
      motherboard: motherboard,
      ram: ram,
      storage: storage,
      psu: psu,
      pcCase: pcCase,
      cooler: cooler,
      radar: radar,
      focus: focus,
      compat: compat,
      grade: grade,
      jScore: jScore,
      jBeforeBalance: jBeforeBalance,
      balancePenaltyValue: balPen,
      prefScore: prefEval ?? 0.0,
      useScore: useScore,
      priceRisk: priceRisk,
      priceConfidence: confidence,
      midTotalFen: midFen,
      highTotalFen: highFen,
      lowTotalFen: lowFen,
      hasEstimatedPrice: hasEstimated,
      hasCoreEstimatedPrice: coreEstimated,
      hasPsuShortfall: effectivePsuShortfall,
      requiredPsuWatts: targetWatts,
      hasUnknownPrice: hasUnknown,
      label: '综合推荐',
      warnings: warnings.toSet().toList(),
      partMeta: partMeta,
    );
  }

  /// 确定性全序比较器（返回负数表示 a 优于 b）
  static int compare(RankedPlan a, RankedPlan b) {
    final g = a.grade.index.compareTo(b.grade.index);
    if (g != 0) return g;
    // 核心 CPU/GPU 严禁让 kNN 估价（≤0.35）抢占实价/基准锚点方案的主推位
    if (a.hasCoreEstimatedPrice != b.hasCoreEstimatedPrice) {
      return a.hasCoreEstimatedPrice ? 1 : -1;
    }
    // 同可行等级下（含离线 C 级参考估价），优先保留电源满足建议目标的方案
    if (a.hasPsuShortfall != b.hasPsuShortfall) {
      return a.hasPsuShortfall ? 1 : -1;
    }
    final j = b.quantizedJ.compareTo(a.quantizedJ);
    if (j != 0) return j;
    final c = (b.priceConfidence * 1e6).round().compareTo(
          (a.priceConfidence * 1e6).round(),
        );
    if (c != 0) return c;
    final p = a.midTotalFen.compareTo(b.midTotalFen);
    if (p != 0) return p;
    return a.planKey.compareTo(b.planKey);
  }

  /// Pareto 前沿 + 支配性保护 + 差异化多方案筛选（最多 3 套：综合推荐 / 节省预算 / 性能优先）
  static List<RankedPlan> selectDiverse(
    List<RankedPlan> candidates,
    AgentRequest req, {
    int limit = 3,
  }) {
    final feasible = candidates.where((c) => c.isFeasible).toList()
      ..sort(compare);
    if (feasible.isEmpty) return const [];

    // 支配性防回归保护：若另一套同等级方案价格不高、用途分/稳定性/可信度均不差且至少一项严格更好，不选被支配方案
    var primary = feasible.first;
    for (final c in feasible.skip(1).take(12)) {
      if (c.grade != primary.grade ||
          c.hasCoreEstimatedPrice != primary.hasCoreEstimatedPrice ||
          c.hasPsuShortfall != primary.hasPsuShortfall) {
        continue;
      }
      if (_dominates(c, primary)) {
        primary = c;
      }
    }

    final best = primary.withLabel('综合推荐');
    final selected = <RankedPlan>[best];
    if (limit <= 1) return selected;

    final budgetFen = (req.budget ?? (best.midTotalFen ~/ 100)) * 100;
    final minSaveFen = math.max(15000, (budgetFen * 0.03).round());

    // 1) 节省预算：用途分保持 ≥ 95% 且省出 ≥ 3% 预算，且核心路线不同
    RankedPlan? saver;
    for (final c in feasible) {
      if (c.planKey == best.planKey) continue;
      if (c.useScore >= best.useScore * 0.95 &&
          best.midTotalFen - c.midTotalFen >= minSaveFen &&
          _isMeaningfullyDifferent(c, selected)) {
        if (saver == null || c.midTotalFen < saver.midTotalFen) {
          saver = c;
        }
      }
    }
    if (saver != null) selected.add(saver.withLabel('节省预算'));

    // 2) 性能优先：用途分更高 ≥ 2% 或换了更强 CPU/GPU 路线
    if (selected.length < limit) {
      RankedPlan? perf;
      for (final c in feasible) {
        if (c.planKey == best.planKey) continue;
        if (!_isMeaningfullyDifferent(c, selected)) continue;
        final improvesUse = c.useScore >= best.useScore + 0.02;
        final diffCore = c.cpu.id != best.cpu.id || c.gpu?.id != best.gpu?.id;
        if (improvesUse || (diffCore && c.useScore > best.useScore)) {
          if (perf == null || c.useScore > perf.useScore) {
            perf = c;
          }
        }
      }
      if (perf != null) selected.add(perf.withLabel('性能优先'));
    }

    return selected;
  }

  static bool _dominates(RankedPlan a, RankedPlan b) {
    // 仅防 BalancePenalty 导致被全面支配的弱方案胜出；必须同时不弱于偏好、稳定性、可信度、兼容与总价
    if (a.balancePenaltyValue <= b.balancePenaltyValue + 1e-9) return false;
    final stabA = a.radar.capAxes.length > 5 ? a.radar.capAxes[5].score : 0.0;
    final stabB = b.radar.capAxes.length > 5 ? b.radar.capAxes[5].score : 0.0;
    final notWorse = a.midTotalFen <= b.midTotalFen &&
        a.useScore >= b.useScore - 1e-6 &&
        a.prefScore >= b.prefScore - 1e-6 &&
        stabA >= stabB - 1e-6 &&
        a.priceConfidence >= b.priceConfidence - 1e-6 &&
        a.radar.compat.level >= b.radar.compat.level;
    if (!notWorse) return false;
    return a.midTotalFen < b.midTotalFen ||
        a.useScore > b.useScore + 1e-4 ||
        a.prefScore > b.prefScore + 1e-4 ||
        stabA > stabB + 1e-4;
  }

  static bool _isMeaningfullyDifferent(
    RankedPlan cand,
    List<RankedPlan> chosen,
  ) {
    for (final s in chosen) {
      // 防止只换 SSD/机箱品牌产出「伪备选」
      if (cand.cpu.id == s.cpu.id &&
          cand.gpu?.id == s.gpu?.id &&
          cand.ram.ramGb == s.ram.ramGb) {
        return false;
      }
    }
    return true;
  }

  static double? _preferenceRatio(
    AgentRequest req,
    IndexedPart cpu,
    IndexedPart? gpu,
    IndexedPart mb,
    IndexedPart pcCase,
    CoolerSelection cooler,
  ) {
    if (req.pref.isEmpty) return null;
    var hits = 0;
    var total = 0;
    for (final p in req.pref) {
      total++;
      switch (p) {
        case 'nv':
        case 'nvidia':
          if (gpu?.vendorKey == 'nv') hits++;
        case 'amd_gpu':
          if (gpu?.vendorKey == 'amd') hits++;
        case 'intel':
          if (cpu.vendorKey == 'intel') hits++;
        case 'amd':
          if (cpu.vendorKey == 'amd') hits++;
        case 'white':
          if (pcCase.isWhite || mb.isWhite) hits++;
        case 'panorama':
          if (pcCase.isPanorama) hits++;
        case 'quiet':
          if (!pcCase.model.contains('迷你')) hits++;
        case 'air':
        case 'no_aio':
          if (!cooler.preset.isAio) hits++;
        case 'salvage':
          if (cpu.isSalvage || (gpu?.isSalvage ?? false) || mb.isSalvage) hits++;
        case 'aggressive':
        case 'conservative':
        case 'gpu_focus':
        case 'cpu_focus':
          total--;
        default:
          total--;
      }
    }
    return total == 0 ? null : hits / total;
  }

  static double _changeCost({
    required Map<String, String> previousPartIds,
    required Map<String, String> currentPartIds,
    required AgentRequest req,
  }) {
    // 激进模式下不因粘滞旧配置而拖慢平台升级换代（用户已锁定槽位仍受硬约束保护）
    if (previousPartIds.isEmpty || req.isAggressive) return 0.0;
    const weights = {
      'cpu': 3.0,
      'gpu': 3.0,
      'motherboard': 2.0,
      'ram': 1.0,
      'storage': 1.0,
      'psu': 1.0,
      'case': 1.0,
    };
    var changed = 0.0;
    var adjustable = 0.0;
    for (final e in weights.entries) {
      final slot = e.key;
      final prevId = previousPartIds[slot];
      if (prevId == null) continue;
      // 用户显式要求变动的槽位不计更换惩罚
      if (slot == 'gpu' && (req.gpuVendor != null || req.gpuModel != null)) {
        continue;
      }
      if (slot == 'cpu' && (req.cpuVendor != null || req.cpuModel != null)) {
        continue;
      }
      if (slot == 'ram' && req.effectiveMinRamGb != null) continue;
      if (slot == 'storage' && req.effectiveMinSsdGb != null) continue;
      adjustable += e.value;
      if (currentPartIds[slot] != prevId) changed += e.value;
    }
    return adjustable <= 0 ? 0.0 : (changed / adjustable).clamp(0.0, 1.0);
  }

  static String _suggestPlanName(AgentRequest req, int midYuan) {
    final b = midYuan < 1000
        ? ((midYuan + 25) ~/ 50) * 50
        : ((midYuan + 250) ~/ 500) * 500;
    if (req.allowSalvage && midYuan <= 1800) {
      return req.isAggressive ? '$b 元极限垃圾佬炸机' : '$b 元垃圾佬淘金主机';
    }
    if (req.isAggressive) {
      return '$b 元激进性能主机';
    }
    final tag = req.isOfficeIgpu
        ? '核显办公主机'
        : (req.weights['ai'] ?? 0) >= 0.45
            ? 'AI 创作主机'
            : (req.weights['vid'] ?? 0) >= 0.45
                ? '视频创作主机'
                : (req.weights['es'] ?? 0) >= 0.55
                    ? '电竞高帧主机'
                    : (req.weights['aaa'] ?? 0) >= 0.45
                        ? '3A 游戏主机'
                        : '均衡主力主机';
    return '$b 元$tag';
  }
}

/// 生成组合唯一键（用于评估缓存与排序稳定性）
String buildPlanKey({
  required String cpuId,
  String? gpuId,
  required String mbId,
  required String ramId,
  required String ssdId,
  required String psuId,
  required String caseId,
  required String coolerId,
}) =>
    '$cpuId|${gpuId ?? 'igpu'}|$mbId|$ramId|$ssdId|$psuId|$caseId|$coolerId';

/// 将选定硬件拼成标准 BuildPlan（可直接保存或送入 DIYAss-2.0 雷达图）
BuildPlan assembleBuildPlan({
  required String name,
  required IndexedPart cpu,
  IndexedPart? gpu,
  required IndexedPart motherboard,
  required IndexedPart ram,
  required IndexedPart storage,
  required IndexedPart psu,
  required IndexedPart pcCase,
  required CoolerSelection cooler,
  required PriceEngine priceEngine,
  Set<String> ownedSlots = const {},
  AgentRequest? req,
}) {
  PlanComponent make(String slot, IndexedPart p) {
    final q = priceEngine.quoteFor(
      p.id,
      allowedTracks: req?.allowedTracksForSlot(slot),
    );
    final owned = ownedSlots.contains(slot);
    return PlanComponent(
      category: p.category,
      brand: p.brand,
      model: p.model,
      price: owned ? 0 : q.midYuan.roundToDouble(),
      platform: '',
      isRefPrice: !owned && q.source != PriceKind.verified,
    );
  }

  return BuildPlan(
    name: name,
    components: {
      'cpu': make('cpu', cpu),
      'cooler': cooler.preset.toPlanComponent(),
      if (gpu != null) 'gpu': make('gpu', gpu),
      'motherboard': make('motherboard', motherboard),
      'ram': make('ram', ram),
      'psu': make('psu', psu),
      'case': make('case', pcCase),
    },
    storages: [make('storage', storage)],
  );
}

double _sat(double x) => x.clamp(0.0, 1.0).toDouble();

/// 非对称连续均衡惩罚（V1.0.1-rc1）：只基于 S/M/G 原始轴与用途权重，不依赖脆弱价格比
double balancePenalty({
  required double s,
  required double m,
  required double g,
  required Map<String, double> usage,
  required bool hasGpu,
  bool is4K = false,
  bool cpuBoundEsports = false,
  bool cpuLocked = false,
  bool gpuLocked = false,
}) {
  if (!hasGpu) return 0.0;
  if (!s.isFinite || !m.isFinite || !g.isFinite) return 0.0;
  if (s <= 0 || m <= 0 || g <= 0) return 0.0;

  double w(String key) => usage[key] ?? 0.0;

  final cpuWeak = _sat((0.46 - m) / 0.14);
  final gpuStrong = _sat((g - 0.45) / 0.20);

  final c = 0.70 * s + 0.30 * m;
  final cpuStrong = _sat((c - 0.80) / 0.15);
  final gpuWeak = _sat((0.65 - g) / 0.20);

  final cpuDemand = w('aaa') * (is4K ? 0.50 : 1.00) +
      w('es') +
      w('vid') +
      w('gen') * 0.75 +
      w('ai') * 0.15;

  final gpuDemand = w('aaa') +
      w('es') * (cpuBoundEsports ? 0.30 : 0.80) +
      w('vid') * 0.20 +
      w('gen') * 0.50;

  final lowCpu = cpuLocked ? 0.0 : 0.050 * cpuWeak * gpuStrong * cpuDemand;
  final lowGpu = gpuLocked ? 0.0 : 0.035 * cpuStrong * gpuWeak * gpuDemand;

  return lowCpu + lowGpu;
}

/// 核显办公内存分段饱和度（16G 已达 90%，避免 16G→32G 奖励压过 CPU 升级）
double officeRamFit(int gb) {
  if (gb <= 0) return 0.0;
  if (gb <= 16) return 0.90 * gb / 16.0;
  if (gb <= 32) return 0.90 + 0.10 * (gb - 16) / 16.0;
  return 1.0;
}

/// 核显办公固态分段饱和度（500GB 已达 90%，1TB 满分）
double officeSsdFit(int gb) {
  if (gb <= 0) return 0.0;
  if (gb <= 500) return 0.90 * gb / 500.0;
  if (gb <= 1000) return 0.90 + 0.10 * (gb - 500) / 500.0;
  return 1.0;
}

/// 基础亮机专用评分（不依赖独显与游戏轴，8GB/128GB 起步即有高满足度）
double basicDisplayFit({
  required double s,
  required double m,
  required int ramGb,
  required int ssdGb,
  required double confidence,
  required double power,
}) {
  double sat(double x) => x.clamp(0.0, 1.0).toDouble();
  final ramFit = 0.90 * sat(ramGb / 8.0) + 0.10 * sat((ramGb - 8) / 8.0);
  final ssdFit = 0.85 * sat(ssdGb / 128.0) + 0.15 * sat((ssdGb - 128) / 384.0);
  return 0.25 * sat(s / 0.65) +
      0.15 * sat(m / 0.40) +
      0.20 * ramFit +
      0.15 * ssdFit +
      0.15 * sat(confidence) +
      0.10 * sat(power);
}

/// 核显办公独立用途适配分（V1.0.1-rc1 权重：S 0.40 / M 0.30 / RAM 0.08 / SSD 0.12 / Power 0.10）
double officeFit({
  required double s,
  required double m,
  required int ramGb,
  required int ssdGb,
  required double power,
}) {
  return 0.40 * s +
      0.30 * m +
      0.08 * officeRamFit(ramGb) +
      0.12 * officeSsdFit(ssdGb) +
      0.10 * power;
}
