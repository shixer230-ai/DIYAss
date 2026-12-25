import 'dart:math' as math;

import '../analysis/value_index.dart';
import '../data/reference_prices.dart';
import '../models/hardware_spec.dart';

/// 本地硬件库检索条件（供硬件组装智能体调用）
class CatalogSearchQuery {
  const CatalogSearchQuery({
    required this.category,
    this.query = '',
    this.socket,
    this.memType,
    this.limit = 8,
  });

  final String category;
  final String query;
  final String? socket;
  final String? memType;
  final int limit;

  factory CatalogSearchQuery.fromJson(Map<String, dynamic> json) {
    final rawLimit = json['limit'];
    final parsedLimit = rawLimit is num
        ? rawLimit.toInt()
        : int.tryParse('${rawLimit ?? ''}') ?? 8;
    return CatalogSearchQuery(
      category: normalizeCatalogCategory('${json['category'] ?? ''}'),
      query: '${json['query'] ?? ''}'.trim(),
      socket: _optStr(json['socket']),
      memType: _optStr(json['memType'] ?? json['mem_type']),
      limit: parsedLimit.clamp(1, 15),
    );
  }
}

/// 本地硬件库单条检索命中结果
class CatalogSearchHit {
  const CatalogSearchHit({
    required this.spec,
    this.refPrice,
    this.rankScore = 0,
  });

  final HardwareSpec spec;
  final double? refPrice;
  final double rankScore;

  Map<String, dynamic> toAgentJson() {
    final specMap = <String, String>{};
    const importantSpecs = {
      '插槽',
      '核心/线程',
      '默认TDP',
      '功耗',
      '显存',
      '内存支持',
      '类型',
      '容量',
      '额定功率',
      '转换效率',
      '板型',
      '板型支持',
      '发行日期',
      '接口',
    };
    for (final s in spec.specs) {
      if (importantSpecs.contains(s.label) || specMap.length < 5) {
        specMap[s.label] = s.value;
      }
    }
    final benchMap = <String, String>{};
    for (final b in spec.benchmarks.take(4)) {
      benchMap[b.label] = b.value;
    }
    return {
      'category': spec.category,
      'brand': spec.brand,
      'model': spec.model,
      if (refPrice != null && refPrice! > 0) 'refPrice': refPrice!.round(),
      if (specMap.isNotEmpty) 'specs': specMap,
      if (benchMap.isNotEmpty) 'benchmarks': benchMap,
    };
  }
}

/// 品类归一化：把英文或口语品类统一到硬件库标准名
String normalizeCatalogCategory(String raw) {
  const alias = {
    'cpu': 'CPU',
    'CPU': 'CPU',
    '处理器': 'CPU',
    '显卡': '显卡',
    'gpu': '显卡',
    '主板': '主板',
    'mb': '主板',
    'motherboard': '主板',
    '内存': '内存',
    'ram': '内存',
    '内存条': '内存',
    '硬盘': '硬盘',
    'ssd': '硬盘',
    'storage': '硬盘',
    '固态': '硬盘',
    '固态硬盘': '硬盘',
    '电源': '电源',
    'psu': '电源',
    '机箱': '机箱',
    'case': '机箱',
    '散热': '散热',
    'cooler': '散热',
    '散热器': '散热',
  };
  final t = raw.trim();
  return alias[t] ?? alias[t.toLowerCase()] ?? t;
}

/// 在本地硬件库中按品类、插槽、内存代别和关键词检索候选配件
List<CatalogSearchHit> searchLocalCatalog(
  CatalogSearchQuery q,
  List<HardwareSpec> library, {
  Map<String, double> extraPrices = const {},
}) {
  final cat = normalizeCatalogCategory(q.category);
  final socketFilter = q.socket?.trim().toLowerCase();
  final memFilter = q.memType?.trim().toUpperCase();
  final tokens = _splitTokens(q.query);

  final hits = <CatalogSearchHit>[];
  for (final spec in library) {
    if (cat.isNotEmpty && spec.category != cat) continue;

    if (socketFilter != null && socketFilter.isNotEmpty) {
      final sock = (_specOf(spec, '插槽') ?? '').toLowerCase();
      if (sock.isEmpty || !sock.contains(socketFilter)) continue;
    }

    if (memFilter != null && memFilter.isNotEmpty) {
      final memRaw = '${_specOf(spec, '内存支持') ?? ''} ${_specOf(spec, '类型') ?? ''} ${spec.model}'
          .toUpperCase();
      if (!memRaw.contains(memFilter)) continue;
    }

    final hay = _buildSearchText(spec);
    var matchScore = 0.0;
    if (tokens.isNotEmpty) {
      var matched = 0;
      for (final tok in tokens) {
        if (spec.model.toLowerCase().contains(tok)) {
          matched++;
          matchScore += 30;
        } else if (hay.contains(tok)) {
          matched++;
          matchScore += 15;
        }
      }
      if (matched == 0) continue;
      // 多词全命中明显加权
      if (matched == tokens.length) matchScore += 25;
    }

    final price = extraPrices['${spec.category}|${spec.model}'] ??
        lookupReferencePrice(spec.category, spec.model);
    final perfRank = _primaryMetric(spec);
    final recency = _releaseYear(spec) ?? 2020;

    // 有参考价、新款、跑分完整的优先露出，方便智能体挑到高质量型号
    final rankScore = matchScore +
        (price != null ? 8.0 : 0.0) +
        math.max(0, recency - 2018) * 1.2 +
        perfRank;

    hits.add(CatalogSearchHit(
      spec: spec,
      refPrice: price,
      rankScore: rankScore,
    ));
  }

  hits.sort((a, b) => b.rankScore.compareTo(a.rankScore));
  return hits.take(q.limit).toList();
}

/// 从用户自然语言需求中提取目标预算（元），未提到返回 null
double? extractBudgetFromRequest(String request) {
  // 只合并千分位逗号（如 12,000），保留中文逗号作为分隔防止把「6000，2K」拼成 60002
  final text = request
      .replaceAllMapped(RegExp(r'(\d),(\d{3})\b'), (m) => '${m[1]}${m[2]}')
      .replaceAll('，', ' ');

  // 1) 「1.2万」「1万」「1.5w」
  final wan = RegExp(r'(\d+(?:\.\d+)?)\s*(?:万|w|W)(?:元|块|左右|以内|预算)?')
      .firstMatch(text);
  if (wan != null) {
    final n = double.tryParse(wan.group(1)!);
    if (n != null && n >= 0.1 && n <= 20) return n * 10000;
  }

  // 2) 「5k」「6.5K」
  final kilo = RegExp(r'(?<![a-zA-Z0-9])(\d+(?:\.\d+)?)\s*[kK](?![a-zA-Z0-9])')
      .firstMatch(text);
  if (kilo != null) {
    final n = double.tryParse(kilo.group(1)!);
    // 排除 2K / 4K 分辨率（通常紧跟分辨率/画质/游戏或前面没写预算）
    final full = text;
    final start = kilo.start;
    final around = full.substring(
      math.max(0, start - 6),
      math.min(full.length, kilo.end + 6),
    );
    final looksLikeRes = (n == 2 || n == 4 || n == 8) &&
        !RegExp(r'预算|价位|块钱|元|左右|以内').hasMatch(around);
    if (n != null && n >= 1 && n <= 100 && !looksLikeRes) {
      return n * 1000;
    }
  }

  // 3) 显式预算词：「预算 6000」「6000 元」「6000 左右」「6000 以内」「6000 块」
  final explicit = RegExp(
    r'(?:预算|价位|控制在|不超过|最多|大概|约|¥|￥)\s*(\d{3,6})|(\d{3,6})\s*(?:元|块|左右|以内|上下|预算)',
  ).firstMatch(text);
  if (explicit != null) {
    final raw = explicit.group(1) ?? explicit.group(2);
    final n = raw == null ? null : double.tryParse(raw);
    if (n != null && n >= 800 && n <= 200000) return n;
  }

  return null;
}

/// 根据用户描述推断最关注的核心评估轴键名（用于循环验证时重点检查）
List<String> inferFocusAxes(String request) {
  final t = request.toLowerCase();
  final axes = <String>{};
  if (RegExp(r'3a|单机|黑神话|赛博|2077|光追|4k|2k|高画质|大作').hasMatch(t)) {
    axes.addAll(['gpu', 'aaa']);
  }
  if (RegExp(r'网游|电竞|fps|cs2|csgo|瓦|无畏契约|永劫|lol|apex|吃鸡|pubg|高刷').hasMatch(t)) {
    axes.addAll(['single', 'esports']);
  }
  if (RegExp(r'视频|剪辑|pr|premiere|达芬奇|ae|渲染|后期|blender|建模|创作|剪映').hasMatch(t)) {
    axes.addAll(['multi', 'video']);
  }
  if (RegExp(r'ai|大模型|llm|炼丹|sd|stable|comfyui|深度学习|绘图|本地部署').hasMatch(t)) {
    axes.addAll(['gpu', 'ai']);
  }
  if (RegExp(r'办公|核显|家用|轻度|静音|省电|低功耗|文档|编程|开发|多开|虚拟机').hasMatch(t)) {
    axes.addAll(['general', 'power']);
  }
  if (RegExp(r'稳定|耐用|电源稳|不翻车|长期').hasMatch(t)) {
    axes.add('stability');
  }
  return axes.toList();
}

/// 用户是否明确要求尽量省钱/入门办公（避免预算偏低时误报「浪费预算」）
bool prefersFrugalBuild(String request) {
  return RegExp(r'省钱|越便宜|尽量便宜|核显|纯办公|入门|够用就行').hasMatch(request);
}

String? _optStr(dynamic v) {
  if (v == null) return null;
  final s = '$v'.trim();
  return s.isEmpty ? null : s;
}

List<String> _splitTokens(String q) {
  return q
      .toLowerCase()
      .split(RegExp(r'[\s,，、/+]+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
}

String? _specOf(HardwareSpec spec, String label) {
  for (final s in spec.specs) {
    if (s.label == label) return s.value;
  }
  return null;
}

int? _releaseYear(HardwareSpec spec) {
  final raw = _specOf(spec, '发行日期');
  if (raw == null) return null;
  final m = RegExp(r'\d{4}').firstMatch(raw);
  return m == null ? null : int.tryParse(m.group(0)!);
}

String _buildSearchText(HardwareSpec spec) {
  final b = StringBuffer()
    ..write(spec.category.toLowerCase())
    ..write(' ')
    ..write(spec.brand.toLowerCase())
    ..write(' ')
    ..write(spec.model.toLowerCase());
  for (final s in spec.specs) {
    b
      ..write(' ')
      ..write(s.label.toLowerCase())
      ..write(' ')
      ..write(s.value.toLowerCase());
  }
  return b.toString();
}

/// 轻微的性能/规格完整度加权（0..10），用于同类候选中优先排序有完整数据的型号
double _primaryMetric(HardwareSpec spec) {
  if (spec.category == 'CPU') {
    for (final b in spec.benchmarks) {
      if (b.label == 'Cinebench R23 多核') {
        final v = parseBench(b.value);
        if (v != null) return (v / 5000).clamp(0.0, 8.0);
      }
    }
  } else if (spec.category == '显卡') {
    for (final b in spec.benchmarks) {
      if (b.label == '3DMark Time Spy') {
        final v = parseBench(b.value);
        if (v != null) return (v / 4000).clamp(0.0, 8.0);
      }
    }
  } else if (spec.category == '电源') {
    final w = parseBench(_specOf(spec, '额定功率') ?? '');
    if (w != null) return (w / 200).clamp(0.0, 6.0);
  }
  return spec.benchmarks.isNotEmpty ? 2.0 : 0.0;
}
