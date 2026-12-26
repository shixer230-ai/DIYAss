import '../models/build_plan.dart';
import 'agent_models.dart';
import 'build_optimizer.dart';
import 'compat_filter.dart';
import 'cooler_presets.dart';
import 'plan_ranker.dart';
import 'price_engine.dart';

/// 单条经完整兼容校验的最低成本整机方案
class FloorCandidate {
  const FloorCandidate({
    required this.cpu,
    this.gpu,
    required this.motherboard,
    required this.ram,
    required this.storage,
    required this.psu,
    required this.pcCase,
    required this.cooler,
    required this.plan,
    required this.midFen,
    required this.highFen,
    required this.compat,
  });

  final IndexedPart cpu;
  final IndexedPart? gpu;
  final IndexedPart motherboard;
  final IndexedPart ram;
  final IndexedPart storage;
  final IndexedPart psu;
  final IndexedPart pcCase;
  final CoolerSelection cooler;
  final BuildPlan plan;
  final int midFen;
  final int highFen;
  final CompatCheckResult compat;

  int get midYuan => (midFen / 100).round();
  int get highYuan => (highFen / 100).round();
  bool get isIgpu => gpu == null;
}

/// 动态最低可行门槛测算结果（核显与独显分别独立计算真实兼容整机，绝不做跨平台最低价相加）
class FloorResult {
  const FloorResult({
    this.minIgpu,
    this.minDgpu,
  });

  final FloorCandidate? minIgpu;
  final FloorCandidate? minDgpu;

  FloorCandidate? get cheapest {
    if (minIgpu == null) return minDgpu;
    if (minDgpu == null) return minIgpu;
    return minIgpu!.midFen <= minDgpu!.midFen ? minIgpu : minDgpu;
  }
}

enum NegotiationStatus {
  feasible,
  needsBudgetIncrease,
  impossible,
}

/// 预算协商决策结果
class NegotiationDecision {
  const NegotiationDecision({
    required this.status,
    required this.useIgpuRoute,
    this.guaranteedSeeds = const [],
    this.pendingOffer,
    this.shortfallMessage,
    this.upsellHint,
  });

  final NegotiationStatus status;
  final bool useIgpuRoute;
  final List<FloorCandidate> guaranteedSeeds;
  final PendingOffer? pendingOffer;
  final String? shortfallMessage;
  final String? upsellHint;
}

/// 成本优先分支限界搜索：在严格遵守全部硬约束的前提下，动态测算本地库最低可行核显与独显整机
class FeasibilityEngine {
  const FeasibilityEngine._();

  static FloorResult computeFloors({
    required AgentRequest req,
    required CatalogIndex index,
    required PriceEngine prices,
    Map<String, String> lockedPartIds = const {},
  }) {
    final base = req.withoutBudgetLimit();
    FloorCandidate? igpu;
    FloorCandidate? dgpu;

    if (!req.bansIntegrated) {
      igpu = _findMinCostPlan(
        req: base,
        origReq: req,
        requireDiscrete: false,
        index: index,
        prices: prices,
        lockedPartIds: lockedPartIds,
      );
    }
    if (!req.bansDiscrete) {
      dgpu = _findMinCostPlan(
        req: base,
        origReq: req,
        requireDiscrete: true,
        index: index,
        prices: prices,
        lockedPartIds: lockedPartIds,
      );
    }

    return FloorResult(minIgpu: igpu, minDgpu: dgpu);
  }

  static FloorCandidate? _findMinCostPlan({
    required AgentRequest req,
    required AgentRequest origReq,
    required bool requireDiscrete,
    required CatalogIndex index,
    required PriceEngine prices,
    required Map<String, String> lockedPartIds,
  }) {
    final salvageCooler = origReq.allowSalvage && (origReq.budget ?? 6000) <= 1800;

    PriceQuote slotQuote(String slot, IndexedPart p) => prices.quoteFor(
          p.id,
          allowedTracks: origReq.allowedTracksForSlot(slot),
        );

    int costFen(String slot, IndexedPart p) =>
        req.own.contains(slot) ? 0 : slotQuote(slot, p).midFen;

    bool hasPrice(String slot, IndexedPart p) =>
        req.own.contains(slot) || slotQuote(slot, p).isKnown;

    bool lockOk(String slot, IndexedPart p) =>
        !req.lock.contains(slot) ||
        lockedPartIds[slot] == null ||
        lockedPartIds[slot] == p.id;

    // 1) 按成本升序筛出满足硬约束的各槽位候选
    final cpus = index.cpus.where((c) {
      if (!origReq.allowsSalvageForSlot('cpu') && c.isSalvage) return false;
      if (!lockOk('cpu', c) || !hasPrice('cpu', c)) return false;
      if (!requireDiscrete && !c.hasIgpu) return false;
      if (req.cpuVendor != null && c.vendorKey != req.cpuVendor) return false;
      if (req.ban.contains('intel_cpu') && c.vendorKey == 'intel') return false;
      if (req.ban.contains('amd_cpu') && c.vendorKey == 'amd') return false;
      if (req.cpuModel != null &&
          !c.model.toLowerCase().contains(req.cpuModel!.toLowerCase())) {
        return false;
      }
      return true;
    }).toList()
      ..sort((a, b) => costFen('cpu', a).compareTo(costFen('cpu', b)));

    if (cpus.isEmpty) return null;

    final gpus = requireDiscrete
        ? (index.gpus.where((g) {
            if (!origReq.allowsSalvageForSlot('gpu') && g.isSalvage) return false;
            if (!lockOk('gpu', g) || !hasPrice('gpu', g)) return false;
            if (req.gpuVendor != null &&
                req.gpuVendor != 'igpu' &&
                g.vendorKey != req.gpuVendor) {
              return false;
            }
            if ((req.ban.contains('nv') || req.ban.contains('nvidia')) &&
                g.vendorKey == 'nv') {
              return false;
            }
            if ((req.ban.contains('amd_gpu') || req.ban.contains('amd')) &&
                g.vendorKey == 'amd') {
              return false;
            }
            if (req.gpuModel != null &&
                !g.model.toLowerCase().contains(req.gpuModel!.toLowerCase())) {
              return false;
            }
            if (req.minVramGb != null && (g.vramGb ?? 0) < req.minVramGb!) {
              return false;
            }
            return true;
          }).toList()
            ..sort((a, b) => costFen('gpu', a).compareTo(costFen('gpu', b))))
        : const <IndexedPart>[];

    if (requireDiscrete && gpus.isEmpty) return null;

    final mbs = index.motherboards.where((m) {
      if (!origReq.allowsSalvageForSlot('motherboard') && m.isSalvage) return false;
      return lockOk('motherboard', m) && hasPrice('motherboard', m);
    }).toList()
      ..sort((a, b) =>
          costFen('motherboard', a).compareTo(costFen('motherboard', b)));

    final rams = index.rams.where((r) {
      if (!origReq.allowsSalvageForSlot('ram') && r.isSalvage) return false;
      if (!lockOk('ram', r) || !hasPrice('ram', r)) return false;
      if (req.exactRamGb != null && r.ramGb != req.exactRamGb) return false;
      if (req.exactRamGb == null &&
          req.minRamGb != null &&
          (r.ramGb ?? 0) < req.minRamGb!) {
        return false;
      }
      return true;
    }).toList()
      ..sort((a, b) => costFen('ram', a).compareTo(costFen('ram', b)));

    final ssds = index.storages.where((s) {
      if (!origReq.allowsSalvageForSlot('storage') && s.isSalvage) return false;
      if (!lockOk('storage', s) || !hasPrice('storage', s)) return false;
      if (req.exactSsdGb != null &&
          ((s.ssdGb ?? 0) - req.exactSsdGb!).abs() > 128) {
        return false;
      }
      if (req.exactSsdGb == null &&
          req.minSsdGb != null &&
          (s.ssdGb ?? 0) < req.minSsdGb! - 64) {
        return false;
      }
      return true;
    }).toList()
      ..sort((a, b) => costFen('storage', a).compareTo(costFen('storage', b)));

    final psus = index.psus.where((p) {
      if (!origReq.allowsSalvageForSlot('psu') && p.isSalvage) return false;
      return lockOk('psu', p) && hasPrice('psu', p);
    }).toList()
      ..sort((a, b) => costFen('psu', a).compareTo(costFen('psu', b)));

    final cases = index.cases.where((c) {
      if (!origReq.allowsSalvageForSlot('case') && c.isSalvage) return false;
      return lockOk('case', c) && hasPrice('case', c);
    }).toList()
      ..sort((a, b) => costFen('case', a).compareTo(costFen('case', b)));

    if (mbs.isEmpty || rams.isEmpty || ssds.isEmpty || psus.isEmpty || cases.isEmpty) {
      return null;
    }

    // 预建插槽/DDR 索引，按成本升序剪枝搜索
    final mbBySocket = <String, List<IndexedPart>>{};
    for (final m in mbs) {
      if (m.socket != null) {
        mbBySocket.putIfAbsent(m.socket!, () => []).add(m);
      }
    }
    final ramByDdr = <String, List<IndexedPart>>{};
    for (final r in rams) {
      if (r.ddr != null) {
        ramByDdr.putIfAbsent(r.ddr!, () => []).add(r);
      }
    }

    final cheapestSsd = ssds.first;
    final minSsdFen = costFen('storage', cheapestSsd);
    final minPsuFen = costFen('psu', psus.first);
    final minCaseFen = costFen('case', cases.first);
    final minGpuFen = requireDiscrete ? costFen('gpu', gpus.first) : 0;

    // 校验用的请求对象需保留 allowSalvage 语义（把 origReq.budget 传回做隔离判定，但无预算上限截断）
    final compatReq = origReq.copyWith(
      clearQuestion: true,
      gpuVendor: requireDiscrete ? origReq.gpuVendor : 'igpu',
    );

    FloorCandidate? best;

    for (final cpu in cpus) {
      final cpuSock = cpu.socket;
      final sockMbs = cpuSock == null ? mbs : (mbBySocket[cpuSock] ?? const []);
      if (sockMbs.isEmpty) continue;

      final baseCooler = deriveCoolerPreset(
        cpu.spec,
        banAio: req.banAio,
        preferQuiet: req.preferQuiet,
        heavyMultiLoad: req.heavyMultiLoad,
        salvageMode: salvageCooler,
      );
      if (req.banAio && baseCooler.preset.isAio) continue;
      final cpuFen = costFen('cpu', cpu);
      final coolerFen = baseCooler.preset.midYuan * 100;

      if (best != null &&
          cpuFen + coolerFen + costFen('motherboard', sockMbs.first) + minGpuFen + minSsdFen + minPsuFen + minCaseFen >=
              best.midFen) {
        break; // cpus 已按价格升序，后续不可能更便宜
      }

      for (final mb in sockMbs.take(4)) {
        final ddrRams = mb.ddr == null ? rams : (ramByDdr[mb.ddr!] ?? const []);
        IndexedPart? pickedRam;
        for (final r in ddrRams) {
          if (platformHardCompatible(cpu, mb, r)) {
            pickedRam = r;
            break;
          }
        }
        if (pickedRam == null) continue;

        final platFen =
            cpuFen + coolerFen + costFen('motherboard', mb) + costFen('ram', pickedRam);
        if (best != null &&
            platFen + minGpuFen + minSsdFen + minPsuFen + minCaseFen >= best.midFen) {
          continue;
        }

        final List<IndexedPart?> gpuCandidates = requireDiscrete
            ? gpus.take(6).cast<IndexedPart?>().toList()
            : const <IndexedPart?>[null];
        for (final gpu in gpuCandidates) {
          final gFen = gpu == null ? 0 : costFen('gpu', gpu);
          if (best != null && platFen + gFen + minSsdFen + minPsuFen + minCaseFen >= best.midFen) {
            break;
          }

          // 选满足供电需求的最低价电源（低预算尽量不欠瓦，若无则回退最便宜）
          final reqWatts = _minPsuWatts(cpu, gpu);
          IndexedPart? pickedPsu;
          for (final p in psus) {
            if ((p.psuWatts ?? 0) >= reqWatts) {
              pickedPsu = p;
              break;
            }
          }
          pickedPsu ??= psus.first;

          // 选兼容板型与散热限高的最低价机箱
          IndexedPart? pickedCase;
          CoolerSelection finalCooler = baseCooler;
          for (final c in cases) {
            if (mb.boardForm != null &&
                c.caseSupportedForms.isNotEmpty &&
                !c.caseSupportedForms.contains(mb.boardForm)) {
              continue;
            }
            final testCooler = deriveCoolerPreset(
              cpu.spec,
              banAio: req.banAio,
              preferQuiet: req.preferQuiet,
              heavyMultiLoad: req.heavyMultiLoad,
              caseMaxCoolerMm: c.caseMaxCoolerMm,
              salvageMode: salvageCooler,
            );
            if (!testCooler.preset.isAio &&
                c.caseMaxCoolerMm != null &&
                testCooler.preset.heightMm > c.caseMaxCoolerMm!) {
              continue;
            }
            if (req.banAio && testCooler.preset.isAio) continue;
            pickedCase = c;
            finalCooler = testCooler;
            break;
          }
          if (pickedCase == null) continue;

          final compat = checkCandidateCompatibility(
            cpu: cpu,
            gpu: gpu,
            motherboard: mb,
            ram: pickedRam,
            storage: cheapestSsd,
            psu: pickedPsu,
            pcCase: pickedCase,
            cooler: finalCooler,
            req: compatReq,
            lockedPartIds: lockedPartIds,
          );
          if (compat.isHardFail) continue;

          final totalMidFen = cpuFen +
              gFen +
              costFen('motherboard', mb) +
              costFen('ram', pickedRam) +
              minSsdFen +
              costFen('psu', pickedPsu) +
              costFen('case', pickedCase) +
              finalCooler.preset.midYuan * 100;

          if (best != null && totalMidFen >= best.midFen) continue;

          final totalHighFen = (req.own.contains('cpu') ? 0 : slotQuote('cpu', cpu).highFen) +
              (gpu == null || req.own.contains('gpu') ? 0 : slotQuote('gpu', gpu).highFen) +
              (req.own.contains('motherboard') ? 0 : slotQuote('motherboard', mb).highFen) +
              (req.own.contains('ram') ? 0 : slotQuote('ram', pickedRam).highFen) +
              (req.own.contains('storage') ? 0 : slotQuote('storage', cheapestSsd).highFen) +
              (req.own.contains('psu') ? 0 : slotQuote('psu', pickedPsu).highFen) +
              (req.own.contains('case') ? 0 : slotQuote('case', pickedCase).highFen) +
              finalCooler.preset.highYuan * 100;

          final plan = assembleBuildPlan(
            name: requireDiscrete ? '最低门槛独显参考' : '核显亮机参考',
            cpu: cpu,
            gpu: gpu,
            motherboard: mb,
            ram: pickedRam,
            storage: cheapestSsd,
            psu: pickedPsu,
            pcCase: pickedCase,
            cooler: finalCooler,
            priceEngine: prices,
            ownedSlots: req.own,
            req: origReq,
          );

          best = FloorCandidate(
            cpu: cpu,
            gpu: gpu,
            motherboard: mb,
            ram: pickedRam,
            storage: cheapestSsd,
            psu: pickedPsu,
            pcCase: pickedCase,
            cooler: finalCooler,
            plan: plan,
            midFen: totalMidFen,
            highFen: totalHighFen,
            compat: compat,
          );
        }
      }
    }

    return best;
  }

  static int _minPsuWatts(IndexedPart cpu, IndexedPart? gpu) {
    final est = (cpu.tdpWatts ?? 65) + (gpu?.tdpWatts ?? 0) + 50;
    final rec = gpu?.gpuRecPsuWatts ?? 0;
    final target = (est * 1.35).round();
    return target > rec ? target : rec;
  }
}

/// 动态预算协商器：不做静态 300/320 硬切，完全基于本地库实时最低门槛决策
class BudgetNegotiator {
  const BudgetNegotiator._();

  static NegotiationDecision decide({
    required AgentRequest req,
    required FloorResult floors,
    required int sessionRev,
  }) {
    final budgetYuan = req.budget ?? 0;
    final maxBudgetFen = req.maxBudget * 100;
    final igpu = floors.minIgpu;
    final dgpu = floors.minDgpu;

    final canUseIgpu = !req.bansIntegrated && igpu != null;
    final canUseDgpu = !req.bansDiscrete && dgpu != null;
    final affordableIgpu = canUseIgpu && igpu.midFen <= maxBudgetFen;
    final affordableDgpu = canUseDgpu && dgpu.midFen <= maxBudgetFen;

    // 1) 用户明确要求核显/办公
    if (req.isOfficeIgpu) {
      if (affordableIgpu) {
        return NegotiationDecision(
          status: NegotiationStatus.feasible,
          useIgpuRoute: true,
          guaranteedSeeds: [igpu],
        );
      }
      if (igpu != null) {
        return _gapDecision(
          baseBudget: budgetYuan,
          floor: igpu,
          route: 'igpu',
          sessionRev: sessionRev,
          req: req,
        );
      }
      return const NegotiationDecision(
        status: NegotiationStatus.impossible,
        useIgpuRoute: true,
        shortfallMessage: '当前硬件库中没有同时满足这些硬条件的核显组合，可以放宽品牌或内存限制再试',
      );
    }

    // 2) 用户硬性要求独显（如「必须带独显」「换 N 卡」「要 8G 显存」）
    if (req.requiresDiscrete) {
      if (affordableDgpu) {
        return NegotiationDecision(
          status: NegotiationStatus.feasible,
          useIgpuRoute: false,
          guaranteedSeeds: [dgpu],
        );
      }
      if (dgpu != null) {
        return _gapDecision(
          baseBudget: budgetYuan,
          floor: dgpu,
          route: 'dgpu',
          sessionRev: sessionRev,
          req: req,
        );
      }
      return const NegotiationDecision(
        status: NegotiationStatus.impossible,
        useIgpuRoute: false,
        shortfallMessage: '当前硬件库中找不到同时满足这些硬条件的独显组合，可以放宽型号或品牌限制再试',
      );
    }

    // 3) 弹性路线：优先看独显是否可负担；独显够不着时自动优雅降级核显亮机，绝不直接无解
    if (affordableDgpu && !req.isBootGoal) {
      return NegotiationDecision(
        status: NegotiationStatus.feasible,
        useIgpuRoute: false,
        guaranteedSeeds: [dgpu],
      );
    }

    if (req.isBootGoal && affordableDgpu && affordableIgpu) {
      // 亮机目标下两者皆可负担：若预算够独显且明显高于独显门槛，仍优先带独显，同时把核显作为兜底参考
      final preferDgpu = maxBudgetFen >= dgpu.midFen + 4000;
      return NegotiationDecision(
        status: NegotiationStatus.feasible,
        useIgpuRoute: !preferDgpu,
        guaranteedSeeds: preferDgpu ? [dgpu] : [igpu],
        upsellHint: preferDgpu
            ? null
            : '如果想加独显，按当前库里参考价约 ¥${dgpu.midYuan} 就能配到带 ${dgpu.gpu!.model} 的方案',
      );
    }

    if (affordableIgpu) {
      String? upsell;
      if (dgpu != null && dgpu.midYuan > budgetYuan) {
        final dGap = dgpu.midYuan - budgetYuan;
        upsell = '想加独显的话，按当前库里参考价约 ¥${dgpu.midYuan}（再补 ¥$dGap）就能配到带 ${dgpu.gpu!.model} 的方案';
      }
      return NegotiationDecision(
        status: NegotiationStatus.feasible,
        useIgpuRoute: true,
        guaranteedSeeds: [igpu],
        upsellHint: upsell,
      );
    }

    // 4) 两条路线均超出预算：走协商而非装听不懂或静默失败
    final cheapest = floors.cheapest;
    if (cheapest == null) {
      return const NegotiationDecision(
        status: NegotiationStatus.impossible,
        useIgpuRoute: false,
        shortfallMessage: '当前硬条件下在库里凑不出兼容整机，可以试着放宽平台、内存或新旧限制',
      );
    }

    return _gapDecision(
      baseBudget: budgetYuan,
      floor: cheapest,
      route: cheapest.isIgpu ? 'igpu' : 'dgpu',
      sessionRev: sessionRev,
      req: req,
    );
  }

  static NegotiationDecision _gapDecision({
    required int baseBudget,
    required FloorCandidate floor,
    required String route,
    required int sessionRev,
    required AgentRequest req,
  }) {
    final prop = floor.midYuan;
    final delta = (prop - baseBudget).clamp(1, 500000);
    final routeLabel = route == 'dgpu'
        ? (req.ban.contains('used') ? '全新独显整机' : '带独显方案（含 ${floor.gpu?.model ?? '独显'}）')
        : (req.ban.contains('used') ? '全新核显整机' : '二手核显亮机方案');

    final partsLine = [
      floor.cpu.model,
      if (floor.gpu != null) floor.gpu!.model,
      floor.motherboard.model,
      '${floor.ram.ramGb ?? 8}GB 内存',
      '${floor.storage.ssdGb ?? 128}GB 固态',
    ].join(' + ');

    final msg = delta <= 15
        ? '¥$baseBudget 离库里最低$routeLabel只差 ¥$delta（参考总价 ¥$prop：$partsLine），回复「行就这套」可直接按 ¥$prop 生成，或说「加 $delta」补齐预算'
        : '¥$baseBudget 预算凑齐整台主机确实太紧，目前库里能找到的最低$routeLabel参考价约 ¥$prop（$partsLine），还差 ¥$delta\n如果手里已有电源、硬盘或机箱可以直接告诉我扣除，也可以回复「行就这套」直接按 ¥$prop 看完整配置，或说「加 $delta」';

    return NegotiationDecision(
      status: NegotiationStatus.needsBudgetIncrease,
      useIgpuRoute: route == 'igpu',
      pendingOffer: PendingOffer(
        offerType: route == 'dgpu' ? 'upgrade_dgpu' : 'raise_budget',
        baseBudget: baseBudget,
        proposedBudget: prop,
        delta: delta,
        route: route,
        sourceRev: sessionRev,
        plan: floor.plan,
      ),
      shortfallMessage: msg,
    );
  }
}
