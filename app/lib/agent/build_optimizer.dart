import 'dart:math' as math;

import '../analysis/hardware_matcher.dart';
import '../analysis/radar_axis.dart';
import '../models/hardware_spec.dart';
import 'agent_models.dart';
import 'compat_filter.dart';
import 'cooler_presets.dart';
import 'feasibility_engine.dart';
import 'plan_ranker.dart';
import 'price_engine.dart';

/// 组合优化器冻结参数（V1.0-final）
class OptimizerConfig {
  const OptimizerConfig({
    this.beamWidth = 24,
    this.cpuTopK = 12,
    this.gpuTopK = 12,
    this.mbPerSocket = 4,
    this.ramPerDdr = 4,
    this.ssdTopK = 4,
    this.psuTopK = 9,
    this.caseTopK = 5,
    this.localSearchSeeds = 4,
    this.maxRefineRounds = 4,
    this.maxEvaluations = 160,
    this.finalTopK = 3,
  });

  final int beamWidth;
  final int cpuTopK;
  final int gpuTopK;
  final int mbPerSocket;
  final int ramPerDdr;
  final int ssdTopK;
  final int psuTopK;
  final int caseTopK;
  final int localSearchSeeds;
  final int maxRefineRounds;
  final int maxEvaluations;
  final int finalTopK;
}

/// 分层候选池
class CandidatePool {
  const CandidatePool({
    required this.cpus,
    required this.gpus,
    required this.motherboards,
    required this.rams,
    required this.storages,
    required this.psus,
    required this.cases,
    required this.explorationIds,
  });

  final List<IndexedPart> cpus;
  final List<IndexedPart> gpus;
  final List<IndexedPart> motherboards;
  final List<IndexedPart> rams;
  final List<IndexedPart> storages;
  final List<IndexedPart> psus;
  final List<IndexedPart> cases;
  final List<String> explorationIds;

  List<String> get allShortlistedIds => [
        for (final p in cpus) p.id,
        for (final p in gpus) p.id,
        for (final p in motherboards) p.id,
        for (final p in rams) p.id,
        for (final p in storages) p.id,
        for (final p in psus) p.id,
        for (final p in cases) p.id,
      ];
}

/// 优化器单次搜索结果
class OptimizerOutput {
  const OptimizerOutput({
    required this.selected,
    required this.evaluatedCount,
    required this.bestOverall,
    required this.allEvaluated,
    required this.pool,
    this.shortfallHint,
  });

  final List<RankedPlan> selected;
  final int evaluatedCount;
  final RankedPlan? bestOverall;
  final List<RankedPlan> allEvaluated;
  final CandidatePool pool;
  final String? shortfallHint;
}

/// 预索引的硬件库（构造一次可跨多轮搜索与追问复用）
class CatalogIndex {
  CatalogIndex(List<HardwareSpec> rawLibrary)
      : library = matchIndexOf(rawLibrary) != null
            ? rawLibrary
            : List<HardwareSpec>.unmodifiable(rawLibrary) {
    matchIndex = registerImmutableMatchIndex(library);
    final all = [for (final s in library) IndexedPart(s)];
    byId = {for (final p in all) p.id: p};
    cpus = all.where((p) => p.category == 'CPU').toList();
    gpus = all.where((p) => p.category == '显卡').toList();
    motherboards = all.where((p) => p.category == '主板').toList();
    rams = all.where((p) => p.category == '内存').toList();
    storages = all.where((p) => p.category == '硬盘' && !p.isHdd).toList();
    psus = all.where((p) => p.category == '电源').toList();
    cases = all.where((p) => p.category == '机箱').toList();
  }

  final List<HardwareSpec> library;
  late final HardwareMatchIndex matchIndex;
  late final Map<String, IndexedPart> byId;
  late final List<IndexedPart> cpus;
  late final List<IndexedPart> gpus;
  late final List<IndexedPart> motherboards;
  late final List<IndexedPart> rams;
  late final List<IndexedPart> storages;
  late final List<IndexedPart> psus;
  late final List<IndexedPart> cases;
}

/// 本地组合优化器：强兼容剪枝 + 分层候选池 + Beam Search + 多起点联合局部搜索 + Pareto 筛选
class BuildOptimizer {
  BuildOptimizer({
    required this.index,
    this.config = const OptimizerConfig(),
  });

  final CatalogIndex index;
  final OptimizerConfig config;

  /// 构建分层多样候选池（预算引导比例只作排序参考，绝不作硬截断）
  CandidatePool buildCandidatePool(
    AgentRequest req,
    PriceEngine prices, {
    Map<String, String> lockedPartIds = const {},
    Map<String, String> previousPartIds = const {},
    int? maxMidTotalYuan,
  }) {
    final reqBudget = (req.budget ?? 6000).toDouble();
    final budget = maxMidTotalYuan != null
        ? math.min(reqBudget, maxMidTotalYuan.toDouble())
        : reqBudget;
    final (cpuShare, gpuShare) = _budgetGuideShares(req);
    final cpuGuide = budget * cpuShare;
    final gpuGuide = budget * gpuShare;
    final reqMaxBudgetYuan = req.maxBudget > 0 ? req.maxBudget.toDouble() : reqBudget;
    final maxBudgetYuan = maxMidTotalYuan != null
        ? math.min(reqMaxBudgetYuan, maxMidTotalYuan.toDouble())
        : reqMaxBudgetYuan;

    // 探索池：收集满足硬约束但缺价（含缺二手/散片轨）的高潜力 CPU/GPU，避免饿死
    final explorationIds = <String>[];
    PriceQuote slotQuote(String slot, IndexedPart p) => prices.quoteFor(
          p.id,
          allowedTracks: req.allowedTracksForSlot(slot),
        );

    // ---- 1) CPU 候选 ----
    final cpuTracks = req.allowedTracksForSlot('cpu');
    final wantCpuAltTrack = cpuTracks != null &&
        (cpuTracks.contains(PriceTrack.tray) || cpuTracks.contains(PriceTrack.used));
    final validCpus = <IndexedPart>[];
    final missingCpus = <IndexedPart>[];
    for (final c in index.cpus) {
      if (!req.allowsSalvageForSlot('cpu') && c.isSalvage) continue;
      if (!_cpuPassesHardFilter(c, req, lockedPartIds)) continue;
      final q = slotQuote('cpu', c);
      if (!q.isKnown && !req.own.contains('cpu')) {
        if (wantCpuAltTrack) {
          final baseQ = prices.quoteOf(c.id);
          if ((c.releaseYear ?? 0) >= 2021 &&
              (!baseQ.isKnown || baseQ.midYuan * 0.85 <= maxBudgetYuan * 0.78)) {
            missingCpus.add(c);
          }
        } else if ((c.releaseYear ?? 0) >= 2023 && explorationIds.length < 4) {
          explorationIds.add(c.id);
        }
        continue;
      }
      final cpuCapRatio = req.isAggressive ? 0.78 : 0.72;
      if (!req.own.contains('cpu') && q.midYuan > maxBudgetYuan * cpuCapRatio) {
        continue;
      }
      validCpus.add(c);
    }
    if (missingCpus.isNotEmpty) {
      missingCpus.sort((a, b) => _cpuHeuristic(b, req).compareTo(_cpuHeuristic(a, req)));
      for (final c in missingCpus.take(4)) {
        if (!explorationIds.contains(c.id)) explorationIds.add(c.id);
      }
    }
    final cpus = _pickDiverseParts(
      validCpus,
      limit: config.cpuTopK,
      quoteOf: (p) => slotQuote('cpu', p),
      guideYuan: cpuGuide,
      perfOf: (p) => _cpuHeuristic(p, req),
      mustKeepIds: {
        if (lockedPartIds['cpu'] != null) lockedPartIds['cpu']!,
        if (previousPartIds['cpu'] != null) previousPartIds['cpu']!,
      },
      specialistFilter: (p) => p.isX3d || (req.isOfficeIgpu && p.hasIgpu),
    );

    // ---- 2) GPU 候选 ----
    final gpus = <IndexedPart>[];
    if (!req.isOfficeIgpu) {
      final gpuTracks = req.allowedTracksForSlot('gpu');
      final wantGpuUsedTrack =
          gpuTracks != null && gpuTracks.contains(PriceTrack.used);
      final validGpus = <IndexedPart>[];
      final missingGpus = <IndexedPart>[];
      for (final g in index.gpus) {
        if (!req.allowsSalvageForSlot('gpu') && g.isSalvage) continue;
        if (!_gpuPassesHardFilter(g, req, lockedPartIds)) continue;
        final q = slotQuote('gpu', g);
        if (!q.isKnown && !req.own.contains('gpu')) {
          if (wantGpuUsedTrack) {
            final baseQ = prices.quoteOf(g.id);
            if ((g.releaseYear ?? 0) >= 2020 &&
                (!baseQ.isKnown || baseQ.midYuan * 0.72 <= maxBudgetYuan * 0.85)) {
              missingGpus.add(g);
            }
          } else if ((g.releaseYear ?? 0) >= 2024 && explorationIds.length < 8) {
            explorationIds.add(g.id);
          }
          continue;
        }
        final gpuCapRatio = req.isAggressive ? 0.85 : 0.78;
        if (!req.own.contains('gpu') && q.midYuan > maxBudgetYuan * gpuCapRatio) {
          continue;
        }
        validGpus.add(g);
      }
      if (missingGpus.isNotEmpty) {
        missingGpus.sort((a, b) => _gpuHeuristic(b, req).compareTo(_gpuHeuristic(a, req)));
        for (final g in missingGpus.take(4)) {
          if (!explorationIds.contains(g.id)) explorationIds.add(g.id);
        }
      }
      gpus.addAll(_pickDiverseParts(
        validGpus,
        limit: config.gpuTopK,
        quoteOf: (p) => slotQuote('gpu', p),
        guideYuan: gpuGuide,
        perfOf: (p) => _gpuHeuristic(p, req),
        mustKeepIds: {
          if (lockedPartIds['gpu'] != null) lockedPartIds['gpu']!,
          if (previousPartIds['gpu'] != null) previousPartIds['gpu']!,
        },
        specialistFilter: (p) => (p.vramGb ?? 0) >= 16,
      ));
    }

    // ---- 3) 主板候选（按已选 CPU 出现的插槽分层保留）----
    final activeSockets = {
      for (final c in cpus)
        if (c.socket != null) c.socket!,
    };
    final motherboards = <IndexedPart>[];
    for (final sock in activeSockets) {
      final bySock = index.motherboards.where((m) {
        if (!req.allowsSalvageForSlot('motherboard') && m.isSalvage) return false;
        if (m.socket != sock) return false;
        if (lockedPartIds['motherboard'] != null &&
            req.lock.contains('motherboard') &&
            m.id != lockedPartIds['motherboard']) {
          return false;
        }
        final q = slotQuote('motherboard', m);
        return q.isKnown || req.own.contains('motherboard');
      }).toList()
        ..sort((a, b) =>
            _mbScore(a, (p) => slotQuote('motherboard', p), req)
                .compareTo(_mbScore(b, (p) => slotQuote('motherboard', p), req)));
      motherboards.addAll(bySock.take(config.mbPerSocket));
    }
    _ensureIncluded(motherboards, index.byId[lockedPartIds['motherboard']]);
    _ensureIncluded(motherboards, index.byId[previousPartIds['motherboard']]);

    // ---- 4) 内存候选（按 DDR 代别分层；≥2500 元现代装机默认至少 16GB，避免 8GB 单条挤占 Beam）----
    final defaultMinRamGb =
        (req.exactRamGb == null && req.minRamGb == null && reqBudget >= 2500)
            ? 16
            : req.minRamGb;
    final rams = <IndexedPart>[];
    final ddrList = req.allowsSalvageForSlot('ram')
        ? const ['DDR5', 'DDR4', 'DDR3']
        : const ['DDR5', 'DDR4'];
    for (final ddr in ddrList) {
      final list = index.rams.where((r) {
        if (!req.allowsSalvageForSlot('ram') && r.isSalvage) return false;
        if (r.ddr != ddr) return false;
        if (req.exactRamGb != null && r.ramGb != req.exactRamGb) return false;
        if (defaultMinRamGb != null && (r.ramGb ?? 0) < defaultMinRamGb) {
          return false;
        }
        if (lockedPartIds['ram'] != null &&
            req.lock.contains('ram') &&
            r.id != lockedPartIds['ram']) {
          return false;
        }
        final q = slotQuote('ram', r);
        return q.isKnown || req.own.contains('ram');
      }).toList()
        ..sort((a, b) =>
            slotQuote('ram', a).midFen.compareTo(slotQuote('ram', b).midFen));
      // 保留不同容量档与 ECC/普条分档（避免服务器 ECC 16G 挤掉普通 16G）
      final byCap = <String, IndexedPart>{};
      for (final r in list) {
        byCap.putIfAbsent('${r.ramGb ?? 0}|${r.isEccRam}', () => r);
      }
      final picked = byCap.values.toList();
      for (final r in list) {
        if (picked.length >= config.ramPerDdr) break;
        if (!picked.any((x) => x.id == r.id)) picked.add(r);
      }
      rams.addAll(picked.take(config.ramPerDdr));
    }
    _ensureIncluded(rams, index.byId[lockedPartIds['ram']]);
    _ensureIncluded(rams, index.byId[previousPartIds['ram']]);

    // ---- 5) 硬盘候选 ----
    final allow128SalvageSsd =
        req.allowsSalvageForSlot('storage') &&
        (req.isAggressive || req.isBootGoal || reqBudget <= 600);
    final validSsds = index.storages.where((s) {
      if (!req.allowsSalvageForSlot('storage') && s.isSalvage) return false;
      if (s.id == 'ssd_salvage_128gb' && !allow128SalvageSsd) return false;
      if (req.exactSsdGb != null && ((s.ssdGb ?? 0) - req.exactSsdGb!).abs() > 128) {
        return false;
      }
      if (req.minSsdGb != null && (s.ssdGb ?? 0) < req.minSsdGb! - 64) {
        return false;
      }
      if (lockedPartIds['storage'] != null &&
          req.lock.contains('storage') &&
          s.id != lockedPartIds['storage']) {
        return false;
      }
      final q = slotQuote('storage', s);
      return q.isKnown || req.own.contains('storage');
    }).toList()
      ..sort((a, b) =>
          slotQuote('storage', a).midFen.compareTo(slotQuote('storage', b).midFen));
    final ssdByCap = <int, IndexedPart>{};
    for (final s in validSsds) {
      ssdByCap.putIfAbsent(s.ssdGb ?? 0, () => s);
    }
    final storages = ssdByCap.values.take(config.ssdTopK).toList();
    for (final s in validSsds) {
      if (storages.length >= config.ssdTopK) break;
      if (!storages.any((x) => x.id == s.id)) storages.add(s);
    }
    _ensureIncluded(storages, index.byId[lockedPartIds['storage']]);
    _ensureIncluded(storages, index.byId[previousPartIds['storage']]);

    // ---- 6) 电源候选（覆盖各功率档最划算款）----
    final validPsus = index.psus.where((p) {
      if (!req.allowsSalvageForSlot('psu') && p.isSalvage) return false;
      if (lockedPartIds['psu'] != null &&
          req.lock.contains('psu') &&
          p.id != lockedPartIds['psu']) {
        return false;
      }
      final q = slotQuote('psu', p);
      return q.isKnown || req.own.contains('psu');
    }).toList()
      ..sort((a, b) =>
          slotQuote('psu', a).midFen.compareTo(slotQuote('psu', b).midFen));
    final psuByTier = <int, IndexedPart>{};
    for (final p in validPsus) {
      final w = p.psuWatts ?? 0;
      final bucket = (w ~/ 100) * 100;
      psuByTier.putIfAbsent(bucket, () => p);
    }
    final psus = psuByTier.values.toList()
      ..sort((a, b) => (a.psuWatts ?? 0).compareTo(b.psuWatts ?? 0));
    if (psus.length > config.psuTopK) {
      psus.removeRange(config.psuTopK, psus.length);
    }
    _ensureIncluded(psus, index.byId[lockedPartIds['psu']]);
    _ensureIncluded(psus, index.byId[previousPartIds['psu']]);

    // ---- 7) 机箱候选（同时保留 MATX 与 ATX 支持，兼顾白色/海景房偏好）----
    final allowOpenFrame =
        req.allowsSalvageForSlot('case') &&
        (req.isAggressive || req.isBootGoal || reqBudget <= 450);
    final validCases = index.cases.where((c) {
      if (!req.allowsSalvageForSlot('case') && c.isSalvage) return false;
      if (c.id == 'case_salvage_openframe' && !allowOpenFrame) return false;
      if (lockedPartIds['case'] != null &&
          req.lock.contains('case') &&
          c.id != lockedPartIds['case']) {
        return false;
      }
      final q = slotQuote('case', c);
      return q.isKnown || req.own.contains('case');
    }).toList()
      ..sort((a, b) =>
          slotQuote('case', a).midFen.compareTo(slotQuote('case', b).midFen));

    final cases = <IndexedPart>[];
    // 至少覆盖 M-ATX 低价款、ATX 支持款、偏好款
    void takeFirst(bool Function(IndexedPart) test) {
      for (final c in validCases) {
        if (test(c) && !cases.any((x) => x.id == c.id)) {
          cases.add(c);
          return;
        }
      }
    }

    takeFirst((c) => c.caseSupportedForms.contains('MATX'));
    takeFirst((c) => c.caseSupportedForms.contains('ATX'));
    if (req.pref.contains('panorama')) takeFirst((c) => c.isPanorama);
    if (req.pref.contains('white')) takeFirst((c) => c.isWhite);
    for (final c in validCases) {
      if (cases.length >= config.caseTopK) break;
      if (!cases.any((x) => x.id == c.id)) cases.add(c);
    }
    _ensureIncluded(cases, index.byId[lockedPartIds['case']]);
    final prevCase = index.byId[previousPartIds['case']];
    if (prevCase != null &&
        (prevCase.id != 'case_salvage_openframe' || allowOpenFrame)) {
      _ensureIncluded(cases, prevCase);
    }

    return CandidatePool(
      cpus: cpus,
      gpus: gpus,
      motherboards: motherboards,
      rams: rams,
      storages: storages,
      psus: psus,
      cases: cases,
      explorationIds: explorationIds,
    );
  }

  /// 执行完整本地寻优（Beam Search + 多起点单件与联合局部搜索 + Pareto 筛选）
  OptimizerOutput search({
    required AgentRequest req,
    required PriceEngine prices,
    CandidatePool? customPool,
    Map<String, String> lockedPartIds = const {},
    Map<String, String> previousPartIds = const {},
    Map<String, double>? frozenRefP90,
    bool disableValueWeight = false,
    int? evaluationBudget,
    Map<String, RadarSummary>? sharedRadarCache,
    List<FloorCandidate> guaranteedSeeds = const [],
    int? maxMidTotalYuan,
  }) {
    final pool = customPool ??
        buildCandidatePool(
          req,
          prices,
          lockedPartIds: lockedPartIds,
          previousPartIds: previousPartIds,
          maxMidTotalYuan: maxMidTotalYuan,
        );

    final maxEval = evaluationBudget ?? config.maxEvaluations;
    final seenKeys = <String>{};
    final evaluated = <RankedPlan>[];
    final radarCache = sharedRadarCache ?? <String, RadarSummary>{};
    final strictMidCapFen =
        (maxMidTotalYuan != null && maxMidTotalYuan > 0) ? maxMidTotalYuan * 100 : null;

    final salvageCooler = req.allowSalvage && (req.budget ?? 6000) <= 1800;
    final trackTag = req.slotTracks.isEmpty && !req.ban.contains('used')
        ? ''
        : '|t:${req.slotTracks.entries.map((e) => '${e.key}=${e.value.map((t) => t.wire).join(",")}').join(";")}${req.ban.contains("used") ? "|nu" : ""}';

    int quickPartFen(String slot, IndexedPart p) => req.own.contains(slot)
        ? 0
        : prices
            .quoteFor(p.id, allowedTracks: req.allowedTracksForSlot(slot))
            .midFen;

    // 辅助函数：对完整候选调用冻结版 DIYAss-2.0 并按 PlanRanker 记分
    void evaluateComplete({
      required IndexedPart cpu,
      IndexedPart? gpu,
      required IndexedPart mb,
      required IndexedPart ram,
      required IndexedPart ssd,
      required IndexedPart psu,
      required IndexedPart pcCase,
    }) {
      if (evaluated.length >= maxEval) return;
      final cooler = deriveCoolerPreset(
        cpu.spec,
        banAio: req.banAio,
        preferQuiet: req.preferQuiet,
        heavyMultiLoad: req.heavyMultiLoad,
        caseMaxCoolerMm: pcCase.caseMaxCoolerMm,
        salvageMode: salvageCooler,
      );
      if (strictMidCapFen != null) {
        final quickMidFen = quickPartFen('cpu', cpu) +
            (gpu == null ? 0 : quickPartFen('gpu', gpu)) +
            quickPartFen('motherboard', mb) +
            quickPartFen('ram', ram) +
            quickPartFen('storage', ssd) +
            quickPartFen('psu', psu) +
            quickPartFen('case', pcCase) +
            cooler.preset.midYuan * 100;
        if (quickMidFen > strictMidCapFen) return;
      }
      final key = buildPlanKey(
        cpuId: cpu.id,
        gpuId: gpu?.id,
        mbId: mb.id,
        ramId: ram.id,
        ssdId: ssd.id,
        psuId: psu.id,
        caseId: pcCase.id,
        coolerId: cooler.preset.id,
      );
      if (!seenKeys.add(key)) return;

      final cacheKey = '$key@${prices.version}$trackTag';
      final plan = assembleBuildPlan(
        name: 'candidate',
        cpu: cpu,
        gpu: gpu,
        motherboard: mb,
        ram: ram,
        storage: ssd,
        psu: psu,
        pcCase: pcCase,
        cooler: cooler,
        priceEngine: prices,
        ownedSlots: req.own,
        req: req,
      );
      // index.library 已绑定不可变 HardwareMatchIndex（精确型号 O(1) 哈希直中），省去每候选重建小列表与重复规范化
      final radar = radarCache.putIfAbsent(
        cacheKey,
        () => computeRadarSummary(plan, index.library),
      );
      final ranked = PlanRanker.evaluateAndRank(
        cpu: cpu,
        gpu: gpu,
        motherboard: mb,
        ram: ram,
        storage: ssd,
        psu: psu,
        pcCase: pcCase,
        cooler: cooler,
        req: req,
        priceEngine: prices,
        radar: radar,
        lockedPartIds: lockedPartIds,
        previousPartIds: previousPartIds,
        frozenRefP90: frozenRefP90,
        disableValueWeight: disableValueWeight,
      );
      evaluated.add(ranked);
    }

    // 优先注入 FeasibilityEngine 已验证的可行门槛种子，保证「门槛找到可行解 => 优化器绝不返回空」
    for (final seed in guaranteedSeeds) {
      evaluateComplete(
        cpu: seed.cpu,
        gpu: seed.gpu,
        mb: seed.motherboard,
        ram: seed.ram,
        ssd: seed.storage,
        psu: seed.psu,
        pcCase: seed.pcCase,
      );
    }

    if (pool.cpus.isEmpty ||
        pool.motherboards.isEmpty ||
        pool.rams.isEmpty ||
        pool.storages.isEmpty ||
        pool.psus.isEmpty ||
        pool.cases.isEmpty ||
        (!req.isOfficeIgpu && pool.gpus.isEmpty)) {
      if (evaluated.isNotEmpty) {
        evaluated.sort(PlanRanker.compare);
        final selected = PlanRanker.selectDiverse(
          evaluated,
          req,
          limit: config.finalTopK,
        );
        return OptimizerOutput(
          selected: selected,
          evaluatedCount: evaluated.length,
          bestOverall: selected.isNotEmpty ? selected.first : evaluated.first,
          allEvaluated: evaluated,
          pool: pool,
        );
      }
      return OptimizerOutput(
        selected: const [],
        evaluatedCount: 0,
        bestOverall: null,
        allEvaluated: const [],
        pool: pool,
        shortfallHint: '满足当前条件的硬件候选不足，可适当放宽预算或约束',
      );
    }

    final reqMaxBudgetFen = req.maxBudget > 0 ? req.maxBudget * 100 : 1 << 30;
    final maxBudgetFen = strictMidCapFen != null
        ? math.min(reqMaxBudgetFen, strictMidCapFen)
        : reqMaxBudgetFen;
    int partFen(String slot, IndexedPart p) => req.own.contains(slot)
        ? 0
        : prices
            .quoteFor(p.id, allowedTracks: req.allowedTracksForSlot(slot))
            .midFen;

    final minSsdFen = pool.storages.map((s) => partFen('storage', s)).reduce(math.min);
    final minPsuFen = pool.psus.map((p) => partFen('psu', p)).reduce(math.min);
    final minCaseFen = pool.cases.map((c) => partFen('case', c)).reduce(math.min);
    final minGpuFen = req.isOfficeIgpu
        ? 0
        : pool.gpus.map((g) => partFen('gpu', g)).reduce(math.min);

    // ---- 1) Beam Search：分层构建 ----
    // Layer 1: CPU + 主板 + 内存 平台种子
    final platSeeds = <_Partial>[];
    for (final cpu in pool.cpus) {
      final cooler = deriveCoolerPreset(
        cpu.spec,
        banAio: req.banAio,
        preferQuiet: req.preferQuiet,
        heavyMultiLoad: req.heavyMultiLoad,
        salvageMode: salvageCooler,
      );
      if (req.banAio && cooler.preset.isAio) continue;
      final cpuCost = partFen('cpu', cpu) + cooler.preset.midYuan * 100;

      for (final mb in pool.motherboards) {
        if (cpu.socket != null && mb.socket != null && cpu.socket != mb.socket) {
          continue;
        }
        final mbCost = partFen('motherboard', mb);
        for (final ram in pool.rams) {
          if (!platformHardCompatible(cpu, mb, ram)) continue;
          final cost = cpuCost + mbCost + partFen('ram', ram);
          if (cost + minGpuFen + minSsdFen + minPsuFen + minCaseFen > maxBudgetFen) {
            continue;
          }
          final ramGb = ram.ramGb ?? 16;
          final ramBonus = (req.isAggressive && req.allowSalvage)
              ? (ramGb >= 32
                  ? 0.08
                  : ramGb >= 16
                      ? 0.04
                      : 0.0)
              : (ramGb >= 32
                  ? 0.22
                  : ramGb >= 16
                      ? 0.14
                      : 0.0);
          final costDrag = req.isAggressive ? 0.12 : 0.18;
          final h = _cpuHeuristic(cpu, req) +
              ramBonus -
              (cost / math.max(1, maxBudgetFen)) * costDrag;
          platSeeds.add(_Partial(
            cpu: cpu,
            mb: mb,
            ram: ram,
            cooler: cooler,
            costFen: cost,
            heuristic: h,
          ));
        }
      }
    }

    // 多样化保留 Beam（防止 24 个全挤在同 1 颗 CPU 上）
    var beam = _diverseBeam(
      platSeeds,
      width: config.beamWidth,
      groupKey: (p) => p.cpu.id,
      maxPerGroup: 4,
    );

    // 如果严格预算下没有任何平台可行，放宽到 1.25x 生成诊断用超预算方案（等级 D）
    if (beam.isEmpty) {
      final softCap = (maxBudgetFen * 1.25).round();
      for (final cpu in pool.cpus) {
        final cooler = deriveCoolerPreset(
          cpu.spec,
          banAio: req.banAio,
          preferQuiet: req.preferQuiet,
          heavyMultiLoad: req.heavyMultiLoad,
          salvageMode: salvageCooler,
        );
        for (final mb in pool.motherboards) {
          for (final ram in pool.rams) {
            if (!platformHardCompatible(cpu, mb, ram)) continue;
            final cost = partFen('cpu', cpu) +
                cooler.preset.midYuan * 100 +
                partFen('motherboard', mb) +
                partFen('ram', ram);
            if (cost + minGpuFen + minSsdFen + minPsuFen + minCaseFen > softCap) {
              continue;
            }
            platSeeds.add(_Partial(
              cpu: cpu,
              mb: mb,
              ram: ram,
              cooler: cooler,
              costFen: cost,
              heuristic: -cost.toDouble(),
            ));
          }
        }
      }
      beam = _diverseBeam(
        platSeeds,
        width: config.beamWidth,
        groupKey: (p) => p.cpu.id,
        maxPerGroup: 4,
      );
    }

    // Layer 2: GPU（核显路线跳过）
    if (!req.isOfficeIgpu) {
      final next = <_Partial>[];
      final capBound = beam.isNotEmpty &&
              beam.first.costFen + minGpuFen + minSsdFen + minPsuFen + minCaseFen <=
                  maxBudgetFen
          ? maxBudgetFen
          : (maxBudgetFen * 1.25).round();
      for (final p in beam) {
        for (final gpu in pool.gpus) {
          final gCost = partFen('gpu', gpu);
          final cost = p.costFen + gCost;
          if (cost + minSsdFen + minPsuFen + minCaseFen > capBound) continue;
          final h = _corePairHeuristic(p.cpu, gpu, p.ram, req);
          next.add(p.copyWith(gpu: gpu, costFen: cost, heuristic: h));
        }
      }
      beam = _diverseBeam(
        next,
        width: config.beamWidth,
        groupKey: (p) => '${p.cpu.id}|${p.gpu?.id}',
        maxPerGroup: 2,
      );
    }

    // 为每条 Beam 补齐 SSD + 合适电源 + 兼容机箱并进入完整评价
    for (final p in beam) {
      final ssd = _pickBestSsd(
        pool.storages,
        maxBudgetFen - p.costFen - minPsuFen - minCaseFen,
        partFen,
        req,
      );
      if (ssd == null) continue;
      final psu = _pickBestPsu(
        pool.psus,
        p.cpu,
        p.gpu,
        maxBudgetFen - p.costFen - partFen('storage', ssd) - minCaseFen,
        partFen,
      );
      if (psu == null) continue;
      final box = _pickBestCase(
        pool.cases,
        p.mb,
        p.cooler,
        maxBudgetFen -
            p.costFen -
            partFen('storage', ssd) -
            partFen('psu', psu),
        partFen,
        req,
      );
      if (box == null) continue;
      evaluateComplete(
        cpu: p.cpu,
        gpu: p.gpu,
        mb: p.mb,
        ram: p.ram,
        ssd: ssd,
        psu: psu,
        pcCase: box,
      );
    }

    // 额外注入上轮方案（追问场景：保证从原配置出发做低 ChangeCost 局部搜索）
    if (previousPartIds.isNotEmpty) {
      final prevCpu = index.byId[previousPartIds['cpu']];
      final prevGpu = previousPartIds['gpu'] != null
          ? index.byId[previousPartIds['gpu']]
          : null;
      final prevMb = index.byId[previousPartIds['motherboard']];
      final prevRam = index.byId[previousPartIds['ram']];
      final prevSsd = index.byId[previousPartIds['storage']];
      final prevPsu = index.byId[previousPartIds['psu']];
      final prevCase = index.byId[previousPartIds['case']];
      if (prevCpu != null &&
          prevMb != null &&
          prevRam != null &&
          prevSsd != null &&
          prevPsu != null &&
          prevCase != null &&
          pool.cases.any((c) => c.id == prevCase.id)) {
        evaluateComplete(
          cpu: prevCpu,
          gpu: req.isOfficeIgpu ? null : prevGpu,
          mb: prevMb,
          ram: prevRam,
          ssd: prevSsd,
          psu: prevPsu,
          pcCase: prevCase,
        );
      }
    }

    // ---- 2) 多起点局部搜索（单件替换 + 联合替换）----
    for (var round = 0; round < config.maxRefineRounds; round++) {
      if (evaluated.length >= maxEval || evaluated.isEmpty) break;
      evaluated.sort(PlanRanker.compare);
      final beforeBest = evaluated.first;
      final seeds = _diverseTopSeeds(evaluated, config.localSearchSeeds);

      for (final seed in seeds) {
        if (evaluated.length >= maxEval) break;

        // 2a) 单项替换：电源（优先修供电风险）、GPU、CPU、内存、主板、SSD、机箱
        final seedBudgetOk = seed.midTotalFen <= maxBudgetFen;
        for (final psu in pool.psus) {
          if (psu.id == seed.psu.id) continue;
          if (seedBudgetOk &&
              seed.midTotalFen - partFen('psu', seed.psu) + partFen('psu', psu) >
                  maxBudgetFen) {
            continue;
          }
          evaluateComplete(
            cpu: seed.cpu,
            gpu: seed.gpu,
            mb: seed.motherboard,
            ram: seed.ram,
            ssd: seed.storage,
            psu: psu,
            pcCase: seed.pcCase,
          );
        }
        if (!req.isOfficeIgpu) {
          final seedGpuFen = seed.gpu != null ? partFen('gpu', seed.gpu!) : 0;
          for (final gpu in pool.gpus) {
            if (gpu.id == seed.gpu?.id) continue;
            if (seedBudgetOk &&
                seed.midTotalFen - seedGpuFen + partFen('gpu', gpu) >
                    maxBudgetFen) {
              continue;
            }
            evaluateComplete(
              cpu: seed.cpu,
              gpu: gpu,
              mb: seed.motherboard,
              ram: seed.ram,
              ssd: seed.storage,
              psu: seed.psu,
              pcCase: seed.pcCase,
            );
          }
        }
        final seedCpuWithCoolerFen =
            partFen('cpu', seed.cpu) + seed.cooler.preset.midYuan * 100;
        for (final cpu in pool.cpus) {
          if (cpu.id == seed.cpu.id) continue;
          if (cpu.socket != seed.motherboard.socket) continue;
          if (seedBudgetOk &&
              seed.midTotalFen - seedCpuWithCoolerFen + partFen('cpu', cpu) >
                  maxBudgetFen) {
            continue;
          }
          evaluateComplete(
            cpu: cpu,
            gpu: seed.gpu,
            mb: seed.motherboard,
            ram: seed.ram,
            ssd: seed.storage,
            psu: seed.psu,
            pcCase: seed.pcCase,
          );
        }
        for (final ram in pool.rams) {
          if (ram.id == seed.ram.id) continue;
          if (!platformHardCompatible(seed.cpu, seed.motherboard, ram)) continue;
          if (seedBudgetOk &&
              seed.midTotalFen - partFen('ram', seed.ram) + partFen('ram', ram) >
                  maxBudgetFen) {
            continue;
          }
          evaluateComplete(
            cpu: seed.cpu,
            gpu: seed.gpu,
            mb: seed.motherboard,
            ram: ram,
            ssd: seed.storage,
            psu: seed.psu,
            pcCase: seed.pcCase,
          );
        }
        for (final box in pool.cases) {
          if (box.id == seed.pcCase.id) continue;
          if (seedBudgetOk &&
              seed.midTotalFen -
                      partFen('case', seed.pcCase) +
                      partFen('case', box) >
                  maxBudgetFen) {
            continue;
          }
          evaluateComplete(
            cpu: seed.cpu,
            gpu: seed.gpu,
            mb: seed.motherboard,
            ram: seed.ram,
            ssd: seed.storage,
            psu: seed.psu,
            pcCase: box,
          );
        }
        for (final ssd in pool.storages) {
          if (ssd.id == seed.storage.id) continue;
          if (seedBudgetOk &&
              seed.midTotalFen -
                      partFen('storage', seed.storage) +
                      partFen('storage', ssd) >
                  maxBudgetFen) {
            continue;
          }
          evaluateComplete(
            cpu: seed.cpu,
            gpu: seed.gpu,
            mb: seed.motherboard,
            ram: seed.ram,
            ssd: ssd,
            psu: seed.psu,
            pcCase: seed.pcCase,
          );
        }
        for (final mb in pool.motherboards) {
          if (mb.id == seed.motherboard.id) continue;
          if (!platformHardCompatible(seed.cpu, mb, seed.ram)) continue;
          if (seedBudgetOk &&
              seed.midTotalFen -
                      partFen('motherboard', seed.motherboard) +
                      partFen('motherboard', mb) >
                  maxBudgetFen) {
            continue;
          }
          evaluateComplete(
            cpu: seed.cpu,
            gpu: seed.gpu,
            mb: mb,
            ram: seed.ram,
            ssd: seed.storage,
            psu: seed.psu,
            pcCase: seed.pcCase,
          );
        }

        // 2b) 联合替换：跳出预算局部最优（CPU+GPU 反向联动、GPU+电源联动、跨平台替换）
        if (!req.isOfficeIgpu && seed.gpu != null) {
          final seedCpuFen = partFen('cpu', seed.cpu);
          final seedGpuFen = partFen('gpu', seed.gpu!);

          // CPU 降/升一档 + GPU 升/降一档
          final altCpus = pool.cpus
              .where((c) => c.id != seed.cpu.id && c.socket == seed.motherboard.socket)
              .take(4);
          final altGpus = pool.gpus.where((g) => g.id != seed.gpu!.id).take(5);
          for (final c in altCpus) {
            final dCpu = partFen('cpu', c) - seedCpuFen;
            for (final g in altGpus) {
              final dGpu = partFen('gpu', g) - seedGpuFen;
              // 至少一方降价一方升价，或者换更高档配对
              if ((dCpu > 0 && dGpu > 0) ||
                  seed.midTotalFen + dCpu + dGpu > maxBudgetFen) {
                continue;
              }
              final adjPsu = _pickBestPsu(
                pool.psus,
                c,
                g,
                maxBudgetFen - (seed.midTotalFen - partFen('psu', seed.psu) + dCpu + dGpu),
                partFen,
              ) ?? seed.psu;
              evaluateComplete(
                cpu: c,
                gpu: g,
                mb: seed.motherboard,
                ram: seed.ram,
                ssd: seed.storage,
                psu: adjPsu,
                pcCase: seed.pcCase,
              );
            }
          }

          // GPU + 电源同步升级/降级（解决如 9070XT + 750W -> 850W 电源不足）
          for (final g in pool.gpus) {
            if (g.id == seed.gpu!.id) continue;
            final dGpu = partFen('gpu', g) - seedGpuFen;
            for (final psu in pool.psus) {
              if (psu.id == seed.psu.id) continue;
              final dPsu = partFen('psu', psu) - partFen('psu', seed.psu);
              if (seed.midTotalFen + dGpu + dPsu > maxBudgetFen) continue;
              evaluateComplete(
                cpu: seed.cpu,
                gpu: g,
                mb: seed.motherboard,
                ram: seed.ram,
                ssd: seed.storage,
                psu: psu,
                pcCase: seed.pcCase,
              );
            }
          }

          // 激进模式联动：在满足内存/固态下限前提下，精简内存/固态/机箱换更强显卡
          if (req.isAggressive) {
            final cheapRam = pool.rams
                .where((r) => platformHardCompatible(seed.cpu, seed.motherboard, r))
                .toList()
              ..sort((a, b) => partFen('ram', a).compareTo(partFen('ram', b)));
            final rMin = cheapRam.isNotEmpty ? cheapRam.first : seed.ram;
            final sMin = pool.storages.first;
            final cMin = pool.cases
                .where((c) =>
                    seed.motherboard.boardForm == null ||
                    c.caseSupportedForms.isEmpty ||
                    c.caseSupportedForms.contains(seed.motherboard.boardForm))
                .firstOrNull ?? seed.pcCase;
            final savedFen = (partFen('ram', seed.ram) - partFen('ram', rMin)) +
                (partFen('storage', seed.storage) - partFen('storage', sMin)) +
                (partFen('case', seed.pcCase) - partFen('case', cMin));
            if (savedFen > 0) {
              for (final g in pool.gpus) {
                if (g.id == seed.gpu!.id) continue;
                final dGpu = partFen('gpu', g) - seedGpuFen;
                if (dGpu <= 0) continue;
                final remAfter =
                    maxBudgetFen - (seed.midTotalFen - savedFen - partFen('psu', seed.psu) + dGpu);
                final adjPsu = _pickBestPsu(
                      pool.psus,
                      seed.cpu,
                      g,
                      remAfter,
                      partFen,
                    ) ??
                    seed.psu;
                if (seed.midTotalFen -
                        savedFen +
                        dGpu -
                        partFen('psu', seed.psu) +
                        partFen('psu', adjPsu) >
                    maxBudgetFen) {
                  continue;
                }
                evaluateComplete(
                  cpu: seed.cpu,
                  gpu: g,
                  mb: seed.motherboard,
                  ram: rMin,
                  ssd: sMin,
                  psu: adjPsu,
                  pcCase: cMin,
                );
              }
            }
          }
        }

        // 跨平台联合替换（例如 AM4/LGA1700 <-> AM5，同时换 CPU + 主板 + 内存，仅保留预算内最优档）
        final nonPlatFen = (seed.gpu != null ? partFen('gpu', seed.gpu!) : 0) +
            partFen('storage', seed.storage) +
            partFen('psu', seed.psu);
        for (final mb in pool.motherboards) {
          if (mb.socket == seed.motherboard.socket) continue;
          final box = seed.pcCase.caseSupportedForms.contains(mb.boardForm)
              ? seed.pcCase
              : (pool.cases
                      .where((x) => x.caseSupportedForms.contains(mb.boardForm))
                      .firstOrNull ??
                  seed.pcCase);
          final platRams = pool.rams
              .where((r) =>
                  r.ddr == mb.ddr && (!r.isEccRam || mb.socket == 'LGA2011-3'))
              .toList()
            ..sort((a, b) => partFen('ram', a).compareTo(partFen('ram', b)));
          if (platRams.isEmpty) continue;
          final minRamFen = partFen('ram', platRams.first);
          final baseFen = nonPlatFen + partFen('case', box) + partFen('motherboard', mb);
          final platCpus = pool.cpus.where((c) {
            if (c.socket != mb.socket) return false;
            if (!seedBudgetOk) return true;
            final cooler = deriveCoolerPreset(
              c.spec,
              banAio: req.banAio,
              preferQuiet: req.preferQuiet,
              heavyMultiLoad: req.heavyMultiLoad,
              salvageMode: salvageCooler,
            );
            return baseFen + partFen('cpu', c) + cooler.preset.midYuan * 100 + minRamFen <=
                maxBudgetFen;
          }).toList()
            ..sort((a, b) => seedBudgetOk
                ? _cpuHeuristic(b, req).compareTo(_cpuHeuristic(a, req))
                : partFen('cpu', a).compareTo(partFen('cpu', b)));
          for (final c in platCpus.take(3)) {
            final cooler = deriveCoolerPreset(
              c.spec,
              banAio: req.banAio,
              preferQuiet: req.preferQuiet,
              heavyMultiLoad: req.heavyMultiLoad,
              salvageMode: salvageCooler,
            );
            for (final r in platRams.take(2)) {
              if (seedBudgetOk &&
                  baseFen +
                          partFen('cpu', c) +
                          cooler.preset.midYuan * 100 +
                          partFen('ram', r) >
                      maxBudgetFen) {
                continue;
              }
              evaluateComplete(
                cpu: c,
                gpu: seed.gpu,
                mb: mb,
                ram: r,
                ssd: seed.storage,
                psu: seed.psu,
                pcCase: box,
              );
            }
          }
        }
      }

      evaluated.sort(PlanRanker.compare);
      final afterBest = evaluated.first;
      // 本轮若无明显提升则提前收敛
      if (afterBest.grade == beforeBest.grade &&
          afterBest.jScore <= beforeBest.jScore + 1e-4) {
        break;
      }
    }

    evaluated.sort(PlanRanker.compare);

    // 最终电源修复：若排名前列方案存在电源低于建议目标，且预算内可平滑升级至达标电源，主动补入候选
    if (!req.lock.contains('psu') && !req.own.contains('psu')) {
      final topShortfalls = evaluated
          .where((e) => e.isFeasible && e.hasPsuShortfall && e.requiredPsuWatts > 0)
          .take(4)
          .toList();
      for (final plan in topShortfalls) {
        final curPsuFen = partFen('psu', plan.psu);
        final remForPsu = maxBudgetFen - (plan.midTotalFen - curPsuFen);
        final upgrades = pool.psus
            .where((p) =>
                p.id != plan.psu.id &&
                (p.psuWatts ?? 0) >= plan.requiredPsuWatts &&
                partFen('psu', p) <= remForPsu)
            .toList()
          ..sort((a, b) => partFen('psu', a).compareTo(partFen('psu', b)));
        if (upgrades.isNotEmpty) {
          // 电源修复允许突破常规评估计数，保障供电安全
          final bestUpgrade = upgrades.first;
          final key = buildPlanKey(
            cpuId: plan.cpu.id,
            gpuId: plan.gpu?.id,
            mbId: plan.motherboard.id,
            ramId: plan.ram.id,
            ssdId: plan.storage.id,
            psuId: bestUpgrade.id,
            caseId: plan.pcCase.id,
            coolerId: plan.cooler.preset.id,
          );
          if (seenKeys.add(key)) {
            final built = assembleBuildPlan(
              name: 'psu_repaired',
              cpu: plan.cpu,
              gpu: plan.gpu,
              motherboard: plan.motherboard,
              ram: plan.ram,
              storage: plan.storage,
              psu: bestUpgrade,
              pcCase: plan.pcCase,
              cooler: plan.cooler,
              priceEngine: prices,
              ownedSlots: req.own,
              req: req,
            );
            final miniLib = <HardwareSpec>[
              plan.cpu.spec,
              if (plan.gpu != null) plan.gpu!.spec,
              plan.motherboard.spec,
              plan.ram.spec,
              plan.storage.spec,
              bestUpgrade.spec,
              plan.pcCase.spec,
            ];
            final radar = radarCache.putIfAbsent(
              '$key@${prices.version}$trackTag',
              () => computeRadarSummary(built, miniLib),
            );
            evaluated.add(PlanRanker.evaluateAndRank(
              cpu: plan.cpu,
              gpu: plan.gpu,
              motherboard: plan.motherboard,
              ram: plan.ram,
              storage: plan.storage,
              psu: bestUpgrade,
              pcCase: plan.pcCase,
              cooler: plan.cooler,
              req: req,
              priceEngine: prices,
              radar: radar,
              lockedPartIds: lockedPartIds,
              previousPartIds: previousPartIds,
              frozenRefP90: frozenRefP90,
              disableValueWeight: disableValueWeight,
            ));
          }
        }
      }
      evaluated.sort(PlanRanker.compare);
    }

    final selected = PlanRanker.selectDiverse(
      evaluated,
      req,
      limit: config.finalTopK,
    );

    String? shortfall;
    if (selected.isEmpty) {
      final overBudget = evaluated
          .where((e) => e.grade == FeasibilityGrade.d)
          .toList()
        ..sort((a, b) => a.midTotalFen.compareTo(b.midTotalFen));
      if (overBudget.isNotEmpty && req.budget != null) {
        final cheapest = overBudget.first;
        final gap = (cheapest.midTotalYuan - req.budget!).round();
        shortfall = '当前需求下最低兼容配置约 ¥${cheapest.midTotalYuan.round()}，距离预算还差约 ¥$gap';
      } else {
        shortfall = '在当前搜索范围内未找到同时满足全部硬条件的配置，建议放宽部分限制';
      }
    }

    return OptimizerOutput(
      selected: selected,
      evaluatedCount: evaluated.length,
      bestOverall: evaluated.isNotEmpty ? evaluated.first : null,
      allEvaluated: evaluated,
      pool: pool,
      shortfallHint: shortfall,
    );
  }

  // ===== 启发式与辅助筛选 =====

  static (double cpu, double gpu) _budgetGuideShares(AgentRequest req) {
    if (req.isOfficeIgpu) return (0.35, 0.0);
    const table = {
      'aaa': (0.18, 0.48),
      'es': (0.28, 0.35),
      'vid': (0.25, 0.32),
      'ai': (0.16, 0.52),
      'gen': (0.23, 0.38),
      'off': (0.35, 0.0),
    };
    var c = 0.0;
    var g = 0.0;
    var sum = 0.0;
    for (final e in req.weights.entries) {
      final pair = table[e.key] ?? (0.23, 0.38);
      c += e.value * pair.$1;
      g += e.value * pair.$2;
      sum += e.value;
    }
    var cpuShare = sum <= 0 ? 0.23 : c / sum;
    var gpuShare = sum <= 0 ? 0.38 : g / sum;
    if (req.preferGpuFocus) {
      cpuShare = (cpuShare * 0.78).clamp(0.10, 0.35);
      gpuShare = (gpuShare * 1.28).clamp(0.35, 0.68);
    } else if (req.preferCpuFocus) {
      cpuShare = (cpuShare * 1.32).clamp(0.22, 0.50);
      gpuShare = (gpuShare * 0.78).clamp(0.18, 0.45);
    } else if (req.isAggressive) {
      cpuShare = (cpuShare + 0.04).clamp(0.16, 0.45);
      gpuShare = (gpuShare + 0.08).clamp(0.35, 0.65);
    }
    return (cpuShare, gpuShare);
  }

  static bool _cpuPassesHardFilter(
    IndexedPart c,
    AgentRequest req,
    Map<String, String> lockedPartIds,
  ) {
    if (req.lock.contains('cpu') &&
        lockedPartIds['cpu'] != null &&
        c.id != lockedPartIds['cpu']) {
      return false;
    }
    if (req.cpuVendor != null && c.vendorKey != req.cpuVendor) return false;
    if (req.ban.contains('intel_cpu') && c.vendorKey == 'intel') return false;
    if (req.ban.contains('amd_cpu') && c.vendorKey == 'amd') return false;
    if (req.isOfficeIgpu && !c.hasIgpu) return false;
    if (req.cpuModel != null &&
        !c.model.toLowerCase().contains(req.cpuModel!.toLowerCase())) {
      return false;
    }
    if (c.singleBench == null && c.multiBench == null) return false;
    return true;
  }

  static bool _gpuPassesHardFilter(
    IndexedPart g,
    AgentRequest req,
    Map<String, String> lockedPartIds,
  ) {
    if (req.lock.contains('gpu') &&
        lockedPartIds['gpu'] != null &&
        g.id != lockedPartIds['gpu']) {
      return false;
    }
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
    if (req.minVramGb != null && (g.vramGb ?? 0) < req.minVramGb!) return false;
    if (req.gpuModel != null &&
        !g.model.toLowerCase().contains(req.gpuModel!.toLowerCase())) {
      return false;
    }
    if (g.gpuBench == null) return false;
    return true;
  }

  static double _cpuHeuristic(IndexedPart c, AgentRequest req) {
    final s = (c.singleBench ?? 1200) / 2150.0;
    final m = math.pow((c.multiBench ?? 10000) / 34000.0, 0.75).toDouble();
    final x3dBoost = c.isX3d ? 1.12 : 1.0;
    final wEs = req.weights['es'] ?? 0;
    final wVid = (req.weights['vid'] ?? 0) + (req.weights['gen'] ?? 0);
    return (0.45 + 0.30 * wEs) * s * x3dBoost + (0.45 + 0.25 * wVid) * m;
  }

  static double _gpuHeuristic(IndexedPart g, AgentRequest req) {
    final perf = math.pow((g.gpuBench ?? 5000) / 28000.0, 0.75).toDouble();
    final vramBonus = ((req.weights['ai'] ?? 0) > 0.25 && (g.vramGb ?? 0) >= 16)
        ? 0.12
        : 0.0;
    final nvBonus =
        (req.pref.contains('nv') && g.vendorKey == 'nv') ? 0.05 : 0.0;
    return perf + vramBonus + nvBonus;
  }

  static double _corePairHeuristic(
    IndexedPart cpu,
    IndexedPart gpu,
    IndexedPart ram,
    AgentRequest req,
  ) {
    final cH = _cpuHeuristic(cpu, req);
    final gH = _gpuHeuristic(gpu, req);
    final rBonus = (ram.ramGb ?? 16) >= 32 ? 0.06 : 0.0;
    final wGpu =
        (req.weights['aaa'] ?? 0) * 0.75 +
        (req.weights['ai'] ?? 0) * 0.80 +
        (req.weights['es'] ?? 0) * 0.45 +
        (req.weights['vid'] ?? 0) * 0.45 +
        (req.weights['gen'] ?? 0) * 0.45;
    final wCpu = 1.0 - wGpu.clamp(0.35, 0.80);
    return wCpu * cH + wGpu.clamp(0.35, 0.80) * gH + rBonus;
  }

  static List<IndexedPart> _pickDiverseParts(
    List<IndexedPart> source, {
    required int limit,
    required PriceQuote Function(IndexedPart) quoteOf,
    required double guideYuan,
    required double Function(IndexedPart) perfOf,
    required Set<String> mustKeepIds,
    required bool Function(IndexedPart) specialistFilter,
  }) {
    if (source.length <= limit) return List.of(source);
    final chosen = <IndexedPart>[];
    final used = <String>{};

    void addPart(IndexedPart p) {
      if (used.add(p.id)) chosen.add(p);
    }

    // 优先给真实报价/基准锚点分配 85% 候选席位，防止低可信 kNN 估价型号挤出主流在售件
    final nonEst = source.where((p) => !quoteOf(p).estimated).toList();
    final estOnly = source.where((p) => quoteOf(p).estimated).toList();
    final primaryCap = estOnly.isEmpty ? limit : math.max(1, (limit * 0.85).ceil());

    void fillFrom(List<IndexedPart> pool, int cap) {
      if (pool.isEmpty || chosen.length >= cap) return;
      for (final p in pool) {
        if (mustKeepIds.contains(p.id)) addPart(p);
      }

      // 拆分为预算下半段 [0.45x, 1.00x] 与上半段 (1.00x, 1.45x]，防止高价上沿挤掉中档甜点 CPU/GPU
      final lowerGuide = pool.where((p) {
        final y = quoteOf(p).midYuan;
        return y >= guideYuan * 0.45 && y <= guideYuan;
      }).toList()
        ..sort((a, b) => perfOf(b).compareTo(perfOf(a)));
      for (final p in lowerGuide.take((cap * 0.35).ceil())) {
        if (chosen.length >= cap) break;
        addPart(p);
      }

      final upperGuide = pool.where((p) {
        final y = quoteOf(p).midYuan;
        return y > guideYuan && y <= guideYuan * 1.45;
      }).toList()
        ..sort((a, b) => perfOf(b).compareTo(perfOf(a)));
      for (final p in upperGuide.take(math.max(2, (cap * 0.20).floor()))) {
        if (chosen.length >= cap) break;
        addPart(p);
      }

      final byValue = List<IndexedPart>.of(pool)
        ..sort((a, b) {
          final va = perfOf(a) / math.max(100, quoteOf(a).midYuan);
          final vb = perfOf(b) / math.max(100, quoteOf(b).midYuan);
          return vb.compareTo(va);
        });
      for (final p in byValue.take((cap * 0.25).ceil())) {
        if (chosen.length >= cap) break;
        addPart(p);
      }

      final specialists = pool.where((p) {
        if (!specialistFilter(p)) return false;
        return quoteOf(p).midYuan <= guideYuan * 1.65;
      }).toList()
        ..sort((a, b) => perfOf(b).compareTo(perfOf(a)));
      for (final p in specialists.take(2)) {
        if (chosen.length >= cap) break;
        addPart(p);
      }

      final byCheap = List<IndexedPart>.of(pool)
        ..sort((a, b) => quoteOf(a).midFen.compareTo(quoteOf(b).midFen));
      for (final p in byCheap.take(2)) {
        if (chosen.length >= cap) break;
        addPart(p);
      }

      final byPerf = List<IndexedPart>.of(pool)
        ..sort((a, b) => perfOf(b).compareTo(perfOf(a)));
      for (final p in byPerf) {
        if (chosen.length >= cap) break;
        addPart(p);
      }
    }

    fillFrom(nonEst, primaryCap);
    fillFrom(estOnly, limit);
    fillFrom(nonEst, limit);
    return chosen;
  }

  static double _mbScore(
    IndexedPart mb,
    PriceQuote Function(IndexedPart) quoteOf,
    AgentRequest req,
  ) {
    final price = quoteOf(mb).midYuan;
    final whiteBonus = (req.pref.contains('white') && mb.isWhite) ? -120.0 : 0.0;
    return price + whiteBonus;
  }

  static List<_Partial> _diverseBeam(
    List<_Partial> items, {
    required int width,
    required String Function(_Partial) groupKey,
    required int maxPerGroup,
  }) {
    items.sort((a, b) => b.heuristic.compareTo(a.heuristic));
    final out = <_Partial>[];
    final counts = <String, int>{};
    for (final item in items) {
      if (out.length >= width) break;
      final k = groupKey(item);
      final c = counts[k] ?? 0;
      if (c >= maxPerGroup) continue;
      counts[k] = c + 1;
      out.add(item);
    }
    if (out.length < width) {
      for (final item in items) {
        if (out.length >= width) break;
        if (!out.contains(item)) out.add(item);
      }
    }
    return out;
  }

  static List<RankedPlan> _diverseTopSeeds(List<RankedPlan> sorted, int limit) {
    final out = <RankedPlan>[];
    final seenCore = <String>{};
    for (final p in sorted) {
      if (out.length >= limit) break;
      final k = '${p.cpu.id}|${p.gpu?.id}';
      if (seenCore.add(k)) out.add(p);
    }
    for (final p in sorted) {
      if (out.length >= limit) break;
      if (!out.contains(p)) out.add(p);
    }
    return out;
  }

  static IndexedPart? _pickBestSsd(
    List<IndexedPart> list,
    int remFen,
    int Function(String, IndexedPart) costOf,
    AgentRequest req,
  ) {
    if (list.isEmpty) return null;
    final affordable = list.where((s) => costOf('storage', s) <= remFen).toList();
    final pool = affordable.isNotEmpty ? affordable : list;
    // 激进淘金模式优先压缩固态成本给核心性能，其余场景预算允许时优先 1TB 及以上
    final prefer1T = (req.isAggressive && req.allowSalvage)
        ? const <IndexedPart>[]
        : pool.where((s) => (s.ssdGb ?? 0) >= 1000).toList();
    final chosen = prefer1T.isNotEmpty ? prefer1T : pool;
    chosen.sort((a, b) => costOf('storage', a).compareTo(costOf('storage', b)));
    return chosen.first;
  }

  static IndexedPart? _pickBestPsu(
    List<IndexedPart> list,
    IndexedPart cpu,
    IndexedPart? gpu,
    int remFen,
    int Function(String, IndexedPart) costOf,
  ) {
    if (list.isEmpty) return null;
    final estWatts = (cpu.tdpWatts ?? 65) + (gpu?.tdpWatts ?? 0) + 50;
    final targetW = math.max((estWatts * 1.45).round(), gpu?.gpuRecPsuWatts ?? 0);
    final adequate = list.where((p) => (p.psuWatts ?? 0) >= targetW).toList();
    final affordableAdeq =
        adequate.where((p) => costOf('psu', p) <= remFen).toList();
    if (affordableAdeq.isNotEmpty) {
      affordableAdeq.sort((a, b) => costOf('psu', a).compareTo(costOf('psu', b)));
      return affordableAdeq.first;
    }
    final affordable = list.where((p) => costOf('psu', p) <= remFen).toList();
    if (affordable.isNotEmpty) {
      affordable.sort((a, b) => (b.psuWatts ?? 0).compareTo(a.psuWatts ?? 0));
      return affordable.first;
    }
    final sorted = List<IndexedPart>.of(list)
      ..sort((a, b) => costOf('psu', a).compareTo(costOf('psu', b)));
    return sorted.first;
  }

  static IndexedPart? _pickBestCase(
    List<IndexedPart> list,
    IndexedPart mb,
    CoolerSelection cooler,
    int remFen,
    int Function(String, IndexedPart) costOf,
    AgentRequest req,
  ) {
    if (list.isEmpty) return null;
    final compat = list.where((c) {
      if (mb.boardForm != null &&
          c.caseSupportedForms.isNotEmpty &&
          !c.caseSupportedForms.contains(mb.boardForm)) {
        return false;
      }
      if (!cooler.preset.isAio &&
          c.caseMaxCoolerMm != null &&
          cooler.preset.heightMm > c.caseMaxCoolerMm!) {
        return false;
      }
      return true;
    }).toList();
    if (compat.isEmpty) return null;

    final affordable = compat.where((c) => costOf('case', c) <= remFen).toList();
    final pool = affordable.isNotEmpty ? affordable : compat;

    pool.sort((a, b) {
      var sa = costOf('case', a).toDouble();
      var sb = costOf('case', b).toDouble();
      if (req.pref.contains('panorama')) {
        if (a.isPanorama) sa -= 25000;
        if (b.isPanorama) sb -= 25000;
      }
      if (req.pref.contains('white')) {
        if (a.isWhite) sa -= 15000;
        if (b.isWhite) sb -= 15000;
      }
      return sa.compareTo(sb);
    });
    return pool.first;
  }

  static void _ensureIncluded(List<IndexedPart> list, IndexedPart? part) {
    if (part == null) return;
    if (!list.any((x) => x.id == part.id)) list.add(part);
  }
}

class _Partial {
  const _Partial({
    required this.cpu,
    this.gpu,
    required this.mb,
    required this.ram,
    required this.cooler,
    required this.costFen,
    required this.heuristic,
  });

  final IndexedPart cpu;
  final IndexedPart? gpu;
  final IndexedPart mb;
  final IndexedPart ram;
  final CoolerSelection cooler;
  final int costFen;
  final double heuristic;

  _Partial copyWith({
    IndexedPart? gpu,
    int? costFen,
    double? heuristic,
  }) =>
      _Partial(
        cpu: cpu,
        gpu: gpu ?? this.gpu,
        mb: mb,
        ram: ram,
        cooler: cooler,
        costFen: costFen ?? this.costFen,
        heuristic: heuristic ?? this.heuristic,
      );
}
