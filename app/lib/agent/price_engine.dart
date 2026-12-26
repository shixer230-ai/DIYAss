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

/// 交易成色与渠道四轨：全新正规 / CPU 散片 / 正常二手 / 可用拆机
enum PriceTrack {
  newRetail,
  tray,
  used,
  salvage,
}

extension PriceTrackX on PriceTrack {
  String get wire => switch (this) {
        PriceTrack.newRetail => 'new',
        PriceTrack.tray => 'tray',
        PriceTrack.used => 'used',
        PriceTrack.salvage => 'salvage',
      };

  String get label => switch (this) {
        PriceTrack.newRetail => '全新',
        PriceTrack.tray => '全新散片',
        PriceTrack.used => '正常二手',
        PriceTrack.salvage => '拆机淘金',
      };
}

PriceTrack? parsePriceTrack(String? raw) {
  switch ((raw ?? '').trim().toLowerCase()) {
    case 'new':
    case 'newretail':
    case 'box':
    case '全新':
      return PriceTrack.newRetail;
    case 'tray':
    case '散片':
      return PriceTrack.tray;
    case 'used':
    case '二手':
      return PriceTrack.used;
    case 'salvage':
    case '拆机':
    case '淘金':
      return PriceTrack.salvage;
    default:
      return null;
  }
}

/// 报价口径：在售挂牌 / 实付自报 / 核验成交 / 媒体行情
enum QuoteKind {
  ask,
  paidClaim,
  settled,
  survey,
}

extension QuoteKindX on QuoteKind {
  String get wire => switch (this) {
        QuoteKind.ask => 'ask',
        QuoteKind.paidClaim => 'paid_claim',
        QuoteKind.settled => 'settled',
        QuoteKind.survey => 'survey',
      };

  String get label => switch (this) {
        QuoteKind.ask => '挂牌参考',
        QuoteKind.paidClaim => '实付自报',
        QuoteKind.settled => '核验成交',
        QuoteKind.survey => '行情参考',
      };
}

QuoteKind parseQuoteKind(String? raw) {
  switch ((raw ?? '').trim().toLowerCase()) {
    case 'settled':
      return QuoteKind.settled;
    case 'paid_claim':
    case 'paidclaim':
      return QuoteKind.paidClaim;
    case 'survey':
      return QuoteKind.survey;
    default:
      return QuoteKind.ask;
  }
}

/// 分组大盘行情指数（由云端定时锚点对数收益中位数维护，初始基准 100.0）
class MarketIndexRate {
  const MarketIndexRate({
    required this.group,
    required this.level,
    required this.anchors,
    required this.asOf,
    required this.expiresAt,
  });

  final String group;
  final double level;
  final int anchors;
  final DateTime asOf;
  final DateTime expiresAt;

  bool isValidAt(DateTime now) =>
      group.isNotEmpty &&
      level >= 25.0 &&
      level <= 400.0 &&
      anchors >= 3 &&
      now.isBefore(expiresAt);

  bool get isValid => isValidAt(DateTime.now());

  Map<String, dynamic> toJson() => {
        'group': group,
        'level': level,
        'anchors': anchors,
        'asOf': asOf.millisecondsSinceEpoch,
        'expiresAt': expiresAt.millisecondsSinceEpoch,
      };

  static MarketIndexRate? fromJson(String key, Map<String, dynamic> m) {
    final grp = (m['group'] ?? key).toString().trim();
    final lv = m['level'] is num ? (m['level'] as num).toDouble() : 0.0;
    if (grp.isEmpty || lv < 25.0 || lv > 400.0) return null;
    final anchors = m['anchors'] is num ? (m['anchors'] as num).toInt() : 3;
    final asOfMs = m['asOf'] is num
        ? (m['asOf'] as num).toInt()
        : DateTime.now().millisecondsSinceEpoch;
    final expMs = m['expiresAt'] is num
        ? (m['expiresAt'] as num).toInt()
        : asOfMs + 36 * 3600 * 1000;
    return MarketIndexRate(
      group: grp,
      level: lv,
      anchors: anchors,
      asOf: DateTime.fromMillisecondsSinceEpoch(asOfMs),
      expiresAt: DateTime.fromMillisecondsSinceEpoch(expMs),
    );
  }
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

/// 单件硬件的价格快照（金额以整数分存储，支持四轨、口径与时间戳溯源）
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
    this.track = PriceTrack.newRetail,
    this.kind = QuoteKind.ask,
    this.asOf,
    this.flags = const [],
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
  final PriceTrack track;
  final QuoteKind kind;
  final DateTime? asOf;
  final List<String> flags;

  double get lowYuan => lowFen / 100.0;
  double get midYuan => midFen / 100.0;
  double get highYuan => highFen / 100.0;
  DateTime get effectiveAsOf => asOf ?? updatedAt;

  bool get isKnown => source != PriceKind.unknown && midFen > 0;

  /// 核心部件（CPU/GPU）主推正式报价准入门槛
  bool get isCoreReady =>
      isKnown && confidence >= 0.70 && !estimated && !expired;

  double get spreadRatio =>
      midFen > 0 ? ((highFen - lowFen) / midFen).clamp(0.0, 2.0) : 1.0;

  String get freshnessLabel {
    if (source == PriceKind.verified) return '实价锁定';
    if (estimated) return '区间估算';
    if (source == PriceKind.baseline) return '参考价';
    if (flags.contains('stale')) return '旧行情待核';
    if (track == PriceTrack.used || track == PriceTrack.salvage) {
      return kind == QuoteKind.settled ? '近期成交' : '二手行情';
    }
    return source == PriceKind.community ? '社区行情' : '近期行情';
  }

  factory PriceQuote.unknown(
    String partId, {
    PriceTrack track = PriceTrack.newRetail,
  }) =>
      PriceQuote(
        partId: partId,
        lowFen: 0,
        midFen: 0,
        highFen: 0,
        confidence: 0,
        sampleCount: 0,
        source: PriceKind.unknown,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
        estimated: false,
        track: track,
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
    PriceTrack track = PriceTrack.newRetail,
    QuoteKind kind = QuoteKind.ask,
    DateTime? asOf,
    List<String> flags = const [],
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
      track: track,
      kind: kind,
      asOf: asOf ?? updatedAt,
      flags: flags,
    );
  }
}

/// 单件配件在方案展示时的成色轨道与行情来源摘要（零额外负担，兼容旧历史反序列化）
class AgentPartPriceMeta {
  const AgentPartPriceMeta({
    required this.partId,
    required this.track,
    required this.freshnessLabel,
    required this.lowYuan,
    required this.highYuan,
    required this.asOfMs,
  });

  final String partId;
  final PriceTrack track;
  final String freshnessLabel;
  final int lowYuan;
  final int highYuan;
  final int asOfMs;

  factory AgentPartPriceMeta.fromQuote(PriceQuote q, {bool owned = false}) =>
      AgentPartPriceMeta(
        partId: q.partId,
        track: q.track,
        freshnessLabel: owned ? '已有配件' : q.freshnessLabel,
        lowYuan: owned ? 0 : q.lowYuan.round(),
        highYuan: owned ? 0 : q.highYuan.round(),
        asOfMs: q.effectiveAsOf.millisecondsSinceEpoch,
      );

  Map<String, dynamic> toJson() => {
        'partId': partId,
        'track': track.wire,
        'freshnessLabel': freshnessLabel,
        'lowYuan': lowYuan,
        'highYuan': highYuan,
        'asOfMs': asOfMs,
      };

  factory AgentPartPriceMeta.fromJson(Map<String, dynamic> json) {
    int intVal(dynamic v) => v is num ? v.round() : (int.tryParse('$v') ?? 0);
    final label = '${json['freshnessLabel'] ?? ''}'.trim();
    return AgentPartPriceMeta(
      partId: '${json['partId'] ?? ''}'.trim(),
      track: parsePriceTrack('${json['track'] ?? ''}') ?? PriceTrack.newRetail,
      freshnessLabel: label.isEmpty ? '参考价' : label,
      lowYuan: intVal(json['lowYuan']),
      highYuan: intVal(json['highYuan']),
      asOfMs: intVal(json['asOfMs']),
    );
  }
}

/// 独立价格引擎：四轨分层锚点 + 多源实时融合 + 分组行情指数传播 + 严禁跨边界外推的近邻估价
class PriceEngine {
  PriceEngine({
    required this.library,
    DateTime? now,
    Map<String, double> userPrices = const {},
    Map<String, PriceQuote> initialQuotes = const {},
    Iterable<PriceQuote> initialTrackQuotes = const [],
    Map<String, RamMarketRate> initialRamRates = const {},
    Map<String, MarketIndexRate> initialMarketIndexes = const {},
  }) : _now = now ?? DateTime.now() {
    _byId = {for (final s in library) s.id: s};
    _loadInitial(
      userPrices,
      initialQuotes,
      initialTrackQuotes,
      initialRamRates,
      initialMarketIndexes,
    );
  }

  final List<HardwareSpec> library;
  final DateTime _now;
  late final Map<String, HardwareSpec> _byId;
  final Map<String, PriceQuote> _quotes = {};
  final Map<String, Map<PriceTrack, PriceQuote>> _trackQuotes = {};
  final Map<String, int> _baselineMidFen = {};
  final Map<String, RamMarketRate> _ramRates = {};
  final Map<String, MarketIndexRate> _marketIndexes = {};
  int version = 1;

  PriceQuote quoteOf(String partId) =>
      _quotes[partId] ?? PriceQuote.unknown(partId);

  /// 严格按允许成色轨读取报价：指定轨道集合时绝不暗自跨轨回退
  PriceQuote quoteFor(
    String partId, {
    Set<PriceTrack>? allowedTracks,
  }) {
    if (allowedTracks == null || allowedTracks.isEmpty) {
      return quoteOf(partId);
    }
    final perTrack = _trackQuotes[partId];
    if (perTrack == null || perTrack.isEmpty) {
      final fallback = _quotes[partId];
      if (fallback != null &&
          fallback.isKnown &&
          allowedTracks.contains(fallback.track)) {
        return fallback;
      }
      return PriceQuote.unknown(partId, track: allowedTracks.first);
    }

    PriceQuote? bestVerified;
    PriceQuote? bestRegular;
    for (final t in allowedTracks) {
      final q = perTrack[t];
      if (q == null || !q.isKnown) continue;
      if (q.source == PriceKind.verified) {
        if (bestVerified == null || q.midFen < bestVerified.midFen) {
          bestVerified = q;
        }
        continue;
      }
      if (bestRegular == null) {
        bestRegular = q;
      } else {
        // 多轨并行允许时（如「显卡可收二手」或「CPU 散片也行」），优先非估算且总价更划算的实价轨
        final qReal = !q.estimated && !q.expired;
        final bReal = !bestRegular.estimated && !bestRegular.expired;
        if (qReal && !bReal) {
          bestRegular = q;
        } else if (qReal == bReal && q.midFen < bestRegular.midFen) {
          bestRegular = q;
        }
      }
    }
    return bestVerified ??
        bestRegular ??
        PriceQuote.unknown(partId, track: allowedTracks.first);
  }

  /// 推断某型号在静态基线阶段默认所属的生命周期轨道
  static PriceTrack defaultTrackForSpec(HardwareSpec spec) {
    final m = spec.model.toUpperCase();
    final isSalvageTag = m.contains('淘金') ||
        m.contains('拆机') ||
        m.contains('二手') ||
        m.contains('寨板') ||
        m.contains('ECC') ||
        m.contains('E5-') ||
        m.contains('E3-') ||
        spec.specs.any((e) => e.label == '成色' && e.value.contains('二手'));
    if (isSalvageTag) return PriceTrack.salvage;
    final y = _yearVal(spec);
    if (y != null && y <= 2019) {
      return PriceTrack.used;
    }
    return PriceTrack.newRetail;
  }

  /// 为联网核价决定某型号应查询哪些轨道（既覆盖在售新品/散片，也覆盖停产/二手热卡，单 SKU 最多 2 轨控成本）
  static Set<PriceTrack> defaultSearchTracksFor(
    HardwareSpec spec, {
    Set<PriceTrack>? allowedTracks,
  }) {
    if (allowedTracks != null && allowedTracks.isNotEmpty) {
      final filtered = <PriceTrack>[
        for (final t in allowedTracks)
          if (t != PriceTrack.tray || spec.category == 'CPU') t,
      ];
      if (filtered.isNotEmpty) return filtered.take(2).toSet();
    }
    final base = defaultTrackForSpec(spec);
    if (base == PriceTrack.salvage) return const {PriceTrack.salvage, PriceTrack.used};
    if (base == PriceTrack.used) return const {PriceTrack.used};

    final y = _yearVal(spec) ?? 2024;
    if (spec.category == 'CPU') {
      return const {PriceTrack.newRetail, PriceTrack.tray};
    }
    if (spec.category == '显卡') {
      if (y <= 2022) return const {PriceTrack.used};
      if (y <= 2023) return const {PriceTrack.newRetail, PriceTrack.used};
      return const {PriceTrack.newRetail};
    }
    return const {PriceTrack.newRetail};
  }

  Map<String, PriceQuote> snapshot() => Map.unmodifiable(_quotes);
  List<PriceQuote> allTrackQuotes() => [
        for (final m in _trackQuotes.values) ...m.values,
      ];
  Map<String, RamMarketRate> get ramRates => Map.unmodifiable(_ramRates);
  Map<String, MarketIndexRate> get marketIndexes =>
      Map.unmodifiable(_marketIndexes);

  void _putTrackQuote(PriceQuote q, {bool updatePrimary = true}) {
    final map = _trackQuotes.putIfAbsent(q.partId, () => {});
    map[q.track] = q;
    if (!updatePrimary) return;
    final cur = _quotes[q.partId];
    if (cur == null ||
        !cur.isKnown ||
        q.source == PriceKind.verified ||
        cur.track == q.track ||
        (cur.source == PriceKind.baseline && q.source != PriceKind.baseline) ||
        (cur.estimated && !q.estimated)) {
      _quotes[q.partId] = q;
    }
  }

  void _loadInitial(
    Map<String, double> userPrices,
    Map<String, PriceQuote> initialQuotes,
    Iterable<PriceQuote> initialTrackQuotes,
    Map<String, RamMarketRate> initialRamRates,
    Map<String, MarketIndexRate> initialMarketIndexes,
  ) {
    final ageDays = math.max(0, _now.difference(kRefPriceUpdatedAt).inDays);
    final baselineConf = baselineConfidenceForAge(ageDays);

    for (final spec in library) {
      final baseTrack = defaultTrackForSpec(spec);
      final ref = lookupReferencePrice(spec.category, spec.model);
      if (ref != null && ref > 0) {
        _baselineMidFen[spec.id] = (ref * 100).round();
      }

      // 1) 用户自填实付价（最高可信度，锁在默认轨）
      final userP = userPrices['${spec.category}|${spec.model}'];
      if (userP != null && userP > 0) {
        _putTrackQuote(
          PriceQuote.fromYuan(
            partId: spec.id,
            midYuan: userP,
            lowYuan: userP * 0.98,
            highYuan: userP * 1.02,
            confidence: 0.95,
            sampleCount: 1,
            source: PriceKind.verified,
            updatedAt: _now,
            estimated: false,
            track: baseTrack,
            kind: QuoteKind.paidClaim,
          ),
        );
        continue;
      }

      // 2) 内置分层基准锚点（带采集日期年龄衰减与成色轨）
      if (ref != null && ref > 0) {
        _putTrackQuote(
          PriceQuote.fromYuan(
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
            track: baseTrack,
            kind: QuoteKind.survey,
          ),
        );
      }
    }

    // 3) 外部注入快照（云端 v1/v2 缓存与用户锁价）
    mergeQuotes(initialQuotes.values);
    mergeQuotes(initialTrackQuotes);

    // 4) 内存代际行情指数与全品类分组行情指数联动
    if (initialRamRates.isNotEmpty) {
      applyRamMarketRates(initialRamRates);
    }
    if (initialMarketIndexes.isNotEmpty) {
      applyMarketIndexes(initialMarketIndexes);
    }
  }

  /// 按锚点年龄计算有效可信度上限
  static double baselineConfidenceForAge(int ageDays) {
    if (ageDays <= 30) return 0.65;
    if (ageDays <= 60) return 0.55;
    if (ageDays <= 90) return 0.45;
    return 0.30;
  }

  /// 合并新报价：按 (partId, track) 独立存储，弱证据不覆盖同轨仍有效的强证据，同时递增 version 使缓存失效
  void mergeQuotes(Iterable<PriceQuote> incoming) {
    var changed = false;
    final touchedRamDdrs = <String>{};
    for (final q in incoming) {
      if (!q.isKnown) continue;
      final existing = _trackQuotes[q.partId]?[q.track];
      if (existing == null ||
          !existing.isKnown ||
          existing.estimated ||
          existing.expired ||
          q.source == PriceKind.verified ||
          q.confidence >= existing.confidence - 0.05) {
        _putTrackQuote(q);
        changed = true;
        final spec = _byId[q.partId];
        if (spec != null &&
            spec.category == '内存' &&
            q.track == PriceTrack.newRetail &&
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

  /// 用户手动锁定某件配件现价（「我看到现价 ¥XXX」），立即生效且不被云端刷新覆盖
  PriceQuote setUserPriceOverride(
    String partId, {
    required PriceTrack track,
    required double priceYuan,
  }) {
    final q = PriceQuote.fromYuan(
      partId: partId,
      midYuan: priceYuan,
      lowYuan: priceYuan * 0.99,
      highYuan: priceYuan * 1.01,
      confidence: 0.96,
      sampleCount: 1,
      source: PriceKind.verified,
      updatedAt: _now,
      estimated: false,
      track: track,
      kind: QuoteKind.paidClaim,
      asOf: _now,
    );
    _putTrackQuote(q);
    version++;
    return q;
  }

  /// 解析云端返回的分组大盘行情指数（显卡/CPU/SSD 等）
  Map<String, MarketIndexRate> parseCloudMarketIndexes(
    Map<String, dynamic>? raw,
  ) {
    if (raw == null || raw.isEmpty) return const {};
    final out = <String, MarketIndexRate>{};
    for (final e in raw.entries) {
      if (e.value is! Map) continue;
      final rate = MarketIndexRate.fromJson(
        e.key,
        Map<String, dynamic>.from(e.value as Map),
      );
      if (rate != null && rate.isValidAt(_now)) out[rate.group] = rate;
    }
    return out;
  }

  /// 应用分组配对指数（P_hat = P_base * (I_t / 100)^beta），仅修正未拿到实价的基线型号，绝不二次滚动推算
  bool applyMarketIndexes(Map<String, MarketIndexRate> incoming) {
    var changed = false;
    for (final e in incoming.entries) {
      final idx = e.value;
      if (!idx.isValidAt(_now)) continue;
      _marketIndexes[idx.group] = idx;
      final ratio = math.pow(idx.level / 100.0, 0.85).toDouble().clamp(0.45, 2.5);
      if ((ratio - 1.0).abs() < 0.03) continue;

      for (final spec in library) {
        final match = _indexGroupAndTrackFor(spec);
        if (match == null || match.$1 != idx.group) continue;
        final track = match.$2;
        final cur = _trackQuotes[spec.id]?[track];
        if (cur != null &&
            cur.isKnown &&
            !cur.estimated &&
            cur.source != PriceKind.baseline) {
          continue;
        }
        final baseFen = _baselineMidFen[spec.id];
        if (baseFen == null || baseFen <= 0) continue;
        final scaled = (baseFen * ratio).round();
        if (scaled <= 0) continue;
        _putTrackQuote(
          PriceQuote(
            partId: spec.id,
            lowFen: (scaled * 0.90).round(),
            midFen: scaled,
            highFen: (scaled * 1.12).round(),
            confidence: 0.56,
            sampleCount: idx.anchors,
            source: PriceKind.web,
            updatedAt: idx.asOf,
            asOf: idx.asOf,
            estimated: true,
            track: track,
            kind: QuoteKind.survey,
            flags: const ['index_propagated'],
          ),
          updatePrimary: track == defaultTrackForSpec(spec),
        );
        changed = true;
      }
    }
    if (changed) version++;
    return changed;
  }

  static (String, PriceTrack)? _indexGroupAndTrackFor(HardwareSpec spec) {
    final baseTrack = defaultTrackForSpec(spec);
    final y = _yearVal(spec) ?? 2023;
    if (spec.category == '显卡') {
      if (baseTrack == PriceTrack.salvage) return ('gpu_salvage', PriceTrack.salvage);
      if (baseTrack == PriceTrack.used || y <= 2022) {
        return ('gpu_used_main', PriceTrack.used);
      }
      return ('gpu_new_main', PriceTrack.newRetail);
    }
    if (spec.category == 'CPU') {
      if (baseTrack == PriceTrack.salvage) return ('cpu_salvage', PriceTrack.salvage);
      if (y >= 2022) return ('cpu_tray_main', PriceTrack.tray);
    }
    if (spec.category == '硬盘' && baseTrack == PriceTrack.newRetail) {
      return ('ssd_pcie4', PriceTrack.newRetail);
    }
    return null;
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

        final cur = _trackQuotes[spec.id]?[PriceTrack.newRetail];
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

        _putTrackQuote(
          PriceQuote(
            partId: spec.id,
            lowFen: (scaledMidFen * lowRatio).round(),
            midFen: scaledMidFen,
            highFen: (scaledMidFen * highRatio).round(),
            confidence: effectiveConf,
            sampleCount: rate.sampleCount,
            source: rate.source,
            updatedAt: rate.updatedAt,
            asOf: rate.updatedAt,
            estimated: effectiveConf < 0.65,
            expired: false,
            track: PriceTrack.newRetail,
            kind: QuoteKind.survey,
          ),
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
        final q = _trackQuotes[spec.id]?[PriceTrack.newRetail];
        final baseFen = _baselineMidFen[spec.id];
        if (q == null ||
            !q.isKnown ||
            q.track != PriceTrack.newRetail ||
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
        final cur = _trackQuotes[spec.id]?[PriceTrack.newRetail];
        if (cur != null &&
            cur.isKnown &&
            !cur.estimated &&
            cur.source != PriceKind.baseline) {
          continue;
        }
        final baseFen = _baselineMidFen[spec.id];
        if (baseFen == null || baseFen <= 0) continue;
        final scaled = (baseFen * factor).round();
        _putTrackQuote(
          PriceQuote(
            partId: spec.id,
            lowFen: (scaled * 0.90).round(),
            midFen: scaled,
            highFen: (scaled * 1.12).round(),
            confidence: (bestConf * 0.85).clamp(0.45, 0.80),
            sampleCount: ratios.length,
            source: bestSrc,
            updatedAt: _now,
            asOf: _now,
            estimated: false,
            track: PriceTrack.newRetail,
            kind: QuoteKind.survey,
          ),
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
      for (final q in additions.values) {
        _putTrackQuote(q);
      }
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
    Set<PriceTrack>? Function(HardwareSpec spec)? tracksFor,
  }) {
    final picked = <String>{};

    PriceQuote resolveQ(String id, HardwareSpec? spec) {
      final tracks = (spec != null && tracksFor != null) ? tracksFor(spec) : null;
      return quoteFor(id, allowedTracks: tracks);
    }

    // 0) 优先为候选内存保留最多 2 个核价名额（优先尚未拿到实时网价/社区价的型号）
    var ramPicked = 0;
    for (final id in shortlistedIds) {
      if (ramPicked >= 2 || picked.length >= normalSlots) break;
      final spec = _byId[id];
      if (spec == null || spec.category != '内存') continue;
      final q = resolveQ(id, spec);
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
      final spec = _byId[id];
      final tracks = (spec != null && tracksFor != null) ? tracksFor(spec) : null;
      final q = resolveQ(id, spec);
      // 若用户明确指定非默认轨道（如 tray / used）且尚未有该轨实时价，必须优先纳入核价
      final missingRequestedTrack = tracks != null &&
          tracks.any((t) =>
              t != PriceTrack.newRetail &&
              (_trackQuotes[id]?[t]?.isKnown != true ||
                  _trackQuotes[id]?[t]?.source == PriceKind.baseline));
      if (!missingRequestedTrack && q.isCoreReady && q.source != PriceKind.baseline) {
        continue;
      }
      final priority = missingRequestedTrack
          ? 0.95
          : (q.isKnown ? q.spreadRatio + 0.15 : 1.0) * (1.0 - q.confidence);
      normalCandidates.add((id: id, priority: priority));
    }
    normalCandidates.sort((a, b) => b.priority.compareTo(a.priority));
    for (final c in normalCandidates) {
      if (picked.length >= normalSlots) break;
      picked.add(c.id);
    }

    // 2) 探索池：防 unknown / 缺锚点 / 缺二手散片轨型号永久饿死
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

  /// 解析云函数 mode:'quotes' 返回的紧凑报价数组（v1 兼容）
  List<PriceQuote> parseCloudQuotes(List<dynamic> rawRows) {
    final out = <PriceQuote>[];
    for (final r in rawRows) {
      if (r is! List || r.length < 7) continue;
      final id = '${r[0]}'.trim();
      final spec = _byId[id];
      if (spec == null) continue;
      final lowFen = (r[1] is num) ? (r[1] as num).round() : 0;
      final midFen = (r[2] is num) ? (r[2] as num).round() : 0;
      final highFen = (r[3] is num) ? (r[3] as num).round() : 0;
      final confPct = (r[4] is num) ? (r[4] as num).toDouble() : 0.0;
      final srcStr = '${r[5]}'.trim().toLowerCase();
      final samples = (r[6] is num) ? (r[6] as num).toInt() : 1;
      if (midFen <= 0) continue;

      final source = switch (srcStr) {
        'verified' || 'api' => PriceKind.verified,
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
        asOf: _now,
        estimated: false,
        track: defaultTrackForSpec(spec),
      ));
    }
    return out;
  }

  /// 解析云函数 mode:'quotes' v2 返回的多轨富结构报价数组（q2）
  List<PriceQuote> parseCloudQuotesV2(List<dynamic> rawV2) {
    final out = <PriceQuote>[];
    for (final item in rawV2) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final id = '${m['id'] ?? ''}'.trim();
      final spec = _byId[id];
      if (spec == null) continue;
      final midFen = m['midFen'] is num ? (m['midFen'] as num).round() : 0;
      if (midFen <= 0) continue;
      final lowFen = m['lowFen'] is num ? (m['lowFen'] as num).round() : midFen;
      final highFen = m['highFen'] is num ? (m['highFen'] as num).round() : midFen;
      final confPct = m['confPct'] is num ? (m['confPct'] as num).toDouble() : 65.0;
      final samples = m['samples'] is num ? (m['samples'] as num).toInt() : 1;
      final srcStr = '${m['source'] ?? 'web'}'.trim().toLowerCase();
      final source = switch (srcStr) {
        'verified' || 'api' => PriceKind.verified,
        'community' => PriceKind.community,
        'web' => PriceKind.web,
        _ => PriceKind.baseline,
      };
      final track = parsePriceTrack('${m['track'] ?? ''}') ??
          defaultTrackForSpec(spec);
      final kind = parseQuoteKind('${m['kind'] ?? ''}');
      final asOfMs = m['asOf'] is num
          ? (m['asOf'] as num).toInt()
          : _now.millisecondsSinceEpoch;
      final flags = m['flags'] is List
          ? [for (final f in m['flags'] as List) '$f'.trim()]
          : const <String>[];
      out.add(PriceQuote(
        partId: id,
        lowFen: math.min(lowFen > 0 ? lowFen : midFen, midFen),
        midFen: midFen,
        highFen: math.max(highFen >= midFen ? highFen : midFen, midFen),
        confidence: (confPct / 100.0).clamp(0.0, 1.0),
        sampleCount: samples,
        source: source,
        updatedAt: _now,
        asOf: DateTime.fromMillisecondsSinceEpoch(asOfMs),
        estimated: m['method'] == 'index',
        track: track,
        kind: kind,
        flags: flags,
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
