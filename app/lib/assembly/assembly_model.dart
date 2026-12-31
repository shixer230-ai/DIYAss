import '../analysis/hardware_resolver.dart';
import '../analysis/value_index.dart';
import '../models/build_plan.dart';
import '../models/hardware_spec.dart';
import '../utils/copy_model.dart';
import 'assembly_compat.dart';
import 'chassis.dart';
import 'graphics_profile.dart';
import 'part_design.dart';
export 'assembly_compat.dart' show kStockCoolerModel;

enum DriveMount { m2, bay, unknown }

String assemblyPrice(double amount) =>
    '¥${amount.toStringAsFixed(amount == amount.roundToDouble() ? 0 : 2)}';

class AssemblyPart {
  const AssemblyPart(
    this.key,
    this.label,
    this.component,
    this.position, {
    this.warning,
    this.drive,
    this.driveIndex,
    this.magnetic = false,
    this.capacity = '',
    this.m2Length = 80,
  });

  final String key;
  final String label;
  final PlanComponent? component;
  final String position;
  final String? warning;
  final DriveMount? drive;
  final int? driveIndex;
  final bool magnetic;
  final String capacity;
  final int m2Length;

  String get model => component == null
      ? '未选择$label'
      : formatCopyModelText(component!.model, brand: component!.brand);
  String get price => [
    if (component?.isRefPrice == true)
      component!.model.contains('预算预留') ? '预留' : '参考价',
    if (component != null &&
        (component!.price > 0 || component!.model == kStockCoolerModel))
      assemblyPrice(component!.price)
    else if (component != null)
      '待询价',
  ].join(' ');
}

/// 通用布局只描述位置和顺序，机箱限长不能当作具体显卡的长度
class AssemblyModel {
  AssemblyModel._({
    required this.plan,
    required this.parts,
    required this.boardType,
    required this.memorySticks,
    required this.memorySlots,
    required this.ratedWatts,
    required this.powerStaged,
    required this.liquid,
    required this.stockCooler,
    required this.chassis,
    required this.cpuSocket,
    required this.graphicsWatts,
    required this.retail,
    required this.radiatorSize,
    required this.memoryProfile,
    required this.warnings,
  });

  final BuildPlan plan;
  final List<AssemblyPart> parts;
  final String? boardType;
  final int memorySticks;
  final int memorySlots;
  final int? ratedWatts;
  final bool powerStaged;
  final bool liquid;
  final bool stockCooler;
  final Chassis chassis;
  bool get smallCase => chassis.compact;
  bool get sfxPower => _isSfx(plan);
  static bool _isSfx(BuildPlan plan) => RegExp(
    r'\bSFX\b(?!\s*[-‐‑–]?\s*L\b)',
    caseSensitive: false,
  ).hasMatch(plan['psu']?.model ?? '');
  final String? cpuSocket;
  final double? graphicsWatts;
  final GraphicsProfile? retail;
  final int radiatorSize;
  final String memoryProfile;
  GpuDesign graphicsAppearance(GpuDesign requested) =>
      requested == GpuDesign.auto && retail != null
      ? retail!.design
      : requested.resolve(plan['gpu']?.model, watts: graphicsWatts);
  final List<String> warnings;
  late final installed = parts
      .where((p) => p.component != null)
      .toList(growable: false);

  AssemblyPart part(String key) => parts.firstWhere((p) => p.key == key);

  String radiatorPosition(RadiatorMount mount) =>
      _radiatorPosition(radiatorSize, mount);

  static String _radiatorPosition(int size, RadiatorMount mount) =>
      '冷头贴合 CPU，${size}mm 冷排${switch (mount) {
        RadiatorMount.top => '装在机箱顶部',
        RadiatorMount.front => '装在前置风扇内侧',
        RadiatorMount.side => '装在侧面支架',
        RadiatorMount.bottom => '装在底部支架',
        RadiatorMount.outside => '放在机箱外示意',
      }}';

  String? radiatorWarning(RadiatorMount mount) =>
      _radiatorWarning(radiatorSize, mount);

  static String? _radiatorWarning(int size, RadiatorMount mount) =>
      size > 0 && mount == RadiatorMount.outside
      ? '当前布局未找到 ${size}mm 冷排的安装位，请核对机箱规格'
      : null;

  factory AssemblyModel.fromPlan(BuildPlan plan, List<HardwareSpec> library) {
    ResolvedHardware? resolve(String key) {
      final part = plan[key];
      if (part == null) return null;
      return resolveHardware(
        part.category,
        part.model,
        library,
        brand: part.brand,
      );
    }

    String? property(PlanComponent? part, String label) {
      if (part == null) return null;
      final spec = findSpec(part.category, part.model, library);
      return spec?.specs
          .where((entry) => entry.label == label)
          .firstOrNull
          ?.value;
    }

    final board = resolve('motherboard');
    final ram = resolve('ram');
    final boardType = board?.formFactor;
    final slots = int.tryParse(
      RegExp(r'\b([248])\s*槽')
              .firstMatch(property(plan['motherboard'], '内存支持') ?? '')?[1] ??
          '',
    );
    final memorySlots =
        slots ?? ((boardType ?? '').toUpperCase().contains('ITX') ? 2 : 4);
    final enclosure = plan['case'];
    final caseSpec = enclosure == null
        ? null
        : findSpec(enclosure.category, enclosure.model, library);
    final chassis = Chassis.resolve(
      caseSpec?.id,
      enclosure?.model ?? '',
      property(enclosure, '机箱类型'),
    );
    final rawMemory = plan['ram']?.model ?? '';
    final sticks =
        ram?.ramSticks ??
        int.tryParse(
          RegExp(r'[×*xX]\s*([1248])\b').firstMatch(rawMemory)?[1] ?? '',
        ) ??
        1;
    final coolerName = plan['cooler']?.model ?? '';
    final liquid = RegExp(
      r'水冷|\bAIO\b',
      caseSensitive: false,
    ).hasMatch(coolerName);
    final stock = coolerName == kStockCoolerModel;
    final radiatorSize = !liquid
        ? 0
        : int.tryParse(
                RegExp(r'(?:^|[^0-9])(120|140|240|280|360|420)(?!\d)')
                        .firstMatch(coolerName)?[1] ??
                    '',
              ) ??
              240;
    final mount = chassis.radiatorMount(radiatorSize);
    final radiatorWarning = _radiatorWarning(radiatorSize, mount);
    final m2Slots = int.tryParse(
      RegExp(r'^\s*(\d+)\s*(?:个|槽|$)')
              .firstMatch(property(plan['motherboard'], 'M.2 接口') ?? '')?[1] ??
          '',
    );
    final issues = assemblyCompatibility(plan, library);
    String? issue(String keyword) =>
        issues.where((i) => i.message.contains(keyword)).firstOrNull?.message;
    final gpuLimit = property(plan['case'], '显卡限长');
    final coolerLimit = property(plan['case'], '散热器限高');
    final rated = property(plan['psu'], '额定功率');
    final powerStaged =
        chassis.sfxBracket && plan['psu'] != null && !_isSfx(plan);
    final powerPosition = powerStaged
        ? '所选电源在机箱后方单独展示，暂未接线'
        : chassis.psuPosition;
    final powerWarnings = [
      if (powerStaged) '该布局按 SFX 支架示意，请核对电源规格和支架',
      ?issue('电源额定'),
    ];
    final power = resolve('psu');
    final memory = ram?.ddrGen ?? board?.ddrGen;
    final cpu = resolve('cpu');
    final socket = cpu?.socket ?? board?.socket;
    final gpu = plan['gpu'];
    final retail = GraphicsProfile.of(gpu);
    final gpuW = gpu == null
        ? null
        : retail != null
        ? retail.watts
        : powerOf(gpu, library);
    final profile =
        RegExp(
          r'DDR[345](?:[- ]\d{3,5})?',
          caseSensitive: false,
        ).firstMatch(rawMemory)?[0]?.toUpperCase() ??
        ram?.ddrGen ??
        '';
    var m2Index = 0;
    AssemblyPart storage(int index) {
      final drive = plan.storages[index];
      final type = '${drive.model} ${property(drive, '接口') ?? ''}';
      final mount =
          RegExp(r'M\.?2|NVME|PCI-?E', caseSensitive: false).hasMatch(type)
          ? DriveMount.m2
          : RegExp(
              r'SATA|HDD|机械|[23]\.5\s*(寸|英寸)',
              caseSensitive: false,
            ).hasMatch(type)
          ? DriveMount.bay
          : DriveMount.unknown;
      final m2 = mount == DriveMount.m2;
      if (m2) m2Index++;
      final magnetic =
          mount == DriveMount.bay &&
          RegExp(
            r'\bHDD\b|机械|3\.5\s*(?:寸|英寸|")',
            caseSensitive: false,
          ).hasMatch(type);
      final capacity =
          RegExp(r'\d+(?:\.\d+)?\s*(?:GB|TB)', caseSensitive: false)
              .firstMatch(property(drive, '容量') ?? drive.model)?[0]
              ?.toUpperCase() ??
          '';
      final length = RegExp(r'(?:^|\D)22(30|42|60|80|110)(?!\d)')
          .firstMatch(type)?[1];
      return AssemblyPart(
        'storage:$index',
        plan.storages.length == 1 ? '硬盘' : '硬盘 ${index + 1}',
        drive,
        m2
            ? '主板 M.2 插槽，固定点按硬盘长度选择'
            : mount == DriveMount.bay
            ? (chassis.lowerBay ? '机箱下部硬盘架，预留数据线和供电线的位置' : '主板托盘背面的硬盘位，转到背线侧查看')
            : '接口未确定，暂放在硬盘架示意',
        drive: mount,
        driveIndex: index,
        magnetic: magnetic,
        capacity: capacity,
        m2Length: int.tryParse(length ?? '') ?? 80,
        warning: m2 && m2Slots != null && m2Index > m2Slots
            ? '主板标有 $m2Slots 个 M.2 接口，请核对扩展方式'
            : null,
      );
    }

    final drives = [for (var i = 0; i < plan.storages.length; i++) storage(i)];
    final parts = [
      AssemblyPart(
        'case',
        '机箱',
        plan['case'],
        chassis.casePosition,
        warning: issue('板型不兼容'),
      ),
      AssemblyPart(
        'motherboard',
        '主板',
        plan['motherboard'],
        '${boardType ?? '主板'} 固定在机箱托盘上，接口朝向机箱背面',
        warning: issue('插槽不兼容') ?? issue('板型不兼容'),
      ),
      AssemblyPart(
        'cpu',
        'CPU',
        plan['cpu'],
        '主板上方的${socket == null ? '' : ' $socket '}处理器插座，对齐三角标记',
        warning: issue('插槽不兼容') ?? issue('没有核显'),
      ),
      AssemblyPart(
        'ram',
        '内存',
        plan['ram'],
        'CPU 旁的${memory == null ? '' : ' $memory '}内存槽，插槽顺序以主板说明书为准',
        warning:
            issue('内存') ??
            (sticks > memorySlots
                ? '所选内存有 $sticks 条，示意板有 $memorySlots 槽，请核对主板'
                : null),
      ),
      ...drives.where((p) => p.drive == DriveMount.m2),
      AssemblyPart(
        'cooler',
        '散热',
        stock && plan['cpu'] == null ? null : plan['cooler'],
        liquid
            ? _radiatorPosition(radiatorSize, mount)
            : '底座贴合 CPU${coolerLimit == null ? '' : '，机箱标注限高 $coolerLimit'}',
        warning: radiatorWarning ?? issue('另备散热器'),
      ),
      AssemblyPart(
        'psu',
        '电源',
        plan['psu'],
        '$powerPosition${rated == null ? '' : '，额定 $rated'}',
        warning: powerWarnings.isEmpty ? null : powerWarnings.join('，'),
      ),
      ...drives.where((p) => p.drive != DriveMount.m2),
      if (drives.isEmpty)
        const AssemblyPart('storage', '硬盘', null, '可添加 M.2 或 SATA 硬盘'),
      AssemblyPart(
        'gpu',
        '显卡',
        plan['gpu'],
        '主板 PCIe 长插槽，挡板朝向机箱背面${gpuLimit == null ? '' : '，机箱标注限长 $gpuLimit'}',
        warning: issue('没有核显') ?? issue('代差'),
      ),
    ];
    return AssemblyModel._(
      plan: plan,
      parts: parts,
      boardType: boardType,
      memorySticks: sticks,
      memorySlots: memorySlots,
      powerStaged: powerStaged,
      ratedWatts: power?.psuWattsExplicit == true && power?.psuPeakOnly != true
          ? power?.psuRatedWatts?.round()
          : null,
      liquid: liquid,
      stockCooler: stock,
      chassis: chassis,
      cpuSocket: socket,
      graphicsWatts: gpuW,
      retail: retail,
      radiatorSize: radiatorSize,
      memoryProfile: profile,
      warnings: {
        for (final issue in issues) issue.message,
        for (final part in parts) ?part.warning,
      }.toList(),
    );
  }
}
