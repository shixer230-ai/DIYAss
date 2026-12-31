import 'dart:math' as math;

enum PowerBay { lower, front, rear, compact }

enum FanMount { front, side, floor, roof, none }

enum Fascia { framed, perforated, solid, window, open }

enum RadiatorMount { top, front, side, bottom, outside }

enum FrontPattern {
  plain,
  mesh,
  slats,
  prism,
  triangles,
  squares,
  fine,
  holes,
  monolith,
  brushed,
  portable,
  smoked,
  bays,
}

/// 外廓按型号区分，内部支点保留统一的主板后置 I/O 基准
class Chassis {
  const Chassis({
    required this.length,
    required this.height,
    required this.width,
    this.bay = PowerBay.lower,
    this.fans = FanMount.front,
    this.face = Fascia.framed,
    this.pattern = FrontPattern.plain,
    this.fanCount = 3,
    this.fanDiameter = 120,
    this.rearFanDiameter = 120,
    this.headroom = 25,
    this.maxTopRadiator,
    this.maxFrontRadiator = 0,
    this.maxSideRadiator = 0,
    this.compact = false,
    this.bracketFor140 = true,
  });

  final double length;
  final double height;
  final double width;
  final double headroom;
  final PowerBay bay;
  final FanMount fans;
  final Fascia face;
  final FrontPattern pattern;
  final int fanCount;
  final double fanDiameter;
  final double rearFanDiameter;
  final int? maxTopRadiator;
  final int maxFrontRadiator;
  final int maxSideRadiator;
  final bool compact;
  final bool bracketFor140;

  bool get sideRadiator => maxSideRadiator != 0;
  bool get open => face == Fascia.open;
  bool get lowerBay => bay == PowerBay.lower;
  bool get slim => height < 370;
  bool get handle => pattern == FrontPattern.portable;
  bool get sfxBracket => bay == PowerBay.compact && !handle;
  double get rail => slim ? 7 : 11;
  double get foot => slim ? 12 : 16;
  double get rear => -210;
  double get front => rear + length - 24;
  double get centerX => (front + rear) / 2;
  double get roof => 184 + headroom;
  double get floor => roof - height + 2 * rail + foot;
  double get centerY => (floor + roof) / 2;
  double get back => bay == PowerBay.rear ? -195 : -105;
  double get side => back + width;
  double get centerZ => (side + back) / 2;
  double get deckTop => floor + 96;
  double get gpuBase =>
      lowerBay ? deckTop + 3 : floor + (fans == FanMount.floor ? 24 : 8);
  double get columnX => front - (fans == FanMount.front ? 60 : 32);
  double get frontRadiatorX => front - 24;

  double frontRadiatorY(int size) {
    final clearance = size / 2 + 12;
    final desired = (deckTop + roof) / 2;
    return math.min(desired, roof - clearance);
  }

  RadiatorMount radiatorMount(int size, {bool vertical = false}) {
    const standard = {120, 140, 240, 280, 360, 420};
    if (!standard.contains(size)) return RadiatorMount.outside;
    final narrow = size % 120 == 0;
    if (sideRadiator) {
      if (pattern == FrontPattern.smoked) {
        return size == 140 && !vertical
            ? RadiatorMount.side
            : RadiatorMount.outside;
      }
      if (size > maxSideRadiator || !narrow && !bracketFor140) {
        return RadiatorMount.outside;
      }
      if (vertical) {
        return narrow && size <= 240 && fans != FanMount.floor
            ? RadiatorMount.bottom
            : RadiatorMount.outside;
      }
      return RadiatorMount.side;
    }
    // 两侧端水室和支架占据冷排标称尺寸之外的空间
    final reserve = fans == FanMount.front || open ? 49 : 45;
    if (size <= (maxTopRadiator ?? double.infinity) &&
        (narrow || bracketFor140) &&
        size + reserve <= front - rear) {
      return RadiatorMount.top;
    }
    if (size <= maxFrontRadiator && size + 24 <= roof - floor) {
      return RadiatorMount.front;
    }
    return RadiatorMount.outside;
  }

  String get fanLabel => switch (fans) {
    FanMount.front => '前置风扇',
    FanMount.floor => '底部风扇',
    FanMount.roof => '顶部风扇',
    FanMount.side => '侧置风扇',
    FanMount.none => '机架风扇',
  };

  String get casePosition {
    if (open) return '开放式机架，主板固定在托架上，电源位于底座';
    if (pattern == FrontPattern.smoked) return '立式夹层机箱，内部按展开方式示意';
    return switch (bay) {
      PowerBay.rear => '双仓机箱，电源在主板背面，进风扇在侧面',
      PowerBay.front => '前置电源，主板安装在后侧，机箱底部留出进风空间',
      PowerBay.compact => '紧凑机箱，电源靠近前面板，显卡沿底部安装',
      PowerBay.lower => '电源下置，主板接口朝后，侧板可在配色中切换',
    };
  }

  String get psuPosition => switch (bay) {
    PowerBay.front => '前面板内侧的电源支架，模组线从下方引出',
    PowerBay.compact => '前部紧凑电源位，实际安装前请核对电源规格',
    PowerBay.rear => '主板托盘背面的独立电源仓，转到背线侧查看',
    PowerBay.lower => open ? '机架底座，出线朝向前方' : '机箱下方电源仓，出线朝向背线区',
  };

  static const _reference = {
    'case_lianli_216': Chassis(
      length: 480.9,
      height: 491.7,
      width: 235,
      headroom: 50,
      face: Fascia.perforated,
      pattern: FrontPattern.mesh,
      fanCount: 2,
      fanDiameter: 160,
      rearFanDiameter: 140,
      maxTopRadiator: 360,
    ),
    'case_lianli_o11d': Chassis(
      length: 445,
      height: 446,
      width: 272,
      bay: PowerBay.rear,
      fans: FanMount.side,
      face: Fascia.window,
      headroom: 66,
      maxTopRadiator: 360,
      rearFanDiameter: 0,
    ),
    'case_jonsbo_d31': Chassis(
      length: 452,
      height: 363,
      width: 205,
      compact: true,
      bay: PowerBay.front,
      fans: FanMount.floor,
      headroom: 53,
      maxTopRadiator: 360,
      face: Fascia.solid,
    ),
    'case_jonsbo_d31mesh': Chassis(
      length: 452,
      height: 363,
      width: 205,
      compact: true,
      bay: PowerBay.front,
      fans: FanMount.floor,
      headroom: 53,
      maxTopRadiator: 360,
      face: Fascia.perforated,
      pattern: FrontPattern.mesh,
    ),
    'case_jonsbo_d40': Chassis(
      length: 401,
      height: 386,
      width: 204,
      bay: PowerBay.front,
      fans: FanMount.floor,
      headroom: 41,
      maxTopRadiator: 240,
      bracketFor140: false,
      face: Fascia.solid,
      pattern: FrontPattern.brushed,
    ),
    'case_jonsbo_t8plus': Chassis(
      length: 282,
      height: 272,
      width: 163,
      compact: true,
      bay: PowerBay.compact,
      fans: FanMount.roof,
      fanCount: 1,
      fanDiameter: 140,
      rearFanDiameter: 92,
      headroom: 21,
      maxTopRadiator: 0,
      face: Fascia.solid,
      pattern: FrontPattern.portable,
    ),
    'case_lianli_a3': Chassis(
      length: 443,
      height: 321.5,
      width: 194,
      compact: true,
      bay: PowerBay.front,
      fans: FanMount.floor,
      headroom: 38,
      maxTopRadiator: 360,
      face: Fascia.solid,
      pattern: FrontPattern.brushed,
    ),
    'case_dfs_mofang110': Chassis(
      length: 400,
      height: 431,
      width: 225,
      compact: true,
      face: Fascia.solid,
      headroom: 44,
      maxTopRadiator: 280,
    ),
    'case_dfs_xuanbing40': Chassis(
      length: 400,
      height: 431,
      width: 215,
      compact: true,
      fanCount: 2,
      face: Fascia.perforated,
      pattern: FrontPattern.slats,
      headroom: 44,
      maxTopRadiator: 280,
    ),
    'case_dfs_ch560': Chassis(
      length: 458,
      height: 471,
      width: 230,
      fanDiameter: 140,
      face: Fascia.perforated,
      pattern: FrontPattern.squares,
      headroom: 30,
      maxTopRadiator: 360,
    ),
    'case_sama_pingtouge': Chassis(
      length: 432,
      height: 393,
      width: 210,
      compact: true,
      headroom: 14,
      fanCount: 2,
      maxTopRadiator: 240,
      bracketFor140: false,
    ),
    'case_sama_quzao': Chassis(
      length: 391,
      height: 303,
      width: 185,
      compact: true,
      bay: PowerBay.compact,
      fans: FanMount.floor,
      face: Fascia.perforated,
      pattern: FrontPattern.holes,
      fanCount: 2,
      headroom: 16,
      rearFanDiameter: 80,
      maxTopRadiator: 0,
      maxSideRadiator: 240,
      bracketFor140: false,
    ),
    'case_cm_nr200p': Chassis(
      length: 376,
      height: 292,
      width: 185,
      compact: true,
      bay: PowerBay.compact,
      fans: FanMount.roof,
      face: Fascia.solid,
      fanCount: 2,
      rearFanDiameter: 92,
      headroom: 15,
      maxTopRadiator: 0,
      maxSideRadiator: 280,
    ),
    'case_cm_td500': Chassis(
      length: 493,
      height: 469,
      width: 217,
      face: Fascia.perforated,
      pattern: FrontPattern.prism,
      headroom: 26,
      maxTopRadiator: 360,
      bracketFor140: false,
      maxFrontRadiator: 360,
    ),
    'case_nzxt_h510': Chassis(
      length: 428,
      height: 460,
      width: 210,
      headroom: 20,
      face: Fascia.solid,
      pattern: FrontPattern.monolith,
      fanCount: 2,
      fanDiameter: 140,
      maxTopRadiator: 0,
      maxFrontRadiator: 280,
    ),
    'case_nzxt_h7flow': Chassis(
      length: 480,
      height: 505,
      width: 230,
      face: Fascia.perforated,
      pattern: FrontPattern.holes,
      headroom: 64,
      maxTopRadiator: 360,
    ),
    'case_corsair_4000d': Chassis(
      length: 453,
      height: 466,
      width: 230,
      face: Fascia.perforated,
      pattern: FrontPattern.triangles,
      maxTopRadiator: 240,
      maxFrontRadiator: 360,
    ),
    'case_corsair_5000d': Chassis(
      length: 520,
      height: 520,
      width: 245,
      face: Fascia.perforated,
      pattern: FrontPattern.triangles,
      headroom: 70,
      maxTopRadiator: 360,
    ),
    'case_phanteks_p400a': Chassis(
      length: 470,
      height: 465,
      width: 210,
      face: Fascia.perforated,
      pattern: FrontPattern.fine,
      headroom: 23,
      maxTopRadiator: 0,
      maxFrontRadiator: 360,
    ),
    'case_phanteks_g360a': Chassis(
      length: 455,
      height: 465,
      width: 200,
      face: Fascia.perforated,
      pattern: FrontPattern.fine,
      maxTopRadiator: 360,
      maxFrontRadiator: 360,
      bracketFor140: false,
    ),
  };

  // 竖置夹层按两面展开示意，名称无法定位版本的型号只区分造型
  static const _illustrations = {
    'case_nzxt_h1v2': Chassis(
      length: 385,
      height: 314,
      width: 196,
      compact: true,
      bay: PowerBay.compact,
      fans: FanMount.roof,
      fanCount: 1,
      rearFanDiameter: 92,
      face: Fascia.solid,
      pattern: FrontPattern.smoked,
      maxTopRadiator: 0,
      maxSideRadiator: 140,
    ),
    'case_sama_jianmo3': Chassis(
      length: 414,
      height: 457,
      width: 210,
      headroom: 16,
      face: Fascia.solid,
      pattern: FrontPattern.brushed,
    ),
    'case_sama_fengying': Chassis(
      length: 429,
      height: 470,
      width: 213,
      face: Fascia.perforated,
      pattern: FrontPattern.slats,
    ),
    'case_salvage_openframe': Chassis(
      length: 417,
      height: 434,
      width: 211,
      fans: FanMount.none,
      face: Fascia.open,
      fanCount: 0,
      rearFanDiameter: 0,
      headroom: 35,
    ),
    'case_salvage_matx': Chassis(
      length: 396,
      height: 419,
      width: 184,
      compact: true,
      fanCount: 1,
      headroom: 30,
      face: Fascia.solid,
      pattern: FrontPattern.bays,
      rearFanDiameter: 92,
    ),
  };

  static Chassis resolve(String? id, String name, String? type) {
    final known = _reference[id] ?? _illustrations[id];
    if (known != null) return known;
    if (RegExp(
      r'开放式|裸机架|OPEN[ -]?FRAME',
      caseSensitive: false,
    ).hasMatch(name)) {
      return _illustrations['case_salvage_openframe']!;
    }
    final family = type ?? name;
    final mesh = RegExp(
      r'MESH|AIRFLOW|FLOW|网孔',
      caseSensitive: false,
    ).hasMatch(name);
    if (RegExp(r'M-?ATX|小型|紧凑', caseSensitive: false).hasMatch(family)) {
      return Chassis(
        length: 404,
        height: 418,
        width: 203,
        compact: true,
        headroom: 31,
        face: mesh ? Fascia.perforated : Fascia.framed,
        pattern: mesh ? FrontPattern.mesh : FrontPattern.plain,
      );
    }
    if (RegExp(r'ITX|迷你', caseSensitive: false).hasMatch(family)) {
      return const Chassis(
        length: 380,
        height: 314,
        width: 193,
        compact: true,
        bay: PowerBay.compact,
        fans: FanMount.roof,
        face: Fascia.perforated,
        fanCount: 2,
        maxTopRadiator: 0,
        maxSideRadiator: 240,
      );
    }
    return Chassis(
      length: 441,
      height: 467,
      width: 214,
      face: mesh ? Fascia.perforated : Fascia.framed,
      pattern: mesh ? FrontPattern.mesh : FrontPattern.plain,
    );
  }
}
