/// 外观尺寸只参与绘制，硬件参数、预算与兼容性仍以清单为准
enum GpuDesign {
  auto('跟随型号', 0, 0, 0, 0),
  mini('单扇短卡', 156, 105, 34, 1),
  dual('轻巧双扇', 223, 116, 41, 2),
  triple('三扇装甲', 315, 132, 53, 3),
  blower('涡轮风道', 269, 111, 33, 1),
  flow('贯穿风道', 299, 127, 47, 1),
  halo('星环三扇', 337, 135, 56, 3),
  walnut('胡桃双扇', 258, 120, 48, 2),
  mesh('蜂巢三扇', 294, 121, 49, 3),
  copper('无扇铜管', 197, 116, 42, 0),
  lowProfile('半高双扇', 181, 69, 35, 2),
  workstation('单槽涡轮', 267, 111, 19, 1),
  waterBlock('全覆盖水冷', 240, 116, 24, 0),
  quad('四扇长卡', 348, 132, 57, 4),
  retro('复古双扇', 251, 124, 49, 2);

  const GpuDesign(
    this.label,
    this.length,
    this.height,
    this.thickness,
    this.fans,
  );
  final String label;
  final double length;
  final double height;
  final double thickness;
  final int fans;

  bool get centrifugal => this == blower || this == workstation;

  GpuDesign resolve(String? name, {double? watts}) {
    if (this != auto) return this;
    final model = (name ?? '').toUpperCase();
    if (RegExp(r'全覆盖水冷|分体水冷|水冷头|WATER[ -]?BLOCK').hasMatch(model)) {
      return waterBlock;
    }
    if (RegExp(r'单槽涡轮|专业涡轮|SINGLE[ -]?SLOT.*BLOWER').hasMatch(model)) {
      return workstation;
    }
    if (RegExp(r'无风扇|无扇铜管|被动散热|FANLESS|PASSIVE').hasMatch(model)) return copper;
    if (RegExp(r'涡轮|BLOWER|TURBO').hasMatch(model)) return blower;
    if (RegExp(r'半高|刀卡|LOW[ -]?PROFILE|\bLP\b').hasMatch(model)) {
      return lowProfile;
    }
    if (RegExp(r'四扇|四风扇|QUAD[ -]?FAN').hasMatch(model)) return quad;
    if (RegExp(r'复古双扇|复古配色|RETRO').hasMatch(model)) return retro;
    if (RegExp(r'胡桃|木饰|WALNUT').hasMatch(model)) return walnut;
    if (RegExp(r'蜂巢|蜂窝|HONEYCOMB').hasMatch(model)) return mesh;
    if (RegExp(r'ITX|MINI|单风扇|单扇').hasMatch(model)) return mini;
    if (RegExp(r'短卡|双风扇|双扇|DUAL|VENTUS\s*2X').hasMatch(model)) return dual;
    if (RegExp(r'贯穿|FOUNDERS EDITION').hasMatch(model)) return flow;
    if (model.contains('星环')) return halo;
    if (RegExp(r'三风扇|三扇|TRIPLE|VENTUS\s*3X').hasMatch(model)) return triple;
    // 缺少板卡外观时按功耗档位选择示意散热器
    if (watts != null && watts.isFinite && watts > 0) {
      if (watts <= 75) return mini;
      if (watts <= 180) return dual;
      if (watts >= 320) return halo;
    }
    return triple;
  }
}

enum BoardDesign {
  auto('跟随型号'),
  classic('经典裸板'),
  armor('战术装甲'),
  creator('极简覆盖'),
  racing('竞速条纹'),
  industrial('钛灰鳍片'),
  circuit('霓虹电路'),
  walnut('胡桃木饰'),
  mesh('蜂巢护网'),
  copper('铜管散热'),
  workstation('工作站散热'),
  open('露板供电'),
  ceramic('陶瓷装甲'),
  active('主动散热'),
  retro('复古插槽');

  const BoardDesign(this.label);
  final String label;

  BoardDesign resolve(String? name) {
    if (this != auto) return this;
    final model = (name ?? '').toUpperCase();
    if (RegExp(r'陶瓷|CERAMIC').hasMatch(model)) return ceramic;
    if (RegExp(r'工作站|WORKSTATION|\bPRO WS\b').hasMatch(model)) {
      return workstation;
    }
    if (RegExp(r'露板供电|OPEN PCB').hasMatch(model)) return open;
    if (RegExp(r'芯片组风扇|主动散热|ACTIVE PCH').hasMatch(model)) return active;
    if (RegExp(r'复古插槽|复古配色|RETRO').hasMatch(model)) return retro;
    if (RegExp(r'胡桃|木饰|WALNUT').hasMatch(model)) return walnut;
    if (RegExp(r'蜂巢|蜂窝|HONEYCOMB').hasMatch(model)) return mesh;
    if (RegExp(r'铜管散热|COPPER PIPE').hasMatch(model)) return copper;
    if (RegExp(r'PROART|VISION|AERO|CREATOR|雪雕').hasMatch(model)) {
      return creator;
    }
    if (RegExp(r'MORTAR|TUF|迫击炮|战斧|TOMAHAWK').hasMatch(model)) return armor;
    if (RegExp(r'赛车|RACING|STRIX|电竞').hasMatch(model)) return racing;
    if (RegExp(r'TAICHI|太极|钢铁传奇|STEEL LEGEND').hasMatch(model)) {
      return industrial;
    }
    if (RegExp(r'霓虹|AORUS|RGB').hasMatch(model)) return circuit;
    return classic;
  }
}
