import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import '../agent/price_engine.dart';
import '../data/hardware_catalog.dart';
import '../data/reference_prices.dart';
import '../models/hardware_spec.dart';

/// 有效参考价解析结果（向 UI 透明说明来源与时效）
class EffectivePriceInfo {
  const EffectivePriceInfo({
    required this.price,
    required this.sourceLabel,
    required this.isLive,
  });

  final double price;
  final String sourceLabel;
  final bool isLive;
}

/// 本地持久化实时行情缓存（SharedPreferences，0 Token 跨页复用）
/// 同时支撑 AI 装机、硬件库详情与配件选择器中的动态内存/硬件行情联动
class MarketPriceStore {
  MarketPriceStore._();

  static final MarketPriceStore instance = MarketPriceStore._();

  static const _kStorageKey = 'diy_market_price_cache_v1';
  static const _kSkuMaxAgeDays = 7;
  static const _kRamAutoStaleHours = 6;

  bool _loaded = false;
  final Map<String, PriceQuote> _skuQuotes = {};
  final Map<String, RamMarketRate> _ramRates = {};

  /// 基于当前静态锚点计算 DDR4 / DDR5 的每 GB 基准中位价（分/GB）
  late final Map<String, int> _baselinePerGbFen = _computeBaselinePerGb();

  Map<String, PriceQuote> get skuQuotes => Map.unmodifiable(_skuQuotes);
  Map<String, RamMarketRate> get ramRates => Map.unmodifiable(_ramRates);

  /// 默认主流参考：DDR4 16GB / DDR5 32GB 基准元
  double get baselineDdr4_16gYuan =>
      ((_baselinePerGbFen['DDR4'] ?? 4370) * 16) / 100.0;
  double get baselineDdr5_32gYuan =>
      ((_baselinePerGbFen['DDR5'] ?? 6250) * 32) / 100.0;

  double get currentDdr4_16gYuan =>
      _ramRates['DDR4']?.estimateYuanForGb(16) ?? baselineDdr4_16gYuan;
  double get currentDdr5_32gYuan =>
      _ramRates['DDR5']?.estimateYuanForGb(32) ?? baselineDdr5_32gYuan;

  bool get hasManualRamRate =>
      _ramRates.values.any((r) => r.source == PriceKind.verified);

  bool get hasLiveRamRate => _ramRates.isNotEmpty;

  DateTime? get latestRamUpdatedAt {
    DateTime? latest;
    for (final r in _ramRates.values) {
      if (latest == null || r.updatedAt.isAfter(latest)) {
        latest = r.updatedAt;
      }
    }
    return latest;
  }

  /// 是否超过 6 小时未刷新云端内存行情（手动覆盖时不强制自动刷新）
  bool get isRamIndexStale {
    if (hasManualRamRate) return false;
    final t = latestRamUpdatedAt;
    if (t == null) return true;
    return DateTime.now().difference(t).inHours >= _kRamAutoStaleHours;
  }

  Future<void> init({bool forceReload = false}) async {
    if (_loaded && !forceReload) return;
    _skuQuotes.clear();
    _ramRates.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kStorageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          final now = DateTime.now();
          final rawSkus = decoded['skus'];
          if (rawSkus is Map) {
            for (final e in rawSkus.entries) {
              if (e.value is! Map) continue;
              final m = Map<String, dynamic>.from(e.value as Map);
              final q = _quoteFromJson(e.key.toString(), m);
              if (q != null &&
                  now.difference(q.updatedAt).inDays <= _kSkuMaxAgeDays) {
                _skuQuotes[q.partId] = q;
              }
            }
          }
          final rawRam = decoded['ramIndex'];
          if (rawRam is Map) {
            for (final e in rawRam.entries) {
              if (e.value is! Map) continue;
              final rate = RamMarketRate.fromJson(
                e.key.toString(),
                Map<String, dynamic>.from(e.value as Map),
              );
              if (rate != null && rate.isValid) {
                // 非手动云端缓存保留最多 7 天
                if (rate.source == PriceKind.verified ||
                    now.difference(rate.updatedAt).inDays <= _kSkuMaxAgeDays) {
                  _ramRates[rate.ddr] = rate;
                }
              }
            }
          }
        }
      }
    } catch (_) {}
    _loaded = true;
  }

  /// 持久化云端返回的实时单品报价与 DDR4/DDR5 代际行情指数
  Future<void> saveCloudUpdate({
    Iterable<PriceQuote> quotes = const [],
    Map<String, RamMarketRate> ramRates = const {},
  }) async {
    var dirty = false;
    for (final q in quotes) {
      if (!q.isKnown || q.estimated) continue;
      if (q.source == PriceKind.web ||
          q.source == PriceKind.community ||
          q.source == PriceKind.verified) {
        _skuQuotes[q.partId] = q;
        dirty = true;
      }
    }
    for (final e in ramRates.entries) {
      final rate = e.value;
      if (!rate.isValid) continue;
      final prev = _ramRates[rate.ddr];
      if (prev != null &&
          prev.source == PriceKind.verified &&
          rate.source != PriceKind.verified) {
        continue;
      }
      _ramRates[rate.ddr] = rate;
      dirty = true;
    }
    if (dirty) await _persist();
  }

  /// 用户自定义当前主流内存行情（输入 DDR4 16GB 与/或 DDR5 32GB 市场价，自动按比例联动全库内存）
  Future<void> setManualRamBenchmark({
    double? ddr4_16gYuan,
    double? ddr5_32gYuan,
  }) async {
    final now = DateTime.now();
    if (ddr4_16gYuan != null && ddr4_16gYuan >= 160 && ddr4_16gYuan <= 4000) {
      final perGbFen = (ddr4_16gYuan * 100 / 16).round();
      _ramRates['DDR4'] = RamMarketRate(
        ddr: 'DDR4',
        perGbFen: perGbFen,
        lowPerGbFen: (perGbFen * 0.94).round(),
        highPerGbFen: (perGbFen * 1.06).round(),
        confidence: 0.95,
        sampleCount: 1,
        source: PriceKind.verified,
        updatedAt: now,
      );
    }
    if (ddr5_32gYuan != null && ddr5_32gYuan >= 400 && ddr5_32gYuan <= 12000) {
      final perGbFen = (ddr5_32gYuan * 100 / 32).round();
      _ramRates['DDR5'] = RamMarketRate(
        ddr: 'DDR5',
        perGbFen: perGbFen,
        lowPerGbFen: (perGbFen * 0.94).round(),
        highPerGbFen: (perGbFen * 1.06).round(),
        confidence: 0.95,
        sampleCount: 1,
        source: PriceKind.verified,
        updatedAt: now,
      );
    }
    await _persist();
  }

  /// 清除自定义内存行情，恢复云端或内置参考价
  Future<void> clearRamRates() async {
    _ramRates.clear();
    await _persist();
  }

  /// 供硬件详情页与配件选择器使用的统一参考价解析（优先实时行情 / 内存行情联动，兜底静态锚点）
  EffectivePriceInfo? effectivePriceFor(HardwareSpec spec) {
    final direct = _skuQuotes[spec.id];
    if (direct != null &&
        direct.isKnown &&
        !direct.estimated &&
        (spec.category != '内存' || !hasManualRamRate)) {
      final label = switch (direct.source) {
        PriceKind.verified => '实价记录',
        PriceKind.community => '社区行情',
        PriceKind.web => '实时行情',
        _ => '参考价（$kRefPriceDate）',
      };
      return EffectivePriceInfo(
        price: direct.midYuan.roundToDouble(),
        sourceLabel: label,
        isLive: true,
      );
    }

    final baseRef = lookupReferencePrice(spec.category, spec.model);

    if (spec.category == '内存' && !_isSalvageOrEcc(spec)) {
      final ddr = _extractDdr(spec);
      final gb = _extractGb(spec);
      final rate = ddr == null ? null : _ramRates[ddr];
      if (rate != null && rate.isValid && gb != null && gb > 0) {
        final basePerGb = _baselinePerGbFen[ddr!];
        final double scaled;
        if (baseRef != null && baseRef > 0 && basePerGb != null && basePerGb > 0) {
          final ratio = (rate.perGbFen / basePerGb).clamp(0.25, 4.0);
          scaled = (baseRef * ratio).roundToDouble();
        } else {
          scaled = rate.estimateYuanForGb(gb).roundToDouble();
        }
        final label = rate.source == PriceKind.verified ? '自定义行情' : '实时行情联动';
        return EffectivePriceInfo(price: scaled, sourceLabel: label, isLive: true);
      }
    }

    if (baseRef != null && baseRef > 0) {
      return EffectivePriceInfo(
        price: baseRef,
        sourceLabel: '参考价（$kRefPriceDate）',
        isLive: false,
      );
    }
    return null;
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = {
        'skus': {
          for (final e in _skuQuotes.entries) e.key: _quoteToJson(e.value),
        },
        'ramIndex': {
          for (final e in _ramRates.entries) e.key: e.value.toJson(),
        },
      };
      await prefs.setString(_kStorageKey, jsonEncode(payload));
    } catch (_) {}
  }

  static Map<String, int> _computeBaselinePerGb() {
    final buckets = <String, List<int>>{};
    for (final spec in kHardwareCatalog) {
      if (spec.category != '内存' || _isSalvageOrEcc(spec)) continue;
      final ref = lookupReferencePrice(spec.category, spec.model);
      if (ref == null || ref <= 0) continue;
      final ddr = _extractDdr(spec);
      final gb = _extractGb(spec);
      if (ddr == null || gb == null || gb <= 0) continue;
      buckets.putIfAbsent(ddr, () => []).add((ref * 100 / gb).round());
    }
    final out = <String, int>{};
    for (final e in buckets.entries) {
      e.value.sort();
      out[e.key] = e.value[e.value.length ~/ 2];
    }
    return out;
  }

  static bool _isSalvageOrEcc(HardwareSpec s) {
    final m = s.model.toUpperCase();
    if (m.contains('ECC') || m.contains('拆机') || m.contains('二手')) return true;
    return s.specs.any((e) => e.label == '成色' && e.value.contains('二手'));
  }

  static String? _extractDdr(HardwareSpec s) {
    for (final e in s.specs) {
      if (e.label == '类型') {
        final m = RegExp(r'DDR\d', caseSensitive: false).firstMatch(e.value);
        if (m != null) return m.group(0)!.toUpperCase();
      }
    }
    return RegExp(r'DDR\d', caseSensitive: false)
        .firstMatch(s.model)
        ?.group(0)
        ?.toUpperCase();
  }

  static int? _extractGb(HardwareSpec s) {
    for (final e in s.specs) {
      if (e.label == '容量') {
        final m = RegExp(r'(\d+)\s*GB', caseSensitive: false).firstMatch(e.value);
        if (m != null) return int.tryParse(m.group(1)!);
      }
    }
    final m = RegExp(r'(\d+)\s*GB', caseSensitive: false).firstMatch(s.model);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  static Map<String, dynamic> _quoteToJson(PriceQuote q) => {
        'lowFen': q.lowFen,
        'midFen': q.midFen,
        'highFen': q.highFen,
        'confidence': q.confidence,
        'sampleCount': q.sampleCount,
        'source': q.source.name,
        'updatedAt': q.updatedAt.millisecondsSinceEpoch,
      };

  static PriceQuote? _quoteFromJson(String id, Map<String, dynamic> m) {
    final mid = (m['midFen'] is num) ? (m['midFen'] as num).round() : 0;
    if (mid <= 0) return null;
    final low = (m['lowFen'] is num) ? (m['lowFen'] as num).round() : mid;
    final high = (m['highFen'] is num) ? (m['highFen'] as num).round() : mid;
    final conf = (m['confidence'] is num) ? (m['confidence'] as num).toDouble() : 0.7;
    final samples = (m['sampleCount'] is num) ? (m['sampleCount'] as num).toInt() : 1;
    final srcStr = (m['source'] ?? 'web').toString().toLowerCase();
    final source = switch (srcStr) {
      'verified' => PriceKind.verified,
      'community' => PriceKind.community,
      'web' => PriceKind.web,
      _ => PriceKind.baseline,
    };
    final ts = (m['updatedAt'] is num)
        ? (m['updatedAt'] as num).toInt()
        : DateTime.now().millisecondsSinceEpoch;
    return PriceQuote(
      partId: id,
      lowFen: math.min(low, mid),
      midFen: mid,
      highFen: math.max(high, mid),
      confidence: conf.clamp(0.0, 1.0),
      sampleCount: samples,
      source: source,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(ts),
      estimated: false,
    );
  }
}
