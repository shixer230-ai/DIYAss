abstract interface class HardwareOption {
  String get label;
}

// 配色码保留每项的序号，新造型只往末尾添加
enum RotorDesign implements HardwareOption {
  auto('原配'),
  broad('宽叶'),
  sweep('镰刀'),
  ring('连体'),
  reverse('反叶'),
  turbo('密叶');

  const RotorDesign(this.label);
  @override
  final String label;
}

enum CoolerDesign implements HardwareOption {
  auto('原配'),
  mirror('无限镜'),
  gauge('仪表'),
  brushed('拉丝'),
  prism('棱镜'),
  copper('铜芯');

  const CoolerDesign(this.label);
  @override
  final String label;
}

enum RamDesign implements HardwareOption {
  auto('原配'),
  naked('裸条'),
  armor('装甲'),
  fin('鳍片'),
  prism('棱镜'),
  walnut('胡桃木');

  const RamDesign(this.label);
  @override
  final String label;
}

enum CableDesign implements HardwareOption {
  auto('原配'),
  flat('扁线'),
  braid('编织'),
  comb('线梳'),
  stripe('双色');

  const CableDesign(this.label);
  @override
  final String label;
}
