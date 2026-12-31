import 'dart:math' as math;
import 'dart:ui';

import 'assembly_model.dart';
import 'chassis.dart';
import 'hardware_options.dart';
import 'part_design.dart';
import 'projection.dart';

part 'chassis_geometry.dart';
part 'cooling_geometry.dart';
part 'graphics_geometry.dart';
part 'platform_geometry.dart';
part 'storage_geometry.dart';

enum Face { side, back, front, rear, top, bottom }

enum Finish {
  frame,
  panel,
  intake,
  fanBank,
  exhaust,
  mesh,
  solidPanel,
  chassisTrim,
  beam,
  roof,
  rail,
  motherboard,
  boardBack,
  boardArmor,
  socket,
  chip,
  am5Chip,
  chipEdge,
  capNut,
  contacts,
  metal,
  dimm,
  memory,
  light,
  m2,
  disk,
  hardDrive,
  solidState,
  sataPins,
  riser,
  power,
  grille,
  graphics,
  graphicsTop,
  graphicsFans,
  fins,
  fan,
  pump,
  plug,
  powerSocket,
  ioHousing,
  port,
  radiator,
  radiatorSide,
  towerCap,
  nameplate,
}

class Solid {
  const Solid(
    this.key,
    this.center,
    this.size,
    this.material,
    this.faces, {
    this.inscription = '',
    this.axis,
  });

  final String key;
  final Vec3 center;
  final Vec3 size;
  final Finish material;
  final Map<Face, Finish> faces;
  final String inscription;
  final RoundAxis? axis;
}

/// 绘制与触控共用相同的扇面坐标
({Offset center, double radius}) fanPosition(
  Finish finish,
  double w,
  double h,
  int count,
  int index, {
  double? diameter,
}) {
  final vertical = finish == Finish.intake;
  final rear = finish == Finish.exhaust;
  final available = vertical
      ? math.min((h - 29) / count / 2, w / 2 - 8)
      : rear
      ? math.min(w * 0.32, 70.0)
      : math.min((w - 6) / count / 2, (h - 6) / 2);
  final r = math.min(available, (diameter ?? double.infinity) / 2);
  final x = rear
      ? w * 0.63
      : vertical
      ? w / 2
      : (index + 0.5) * w / count;
  final y = rear
      ? 84.0
      : vertical
      ? h / 2 + (index - (count - 1) / 2) * (2 * r + 3)
      : h / 2;
  return (center: Offset(x, y), radius: r);
}

class PlacedSolid {
  PlacedSolid(this.solid, Vec3 shift)
    : box = Bounds3(solid.center + shift, solid.size, axis: solid.axis);

  final Solid solid;
  final Bounds3 box;

  String get key => solid.key;
}

class AssemblyGeometry {
  AssemblyGeometry(
    this.model, {
    this.verticalGpu = false,
    this.frameFans = 0,
    this.ramDesign = RamDesign.auto,
    this.coolerDesign = CoolerDesign.auto,
    this.nameplate = '',
    GpuDesign gpuDesign = GpuDesign.auto,
    BoardDesign boardDesign = BoardDesign.auto,
  }) : followGpu = gpuDesign == GpuDesign.auto,
       gpuDesign = model.graphicsAppearance(gpuDesign),
       boardDesign = boardDesign.resolve(model.plan['motherboard']?.model) {
    _buildChassis();
    _platform();
    _buildCooler();
    _buildPower();
    _graphics();
    _buildDrives();
  }

  final AssemblyModel model;
  final bool verticalGpu;
  final int frameFans;
  final RamDesign ramDesign;
  final CoolerDesign coolerDesign;
  final String nameplate;
  final GpuDesign gpuDesign;
  final bool followGpu;
  final BoardDesign boardDesign;
  final hoses = <List<Vec3>>[];
  final driveConnectors = <String, Vec3>{};
  final driveCables =
      <String, ({List<List<Vec3>> power, List<List<Vec3>> data})>{};
  Bounds3? _bracketDrive;
  final driveWarnings = <String, String>{};
  final drivePositions = <String, String>{};
  final solids = <Solid>[];
  late final offsets = <String, Vec3>{
    // 主板背面在 -87，机箱的侧面位置随型号变化
    'case': Vec3(272, -10, -chassis.side - 110),
    'motherboard': const Vec3(-102, 18, 16),
    'cpu': const Vec3(-206, 48, 138),
    'ram': const Vec3(89, 143, 144),
    'cooler': const Vec3(-66, 166, 274),
    'gpu': const Vec3(24, -93, 238),
    'psu': const Vec3(-38, -180, 145),
  };

  Chassis get chassis => model.chassis;
  bool get mini => model.boardType?.toUpperCase().contains('ITX') == true;
  bool get wideSocket => model.memorySlots == 8;
  double get socketX => mini
      ? -121
      : wideSocket
      ? -76
      : -98;
  double get socketY => mini ? 112 : 105;
  double get cardY => mini ? 5.0 : math.max(-23.0, lowerBoundary + 46);
  double get pcieY => cardY + 16;
  double get cpuFaceZ => -69.5;
  bool get amdSocket => model.cpuSocket?.toUpperCase().contains('AM5') == true;
  double get roof => chassis.roof;
  double get front => chassis.front;
  double get boardPlugX => mini ? -32 : 40;
  Vec3 get cpuPowerPort => Vec3(
    wideSocket
        ? -154
        : mini
        ? -157
        : -144,
    178,
    -67,
  );
  double get memoryX => mini ? -60 : -10;
  double get slotPitch => 11;
  double dimmX(int i) => wideSocket && i >= 4
      ? -139 - (i - 4) * slotPitch
      : memoryX + i * slotPitch;
  double get lowerBoundary => chassis.lowerBay
      ? chassis.deckTop
      : chassis.floor + (chassis.fans == FanMount.floor ? 21 : 0);
  // 电源移出时，托盘开口和硬盘架仍固定在机箱原有的支架上
  Bounds3 get powerBounds => model.powerStaged
      ? Bounds3(
          Vec3(chassis.rear - 67, chassis.centerY, chassis.centerZ),
          const Vec3(86, 168, 150),
        )
      : _powerBox;
  double get boardWidth => mini
      ? 170
      : model.boardType == 'E-ATX'
      ? 280
      : 244;
  double get boardHeight => mini
      ? 170
      : model.boardType == 'ATX' || model.boardType == 'E-ATX'
      ? 305
      : 244;
  late final String? _boardClearanceWarning = _boardClearance();
  bool get boardStaged => _boardClearanceWarning != null;

  String? _boardClearance() {
    if (model.plan['motherboard'] == null || model.plan['case'] == null) {
      return null;
    }
    final warning = model.part('case').warning;
    if (warning != null) return warning;
    final bottom = chassis.lowerBay && !chassis.open
        ? chassis.deckTop
        : chassis.floor;
    if (184 - boardHeight < bottom || -194 + boardWidth > front - 7) {
      return '主板超出机箱示意空间，请核对板型和机箱尺寸';
    }
    return null;
  }

  // 侧面风扇架、前置电源支架可能挡住出板路径，先让托架避开板边
  late final double _exitLift = _openingOffset();
  double _openingOffset() {
    if (boardStaged || model.plan['motherboard'] == null) return 0;
    var lift = 0.0;
    for (final s in solids) {
      if (s.key != 'case' ||
          s.material != Finish.rail && s.material != Finish.grille) {
        continue;
      }
      final box = Bounds3(s.center, s.size);
      if (box.low.z < -81 ||
          box.low.x >= -194 + boardWidth ||
          box.high.x <= -194) {
        continue;
      }
      if (box.low.y >= 184 - boardHeight / 2) {
        lift = math.min(lift, box.low.y - 184 - 2);
      } else if (box.high.y <= 184 - boardHeight / 2) {
        lift = math.max(lift, box.high.y - (184 - boardHeight) + 2);
      }
    }
    return lift;
  }

  bool get caseHasFans => !chassis.open || frameFans > 0;
  late final radiatorMount = _radiatorPlacement();

  RadiatorMount _radiatorPlacement() {
    final mount = chassis.radiatorMount(
      model.radiatorSize,
      vertical: verticalGpu && model.plan['gpu'] != null,
    );
    if (mount != RadiatorMount.top) return mount;
    final diameter = model.radiatorSize % 140 == 0 ? 140 : 120;
    final thin =
        chassis.headroom < 38 || diameter > 120 && chassis.headroom < 47;
    final lowest = roof - 27 - (thin ? 15 : 24);
    final z = chassis.side - diameter - 3;
    final end = chassis.rear + 25 + model.radiatorSize;
    final collision = solids.any((item) {
      if (item.key != 'ram' && item.key != 'motherboard') return false;
      final box = Bounds3(item.center, item.size);
      return box.high.y > lowest && box.high.z > z && box.low.x < end;
    });
    if (!collision) return mount;
    return chassis.maxFrontRadiator >= model.radiatorSize
        ? RadiatorMount.front
        : RadiatorMount.outside;
  }

  bool get bottomRadiator =>
      model.liquid && radiatorMount == RadiatorMount.bottom;
  double? fanDiameter(Finish finish) => switch (finish) {
    Finish.intake || Finish.fanBank => chassis.fanDiameter,
    Finish.exhaust => chassis.rearFanDiameter,
    _ => null,
  };
  String? graphicsWarning;
  late final String? coolerWarning = model.liquid
      ? model.radiatorWarning(radiatorMount)
      : !chassis.open &&
            model.plan['case'] != null &&
            solids.any(
              (s) =>
                  s.key == 'cooler' && s.center.z + s.size.z / 2 > chassis.side,
            )
      ? '风冷示意超出侧板，可换矮塔或下压式散热'
      : null;
  String? warningFor(AssemblyPart part) {
    if (part.key == 'case' && boardStaged) return _boardClearanceWarning;
    if (part.key == 'gpu' && graphicsWarning != null) return graphicsWarning;
    if (part.key == 'cooler' && coolerWarning != null) return coolerWarning;
    return part.warning ?? driveWarnings[part.key];
  }

  String? get firstWarning =>
      _boardClearanceWarning ??
      graphicsWarning ??
      coolerWarning ??
      model.warnings.firstOrNull ??
      driveWarnings.values.firstOrNull;
  String positionFor(AssemblyPart part) {
    if (boardStaged && part.key == 'motherboard') return '主板和随板部件移至机箱外展示';
    if (part.key == 'cooler' && model.liquid) {
      return model.radiatorPosition(radiatorMount);
    }
    if (part.key == 'gpu') {
      final card = model.retail;
      if (card != null && followGpu) {
        return '${verticalGpu ? '竖装，' : ''}${card.sizeLabel}，${card.supply}';
      }
      if (verticalGpu) return '显卡竖装示意，需核对机箱空间、支架和 PCIe 延长线';
      if (card != null) return '当前按手选造型显示，选择「跟随型号」可还原板卡尺寸';
    }
    return drivePositions[part.key] ?? part.position;
  }

  void _box(
    String key,
    double x,
    double y,
    double z,
    double w,
    double h,
    double depth,
    Finish base, {
    Map<Face, Finish> sides = const {},
    String text = '',
    RoundAxis? axis,
  }) {
    assert(
      axis == null ||
          (axis == RoundAxis.x && h == depth) ||
          (axis == RoundAxis.y && w == depth) ||
          (axis == RoundAxis.z && w == h),
    );
    solids.add(
      Solid(
        key,
        Vec3(x, y, z),
        Vec3(w, h, depth),
        base,
        sides,
        inscription: text,
        axis: axis,
      ),
    );
  }

  final gpuConnectors = <Solid>[];
  Solid? get gpuConnector => gpuConnectors.firstOrNull;
  double get cardLength => followGpu && model.retail != null
      ? model.retail!.length
      : gpuDesign.length;
  Vec3? riserSocket;
  bool get gpuOutside => graphicsWarning != null || boardStaged;

  bool _onBoard(String key) =>
      key != 'case' &&
      key != 'psu' &&
      (!key.startsWith('storage:') || model.part(key).drive == DriveMount.m2);

  Vec3 guideOrigin(String key, double spread, Set<String> visible) {
    if (key != 'motherboard' &&
        visible.contains('motherboard') &&
        _onBoard(key)) {
      return shiftFor('motherboard', spread);
    }
    return model.plan['case'] == null ? Vec3.zero : shiftFor('case', spread);
  }

  // 沿打开的侧板退让，等背板与边框完全分离后再横向展开
  // 只依赖分解进度，来回拖动时绘制、拾取和辅助线使用同一轨迹
  Vec3 shiftFor(String key, double spread) {
    final end = offsets[key] ?? Vec3.zero;
    final t = spread.clamp(0.0, 1.0);
    final shell = key == 'case' || key == 'motherboard' || key == 'psu';
    final rearStick = end.z < 0 && key.startsWith('storage:') && _onBoard(key);
    final slide = _smoothStep(t, shell || rearStick ? 0.43 : 0.18);
    final lift = key == 'case' ? _exitLift : 0.0;
    final delay = lift == 0 ? 0.0 : 0.10;
    final clearance = lift * _smoothStep(t / 0.1, 0) * (1 - slide);
    final remaining = ((0.55 - t) / (0.55 - delay)).clamp(0.0, 1.0);
    // 背面 M.2 随主板一起退出，错开机箱后才能向背面拆下
    final depth = rearStick ? _smoothStep(t, 0.77) : 1 - remaining * remaining;
    // 下置电源的尾部贴着安装面，先向前让开侧框边唇
    final lip = key == 'psu' && chassis.lowerBay && !chassis.open
        ? 6 * _smoothStep(t / .02, 0) * (1 - slide)
        : 0.0;
    final offset = Vec3(
      end.x * slide + lip,
      end.y * slide - clearance,
      end.z * depth,
    );
    if (!boardStaged || !_onBoard(key)) return offset;
    return offset + Vec3(-130, 0, _stagedDepth);
  }

  // 放在机箱外的主板与整组板载配件，也要避开电源的退出路径
  late final double _stagedDepth = model.plan['psu'] == null
      ? chassis.side + 118
      : math.max(
          chassis.side + 118,
          powerBounds.high.z + math.max(0.0, offsets['psu']!.z) + 105,
        );

  static double _smoothStep(double t, double start) {
    final p = ((t - start) / (1 - start)).clamp(0.0, 1.0);
    return p * p * (3 - 2 * p);
  }

  List<PlacedSolid> place(double spread, Set<String> visible) {
    final shifts = {
      for (final key in keys)
        if (visible.contains(key)) key: shiftFor(key, spread),
    };
    return [
      for (final solid in solids)
        if (shifts[solid.key] case final shift?) PlacedSolid(solid, shift),
    ];
  }

  late final keys = solids.map((s) => s.key).toSet();

  /// 以整套方案的八角投影取景，隐藏机箱或逐步装入配件时视点保持不变
  AssemblyCamera cameraFor(
    Size size, {
    double yaw = AssemblyCamera.defaultYaw,
    double pitch = AssemblyCamera.defaultPitch,
    double zoom = 1,
    Offset pan = Offset.zero,
    double spread = 0,
    String? isolate,
  }) {
    final base = AssemblyCamera(
      size: size,
      yaw: yaw,
      pitch: pitch,
      spread: spread,
    );
    if (size.isEmpty) return base;
    final boxes = [
      if (model.plan['case'] == null && isolate == null)
        Bounds3(Vec3.zero, const Vec3(420, 430, 198)),
      for (final item in place(spread, isolate == null ? keys : {isolate}))
        item.box,
    ];
    if (boxes.isEmpty) return base;
    final bounds = boxes
        .map(base.projectBox)
        .reduce((a, b) => a.expandToInclude(b));
    final fit =
        math.min(size.width / bounds.width, size.height / bounds.height) * 0.91;
    final k = fit * zoom;
    return AssemblyCamera(
      size: size,
      yaw: yaw,
      pitch: pitch,
      zoom: k,
      spread: spread,
      pan: pan + (size.center(Offset.zero) - bounds.center) * k,
    );
  }

  String? hitTest(
    Offset position,
    AssemblyCamera camera,
    Set<String> visible, {
    int? designFanCount,
  }) {
    final direction = camera.ray(position);
    double nearest = double.infinity;
    PlacedSolid? nearestBody;
    for (final solid in place(camera.spread, visible)) {
      final distance = solid.box.intersect(camera.eye, direction);
      if (distance == null || distance >= nearest) continue;
      nearest = distance;
      nearestBody = solid;
    }
    if (nearestBody == null) return null;
    if (designFanCount != null && nearestBody.key == 'case') {
      final hit = camera.eye + direction * nearest;
      final box = nearestBody.box;
      final a = box.low;
      final b = box.high;
      const eps = 1e-5;
      final (face, point, width, height) = switch (hit) {
        _ when (hit.x - b.x).abs() < eps => (
          Face.front,
          Offset(b.z - hit.z, b.y - hit.y),
          box.size.z,
          box.size.y,
        ),
        _ when (hit.x - a.x).abs() < eps => (
          Face.rear,
          Offset(hit.z - a.z, b.y - hit.y),
          box.size.z,
          box.size.y,
        ),
        _ when (hit.z - b.z).abs() < eps => (
          Face.side,
          Offset(hit.x - a.x, b.y - hit.y),
          box.size.x,
          box.size.y,
        ),
        _ when (hit.y - b.y).abs() < eps => (
          Face.top,
          Offset(hit.x - a.x, hit.z - a.z),
          box.size.x,
          box.size.z,
        ),
        _ when (hit.y - a.y).abs() < eps => (
          Face.bottom,
          Offset(hit.x - a.x, b.z - hit.z),
          box.size.x,
          box.size.z,
        ),
        _ => (
          Face.back,
          Offset(b.x - hit.x, b.y - hit.y),
          box.size.x,
          box.size.y,
        ),
      };
      final finish = nearestBody.solid.faces[face];
      if (finish == Finish.intake ||
          finish == Finish.exhaust ||
          finish == Finish.fanBank) {
        final local = finish == Finish.exhaust && face == Face.front
            ? Offset(width - point.dx, point.dy)
            : point;
        final count = finish == Finish.exhaust ? 1 : designFanCount;
        for (var i = 0; i < count; i++) {
          final fan = fanPosition(
            finish!,
            width,
            height,
            count,
            i,
            diameter: fanDiameter(finish),
          );
          if ((fan.center - local).distance <= fan.radius) return 'fans';
        }
      }
    }
    return nearestBody.key;
  }
}
