import '../models/build_plan.dart';
import '../models/hardware_spec.dart';
import 'hardware_matcher.dart';
import 'hardware_resolver.dart';
import 'radar_axis.dart';

final _chipName = RegExp(
  r'(?:rtx|gtx|gt|rx|arc|hd|r9)\s*[- ]?(?:[ab]?\d{3,4}|vega\s*\d{2})(?:\s*(?:ti\s*super|ti|super|xtx|xt|gre|d\s*v2|d|x))?(?![a-z0-9])',
  caseSensitive: false,
);
final _memory = RegExp(
  r'(?<![\d.])(\d{1,2})\s*g(?:b)?(?![a-z])',
  caseSensitive: false,
);
final _mobile = RegExp(
  r'笔记本|移动版|魔改|矿卡|刷写|改显存|扩容|laptop|mobile|max[\s-]?q|notebook|移动端|工程样品|(?:^|\W)(?:es|qs)(?:$|\W)',
  caseSensitive: false,
);

String? _chip(String model) {
  final hits = _chipName.allMatches(model).toList();
  if (hits.length != 1) return null;
  return hits.single[0]!.replaceAll(RegExp(r'[\s-]'), '').toLowerCase();
}

String? _entry(HardwareSpec? spec, String label) {
  for (final row in spec?.specs ?? const <SpecEntry>[]) {
    if (row.label == label) return row.value;
  }
  return null;
}

int? _gb(String? input) {
  if (input == null) return null;
  final m = RegExp(
    r'(?<![\d.])(\d+(?:\.\d+)?)\s*([tg])b?(?![a-z])',
    caseSensitive: false,
  ).firstMatch(input);
  if (m == null) return null;
  final value = double.tryParse(m[1]!);
  if (value == null || !value.isFinite) return null;
  final size = value * (m[2]!.toLowerCase() == 't' ? 1000 : 1);
  return size.isFinite ? size.floor() : null;
}

class DriveSpace {
  const DriveSpace(this.hasStorage, this.hasSsd, this.capacity);
  final bool hasStorage;
  final bool hasSsd;
  final int? capacity;

  factory DriveSpace.fromPlan(BuildPlan plan, List<HardwareSpec> library) {
    final disks = [...plan.storages, ?plan['storage']];
    int? largest;
    var solid = false;
    var unknown = false;
    for (final disk in disks) {
      final name = disk.model.trim();
      if (RegExp('机械|HDD|转速|RPM', caseSensitive: false).hasMatch(name)) {
        continue;
      }
      final spec = matchSpecByName('硬盘', name, library);
      final exact =
          spec != null &&
          normalizeHardwareText(spec.model) == normalizeHardwareText(name);
      if (!(exact && spec.id.startsWith('ssd_')) &&
          !RegExp(r'SSD|固态|NVMe', caseSensitive: false).hasMatch(name)) {
        continue;
      }
      solid = true;
      final size = _gb(exact ? _entry(spec, '容量') : null) ?? _gb(name);
      if (size == null) {
        unknown = true;
      } else if (largest == null || size > largest) {
        largest = size;
      }
    }
    return DriveSpace(disks.isNotEmpty, solid, unknown ? null : largest);
  }
}

class WorkloadHardware {
  final ResolvedHardware? cpu;
  final ResolvedHardware? gpu;
  final ResolvedHardware? ram;
  final ResolvedHardware? psu;
  final DriveSpace drive;
  final String? card;
  final String? integrated;
  final List<String> missing;

  WorkloadHardware._(
    this.cpu,
    this.gpu,
    this.ram,
    this.psu,
    this.drive,
    this.card,
    this.integrated,
    this.missing,
  );

  factory WorkloadHardware.read(BuildPlan plan, List<HardwareSpec> library) {
    ResolvedHardware? resolve(String slot, String category) {
      final part = plan[slot];
      if (part == null) return null;
      return resolveHardware(category, part.model, library, brand: part.brand);
    }

    var cpu = resolve('cpu', 'CPU');
    final apu = cpu?.rawModel.trim().toUpperCase();
    if (cpu != null &&
        !cpu.isCatalogExact &&
        const {'5600G', '5700G', '8600G', '8700G'}.contains(apu)) {
      cpu = resolveHardware(
        'CPU',
        '锐龙 ${apu!.startsWith('57') || apu.startsWith('87') ? 7 : 5} $apu',
        library,
      );
    }
    final gpu = resolve('gpu', '显卡');
    final ram = resolve('ram', '内存');
    final missing = <String>[];
    String? card;
    String? integrated;

    final cpuName = cpu?.catalogSpec?.model;
    if (cpu == null || cpu.rawModel.isEmpty) {
      missing.add('补上处理器');
    } else if (!cpu.isCatalogExact ||
        cpu.needsConfirm ||
        cpuName == null ||
        _mobile.hasMatch(cpu.rawModel) ||
        !_sameCpu(cpu.rawModel, cpuName)) {
      missing.add('核对桌面处理器完整型号');
    } else if (!_usable(cpu.cpuzSingle) || !_usable(cpu.cpuzMulti)) {
      missing.add('补齐处理器单核和多核成绩');
    } else if (gpu == null) {
      integrated = estimateIntegratedGpu(cpuName)?.name;
      if (integrated == null) missing.add('补上独显或确认核显');
    }

    if (gpu != null) {
      final expanded = expandEcommerceShorthand('显卡', gpu.rawModel);
      final raw = _chip(expanded);
      final catalog = gpu.catalogSpec;
      final stated = _memory
          .allMatches(expanded)
          .map((m) => int.parse(m[1]!))
          .toSet();
      final size = gpu.vramGb;
      const variants = {
        'rtx2060',
        'rtx3050',
        'rtx3060',
        'rtx3080',
        'rtx4060ti',
        'rtx5060ti',
        'gtx1060',
        'rx9060xt',
        'rx6750gre',
        'arca770',
      };
      if (gpu.isReview || _mobile.hasMatch(gpu.rawModel)) {
        missing.add('移动版或改装卡需单独实测');
      } else if (stated.length > 1 ||
          (raw != null && variants.contains(raw) && stated.isEmpty)) {
        missing.add(switch (raw) {
          'rtx5060ti' ||
          'rtx4060ti' ||
          'rx9060xt' ||
          'arca770' => '写明显存版本（8 GB 或 16 GB）',
          'rtx3060' => '写明显存版本（8 GB 或 12 GB）',
          _ => '写明显存版本',
        });
      } else if (gpu.needsConfirm ||
          !gpu.isCatalogExact ||
          catalog == null ||
          raw == null ||
          raw != _chip(catalog.model) ||
          RegExp(
            r'[/、]\s*(?:[a-z]+\s*)?\d{4}',
            caseSensitive: false,
          ).hasMatch(expanded)) {
        missing.add('核对独显完整型号和后缀');
      } else if (!_usable(size) ||
          size == null ||
          (stated.isNotEmpty && stated.single != size) ||
          _gb(_entry(catalog, '显存')) != size.floor()) {
        missing.add('核对独显容量');
      } else {
        final capacity = size == size.floorToDouble() ? size.toInt() : size;
        card = '$raw/$capacity';
      }
    }
    if (!_usable(ram?.ramGb)) {
      missing.add('补上内存总容量');
    } else if (ram != null) {
      final written = parseRamAttributes(ram.rawModel).totalGb;
      if (written != null && written != ram.ramGb) missing.add('核对内存总容量');
    }
    return WorkloadHardware._(
      cpu,
      gpu,
      ram,
      resolve('psu', '电源'),
      DriveSpace.fromPlan(plan, library),
      card,
      integrated,
      missing,
    );
  }

  static bool _usable(double? n) => n != null && n.isFinite && n > 0;

  // 宽松检索可以帮用户找商品，引用具体平台测值时另核对数字及后缀
  static bool _sameCpu(String input, String catalog) {
    if (normalizeHardwareText(input) == normalizeHardwareText(catalog)) {
      return true;
    }
    final code = RegExp(
      r'(?<!\d)\d{3,5}(?:x3d2?|kf|ks|gt|x|f|g|k)?(?:\s*plus)?(?![a-z\d])',
      caseSensitive: false,
    );
    String? slug(String s) {
      final models = code.allMatches(s).toList();
      if (models.length != 1) return null;
      return models.single[0]!.toLowerCase().replaceAll(' ', '');
    }

    final expected = slug(catalog);
    return expected != null && expected == slug(input);
  }

  bool get verifiedCpu {
    final part = cpu;
    final name = part?.catalogSpec?.model;
    return part != null &&
        part.isCatalogExact &&
        !part.needsConfirm &&
        name != null &&
        !_mobile.hasMatch(part.rawModel) &&
        _sameCpu(part.rawModel, name) &&
        _usable(part.cpuzSingle) &&
        _usable(part.cpuzMulti);
  }

  int? get cores {
    final value = _entry(cpu?.catalogSpec, '核心/线程');
    return value == null
        ? null
        : int.tryParse(RegExp(r'(\d+)\s*核').firstMatch(value)?[1] ?? '');
  }

  int get memory => ram!.ramGb!.floor();
  int get vram => gpu?.vramGb?.floor() ?? 0;
  bool get isRadeon => card?.startsWith('rx') ?? false;
  bool cpuAt(int single, int multi) =>
      (cpu?.cpuzSingle ?? 0) >= single && (cpu?.cpuzMulti ?? 0) >= multi;
  bool gpuAt(int score, int gb) =>
      _usable(gpu?.gpuTimeSpy) && gpu!.gpuTimeSpy! >= score && vram >= gb;
}
