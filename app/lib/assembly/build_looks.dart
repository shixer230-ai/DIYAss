import 'assembly_style.dart';
import 'style_code.dart';

/// 整机搭配与配色码共用同一份外观数据，缩略图按当前方案绘制
class BuildLook {
  BuildLook(
    String palette,
    Studio studio,
    GpuDesign gpu,
    BoardDesign board, {
    String? name,
    bool vertical = true,
    int fans = 3,
    RotorDesign rotor = RotorDesign.auto,
    CoolerDesign cooler = CoolerDesign.auto,
    RamDesign ram = RamDesign.auto,
    CableDesign cable = CableDesign.auto,
  }) : label = name ?? palette,
       style = AssemblyStyle(
         colors: finishPresets.singleWhere((p) => p.name == palette).palette,
         studio: studio,
         gpuDesign: gpu,
         boardDesign: board,
         rotorDesign: rotor,
         coolerDesign: cooler,
         ramDesign: ram,
         cableDesign: cable,
         verticalGpu: vertical,
         fanCount: fans,
       );

  final String label;
  final AssemblyStyle style;
  late final code = StyleCode.encode(style);
}

final buildLooks = List<BuildLook>.unmodifiable([
  BuildLook('冰川白', Studio.aurora, GpuDesign.halo, BoardDesign.circuit),
  BuildLook(
    '黑金',
    Studio.workshop,
    GpuDesign.flow,
    BoardDesign.creator,
    vertical: false,
  ),
  BuildLook('樱花粉', Studio.sakura, GpuDesign.dual, BoardDesign.racing),
  BuildLook('薄荷绿', Studio.mist, GpuDesign.mini, BoardDesign.classic, fans: 2),
  BuildLook('极光紫', Studio.neon, GpuDesign.triple, BoardDesign.industrial),
  BuildLook('钛橙', Studio.sunset, GpuDesign.blower, BoardDesign.armor),
  BuildLook('复古米', Studio.timber, GpuDesign.walnut, BoardDesign.walnut),
  BuildLook('冰川白', Studio.grid, GpuDesign.mesh, BoardDesign.mesh, name: '蓝图白'),
  BuildLook('深海蓝', Studio.blend, GpuDesign.copper, BoardDesign.copper),
  BuildLook(
    '青瓷',
    Studio.light,
    GpuDesign.lowProfile,
    BoardDesign.ceramic,
    fans: 2,
    rotor: RotorDesign.ring,
    cooler: CoolerDesign.brushed,
    ram: RamDesign.fin,
    cable: CableDesign.flat,
  ),
  BuildLook(
    '极夜',
    Studio.circuit,
    GpuDesign.workstation,
    BoardDesign.workstation,
    rotor: RotorDesign.turbo,
    cooler: CoolerDesign.gauge,
    ram: RamDesign.armor,
    cable: CableDesign.comb,
  ),
  BuildLook(
    '星云',
    Studio.neon,
    GpuDesign.waterBlock,
    BoardDesign.active,
    rotor: RotorDesign.reverse,
    cooler: CoolerDesign.mirror,
    ram: RamDesign.prism,
    cable: CableDesign.stripe,
  ),
  BuildLook(
    '赛车红',
    Studio.workshop,
    GpuDesign.quad,
    BoardDesign.open,
    rotor: RotorDesign.sweep,
    cooler: CoolerDesign.prism,
    ram: RamDesign.naked,
    cable: CableDesign.braid,
  ),
  BuildLook(
    '奶油黄',
    Studio.timber,
    GpuDesign.retro,
    BoardDesign.retro,
    fans: 2,
    rotor: RotorDesign.broad,
    cooler: CoolerDesign.copper,
    ram: RamDesign.walnut,
    cable: CableDesign.braid,
  ),
]);
