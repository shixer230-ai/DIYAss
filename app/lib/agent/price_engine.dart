import 'dart:math' as math;

import '../analysis/value_index.dart';
import '../data/reference_prices.dart';
import '../models/hardware_spec.dart';

/// 报价来源分层
enum PriceKind {
  verified,
  community,
  web,
  baseline,
  estimated,
  unknown,
}

/// 内存代际行情指数（按每 GB 实时均价跟踪 DDR4 / DDR5 大盘涨跌）
class RamMarketRate {
  const RamMarketRate({
    required this.ddr,
    required this.perGbFen,
    required this.lowPerGbFen,
    required this.highPerGbFen,
    required this.confidence,
    required this.sampleCount,
    required this.source,
    required this.updatedAt,
  });

  final String ddr; // 'DDR4' | 'DDR5'
  final int perGbFen;
  final int lowPerGbFen;
  final int highPerGbFen;
  final double confidence; // 0..1
  final int sampleCount;
  final PriceKind source;
  final DateTime updatedAt;

  double get perGbYuan => perGbFen / 100.0;
  bool get isValid => (ddr == 'DDR4' || ddr == 'DDR5') && perGbFen > 0;

  double estimateYuanForGb(int gb) => (perGbFen * gb) / 100.0;

  Map<String, dynamic> toJson() => {
        'ddr': ddr,
        'perGbFen': perGbFen,
        'lowPerGbFen': lowPerGbFen,
        'highPerGbFen': highPerGbFen,
        'confidence': confidence,
        'sampleCount': sampleCount,
        'source': source.name,
        'updatedAt': updatedAt.millisecondsSinceEpoch,
      };

  static RamMarketRate? fromJson(String ddrKey, Map<String, dynamic> m) {
    final ddr = (m['ddr'] ?? ddrKey).toString().trim().toUpperCase();
    if (ddr != 'DDR4' && ddr != 'DDR5') return null;
    final perGb = (m['perGbFen'] is num) ? (m['perGbFen'] as num).round() : 0;
    if (perGb <= 0) return null;
    final low = (m['lowPerGbFen'] is num)
        ? (m['lowPerGbFen'] as num).round()
        : (perGb * 0.90).round();
    final high = (m['highPerGbFen'] is num)
        ? (m['highPerGbFen'] as num).round()
        : (perGb * 1.12).round();
    final confRaw = m['confidence'] ?? m['confPct'];
    var conf = confRaw is num ? confRaw.toDouble() : 0.75;
    if (conf > 1.0) conf /= 100.0;
    final samples = (m['sampleCount'] ?? m['samples']) is num
        ? ((m['sampleCount'] ?? m['samples']) as num).toInt()
        : 1;
    final srcName = (m['source'] ?? 'web').toString().trim().toLowerCase();
    final source = switch (srcName) {
      'verified' || 'manual' => PriceKind.verified,
      'community' => PriceKind.community,
      'web' => PriceKind.web,
      _ => PriceKind.baseline,
    };
    final tsMs = (m['updatedAt'] is num)
        ? (m['updatedAt'] as num).toInt()
        : DateTime.now().millisecondsSinceEpoch;
    return RamMarketRate(
      ddr: ddr,
      perGbFen: perGb,
      lowPerGbFen: math.min(low, perGb),
      highPerGbFen: math.max(high, perGb),
      confidence: conf.clamp(0.0, 1.0),
      sampleCount: samples,
      source: source,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(tsMs),
    );
  }
}

/// 单件硬件的价格快照（金额以整数分存储，防浮点精度漂移）
class PriceQuote {
  const PriceQuote({
    required this.partId,
    required this.lowFen,
    required this.midFen,
    required this.highFen,
    required this.confidence,
    required this.sampleCount,
    required this.source,
    required this.updatedAt,
    required this.estimated,
    this.expired = false,
  });

  final String partId;
  final int lowFen;
  final int midFen;
  final int highFen;
  final double confidence; // 0..1
  final int sampleCount;
  final PriceKind source;
  final DateTime updatedAt;
  final bool estimated;
  final bool expired;

  double get lowYuan => lowFen / 100.0;
  double get midYuan => midFen / 100.0;
  double get highYuan => highFen / 100.0;

  bool get isKnown => source != PriceKind.unknown && midFen > 0;

  /// 核心部件（CPU/GPU）主推正式报价准入门槛
  bool get isCoreReady =>
      isKnown && confidence >= 0.70 && !estimated && !expired;

  double get spreadRatio =>
      midFen > 0 ? ((highFen - lowFen) / midFen).clamp(0.0, 2.0) : 1.0;

  factory PriceQuote.unknown(String partId) => PriceQuote(
        partId: partId,
        lowFen: 0,
        midFen: 0,
        highFen: 0,
        confidence: 0,
        sampleCount: 0,
        source: PriceKind.unknown,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
        estimated: false,
      );

  factory PriceQuote.fromYuan({
    required String partId,
    required double midYuan,
    double? lowYuan,
    double? highYuan,
    required double confidence,
    required int sampleCount,
    required PriceKind source,
    required DateTime updatedAt,
    required bool estimated,
    bool expired = false,
  }) {
    final mid = (midYuan * 100).round();
    final low = ((lowYuan ?? midYuan * 0.94) * 100).round();
    final high = ((highYuan ?? midYuan * 1.08) * 100).round();
    return PriceQuote(
      partId: partId,
      lowFen: math.min(low, mid),
      midFen: mid,
      highFen: math.max(high, mid),
      confidence: confidence.clamp(0.0, 1.0),
      sampleCount: sampleCount,
      source: source,
      updatedAt: updatedAt,
      estimated: estimated,
      expired: expired,
    );
  }
}

/// 独立价格引擎：分层基准锚点 + 社区/联网融合 + 严禁性能上沿外推的近邻估价
class PriceEngine {
  PriceEngine({
    required this.library,
    DateTime? now,
    Map<String, double> userPrices = const {},
    Map<String, PriceQuote> initialQuotes = const {},
    Map<String, RamMarketRate> initialRamRates = const {},
  }) : _now = now ?? DateTime.now() {
    _byId = {for (final s in library) s.id: s};
    _loadInitial(userPrices, initialQuotes, initialRamRates);
  }

  final List<HardwareSpec> library;
  final DateTime _now;
  late final Map<String, HardwareSpec> _byId;
  final Map<String, PriceQuote> _quotes = {};
  final Map<String, int> _baselineMidFen = {};
  final Map<String, RamMarketRate> _ramRates = {};
  int version = 1;

  PriceQuote quoteOf(String partId) =>
      _quotes[partId] ?? PriceQuote.unknown(partId);

  Map<String, PriceQuote> snapshot() => Map.unmodifiable(_quotes);
  Map<String, RamMarketRate> get ramRates => Map.unmodifiable(_ramRates);

  void _loadInitial(
    Map<String, double> userPrices,
    Map<String, PriceQuote> initialQuotes,
    Map<String, RamMarketRate> initialRamRates,
  ) {
    final ageDays = math.max(0, _now.difference(kRefPriceUpdatedAt).inDays);
    final baselineConf = baselineConfidenceForAge(ageDays);

    for (final spec in library) {
      final ref = lookupReferencePrice(spec.category, spec.model);
      if (ref != null && ref > 0) {
        _baselineMidFen[spec.id] = (ref * 100).round();
      }

      // 1) 用户自填实付价（最高可信度）
      final userP = userPrices['${spec.category}|${spec.model}'];
      if (userP != null && userP > 0) {
        _quotes[spec.id] = PriceQuote.fromYuan(
          partId: spec.id,
          midYuan: userP,
          lowYuan: userP * 0.98,
          highYuan: userP * 1.02,
          confidence: 0.95,
          sampleCount: 1,
          source: PriceKind.verified,
          updatedAt: _now,
          estimated: false,
        );
        continue;
      }

      // 2) 内置分层基准锚点（带采集日期年龄衰减）
      if (ref != null && ref > 0) {
        _quotes[spec.id] = PriceQuote.fromYuan(
          partId: spec.id,
          midYuan: ref,
          lowYuan: ref * 0.94,
          highYuan: ref * 1.07,
          confidence: baselineConf,
          sampleCount: 1,
          source: PriceKind.baseline,
          updatedAt: kRefPriceUpdatedAt,
          estimated: false,
          expired: ageDays > 90,
        );
      }
    }

    // 3) 外部注入快照（云端缓存 / 测试夹具）
    mergeQuotes(initialQuotes.values);

    // 4) 内存代际行情指数联动（按最新 DDR4 / DDR5 大盘均价动态修正未核价内存）
    if (initialRamRates.isNotEmpty) {
      applyRamMarketRates(initialRamRates);
    }
  }

  /// 按锚点年龄计算有效可信度上限
  static double baselineConfidenceForAge(int ageDays) {
    if (ageDays <= 30) return 0.65;
    if (ageDays <= 60) return 0.55;
    if (ageDays <= 90) return 0.45;
    return 0.30;
  }

  /// 合并新报价：弱证据不覆盖仍有效的强证据，同时递增 version 使缓存失效
  /// 若合并包含实时内存报价，自动向同代际未核价内存传播行情系数，防止旧基线低价错选
  void mergeQuotes(Iterable<PriceQuote> incoming) {
    var changed = false;
    final touchedRamDdrs = <String>{};
    for (final q in incoming) {
      if (!q.isKnown) continue;
      final existing = _quotes[q.partId];
      if (existing == null ||
          !existing.isKnown ||
          existing.estimated ||
          existing.expired ||
          q.confidence >= existing.confidence - 0.05) {
        _quotes[q.partId] = q;
        changed = true;
        final spec = _byId[q.partId];
        if (spec != null &&
            spec.category == '内存' &&
            !q.estimated &&
            (q.source == PriceKind.web ||
                q.source == PriceKind.community ||
                q.source == PriceKind.verified)) {
          final ddr = _ddrOf(_specVal(spec, '类型') ?? spec.model);
          if (ddr == 'DDR4' || ddr == 'DDR5') touchedRamDdrs.add(ddr!);
        }
      }
    }
    if (touchedRamDdrs.isNotEmpty) {
      if (_propagateObservedRamFactor(touchedRamDdrs)) {
        changed = true;
      }
    }
    if (changed) version++;
  }

  /// 应用云端或用户校准的 DDR4 / DDR5 代际行情指数，动态联动所有未单独实价覆盖的内存
  bool applyRamMarketRates(Map<String, RamMarketRate> incoming) {
    var changed = false;
    final baselinePerGb = _baselineMedianPerGbByDdr();

    for (final entry in incoming.entries) {
      final rate = entry.value;
      if (!rate.isValid) continue;
      final existingRate = _ramRates[rate.ddr];
      if (existingRate != null &&
          existingRate.source == PriceKind.verified &&
          rate.source != PriceKind.verified) {
        // 用户手动校准的自定义行情不被自动云端覆盖
        continue;
      }
      _ramRates[rate.ddr] = rate;

      final baseRateFen = baselinePerGb[rate.ddr];
      final ratio = (baseRateFen != null && baseRateFen > 0)
          ? (rate.perGbFen / baseRateFen).clamp(0.25, 4.0)
          : 1.0;

      for (final spec in library) {
        if (spec.category != '内存') continue;
        if (_isSalvageOrEccRam(spec)) continue;
        final ddr = _ddrOf(_specVal(spec, '类型') ?? spec.model);
        if (ddr != rate.ddr) continue;
        final gb = _gbVal(_specVal(spec, '容量')) ?? _gbVal(spec.model);
        if (gb == null || gb <= 0) continue;

        final cur = _quotes[spec.id];
        // 已由单品实付/单品实时核价直接覆盖的不回退，除非本次是用户手动全局改行情
        final isDirectLiveSku = cur != null &&
            cur.isKnown &&
            !cur.estimated &&
            (cur.source == PriceKind.verified ||
                cur.source == PriceKind.web ||
                cur.source == PriceKind.community) &&
            cur.sampleCount > 0 &&
            rate.source != PriceKind.verified;
        if (isDirectLiveSku) continue;

        final baseFen = _baselineMidFen[spec.id];
        final int scaledMidFen;
        if (baseFen != null && baseFen > 0) {
          scaledMidFen = (baseFen * ratio).round();
        } else {
          scaledMidFen = (rate.perGbFen * gb).round();
        }
        if (scaledMidFen <= 0) continue;

        final lowRatio =
            (rate.lowPerGbFen / math.max(1, rate.perGbFen)).clamp(0.75, 0.98);
        final highRatio =
            (rate.highPerGbFen / math.max(1, rate.perGbFen)).clamp(1.02, 1.30);
        final effectiveConf =
            (rate.confidence * (baseFen != null ? 0.94 : 0.85)).clamp(0.45, 0.92);

        _quotes[spec.id] = PriceQuote(
          partId: spec.id,
          lowFen: (scaledMidFen * lowRatio).round(),
          midFen: scaledMidFen,
          highFen: (scaledMidFen * highRatio).round(),
          confidence: effectiveConf,
          sampleCount: rate.sampleCount,
          source: rate.source,
          updatedAt: rate.updatedAt,
          estimated: effectiveConf < 0.65,
          expired: false,
        );
        changed = true;
      }
    }

    if (changed) version++;
    return changed;
  }

  /// 解析云端返回的 ramIndex 字段（DDR4 / DDR5 每 GB 实时均价）
  Map<String, RamMarketRate> parseCloudRamIndex(Map<String, dynamic>? raw) {
    if (raw == null || raw.isEmpty) return const {};
    final out = <String, RamMarketRate>{};
    for (final e in raw.entries) {
      if (e.value is! Map) continue;
      final rate = RamMarketRate.fromJson(
        e.key,
        Map<String, dynamic>.from(e.value as Map),
      );
      if (rate != null && rate.isValid) out[rate.ddr] = rate;
    }
    return out;
  }

  /// 由已拿到的单品实时内存报价反推同代际涨跌系数，同步放大/缩小未核价旧基线
  bool _propagateObservedRamFactor(Set<String> ddrs) {
    var changed = false;
    for (final ddr in ddrs) {
      final ratios = <double>[];
      var bestConf = 0.0;
      var bestSrc = PriceKind.web;
      for (final spec in library) {
        if (spec.category != '内存') continue;
        if (_isSalvageOrEccRam(spec)) continue;
        if (_ddrOf(_specVal(spec, '类型') ?? spec.model) != ddr) continue;
        final q = _quotes[spec.id];
        final baseFen = _baselineMidFen[spec.id];
        if (q == null ||
            !q.isKnown ||
            q.estimated ||
            baseFen == null ||
            baseFen <= 0) {
          continue;
        }
        if (q.source == PriceKind.web ||
            q.source == PriceKind.community ||
            q.source == PriceKind.verified) {
          ratios.add((q.midFen / baseFen).clamp(0.25, 4.0));
          if (q.confidence > bestConf) {
            bestConf = q.confidence;
            bestSrc = q.source;
          }
        }
      }
      if (ratios.isEmpty) continue;
      ratios.sort();
      final factor = ratios[ratios.length ~/ 2];
      // 波动幅度超过 10% 才触发同代际联动，避免微小噪声抖动
      if ((factor - 1.0).abs() < 0.10) continue;

      for (final spec in library) {
        if (spec.category != '内存') continue;
        if (_isSalvageOrEccRam(spec)) continue;
        if (_ddrOf(_specVal(spec, '类型') ?? spec.model) != ddr) continue;
        final cur = _quotes[spec.id];
        if (cur != null &&
            cur.isKnown &&
            !cur.estimated &&
            cur.source != PriceKind.baseline) {
          continue;
        }
        final baseFen = _baselineMidFen[spec.id];
        if (baseFen == null || baseFen <= 0) continue;
        final scaled = (baseFen * factor).round();
        _quotes[spec.id] = PriceQuote(
          partId: spec.id,
          lowFen: (scaled * 0.90).round(),
          midFen: scaled,
          highFen: (scaled * 1.12).round(),
          confidence: (bestConf * 0.85).clamp(0.45, 0.80),
          sampleCount: ratios.length,
          source: bestSrc,
          updatedAt: _now,
          estimated: false,
        );
        changed = true;
      }
    }
    return changed;
  }

  /// 计算内置静态基准锚点中消费级 DDR4 / DDR5 各自的每 GB 中位基准价（排除服务器拆机 ECC / 二手条）
  Map<String, int> _baselineMedianPerGbByDdr() {
    final buckets = <String, List<int>>{};
    for (final spec in library) {
      if (spec.category != '内存') continue;
      if (_isSalvageOrEccRam(spec)) continue;
      final baseFen = _baselineMidFen[spec.id];
      if (baseFen == null || baseFen <= 0) continue;
      final ddr = _ddrOf(_specVal(spec, '类型') ?? spec.model);
      final gb = _gbVal(_specVal(spec, '容量')) ?? _gbVal(spec.model);
      if (ddr == null || gb == null || gb <= 0) continue;
      buckets.putIfAbsent(ddr, () => []).add((baseFen / gb).round());
    }
    final out = <String, int>{};
    for (final e in buckets.entries) {
      e.value.sort();
      out[e.key] = e.value[e.value.length ~/ 2];
    }
    return out;
  }

  static bool _isSalvageOrEccRam(HardwareSpec s) {
    final m = s.model.toUpperCase();
    if (m.contains('ECC') || m.contains('拆机') || m.contains('二手')) return true;
    return s.specs.any((e) => e.label == '成色' && e.value.contains('二手'));
  }

  /// 为缺价型号补充保守近邻估价：严格禁止跨性能上下界外推，estimated 绝不二次充当锚点
  void estimateMissing() {
    // 只从真实非估算锚点集合中建立近邻索引
    final trueAnchors = <String, List<HardwareSpec>>{};
    for (final spec in library) {
      final q = _quotes[spec.id];
      if (q != null && q.isKnown && !q.estimated) {
        trueAnchors.putIfAbsent(spec.category, () => []).add(spec);
      }
    }

    final additions = <String, PriceQuote>{};
    for (final spec in library) {
      final cur = _quotes[spec.id];
      if (cur != null && cur.isKnown) continue;
      final anchors = trueAnchors[spec.category];
      if (anchors == null || anchors.isEmpty) continue;

      final est = _estimateSingle(spec, anchors);
      if (est.isKnown) additions[spec.id] = est;
    }

    if (additions.isNotEmpty) {
      _quotes.addAll(additions);
      version++;
    }
  }

  /// 严格禁止边界外推的单件估价（供单测直接验证高端缺锚点返回 unknown）
  PriceQuote estimateSingleForTest(
    HardwareSpec target,
    List<HardwareSpec> anchors,
  ) =>
      _estimateSingle(target, anchors);

  PriceQuote _estimateSingle(HardwareSpec target, List<HardwareSpec> anchors) {
    if (target.category == 'CPU') {
      return _estimateCpu(target, anchors);
    }
    if (target.category == '显卡') {
      return _estimateGpu(target, anchors);
    }
    return _estimateOther(target, anchors);
  }

  PriceQuote _estimateCpu(HardwareSpec target, List<HardwareSpec> anchors) {
    final tFeat = _cpuFeat(target);
    if (tFeat == null) return PriceQuote.unknown(target.id);

    final targetGroup = _cpuMarketGroup(target);
    final group = <(HardwareSpec spec, _CpuFeat feat, PriceQuote quote)>[];
    for (final a in anchors) {
      if (_cpuMarketGroup(a) != targetGroup) continue;
      final q = _quotes[a.id];
      if (q == null || !q.isKnown || q.estimated) continue;
      final f = _cpuFeat(a);
      if (f == null) continue;
      group.add((a, f, q));
    }
    if (group.length < 3) return PriceQuote.unknown(target.id);

    var loIdx = double.infinity;
    var hiIdx = double.negativeInfinity;
    var loS = double.infinity;
    var hiS = double.negativeInfinity;
    var loM = double.infinity;
    var hiM = double.negativeInfinity;
    var hasLower = false;
    var hasUpper = false;

    for (final g in group) {
      loIdx = math.min(loIdx, g.$2.index);
      hiIdx = math.max(hiIdx, g.$2.index);
      loS = math.min(loS, g.$2.single);
      hiS = math.max(hiS, g.$2.single);
      loM = math.min(loM, g.$2.multi);
      hiM = math.max(hiM, g.$2.multi);
      if (g.$2.index <= tFeat.index) hasLower = true;
      if (g.$2.index >= tFeat.index) hasUpper = true;
    }

    // 严禁跨性能上沿/下沿外推，且 S 与 M 均不得明显超出锚点覆盖区间
    if (tFeat.index < loIdx ||
        tFeat.index > hiIdx ||
        !hasLower ||
        !hasUpper ||
        tFeat.single < loS - 0.05 ||
        tFeat.single > hiS + 0.05 ||
        tFeat.multi < loM - 0.05 ||
        tFeat.multi > hiM + 0.05) {
      return PriceQuote.unknown(target.id);
    }

    final scored = <(double dist, PriceQuote quote)>[];
    for (final g in group) {
      final dS = (tFeat.single - g.$2.single).abs().clamp(0.0, 1.0);
      final dM = (tFeat.multi - g.$2.multi).abs().clamp(0.0, 1.0);
      final dPlat = tFeat.socket == g.$2.socket ? 0.0 : 1.0;
      final dX3d = tFeat.isX3d == g.$2.isX3d ? 0.0 : 1.0;
      final dYear = ((tFeat.year - g.$2.year).abs() / 6.0).clamp(0.0, 1.0);
      final dist =
          0.30 * dS + 0.35 * dM + 0.15 * dPlat + 0.10 * dYear + 0.10 * dX3d;
      scored.add((dist, g.$3));
    }
    scored.sort((a, b) => a.$1.compareTo(b.$1));
    if (scored.first.$1 > 0.20) return PriceQuote.unknown(target.id);

    return _weightedMedianQuote(target.id, scored.take(5).toList());
  }

  PriceQuote _estimateGpu(HardwareSpec target, List<HardwareSpec> anchors) {
    final tFeat = _gpuFeat(target);
    if (tFeat == null) return PriceQuote.unknown(target.id);

    final targetGroup = _gpuMarketGroup(target);
    final group = <(HardwareSpec spec, _GpuFeat feat, PriceQuote quote)>[];
    for (final a in anchors) {
      if (_gpuMarketGroup(a) != targetGroup) continue;
      final q = _quotes[a.id];
      if (q == null || !q.isKnown || q.estimated) continue;
      final f = _gpuFeat(a);
      if (f == null) continue;
      group.add((a, f, q));
    }
    if (group.length < 3) return PriceQuote.unknown(target.id);

    var lo = double.infinity;
    var hi = double.negativeInfinity;
    var hasLower = false;
    var hasUpper = false;
    for (final g in group) {
      lo = math.min(lo, g.$2.score);
      hi = math.max(hi, g.$2.score);
      if (g.$2.score <= tFeat.score) hasLower = true;
      if (g.$2.score >= tFeat.score) hasUpper = true;
    }

    // 严禁跨性能上沿/下沿外推（例如最高锚点仅 4070S 时 5090 必须返回 unknown）
    if (tFeat.score < lo || tFeat.score > hi || !hasLower || !hasUpper) {
      return PriceQuote.unknown(target.id);
    }

    final scored = <(double dist, PriceQuote quote)>[];
    for (final g in group) {
      final dPerf = (tFeat.score - g.$2.score).abs().clamp(0.0, 1.0);
      final dVram = ((tFeat.vramGb - g.$2.vramGb).abs() / 24.0).clamp(0.0, 1.0);
      final dYear = ((tFeat.year - g.$2.year).abs() / 5.0).clamp(0.0, 1.0);
      final dBrand = tFeat.brand == g.$2.brand ? 0.0 : 1.0;
      final dist =
          0.50 * dPerf + 0.25 * dVram + 0.15 * dYear + 0.10 * dBrand;
      scored.add((dist, g.$3));
    }
    scored.sort((a, b) => a.$1.compareTo(b.$1));
    if (scored.first.$1 > 0.20) return PriceQuote.unknown(target.id);

    return _weightedMedianQuote(target.id, scored.take(5).toList());
  }

  PriceQuote _estimateOther(HardwareSpec target, List<HardwareSpec> anchors) {
    final scored = <(double dist, PriceQuote quote)>[];
    for (final a in anchors) {
      final q = _quotes[a.id];
      if (q == null || !q.isKnown || q.estimated) continue;
      final dist = _otherSpecDistance(target, a);
      if (dist != null && dist <= 0.35) {
        scored.add((dist, q));
      }
    }
    if (scored.length < 2) return PriceQuote.unknown(target.id);
    scored.sort((a, b) => a.$1.compareTo(b.$1));
    return _weightedMedianQuote(target.id, scored.take(4).toList());
  }

  PriceQuote _weightedMedianQuote(
    String partId,
    List<(double dist, PriceQuote quote)> neighbors,
  ) {
    final pairs = <(int midFen, double w)>[];
    var totalW = 0.0;
    for (final n in neighbors) {
      final w = n.$2.confidence / (0.05 + n.$1);
      pairs.add((n.$2.midFen, w));
      totalW += w;
    }
    pairs.sort((a, b) => a.$1.compareTo(b.$1));
    var acc = 0.0;
    var medFen = pairs.first.$1;
    for (final p in pairs) {
      acc += p.$2;
      if (acc >= totalW / 2) {
        medFen = p.$1;
        break;
      }
    }
    return PriceQuote(
      partId: partId,
      lowFen: (medFen * 0.88).round(),
      midFen: medFen,
      highFen: (medFen * 1.16).round(),
      confidence: 0.35,
      sampleCount: neighbors.length,
      source: PriceKind.estimated,
      updatedAt: _now,
      estimated: true,
    );
  }

  /// 挑选阶段 B 联网定向核价的 SKU ID（8 个高优先刷新 + 4 个探索名额，上限 12）
  /// 为高波动内存保留最多 2 个优先名额，避免被 CPU/GPU 挤出而无法跟进实时内存行情
  List<String> selectRefreshIds({
    required List<String> shortlistedIds,
    required List<String> explorationIds,
    int normalSlots = 8,
    int explorationSlots = 4,
  }) {
    final picked = <String>{};

    // 0) 优先为候选内存保留最多 2 个核价名额（优先尚未拿到实时网价/社区价的型号）
    var ramPicked = 0;
    for (final id in shortlistedIds) {
      if (ramPicked >= 2 || picked.length >= normalSlots) break;
      final spec = _byId[id];
      if (spec == null || spec.category != '内存') continue;
      final q = quoteOf(id);
      if (q.isCoreReady &&
          (q.source == PriceKind.verified ||
              q.source == PriceKind.community ||
              q.source == PriceKind.web)) {
        continue;
      }
      if (picked.add(id)) ramPicked++;
    }

    // 1) 普通池按 priority = spreadRatio * (1 - confidence) 排序
    final normalCandidates = <({String id, double priority})>[];
    for (final id in shortlistedIds) {
      if (picked.contains(id)) continue;
      final q = quoteOf(id);
      if (q.isCoreReady && q.source != PriceKind.baseline) continue;
      final priority = (q.isKnown ? q.spreadRatio + 0.15 : 1.0) *
          (1.0 - q.confidence);
      normalCandidates.add((id: id, priority: priority));
    }
    normalCandidates.sort((a, b) => b.priority.compareTo(a.priority));
    for (final c in normalCandidates) {
      if (picked.length >= normalSlots) break;
      picked.add(c.id);
    }

    // 2) 探索池：防 unknown / 缺锚点型号永久饿死
    var expAdded = 0;
    for (final id in explorationIds) {
      if (expAdded >= explorationSlots ||
          picked.length >= normalSlots + explorationSlots) {
        break;
      }
      if (picked.add(id)) expAdded++;
    }

    return picked.toList();
  }

  /// 解析云函数 mode:'quotes' 返回的紧凑报价数组
  List<PriceQuote> parseCloudQuotes(List<dynamic> rawRows) {
    final out = <PriceQuote>[];
    for (final r in rawRows) {
      if (r is! List || r.length < 7) continue;
      final id = '${r[0]}'.trim();
      if (!_byId.containsKey(id)) continue;
      final lowFen = (r[1] is num) ? (r[1] as num).round() : 0;
      final midFen = (r[2] is num) ? (r[2] as num).round() : 0;
      final highFen = (r[3] is num) ? (r[3] as num).round() : 0;
      final confPct = (r[4] is num) ? (r[4] as num).toDouble() : 0.0;
      final srcStr = '${r[5]}'.trim().toLowerCase();
      final samples = (r[6] is num) ? (r[6] as num).toInt() : 1;
      if (midFen <= 0) continue;

      final source = switch (srcStr) {
        'verified' => PriceKind.verified,
        'community' => PriceKind.community,
        'web' => PriceKind.web,
        _ => PriceKind.baseline,
      };
      out.add(PriceQuote(
        partId: id,
        lowFen: lowFen > 0 ? lowFen : midFen,
        midFen: midFen,
        highFen: highFen >= midFen ? highFen : midFen,
        confidence: (confPct / 100.0).clamp(0.0, 1.0),
        sampleCount: samples,
        source: source,
        updatedAt: _now,
        estimated: false,
      ));
    }
    return out;
  }

  // ===== 特征提取（仅用于邻域距离，不改 DIYAss-2.0 算法）=====

  _CpuFeat? _cpuFeat(HardwareSpec s) {
    final single = _cpuSingleNorm(s);
    final multi = _cpuMultiNorm(s);
    if (single == null || multi == null) return null;
    final sock = _specVal(s, '插槽') ?? '';
    final year = _yearVal(s) ?? 2022;
    final isX3d = RegExp(r'X3D', caseSensitive: false).hasMatch(s.model);
    return _CpuFeat(
      single: single,
      multi: multi,
      index: 0.40 * single + 0.60 * multi,
      socket: sock,
      year: year,
      isX3d: isX3d,
    );
  }

  _GpuFeat? _gpuFeat(HardwareSpec s) {
    final ts = _benchVal(s, '3DMark Time Spy') ??
        (_benchVal(s, '3DMark Fire Strike') != null
            ? _benchVal(s, '3DMark Fire Strike')! * 0.37
            : null);
    if (ts == null || ts <= 0) return null;
    // 与 DIYAss-2.0 一致的 0.75 次幂归一化尺度（参考 28000）
    final norm = math.pow(ts / 28000.0, 0.75).toDouble();
    final vram = _gbVal(_specVal(s, '显存')) ?? 8.0;
    final year = _yearVal(s) ?? 2022;
    return _GpuFeat(
      score: norm,
      vramGb: vram,
      year: year,
      brand: s.brand.toUpperCase(),
    );
  }

  String _cpuMarketGroup(HardwareSpec s) {
    final y = _yearVal(s) ?? 2020;
    if (y >= 2020) return 'modern';
    return 'legacy';
  }

  String _gpuMarketGroup(HardwareSpec s) {
    final y = _yearVal(s) ?? 2020;
    if (y >= 2021) return 'modern';
    return 'legacy';
  }

  double? _otherSpecDistance(HardwareSpec a, HardwareSpec b) {
    switch (a.category) {
      case '主板':
        if (_specVal(a, '插槽') != _specVal(b, '插槽')) return null;
        final da = _ddrOf(_specVal(a, '内存支持'));
        final db = _ddrOf(_specVal(b, '内存支持'));
        if (da != null && db != null && da != db) return null;
        final formDiff = _specVal(a, '板型') == _specVal(b, '板型') ? 0.0 : 0.15;
        return 0.10 + formDiff;
      case '内存':
        final da = _ddrOf(_specVal(a, '类型'));
        final db = _ddrOf(_specVal(b, '类型'));
        if (da != db) return null;
        final ca = _gbVal(_specVal(a, '容量')) ?? _gbVal(a.model);
        final cb = _gbVal(_specVal(b, '容量')) ?? _gbVal(b.model);
        if (ca == null || cb == null || ca != cb) return null;
        return 0.10;
      case '硬盘':
        final ca = _storageGb(a);
        final cb = _storageGb(b);
        if (ca == null || cb == null || (ca - cb).abs() > 200) return null;
        final isHddA = a.model.contains('机械');
        final isHddB = b.model.contains('机械');
        if (isHddA != isHddB) return null;
        return 0.12;
      case '电源':
        final wa = parseBench(_specVal(a, '额定功率') ?? '');
        final wb = parseBench(_specVal(b, '额定功率') ?? '');
        if (wa == null || wb == null) return null;
        final diff = (wa - wb).abs() / math.max(wa, wb);
        return diff <= 0.18 ? diff : null;
      case '机箱':
        final ta = _specVal(a, '兼容主板') ?? '';
        final tb = _specVal(b, '兼容主板') ?? '';
        return ta == tb ? 0.15 : 0.30;
      default:
        return null;
    }
  }

  double? _cpuSingleNorm(HardwareSpec s) {
    final r23 = _benchVal(s, 'Cinebench R23 单核');
    if (r23 != null && r23 > 0) return r23 / 2150.0;
    final cpuz = _benchVal(s, 'CPU-Z 单核');
    if (cpuz != null && cpuz > 0) return cpuz / 860.0;
    return null;
  }

  double? _cpuMultiNorm(HardwareSpec s) {
    final r23 = _benchVal(s, 'Cinebench R23 多核');
    if (r23 != null && r23 > 0) {
      return math.pow(r23 / 34000.0, 0.75).toDouble();
    }
    final cpuz = _benchVal(s, 'CPU-Z 多核');
    if (cpuz != null && cpuz > 0) {
      return math.pow(cpuz / 14000.0, 0.75).toDouble();
    }
    return null;
  }

  static String? _specVal(HardwareSpec s, String label) {
    for (final e in s.specs) {
      if (e.label == label) return e.value;
    }
    return null;
  }

  static double? _benchVal(HardwareSpec s, String label) {
    for (final b in s.benchmarks) {
      if (b.label == label) return parseBench(b.value);
    }
    return null;
  }

  static int? _yearVal(HardwareSpec s) {
    final raw = _specVal(s, '发行日期');
    if (raw == null) return null;
    final m = RegExp(r'\d{4}').firstMatch(raw);
    return m == null ? null : int.tryParse(m.group(0)!);
  }

  static String? _ddrOf(String? raw) {
    if (raw == null) return null;
    return RegExp(r'DDR\d', caseSensitive: false).firstMatch(raw)?.group(0)?.toUpperCase();
  }

  static double? _gbVal(String? raw) {
    if (raw == null) return null;
    final m = RegExp(r'(\d+(?:\.\d+)?)\s*GB', caseSensitive: false).firstMatch(raw);
    return m == null ? null : double.tryParse(m.group(1)!);
  }

  static double? _storageGb(HardwareSpec s) {
    final raw = '${_specVal(s, '容量') ?? ''} ${s.model}';
    final tb = RegExp(r'(\d+(?:\.\d+)?)\s*TB', caseSensitive: false).firstMatch(raw);
    if (tb != null) return double.parse(tb.group(1)!) * 1000.0;
    final gb = RegExp(r'(\d+(?:\.\d+)?)\s*GB', caseSensitive: false).firstMatch(raw);
    if (gb != null) return double.parse(gb.group(1)!);
    return null;
  }
}

class _CpuFeat {
  const _CpuFeat({
    required this.single,
    required this.multi,
    required this.index,
    required this.socket,
    required this.year,
    required this.isX3d,
  });

  final double single;
  final double multi;
  final double index;
  final String socket;
  final int year;
  final bool isX3d;
}

class _GpuFeat {
  const _GpuFeat({
    required this.score,
    required this.vramGb,
    required this.year,
    required this.brand,
  });

  final double score;
  final double vramGb;
  final int year;
  final String brand;
}
