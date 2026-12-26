import '../models/hardware_spec.dart';

/// 硬件名称智能匹配引擎：
/// - 供 `findSpec`（兼容性、性价比、雷达图、云端识别结果对齐）使用
/// - 供 `parseHardwareFromText`（截图 OCR 本地识别）使用
///
/// 设计目标：
/// 1. 高召回：电商标题常见的省略前缀（无 GeForce/Radeon/酷睿/锐龙）、无空格（RTX5080）、
///    非公长名（七彩虹 iGame RTX 5080 火神 OC 16G）、容量简写（1T/16G）、别名（9950X3D V2）均可识别；
/// 2. 高精确：按匹配特异性打分 + 变体后缀边界保护，杜绝把 RTX 5070 Ti 错配成 RTX 5070、
///    把 RTX 4070 错配成 RTX 4070 Ti Super、把 9950X3D2 错配成 9950X、把 DDR5-5600 错配成 锐龙 5 5600

final RegExp _normSepRe = RegExp(r'[\u3000\s\-_/·—–()（）\[\]【】,，.。:+*×]+');
final RegExp _normTbRe = RegExp(r'(\d+)\s*t(?![a-z0-9])');
final RegExp _normGbRe = RegExp(r'(\d+)\s*g(?!(?:b|hz|tx|ts|t|re|ddr))');
final RegExp _aliasSplitRe = RegExp(r'[/、,，]');
final RegExp _ryzenModelRe = RegExp(r'^锐龙\s*([3579])\s+(.+)$');
final RegExp _ultraModelRe = RegExp(r'ultra\s*([579])\s+(.+)$', caseSensitive: false);
final RegExp _coreIModelRe = RegExp(r'(i[3579])[-\s]+(.+)$', caseSensitive: false);
final RegExp _xeonModelRe = RegExp(r'(e[35])[-\s]+(.+)$', caseSensitive: false);
final RegExp _mbFullStripRe = RegExp(
  r'\b(?:wifi\s*6e?|wifi\s*7|wifi|ax|ddr[45]|d[45]|gaming|mag|mpg|rog|strix|tuf|prime|pro)\b',
  caseSensitive: false,
);
final RegExp _mbWifiStripRe = RegExp(
  r'\b(?:wifi\s*6e?|wifi\s*7|wifi|ax|ddr[45]|d[45])\b',
  caseSensitive: false,
);
final RegExp _multiSpaceRe = RegExp(r'\s+');
final RegExp _caseNoiseRe = RegExp(r'标准版|标准|黑色|白色');
final RegExp _digitsOnlyRe = RegExp(r'^\d+$');
final RegExp _distinctiveCpuRe = RegExp(
  r'^\d{3,5}(?:k|kf|ks|f|x|xt|x3d|x3d2|x3dv2|g|ge|t|kplus|kfplus|v[234])$',
);
final RegExp _vramGbRe = RegExp(r'(\d+)\s*gb', caseSensitive: false);
final RegExp _trailingGbRe = RegExp(r'\d+\s*gb$', caseSensitive: false);

/// 规范化用于匹配：小写 + 统一容量简写（1T→1TB、16G→16GB）+ 统一常见前缀简写（R7/U7）
/// + 去空白与标点，保留纯字母数字与中文
String normalizeHardwareText(String raw) {
  var s = raw.toLowerCase();
  // 统一全角括号/符号与常见分隔符为空格，方便先做词级单位归一化
  s = s.replaceAll(_normSepRe, ' ');
  // 电商常见容量简写：1t -> 1tb、16g -> 16gb（避免误伤 ghz / gtx / gre）
  s = s.replaceAllMapped(_normTbRe, (m) => '${m.group(1)}tb');
  s = s.replaceAllMapped(_normGbRe, (m) => '${m.group(1)}gb');
  // 去除所有空格，得到紧凑串
  return s.replaceAll(' ', '');
}

/// 单个候选签名（从 HardwareSpec 派生）
class _Signature {
  final String key; // 已规范化的紧凑签名
  final int priority; // 越高越优先（完整型号 > 去前缀核心名 > 精简别名）

  const _Signature(this.key, {required this.priority});
}

/// 常见营销前缀（电商标题通常会省略）
final RegExp _gpuPrefix = RegExp(
  r'^(?:nvidia\s*|amd\s*|intel\s*)?(?:geforce\s+|radeon\s+)+',
  caseSensitive: false,
);
final RegExp _cpuPrefix = RegExp(
  r'^(?:intel\s*|amd\s*)?(?:酷睿|锐龙|至强|core|ryzen|xeon)\s*',
  caseSensitive: false,
);
final RegExp _ssdNickname = RegExp(r'^(?:黑盘|蓝盘|红盘|绿盘)\s*');
final RegExp _parenSuffix = RegExp(r'[（(][^）)]*[）)]');
final RegExp _psuMarketing = RegExp(
  r'(?:钛金|铂金|金牌|银牌|铜牌|白牌|全模组|半模组|直出|电源)+',
);

/// 显卡档位与变体修饰词（跟在芯片数字后面，用于区分不同核心/显存/移动变体，防错配）
const List<String> _gpuTierSuffixes = [
  'tisuper',
  '2048sp',
  'gddr6x',
  'mobile',
  'laptop',
  'super',
  'g6x',
  'gme',
  'xtx',
  'gre',
  'xt',
  'ti',
  'se',
  'xl',
  'v2',
  'le',
];

/// CPU 档位与移动版修饰词（区分 K / KF / KS / X / X3D / H / HX 等不同型号，防桌面与移动版串号）
const List<String> _cpuTierSuffixes = [
  'x3d2',
  'x3dv2',
  'x3d',
  'kfplus',
  'kplus',
  'plus',
  'kf',
  'ks',
  'xt',
  'ge',
  'gt',
  'hx',
  'hk',
  'hs',
  'v4',
  'v3',
  'v2',
  'k',
  'f',
  'x',
  'g',
  'h',
  'u',
  'p',
  't',
  's',
];

final RegExp _gpuRiskyInputRe = RegExp(
  r'魔改|笔记本|移动版|laptop|mobile|mxm|p10[246]|cmp\d+',
  caseSensitive: false,
);
final RegExp _cpuRiskyInputRe = RegExp(
  r'魔改|modt|qtj\d|ql[0-9a-z]{2}|工程样片|es版|qs版|es不显|笔记本|移动版|laptop|mobile',
  caseSensitive: false,
);
final RegExp _rawExplicitVramRe = RegExp(
  r'(?<![0-9])(2|3|4|6|8|10|12|16|20|24|32)\s*(?:gb|g)(?![a-z0-9])',
  caseSensitive: false,
);
final RegExp _rawExplicitDdrRe = RegExp(
  r'(?<![a-z0-9])(?:ddr|d)([345])(?![a-z0-9])',
  caseSensitive: false,
);
final RegExp _specDdrRe = RegExp(r'DDR([345])', caseSensitive: false);

String? _explicitVramInRaw(String rawModel) {
  final m = _rawExplicitVramRe.firstMatch(rawModel);
  return m == null ? null : '${m.group(1)}gb';
}

String? _explicitDdrInRaw(String rawModel) {
  final m = _rawExplicitDdrRe.firstMatch(rawModel);
  return m == null ? null : 'ddr${m.group(1)}';
}

String? _specDdrCapacity(HardwareSpec spec) {
  final label = spec.category == '主板' ? '内存支持' : '类型';
  for (final s in spec.specs) {
    if (s.label == label) {
      final m = _specDdrRe.firstMatch(s.value);
      if (m != null) return 'ddr${m.group(1)}';
    }
  }
  return null;
}

bool _isCategoryMismatchBlocked({
  required String category,
  required String normInput,
  required String? inputVram,
  required String? inputDdr,
  required String? specVram,
  required String? specDdr,
}) {
  if (category == '显卡') {
    if (_gpuRiskyInputRe.hasMatch(normInput)) return true;
    // 输入明确标注了显存容量且与库内条目不一致（如 3050 6G / 6750 GRE 10G / 4060 Ti 16G），严禁误匹配
    if (inputVram != null && specVram != null && inputVram != specVram) {
      return true;
    }
  } else if (category == 'CPU') {
    if (_cpuRiskyInputRe.hasMatch(normInput)) return true;
  } else if (category == '主板' || category == '内存') {
    // 明确写明 D4/DDR4 或 D5/DDR5 时，严禁跨代命中（防 B760M D4 错配成 B760M DDR5）
    if (inputDdr != null && specDdr != null && inputDdr != specDdr) {
      return true;
    }
  }
  return false;
}

/// 通用容量/频率/功率词（绝不能单独拿来做型号兜底匹配，否则会把任意 16GB/32GB/6000 乱配）
final RegExp _genericSpecToken = RegExp(
  r'^(?:\d+(?:gb|tb|mb|w|mhz|hz)|ddr[345]\d*|pcie\d*|gen\d*|20\d{2}|1080p|1440p|2160p)$',
);

/// 为硬件库的一条型号生成匹配签名列表
List<_Signature> _signaturesFor(HardwareSpec spec, {Set<String>? sharedBaseGpu}) {
  final sigs = <_Signature>[];
  final seen = <String>{};

  void add(String raw, int priority) {
    final k = normalizeHardwareText(raw);
    if (k.length < 3) return;
    if (_genericSpecToken.hasMatch(k)) return;
    if (seen.add(k)) {
      sigs.add(_Signature(k, priority: priority));
    }
  }

  final model = spec.model.trim();
  final brand = spec.brand.trim();

  // 1) 完整型号（最高优先级）
  add(model, 100);
  if (brand.isNotEmpty && !model.toLowerCase().contains(brand.toLowerCase())) {
    add('$brand $model', 105);
  }

  // 2) specs 里的「别名」字段（如 9950X3D V2）
  for (final e in spec.specs) {
    if (e.label == '别名') {
      for (final part in e.value.split(_aliasSplitRe)) {
        add(part, 92);
      }
    }
  }

  // 3) 按品类派生核心签名
  switch (spec.category) {
    case '显卡':
      final core = model.replaceFirst(_gpuPrefix, '').trim();
      if (core.isNotEmpty && core != model) {
        add(core, 90);
      }
      // 显存区分（如 RTX 5060 Ti 16GB vs RTX 5060 Ti 8GB）
      final vram = _vramCapacity(spec);
      if (vram != null && core.isNotEmpty) {
        final normCore = normalizeHardwareText(core);
        if (!normCore.endsWith(vram)) {
          add('$core $vram', 96);
        }
        // 若同名卡存在不同显存版本，不带显存的基础签名降一点优先级，让显存精确命中胜出
        if (sharedBaseGpu != null && sharedBaseGpu.contains(normCore)) {
          add(core, 85);
        }
      }
      break;

    case 'CPU':
      final noPrefix = model.replaceFirst(_cpuPrefix, '').trim();
      if (noPrefix.isNotEmpty && noPrefix != model) {
        add(noPrefix, 92);
      }
      // 锐龙 N xxxx -> rN xxxx / ryzen N xxxx；Ultra N xxxx -> uN xxxx
      final ryzenMatch = _ryzenModelRe.firstMatch(model);
      if (ryzenMatch != null) {
        final tier = ryzenMatch.group(1)!;
        final code = ryzenMatch.group(2)!.trim();
        add('r$tier $code', 90);
        add('ryzen $tier $code', 90);
        if (_isDistinctiveCpuCode(code)) {
          add(code, 82);
        }
      }
      final ultraMatch = _ultraModelRe.firstMatch(model);
      if (ultraMatch != null) {
        final tier = ultraMatch.group(1)!;
        final code = ultraMatch.group(2)!.trim();
        add('ultra $tier $code', 92);
        add('u$tier $code', 88);
        if (_isDistinctiveCpuCode(code)) {
          add(code, 82);
        }
      }
      final coreIMatch = _coreIModelRe.firstMatch(model);
      if (coreIMatch != null) {
        final tier = coreIMatch.group(1)!;
        final code = coreIMatch.group(2)!.trim();
        add('$tier $code', 92);
        if (_isDistinctiveCpuCode(code)) {
          add(code, 82);
        }
      }
      final xeonMatch = _xeonModelRe.firstMatch(model);
      if (xeonMatch != null) {
        final series = xeonMatch.group(1)!;
        final code = xeonMatch.group(2)!.trim();
        add('$series $code', 92);
        if (_isDistinctiveCpuCode(code)) {
          add(code, 80);
        }
      }
      break;

    case '主板':
      // 去掉 WiFi/DDR4/DDR5/GAMING 等可选后缀，作为次级签名
      final stripped = model
          .replaceAll(_mbFullStripRe, ' ')
          .replaceAll(_multiSpaceRe, ' ')
          .trim();
      // 同时保留「系列+芯片组+型号」的常见缩写（如 TUF B760M-PLUS、B760M MORTAR）
      final noWifi = model
          .replaceAll(_mbWifiStripRe, ' ')
          .replaceAll(_multiSpaceRe, ' ')
          .trim();
      if (noWifi.length >= 6) add(noWifi, 86);
      if (stripped.length >= 6) add(stripped, 78);
      break;

    case '内存':
      final noParen = model.replaceAll(_parenSuffix, '').trim();
      if (noParen.isNotEmpty && noParen != model) {
        add(noParen, 90);
      }
      break;

    case '硬盘':
      final noNick = model.replaceFirst(_ssdNickname, '').trim();
      if (noNick.isNotEmpty && noNick != model) {
        add(noNick, 88);
      }
      break;

    case '电源':
      final noBrand = _stripBrand(model, brand);
      final clean = noBrand.replaceAll(_psuMarketing, '').trim();
      if (noBrand.length >= 4) add(noBrand, 88);
      if (clean.length >= 4) add(clean, 82);
      if (brand.isNotEmpty && clean.length >= 3) {
        add('$brand $clean', 86);
      }
      break;

    case '机箱':
      final noBrand = _stripBrand(model, brand);
      final noStd = noBrand.replaceAll(_caseNoiseRe, '').trim();
      if (noBrand.length >= 3) add(noBrand, 86);
      if (noStd.length >= 3) add(noStd, 82);
      break;
  }

  return sigs;
}

String _stripBrand(String model, String brand) {
  if (brand.isEmpty) return model;
  if (model.toLowerCase().startsWith(brand.toLowerCase())) {
    return model.substring(brand.length).trim();
  }
  return model;
}

/// CPU 独立型号码是否足够独特、适合脱离前缀单独匹配
/// 例如 14700K / 7800X3D / 9850X3D / 9950X3D2 / 270K Plus / 7500F / 12100F -> true
/// 例如 5600 / 7700 / 265 / 235 / 9600（纯数字，容易和内存频率 DDR5-5600 或价格撞车）-> false
bool _isDistinctiveCpuCode(String code) {
  final norm = normalizeHardwareText(code);
  if (norm.length < 4) return false;
  // 纯数字绝不裸匹配
  if (_digitsOnlyRe.hasMatch(norm)) return false;
  // 必须包含数字且带有明确的 CPU 后缀字母（且不能像容量/功耗）
  if (_genericSpecToken.hasMatch(norm)) return false;
  return _distinctiveCpuRe.hasMatch(norm);
}

String? _vramCapacity(HardwareSpec spec) {
  for (final s in spec.specs) {
    if (s.label == '显存') {
      final m = _vramGbRe.firstMatch(s.value);
      if (m != null) return '${m.group(1)}gb';
    }
  }
  return null;
}

/// CPU 系列前缀 + 档位数字（如 锐龙9 / R7 / i7 / Ultra7 / U5），紧接在型号数字前时属于合法边界
final RegExp _cpuTierPrefixBeforeDigit = RegExp(
  r'(?:锐龙|ryzen|ultra|[iru])[3579]$',
);

/// 检查签名 [sig] 在 [normText] 的 [start..end) 处是否满足边界条件，
/// 防止短型号误吃掉长变体（如 rtx5070 误命中 rtx5070ti，9950x 误命中 9950x3d）
bool _isValidBoundary(String normText, int start, int end, String category, String sig) {
  // 1) 前边界：若签名以数字开头，前面不能紧贴另一个数字（防止 114700k 命中 14700k，或 16gb 命中 6gb）；
  //    但 CPU 系列档位（如「锐龙9」「R7」「i7」「Ultra7」去空格后紧贴 9950X3D / 14700K）属于合法边界
  if (start > 0 && _isDigit(sig.codeUnitAt(0)) && _isDigit(normText.codeUnitAt(start - 1))) {
    final before = normText.substring(0, start);
    if (!(category == 'CPU' && _cpuTierPrefixBeforeDigit.hasMatch(before))) {
      return false;
    }
  }

  // 2) 后边界
  if (end >= normText.length) return true;
  final tail = normText.substring(end);
  final nextChar = tail.codeUnitAt(0);

  // 若签名以数字结尾，后面不能紧贴另一个数字（防止 508 命中 5080）
  if (_isDigit(sig.codeUnitAt(sig.length - 1)) && _isDigit(nextChar)) {
    return false;
  }

  if (category == '显卡') {
    // 后面紧跟显卡档位词（ti / super / xt / xtx / gre / se / v2 / pro / ultra / le），
    // 说明原文指的是更高/不同档位的卡，不能匹配基础型号
    for (final mod in _gpuTierSuffixes) {
      if (tail.startsWith(mod)) return false;
    }
    // 特殊处理 RTX 5090 D / 4090 D：后面紧跟 d 且不是 ddr/display 等词
    if (tail.startsWith('d') && !tail.startsWith('ddr')) {
      // 仅当 d 后面不是普通英文词（即后面是结尾、数字、中文、v2、oc、16gb 等）
      if (tail.length == 1 ||
          !_isAsciiLetter(tail.codeUnitAt(1)) ||
          tail.startsWith('dv2') ||
          tail.startsWith('doc')) {
        return false;
      }
    }
    // 特殊处理移动版独显后缀 M（如 RTX 3070M / RX 6600M），避开 msi / mini / max / mhz
    if (tail.startsWith('m') &&
        (tail.length == 1 ||
            !_isAsciiLetter(tail.codeUnitAt(1)) ||
            tail.startsWith('mobile') ||
            tail.startsWith('mxm'))) {
      return false;
    }
    return true;
  }

  if (category == 'CPU') {
    // 若签名结尾已含字母或数字，检查后面是否紧跟 CPU 变体后缀（防止 14700k 命中 14700kf、
    // 9950x 命中 9950x3d、9950x3d 命中 9950x3d2 / 9950x3dv2、270k 命中 270kplus）
    if (sig.endsWith('x') && tail.startsWith('3d')) return false;
    if (tail.startsWith('2') && sig.endsWith('x3d')) return false;
    if (tail.startsWith('v2') || tail.startsWith('v3') || tail.startsWith('v4')) {
      return false;
    }
    for (final mod in _cpuTierSuffixes) {
      if (tail.startsWith(mod)) {
        // 避免把后面的正常英文词（如 "fan" / "gaming" / "ghz"）当成单字母后缀 f/g
        if (mod.length == 1 && tail.length > 1 && _isAsciiLetter(tail.codeUnitAt(1))) {
          // 除非是已知双字母 CPU 后缀（如 kf / ks / xt / x3d）
          continue;
        }
        return false;
      }
    }
    return true;
  }

  return true;
}

bool _isDigit(int c) => c >= 48 && c <= 57;
bool _isAsciiLetter(int c) => (c >= 97 && c <= 122) || (c >= 65 && c <= 90);

/// 在 [normText] 里寻找 [sig] 的第一个合法边界匹配位置；找不到返回 -1
int _findBoundaryMatch(String normText, String sig, String category) {
  var from = 0;
  while (from <= normText.length - sig.length) {
    final idx = normText.indexOf(sig, from);
    if (idx < 0) return -1;
    if (_isValidBoundary(normText, idx, idx + sig.length, category, sig)) {
      return idx;
    }
    from = idx + 1;
  }
  return -1;
}

/// 找出同品类下存在多个显存版本的显卡基础名（如 RTX 5060 Ti 16GB / 8GB）
Set<String> _sharedBaseGpuNames(List<HardwareSpec> lib) {
  final counts = <String, int>{};
  for (final s in lib) {
    if (s.category != '显卡') continue;
    final core = normalizeHardwareText(
      s.model.replaceFirst(_gpuPrefix, '').replaceAll(_trailingGbRe, ''),
    );
    if (core.isNotEmpty) counts[core] = (counts[core] ?? 0) + 1;
  }
  return {
    for (final e in counts.entries)
      if (e.value > 1) e.key,
  };
}

class _PreparedSpec {
  const _PreparedSpec({
    required this.spec,
    required this.normModel,
    required this.signatures,
    this.vram,
    this.ddr,
  });

  final HardwareSpec spec;
  final String normModel;
  final List<_Signature> signatures;
  final String? vram;
  final String? ddr;
}

/// 预计算硬件匹配索引（纯 Dart，按不可变快照建一次，复用跨页/跨轮求解）
/// 严格沿用原始匹配优先级、边界保护与首次命中次序，结果与无索引路径完全一致
class HardwareMatchIndex {
  HardwareMatchIndex(List<HardwareSpec> lib) {
    final sharedGpus = _sharedBaseGpuNames(lib);
    final allPrepared = <_PreparedSpec>[];
    final byCat = <String, List<_PreparedSpec>>{};
    final exactByCat = <String, Map<String, HardwareSpec>>{};

    for (final spec in lib) {
      final normModel = normalizeHardwareText(spec.model);
      final sigs = _signaturesFor(
        spec,
        sharedBaseGpu: spec.category == '显卡' ? sharedGpus : null,
      );
      final row = _PreparedSpec(
        spec: spec,
        normModel: normModel,
        signatures: List<_Signature>.unmodifiable(sigs),
        vram: spec.category == '显卡' ? _vramCapacity(spec) : null,
        ddr: (spec.category == '主板' || spec.category == '内存')
            ? _specDdrCapacity(spec)
            : null,
      );
      allPrepared.add(row);
      byCat.putIfAbsent(spec.category, () => <_PreparedSpec>[]).add(row);
      // 仅记录首次出现的精确规范化型号，保持与原线性扫描 `if (normSpec == normInput) return spec` 一致
      exactByCat
          .putIfAbsent(spec.category, () => <String, HardwareSpec>{})
          .putIfAbsent(normModel, () => spec);
    }

    _all = List<_PreparedSpec>.unmodifiable(allPrepared);
    _byCategory = Map<String, List<_PreparedSpec>>.unmodifiable({
      for (final e in byCat.entries)
        e.key: List<_PreparedSpec>.unmodifiable(e.value),
    });
    _exactByCategory = Map<String, Map<String, HardwareSpec>>.unmodifiable({
      for (final e in exactByCat.entries)
        e.key: Map<String, HardwareSpec>.unmodifiable(e.value),
    });
  }

  static const int _maxMemoEntries = 1024;

  late final List<_PreparedSpec> _all;
  late final Map<String, List<_PreparedSpec>> _byCategory;
  late final Map<String, Map<String, HardwareSpec>> _exactByCategory;
  final Map<String, HardwareSpec?> _memo = {};

  /// 按「品类 + 型号名」查询最佳匹配（精确 O(1) 命中 + 预建签名回退 + 轻量查询缓存）
  HardwareSpec? match(String category, String model) {
    final normInput = normalizeHardwareText(model);
    if (normInput.isEmpty) return null;

    // 1) 完整规范化型号精确命中（原算法立即返回，拥有最高优先级）
    final exactMap = _exactByCategory[category];
    if (exactMap == null) return null;
    final exactHit = exactMap[normInput];
    if (exactHit != null) return exactHit;

    final inputVram = category == '显卡' ? _explicitVramInRaw(model) : null;
    final inputDdr = (category == '主板' || category == '内存')
        ? _explicitDdrInRaw(model)
        : null;
    final memoKey = '$category\u0000$normInput\u0000${inputVram ?? ''}\u0000${inputDdr ?? ''}';
    if (_memo.containsKey(memoKey)) return _memo[memoKey];

    final rows = _byCategory[category];
    if (rows == null || rows.isEmpty) return null;

    HardwareSpec? best;
    var bestScore = -1;
    final allowReverse =
        normInput.length >= 5 && !_genericSpecToken.hasMatch(normInput);

    for (final row in rows) {
      if (_isCategoryMismatchBlocked(
        category: category,
        normInput: normInput,
        inputVram: inputVram,
        inputDdr: inputDdr,
        specVram: row.vram,
        specDdr: row.ddr,
      )) {
        continue;
      }
      for (final sig in row.signatures) {
        if (sig.key == normInput) {
          final score = 10000 + sig.priority * 10 + sig.key.length;
          if (score > bestScore) {
            bestScore = score;
            best = row.spec;
          }
          continue;
        }
        if (_findBoundaryMatch(normInput, sig.key, category) >= 0) {
          final score = 5000 + sig.key.length * 40 + sig.priority * 5;
          if (score > bestScore) {
            bestScore = score;
            best = row.spec;
          }
          continue;
        }
        if (allowReverse && _findBoundaryMatch(sig.key, normInput, category) >= 0) {
          final lenDiff = (sig.key.length - normInput.length).abs();
          final score = 2000 + normInput.length * 20 - lenDiff * 15 + sig.priority;
          if (score > bestScore) {
            bestScore = score;
            best = row.spec;
          }
        }
      }
    }

    if (_memo.length >= _maxMemoEntries) {
      _memo.clear();
    }
    _memo[memoKey] = best;
    return best;
  }

  /// 从整段 OCR 文本提取硬件型号（复用预建签名表，避免重复构造签名与正则）
  List<HardwareSpec> extractFromText(String text) {
    final normText = normalizeHardwareText(text);
    if (normText.isEmpty) return const [];

    final hits = <_TextHit>[];
    for (final row in _all) {
      _TextHit? bestForSpec;
      for (final sig in row.signatures) {
        if (sig.key.length < 4) continue;
        final idx = _findBoundaryMatch(normText, sig.key, row.spec.category);
        if (idx < 0) continue;
        final score = sig.key.length * 50 + sig.priority * 5;
        if (bestForSpec == null || score > bestForSpec.score) {
          bestForSpec = _TextHit(
            spec: row.spec,
            start: idx,
            end: idx + sig.key.length,
            score: score,
          );
        }
      }
      if (bestForSpec != null) hits.add(bestForSpec);
    }

    return _selectNonOverlappingHits(hits);
  }
}

/// 仅对已确认不可变的快照 List 绑定弱引用索引（GC 自动回收，不污染外部可变测试列表）
final Expando<HardwareMatchIndex> _immutableListIndices =
    Expando<HardwareMatchIndex>('HardwareMatchIndex');

/// 读取已注册的不可变列表索引；未注册返回 null
HardwareMatchIndex? matchIndexOf(List<HardwareSpec> lib) =>
    _immutableListIndices[lib];

/// 为不可变硬件列表注册/复用预计算索引（由仓库快照与 CatalogIndex 调用）
HardwareMatchIndex registerImmutableMatchIndex(
  List<HardwareSpec> immutableLib, [
  HardwareMatchIndex? prebuilt,
]) {
  final existing = _immutableListIndices[immutableLib];
  if (existing != null) return existing;
  final index = prebuilt ?? HardwareMatchIndex(immutableLib);
  _immutableListIndices[immutableLib] = index;
  return index;
}

/// 按「品类 + 型号名」匹配硬件库中最契合的规格：
/// 1. 完整规范化精确匹配
/// 2. 签名精确匹配（如「RTX5080」直中「GeForce RTX 5080」）
/// 3. 边界安全的最佳签名命中（按 优先级 + 签名长度 打分，不会把 RTX 4070 错配成 RTX 4070 Ti Super）
/// 4. 型号反包含（用户输入短于库里全称，如「B760M MORTAR」）
HardwareSpec? matchSpecByName(
  String category,
  String model,
  List<HardwareSpec> lib,
) {
  final indexed = _immutableListIndices[lib];
  if (indexed != null) {
    return indexed.match(category, model);
  }

  final normInput = normalizeHardwareText(model);
  if (normInput.isEmpty) return null;

  final sharedGpus = category == '显卡' ? _sharedBaseGpuNames(lib) : null;
  final allowReverse =
      normInput.length >= 5 && !_genericSpecToken.hasMatch(normInput);
  final inputVram = category == '显卡' ? _explicitVramInRaw(model) : null;
  final inputDdr = (category == '主板' || category == '内存')
      ? _explicitDdrInRaw(model)
      : null;

  HardwareSpec? best;
  var bestScore = -1;

  for (final spec in lib) {
    if (spec.category != category) continue;
    final normSpec = normalizeHardwareText(spec.model);

    // 1) 完整型号完全一致
    if (normSpec == normInput) return spec;

    if (_isCategoryMismatchBlocked(
      category: category,
      normInput: normInput,
      inputVram: inputVram,
      inputDdr: inputDdr,
      specVram: category == '显卡' ? _vramCapacity(spec) : null,
      specDdr: (category == '主板' || category == '内存')
          ? _specDdrCapacity(spec)
          : null,
    )) {
      continue;
    }

    final sigs = _signaturesFor(spec, sharedBaseGpu: sharedGpus);
    for (final sig in sigs) {
      // 2) 签名完全一致（例如输入「RTX5080」正好等于核心签名「rtx5080」）
      if (sig.key == normInput) {
        final score = 10000 + sig.priority * 10 + sig.key.length;
        if (score > bestScore) {
          bestScore = score;
          best = spec;
        }
        continue;
      }

      // 3) 输入包含签名（例如「七彩虹 iGame RTX 5080 火神 OC 16G」包含「rtx5080」）
      if (_findBoundaryMatch(normInput, sig.key, category) >= 0) {
        final score = 5000 + sig.key.length * 40 + sig.priority * 5;
        if (score > bestScore) {
          bestScore = score;
          best = spec;
        }
        continue;
      }

      // 4) 签名反包含输入（例如用户输入简写「B760M MORTAR」被完整主板名包含）
      if (allowReverse && _findBoundaryMatch(sig.key, normInput, category) >= 0) {
        // 偏向越接近输入长度的候选（避免「RTX 4070」反包含命中更长的「RTX 4070 Ti Super」）
        final lenDiff = (sig.key.length - normInput.length).abs();
        final score = 2000 + normInput.length * 20 - lenDiff * 15 + sig.priority;
        if (score > bestScore) {
          bestScore = score;
          best = spec;
        }
      }
    }
  }

  return best;
}

/// 一条从长文本（OCR 截图文字）里提取出的命中记录
class _TextHit {
  final HardwareSpec spec;
  final int start;
  final int end;
  final int score;

  const _TextHit({
    required this.spec,
    required this.start,
    required this.end,
    required this.score,
  });
}

List<HardwareSpec> _selectNonOverlappingHits(List<_TextHit> hits) {
  // 特异性高的排前面（如 RTX 5070 Ti 排在 RTX 5070 前，9950X3D2 排在 9950X3D 前）
  hits.sort((a, b) {
    final cmp = b.score.compareTo(a.score);
    if (cmp != 0) return cmp;
    return a.start.compareTo(b.start);
  });

  final occupied = <(int, int)>[];
  final chosen = <_TextHit>[];
  final seenIds = <String>{};

  bool overlaps(int s, int e) {
    for (final span in occupied) {
      if (s < span.$2 && e > span.$1) return true;
    }
    return false;
  }

  for (final hit in hits) {
    if (!seenIds.add(hit.spec.id)) continue;
    if (overlaps(hit.start, hit.end)) continue;
    occupied.add((hit.start, hit.end));
    chosen.add(hit);
  }

  // 最终按在截图原文中出现的先后顺序输出
  chosen.sort((a, b) => a.start.compareTo(b.start));
  return chosen.map((h) => h.spec).toList();
}

/// 从整段 OCR 文本里提取所有匹配到的硬件库型号：
/// - 支持无前缀、无空格、非公长名、容量简写（1T/16G）、别名
/// - 按匹配特异性从高到低挑选，并标记已占用的文本区间，避免同一处文本同时命中父/子型号
List<HardwareSpec> extractSpecsFromText(String text, List<HardwareSpec> lib) {
  final indexed = _immutableListIndices[lib];
  if (indexed != null) {
    return indexed.extractFromText(text);
  }

  final normText = normalizeHardwareText(text);
  if (normText.isEmpty) return const [];

  final sharedGpus = _sharedBaseGpuNames(lib);
  final hits = <_TextHit>[];

  for (final spec in lib) {
    final sigs = _signaturesFor(spec, sharedBaseGpu: sharedGpus);
    _TextHit? bestForSpec;
    for (final sig in sigs) {
      // 在整段长文本中扫描时，至少 4 字符才匹配，避免短词误触发
      if (sig.key.length < 4) continue;
      final idx = _findBoundaryMatch(normText, sig.key, spec.category);
      if (idx < 0) continue;
      final score = sig.key.length * 50 + sig.priority * 5;
      if (bestForSpec == null || score > bestForSpec.score) {
        bestForSpec = _TextHit(
          spec: spec,
          start: idx,
          end: idx + sig.key.length,
          score: score,
        );
      }
    }
    if (bestForSpec != null) hits.add(bestForSpec);
  }

  return _selectNonOverlappingHits(hits);
}
