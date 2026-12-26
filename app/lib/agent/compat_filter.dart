import '../analysis/radar_axis.dart';
import '../analysis/value_index.dart';
import '../models/hardware_spec.dart';
import 'agent_models.dart';
import 'cooler_presets.dart';

/// 兼容检查三态：通过 / 明确冲突 / 字段缺失待核实
enum CheckState { pass, fail, unknown }

/// 单个硬件的预解析索引特征（构造一次后供优化器高频零分配读取）
class IndexedPart {
  IndexedPart(this.spec) {
    socket = _spec('插槽')?.trim().toUpperCase();
    ddr = _extractDdr(_spec('类型') ?? _spec('内存支持') ?? spec.model);
    boardForm = normalizeBoardForm(_spec('板型'));
    caseSupportedForms = parseCaseForms(_spec('兼容主板'));
    caseMaxCoolerMm = _intNum(_spec('散热器限高'));
    ramGb = _extractRamGb(spec);
    vramGb = _extractVramGb(spec);
    ssdGb = _extractStorageGb(spec);
    psuWatts = _intNum(_spec('额定功率'));
    tdpWatts = _intNum(_spec('默认TDP') ?? _spec('功耗'));
    gpuRecPsuWatts = spec.category == '显卡' ? _intNum(_spec('建议电源')) : null;
    releaseYear = _extractYear(_spec('发行日期'));
    hasIgpu = spec.category == 'CPU' && estimateIntegratedGpu(spec.model) != null;
    isHdd = spec.category == '硬盘' && spec.model.contains('机械');
    isWhite = RegExp(r'白|雪|冰|ICE|WHITE|SNOW|STRIX-A|Z790-A', caseSensitive: false)
        .hasMatch('${spec.brand} ${spec.model}');
    isPanorama = RegExp(r'O11|包豪斯|海景|D31|趣造', caseSensitive: false)
        .hasMatch('${spec.brand} ${spec.model}');
    vendorKey = _normalizeVendor(spec);
    isX3d = spec.category == 'CPU' &&
        RegExp(r'X3D', caseSensitive: false).hasMatch(spec.model);
    isEccRam = spec.category == '内存' &&
        spec.model.toUpperCase().contains('ECC');
    isSalvage = _computeIsSalvage(spec, socket, ddr, releaseYear);
    singleBench = _bench('Cinebench R23 单核') ??
        (_bench('CPU-Z 单核') != null ? _bench('CPU-Z 单核')! * 2.45 : null);
    multiBench = _bench('Cinebench R23 多核') ??
        (_bench('CPU-Z 多核') != null ? _bench('CPU-Z 多核')! * 2.3 : null);
    gpuBench = _bench('3DMark Time Spy') ??
        (_bench('3DMark Fire Strike') != null
            ? _bench('3DMark Fire Strike')! * 0.37
            : null);
  }

  final HardwareSpec spec;
  late final String? socket;
  late final String? ddr;
  late final String? boardForm;
  late final Set<String> caseSupportedForms;
  late final int? caseMaxCoolerMm;
  late final int? ramGb;
  late final int? vramGb;
  late final int? ssdGb;
  late final int? psuWatts;
  late final int? tdpWatts;
  late final int? gpuRecPsuWatts;
  late final int? releaseYear;
  late final bool hasIgpu;
  late final bool isHdd;
  late final bool isWhite;
  late final bool isPanorama;
  late final String vendorKey; // nv / amd / intel / other
  late final bool isX3d;
  late final bool isEccRam;
  late final bool isSalvage;
  late final double? singleBench;
  late final double? multiBench;
  late final double? gpuBench;

  String get id => spec.id;
  String get category => spec.category;
  String get model => spec.model;
  String get brand => spec.brand;

  String? _spec(String label) {
    for (final s in spec.specs) {
      if (s.label == label) return s.value;
    }
    return null;
  }

  double? _bench(String label) {
    for (final b in spec.benchmarks) {
      if (b.label == label) return parseBench(b.value);
    }
    return null;
  }
}

/// 标准化主板板型枚举，避免 MATX 字符串误包含 ATX
String? normalizeBoardForm(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final s = raw.trim().toUpperCase().replaceAll(' ', '');
  if (s.contains('E-ATX') || s.contains('EATX')) return 'EATX';
  if (s.contains('MINI-ITX') || s.contains('MINIITX') || s == 'ITX') return 'ITX';
  if (s.contains('M-ATX') || s.contains('MATX') || s.contains('MICRO-ATX') || s.contains('MICROATX')) {
    return 'MATX';
  }
  if (s == 'ATX' || RegExp(r'(^|[^A-Z-])ATX([^A-Z]|$)').hasMatch(s)) return 'ATX';
  return null;
}

/// 解析机箱支持的板型集合（严格按分隔符拆词再规范化，绝不用子串 contains）
Set<String> parseCaseForms(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const {};
  final tokens = raw.split(RegExp(r'[/、,，\s]+'));
  final forms = <String>{};
  for (final t in tokens) {
    final norm = normalizeBoardForm(t);
    if (norm != null) forms.add(norm);
  }
  return forms;
}

/// 整机三态兼容与硬约束检查结果
class CompatCheckResult {
  const CompatCheckResult({
    required this.state,
    this.hardFails = const [],
    this.unknownChecks = const [],
    this.warnings = const [],
  });

  final CheckState state;
  final List<String> hardFails;
  final List<String> unknownChecks;
  final List<String> warnings;

  bool get isHardFail => state == CheckState.fail;
}

/// 执行确定性三态物理兼容 + 用户硬约束检查（CPU/GPU 年代差仅作搭配提示，不判硬冲突）
CompatCheckResult checkCandidateCompatibility({
  required IndexedPart cpu,
  IndexedPart? gpu,
  required IndexedPart motherboard,
  required IndexedPart ram,
  required IndexedPart storage,
  required IndexedPart psu,
  required IndexedPart pcCase,
  required CoolerSelection cooler,
  required AgentRequest req,
  Map<String, String> lockedPartIds = const {},
}) {
  final fails = <String>[];
  final unknowns = <String>[];
  final warnings = <String>[...cooler.warnings];

  // 1) CPU 插槽 ↔ 主板插槽
  if (cpu.socket == null || motherboard.socket == null) {
    unknowns.add('CPU 与主板插槽规格待核实');
  } else if (cpu.socket != motherboard.socket) {
    fails.add('CPU 插槽（${cpu.socket}）与主板（${motherboard.socket}）不兼容');
  }

  // 2) 主板内存代别 ↔ 内存代别，以及服务器 ECC 内存仅兼容 LGA2011-3 / X99
  if (motherboard.ddr == null || ram.ddr == null) {
    unknowns.add('主板与内存代别待核实');
  } else if (motherboard.ddr != ram.ddr) {
    fails.add('内存为 ${ram.ddr}，与主板支持的 ${motherboard.ddr} 不兼容');
  }
  if (ram.isEccRam && motherboard.socket != 'LGA2011-3') {
    fails.add('服务器拆机 ECC 内存仅支持 X99 / LGA2011-3 平台');
  }

  // 2b) 垃圾佬 / 二手淘金配件按槽位严格隔离（允许单槽位二手如「显卡可收二手」，普通全新槽位绝不混入二手件）
  final salvageViolations = (cpu.isSalvage && !req.allowsSalvageForSlot('cpu')) ||
      ((gpu?.isSalvage ?? false) && !req.allowsSalvageForSlot('gpu')) ||
      (motherboard.isSalvage && !req.allowsSalvageForSlot('motherboard')) ||
      (ram.isSalvage && !req.allowsSalvageForSlot('ram')) ||
      (storage.isSalvage && !req.allowsSalvageForSlot('storage')) ||
      (psu.isSalvage && !req.allowsSalvageForSlot('psu')) ||
      (pcCase.isSalvage && !req.allowsSalvageForSlot('case'));
  final anySalvage = cpu.isSalvage ||
      (gpu?.isSalvage ?? false) ||
      motherboard.isSalvage ||
      ram.isSalvage ||
      storage.isSalvage ||
      psu.isSalvage ||
      pcCase.isSalvage;
  if (salvageViolations) {
    fails.add(req.ban.contains('used') ? '用户已禁止二手或淘金配件' : '常规全新预算下不混用二手淘金配件');
  } else if (anySalvage) {
    warnings.add('含二手/洋垃圾/拆机件，无官方质保，到手建议烤机测供电与稳定');
  }

  // 3) 主板板型 ↔ 机箱兼容主板（规范集合成员判断，不走子串 contains）
  if (motherboard.boardForm == null || pcCase.caseSupportedForms.isEmpty) {
    unknowns.add('主板板型与机箱尺寸兼容待核实');
  } else if (!pcCase.caseSupportedForms.contains(motherboard.boardForm)) {
    fails.add('主板为 ${motherboard.boardForm}，机箱仅支持 ${pcCase.caseSupportedForms.join('/')}');
  }

  // 4) 无独显路线必须确认 CPU 具备核显
  if (gpu == null && !cpu.hasIgpu) {
    fails.add('无独显方案所选 CPU（${cpu.model}）无内置核显');
  }

  // 5) 风冷限高检查（水冷走冷排提示）
  if (!cooler.preset.isAio &&
      pcCase.caseMaxCoolerMm != null &&
      cooler.preset.heightMm > pcCase.caseMaxCoolerMm!) {
    fails.add('风冷高度 ${cooler.preset.heightMm}mm 超过机箱限高 ${pcCase.caseMaxCoolerMm}mm');
  }

  // 6) 用户硬约束：禁止水冷
  if (req.banAio && cooler.preset.isAio) {
    fails.add('用户已禁止使用一体水冷');
  }

  // 7) 用户硬约束：CPU/GPU 品牌与禁止项
  if (req.cpuVendor != null && cpu.vendorKey != req.cpuVendor) {
    fails.add('CPU 品牌不满足要求');
  }
  if (req.ban.contains('intel_cpu') && cpu.vendorKey == 'intel') {
    fails.add('已禁止 Intel 处理器');
  }
  if (req.ban.contains('amd_cpu') && cpu.vendorKey == 'amd') {
    fails.add('已禁止 AMD 处理器');
  }

  if (req.gpuVendor == 'igpu') {
    if (gpu != null) fails.add('要求核显方案不能配置独显');
  } else if (req.gpuVendor != null) {
    if (gpu == null || gpu.vendorKey != req.gpuVendor) {
      fails.add('显卡品牌不满足硬要求');
    }
  }
  if (gpu != null) {
    if ((req.ban.contains('nv') || req.ban.contains('nvidia')) &&
        gpu.vendorKey == 'nv') {
      fails.add('已禁止 NVIDIA 显卡');
    }
    if ((req.ban.contains('amd_gpu') || req.ban.contains('amd')) &&
        gpu.vendorKey == 'amd') {
      fails.add('已禁止 AMD 显卡');
    }
  }

  // 8) 用户硬约束：指定型号
  if (req.cpuModel != null &&
      !cpu.model.toLowerCase().contains(req.cpuModel!.toLowerCase())) {
    fails.add('CPU 未匹配指定型号');
  }
  if (req.gpuModel != null &&
      (gpu == null ||
          !gpu.model.toLowerCase().contains(req.gpuModel!.toLowerCase()))) {
    fails.add('显卡未匹配指定型号');
  }

  // 9) 用户硬约束：内存 / 显存 / 硬盘容量
  if (req.exactRamGb != null) {
    if (ram.ramGb != req.exactRamGb) {
      fails.add('内存容量需为 ${req.exactRamGb}GB');
    }
  } else if (req.minRamGb != null) {
    if ((ram.ramGb ?? 0) < req.minRamGb!) {
      fails.add('内存容量低于最低要求 ${req.minRamGb}GB');
    }
  }

  if (req.minVramGb != null) {
    if (gpu == null || (gpu.vramGb ?? 0) < req.minVramGb!) {
      fails.add('显卡显存低于最低要求 ${req.minVramGb}GB');
    }
  }

  if (req.exactSsdGb != null) {
    final g = storage.ssdGb ?? 0;
    if ((g - req.exactSsdGb!).abs() > 128) {
      fails.add('硬盘容量需为 ${req.exactSsdGb! >= 1000 ? '${req.exactSsdGb! ~/ 1000}TB' : '${req.exactSsdGb}GB'}');
    }
  } else if (req.minSsdGb != null) {
    if ((storage.ssdGb ?? 0) < req.minSsdGb! - 64) {
      fails.add('硬盘容量低于最低要求');
    }
  }

  // 10) 用户锁定槽位不可替换
  final slotIds = {
    'cpu': cpu.id,
    if (gpu != null) 'gpu': gpu.id,
    'motherboard': motherboard.id,
    'ram': ram.id,
    'storage': storage.id,
    'psu': psu.id,
    'case': pcCase.id,
  };
  for (final slot in req.lock) {
    final lockedId = lockedPartIds[slot];
    if (lockedId != null && slotIds[slot] != lockedId) {
      fails.add('锁定配件「$slot」被改动');
    }
  }

  // 11) 搭配提示（非硬冲突）：年代跨度 > 10 年；以及普遍缺失的显卡长度核实提示
  if (gpu != null &&
      cpu.releaseYear != null &&
      gpu.releaseYear != null &&
      (cpu.releaseYear! - gpu.releaseYear!).abs() > 10) {
    warnings.add('CPU 与显卡平台年代跨度较大');
  }
  if (gpu != null) {
    warnings.add('插槽、内存及机箱板型检查通过，具体显卡长度与安装空间待核实');
  }

  final state = fails.isNotEmpty
      ? CheckState.fail
      : unknowns.isNotEmpty
          ? CheckState.unknown
          : CheckState.pass;

  return CompatCheckResult(
    state: state,
    hardFails: fails,
    unknownChecks: unknowns,
    warnings: warnings,
  );
}

/// 轻量级前缀兼容检查（用于 Beam Search 提前剪枝 CPU+主板+内存组合）
bool platformHardCompatible(
  IndexedPart cpu,
  IndexedPart mb,
  IndexedPart ram,
) {
  if (cpu.socket != null && mb.socket != null && cpu.socket != mb.socket) {
    return false;
  }
  if (mb.ddr != null && ram.ddr != null && mb.ddr != ram.ddr) {
    return false;
  }
  if (ram.isEccRam && mb.socket != 'LGA2011-3') {
    return false;
  }
  return true;
}

bool _computeIsSalvage(
  HardwareSpec spec,
  String? socket,
  String? ddr,
  int? releaseYear,
) {
  for (final s in spec.specs) {
    if (s.label == '成色' && s.value.contains('二手')) return true;
  }
  final m = spec.model;
  if (m.contains('寨板') ||
      m.contains('拆机') ||
      m.contains('淘金') ||
      m.contains('二手') ||
      m.contains('至强')) {
    return true;
  }
  switch (spec.category) {
    case 'CPU':
      return releaseYear != null && releaseYear <= 2018;
    case '显卡':
      return releaseYear != null && releaseYear <= 2019;
    case '主板':
      return socket != null &&
          const {'LGA1155', 'LGA1150', 'LGA1151', 'LGA2011-3', 'AM3+'}
              .contains(socket);
    case '内存':
      return ddr == 'DDR3' || m.toUpperCase().contains('ECC');
    default:
      return false;
  }
}

String? _extractDdr(String? raw) {
  if (raw == null) return null;
  return RegExp(r'DDR\d', caseSensitive: false)
      .firstMatch(raw)
      ?.group(0)
      ?.toUpperCase();
}

int? _intNum(String? raw) {
  if (raw == null) return null;
  final d = parseBench(raw);
  return d?.round();
}

int? _extractYear(String? raw) {
  if (raw == null) return null;
  final m = RegExp(r'\d{4}').firstMatch(raw);
  return m == null ? null : int.tryParse(m.group(0)!);
}

int? _extractRamGb(HardwareSpec s) {
  if (s.category != '内存') return null;
  for (final e in s.specs) {
    if (e.label == '容量') {
      final m = RegExp(r'(\d+)\s*GB', caseSensitive: false).firstMatch(e.value);
      if (m != null) return int.tryParse(m.group(1)!);
    }
  }
  final m = RegExp(r'(\d+)\s*GB', caseSensitive: false).firstMatch(s.model);
  return m == null ? null : int.tryParse(m.group(1)!);
}

int? _extractVramGb(HardwareSpec s) {
  if (s.category != '显卡') return null;
  for (final e in s.specs) {
    if (e.label == '显存') {
      final m = RegExp(r'(\d+)\s*GB', caseSensitive: false).firstMatch(e.value);
      if (m != null) return int.tryParse(m.group(1)!);
    }
  }
  final m = RegExp(r'(\d+)\s*GB', caseSensitive: false).firstMatch(s.model);
  return m == null ? null : int.tryParse(m.group(1)!);
}

int? _extractStorageGb(HardwareSpec s) {
  if (s.category != '硬盘') return null;
  final raw = '${s.specs.where((e) => e.label == '容量').map((e) => e.value).join(' ')} ${s.model}';
  final tb = RegExp(r'(\d+(?:\.\d+)?)\s*TB', caseSensitive: false).firstMatch(raw);
  if (tb != null) return (double.parse(tb.group(1)!) * 1000).round();
  final gb = RegExp(r'(\d+)\s*GB', caseSensitive: false).firstMatch(raw);
  if (gb != null) return int.tryParse(gb.group(1)!);
  return null;
}

String _normalizeVendor(HardwareSpec s) {
  final b = s.brand.toLowerCase();
  final m = s.model.toLowerCase();
  if (b.contains('nvidia') || m.contains('rtx') || m.contains('gtx')) return 'nv';
  if (b.contains('amd') || m.contains('radeon') || m.contains('锐龙') || m.contains('ryzen')) {
    return 'amd';
  }
  if (b.contains('intel') || m.contains('酷睿') || m.contains('arc') || m.contains('至强')) {
    return 'intel';
  }
  return 'other';
}
