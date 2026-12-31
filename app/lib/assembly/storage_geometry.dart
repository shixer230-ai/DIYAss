part of 'geometry.dart';

typedef _DriveSite = ({Bounds3 box, Face label, String location});

/// 孔位、插头、转弯和渲染共用的机箱坐标，单位为毫米
extension CableGeometry on AssemblyGeometry {
  bool get powerFacesDown =>
      chassis.bay == PowerBay.front || chassis.bay == PowerBay.compact;

  Vec3 get powerCableOrigin {
    final b = powerBounds;
    return powerFacesDown
        ? Vec3(b.center.x, b.low.y, b.center.z)
        : Vec3(b.high.x, b.center.y, b.center.z);
  }

  Vec3 get powerCableExit =>
      powerFacesDown ? const Vec3(0, -51, 0) : const Vec3(48, 0, 0);

  bool get _needsBoardPower =>
      !boardStaged &&
      !model.powerStaged &&
      model.plan['psu'] != null &&
      model.plan['motherboard'] != null;

  // 先从硬盘与主板右边缘之间走线，D40 等窄布局可把弧顶压至硬盘背后
  // 同时缺少左右间距和背部净空时，支架不能用来挂这块盘
  ({double x, double reach})? _boardLead(Bounds3? disk) {
    final c = chassis;
    var x = c.bay == PowerBay.rear
        ? 46.0
        : c.lowerBay
        ? math.min(c.columnX - 26, boardPlugX + 59)
        : math.min(_powerBox.low.x - 16, boardPlugX + 47);
    var maxReach = 68.0;
    // 前吊支架旁的 24 针插口与板右缘相距 10 mm，弯线要给最粗的线留 2.5 mm 半径
    final edge = boardPlugX + 14;
    if (c.bay == PowerBay.front) x = math.max(x, edge);
    if (disk != null) {
      final pass = disk.low.x - 5;
      x = math.max(x, edge);
      if (pass >= edge) {
        x = math.min(x, pass);
      } else {
        maxReach = disk.low.z + 67 - 4;
        if (maxReach < 4) return null;
      }
    }
    return (x: x, reach: math.min(maxReach, (x - boardPlugX).abs() + 9));
  }

  ({double x, double reach}) get _boardRoute =>
      _boardLead(_needsBoardPower ? _bracketDrive : null)!;

  double get boardCablePassX => _boardRoute.x;

  List<Vec3> boardCableTurn(double offset) {
    final route = _boardRoute;
    final board = Vec3(boardPlugX, 100 + offset, -67);
    final mid = Vec3(route.x, board.y, -92);
    return [
      board,
      board + Vec3.front * route.reach,
      mid + Vec3.front * (route.reach + 25),
      mid,
    ];
  }

  void _routeDriveCables(String key, Bounds3 disk, Face label) {
    final i = driveConnectors.length - 1;
    final socket = driveConnectors[key]!;
    final side = label == Face.rear;
    final power = <List<Vec3>>[];
    final data = <List<Vec3>>[];
    driveCables[key] = (power: power, data: data);
    if (boardStaged) return;

    // 侧口到侧板仅 8 mm，先垂直出线，再分向盘底两侧，最后向内转弯
    Vec3 below(List<List<Vec3>> path, Vec3 from, double dx, double y) {
      final corner = Vec3(from.x + dx, y, from.z + 4.5);
      path.add([
        from,
        from + Vec3.front * 5,
        Vec3(corner.x, from.y - 3, corner.z),
        corner,
      ]);
      return corner;
    }

    if (!model.powerStaged && model.plan['psu'] != null) {
      final plug =
          powerCableOrigin +
          (powerFacesDown ? Vec3(-7 + 5.0 * i, 0, -9) : Vec3(0, 24, 5.0 * i));
      if (side) {
        final low = below(
          power,
          socket,
          4,
          math.min(disk.low.y - 6, plug.y - 4),
        );
        power.add([low, low - Vec3.up * 3, plug - Vec3.up * 6, plug]);
      } else {
        power.add([
          socket,
          socket - Vec3.right * 29,
          plug + powerCableExit,
          plug,
        ]);
      }
    }
    if (model.plan['motherboard'] == null || i >= 4) return;
    // 数据口与供电口沿同一条边排列，支架旋转时一起转向
    final pins = socket + (label == Face.top ? Vec3.front : -Vec3.up) * 23.4;
    final board = Vec3(
      mini
          ? -29
          : model.boardType == 'E-ATX'
          ? 81
          : 45,
      mini ? 65 - i * 10.0 : 30.5 - i * 11.0,
      -81,
    );
    if (side) {
      final low = below(data, pins, -4, disk.low.y - 6);
      // 先绕到主板边缘，再落到数据口，避免 ITX 较高的插口将线拉回盘内
      final end = Vec3(board.x, low.y - 3, board.z + 6);
      data.add([low, low - Vec3.up * 4, end + Vec3.front * 26, end]);
      data.add([end, end - Vec3.front * 2, board + Vec3.front * 4, board]);
    } else {
      data.add([
        pins,
        pins - Vec3.right * 29,
        board + const Vec3(24, 0, 29),
        board,
      ]);
    }
  }
}

extension _StorageGeometry on AssemblyGeometry {
  void _buildDrives() {
    var sticks = 0;
    var bays = 0;
    var looseSticks = 0;
    var looseBays = 0;
    for (final part in model.installed.where((p) => p.drive != null)) {
      if (part.drive == DriveMount.m2) {
        if (!_stick(part, sticks++, looseSticks)) looseSticks++;
      } else {
        if (!_sata(part, bays++, looseBays)) looseBays++;
      }
    }
  }

  // 允许紧贴安装面，不能穿过托盘或已装配件
  bool _fitsDrive(Bounds3 box, {bool onBoard = false}) {
    final c = chassis;
    if (!(onBoard && boardStaged) &&
        model.plan['case'] != null &&
        (box.low.x < c.rear ||
            box.high.x > c.front ||
            box.low.y < c.floor ||
            box.high.y > c.roof ||
            box.low.z < c.back ||
            box.high.z > c.side)) {
      return false;
    }
    for (final solid in solids) {
      // 不兼容的主板及其配件已整体移出机箱，不能再遮挡机箱内的盘位
      if (boardStaged && _onBoard(solid.key) != onBoard) continue;
      final other = Bounds3(solid.center, solid.size);
      if (box.low.x < other.high.x - .001 &&
          box.high.x > other.low.x + .001 &&
          box.low.y < other.high.y - .001 &&
          box.high.y > other.low.y + .001 &&
          box.low.z < other.high.z - .001 &&
          box.high.z > other.low.z + .001) {
        return false;
      }
    }
    return true;
  }

  String _driveBadge(AssemblyPart part, String type) {
    final badge = [type, if (part.capacity.isNotEmpty) part.capacity].join(' ');
    final id = part.component!.model
        .replaceAll(
          RegExp(
            r'(?<!\d)\d+(?:\.\d+)?\s*(?:GB|TB)|\b(?:SATA|HDD|SSD|NVME|M\.2)\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll('|', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return id.isEmpty ? badge : '$badge|$id';
  }

  bool _stick(AssemblyPart part, int index, int loose) {
    final long = model.boardType == 'ATX' || model.boardType == 'E-ATX';
    final rows = mini
        ? 1
        : long
        ? 4
        : 2;
    // 以插口端为锚，2230 / 2242 / 2260 / 2280 / 22110 只移动螺丝端
    final length = part.m2Length.toDouble();
    final x = (mini ? -71.0 : -42.0) - length / 2;
    final key = part.key;
    final text = _driveBadge(part, 'M.2');
    if (part.warning == null) {
      // 短盘优先用正面空槽，ITX 长盘移至背面不占正面位置
      for (final rear in [false, true]) {
        if (!rear && mini && length > 90) continue;
        final z = rear ? -89.5 : -78.5;
        for (var row = 0; row < rows; row++) {
          final y = row == 0
              ? (mini ? 51.0 : math.max(23.0, pcieY + 16))
              : -42.0 - 24 * (row - 1);
          final box = Bounds3(Vec3(x, y, z), Vec3(length, 22, 5));
          if (!_fitsDrive(box, onBoard: true)) continue;
          _box(
            key,
            x,
            y,
            z,
            length,
            22,
            5,
            Finish.frame,
            sides: {rear ? Face.back : Face.side: Finish.m2},
            text: text,
          );
          if (rear) drivePositions[key] = '主板背面的 M.2 插槽，隐藏机箱后从背面查看';
          offsets[key] = rear
              ? Vec3(
                  -108 - 14.0 * index,
                  48 - 18.0 * index,
                  -222 - 16.0 * index,
                )
              : Vec3(178 + 9.0 * index, 21 - 16.0 * index, 136 + 14.0 * index);
          return true;
        }
      }
      driveWarnings[key] = '没有能放下这块硬盘的空闲 M.2 插槽，请核对主板扩展方式';
    }

    final c = chassis;
    drivePositions[key] = '机箱下方单独展示，未接入主板';
    _box(
      key,
      x,
      c.floor - c.rail - c.foot - 20 - 29 * loose,
      c.centerZ,
      length,
      22,
      5,
      Finish.frame,
      sides: const {Face.side: Finish.m2},
      text: text,
    );
    offsets[key] = const Vec3(0, -46, 86);
    return false;
  }

  Iterable<_DriveSite> _baySites(
    double length,
    double depth,
    double thickness,
    bool big,
  ) sync* {
    final c = chassis;
    final flat = Vec3(length, thickness, depth);
    final upright = Vec3(length, depth, thickness);
    switch (c.bay) {
      case PowerBay.lower:
        final end =
            c.front -
            (model.liquid && radiatorMount == RadiatorMount.front ? 44 : 34);
        for (var i = 0; i < 3; i++) {
          final y = c.floor + 4 + thickness / 2 + 30 * i;
          yield (
            box: Bounds3(Vec3(end - length / 2, y, c.centerZ), flat),
            label: Face.top,
            location: '机箱下部硬盘架，预留数据线和供电线的位置',
          );
        }
      case PowerBay.rear:
        // 双舱托盘外侧只有一层安装面，避开背部电源
        for (var row = 0; row < 2; row++) {
          final y = c.roof - 12 - depth / 2 - 110 * row;
          for (var col = 0; col < (big ? 1 : 2); col++) {
            final x = -170 + length / 2 + 118 * col;
            if (x + length / 2 > c.front - 150) continue;
            yield (
              box: Bounds3(Vec3(x, y, -100 - thickness / 2), upright),
              label: Face.back,
              location: '主板托盘背面的硬盘位，转到背线侧查看',
            );
          }
        }
      case PowerBay.front:
        if (!big) {
          for (var i = 0; i < 2; i++) {
            final x = c.front - 10 - length / 2;
            final y = 158 - depth / 2 - 74 * i;
            yield (
              box: Bounds3(Vec3(x, y, -92 + thickness / 2), upright),
              label: Face.side,
              location: '前置电源与主板托盘之间的硬盘位',
            );
          }
        } else {
          yield _bracketSite(length, depth, thickness);
        }
      case PowerBay.compact:
        if (big && (c.handle || c.pattern == FrontPattern.smoked)) return;
        if (c.fans != FanMount.floor && !bottomRadiator) {
          for (var i = 0; i < (big ? 1 : 2); i++) {
            final x = c.front - 12 - length / 2 - (length + 6) * i;
            final y = c.floor + thickness / 2;
            yield (
              box: Bounds3(Vec3(x, y, c.centerZ), flat),
              label: Face.top,
              location: '机箱底板上的硬盘位，位于显卡下方',
            );
          }
        }
        if (!c.handle && c.pattern != FrontPattern.smoked) {
          yield _bracketSite(length, depth, thickness);
        }
    }
  }

  _DriveSite _bracketSite(double length, double depth, double thickness) {
    final body = _powerBox;
    final x = body.low.x - 2 - thickness / 2;
    final z = chassis.side - 8 - length / 2;
    return (
      box: Bounds3(Vec3(x, body.center.y, z), Vec3(thickness, depth, length)),
      label: Face.rear,
      location: '前置电源支架内侧的硬盘位',
    );
  }

  bool _sata(AssemblyPart part, int index, int loose) {
    final c = chassis;
    final unknown = part.drive == DriveMount.unknown;
    final big = part.magnetic;
    final depth = big
        ? 101.6
        : unknown
        ? 96.0
        : 69.85;
    final length = big
        ? 147.0
        : unknown
        ? 122.0
        : 100.0;
    final thickness = big
        ? 26.0
        : unknown
        ? 18.0
        : 9.0;
    final badge = unknown ? 'DRIVE' : _driveBadge(part, big ? 'HDD' : 'SSD');
    final finish = unknown
        ? Finish.grille
        : big
        ? Finish.hardDrive
        : Finish.solidState;
    final key = part.key;
    for (final site in _baySites(length, depth, thickness, big)) {
      final b = site.box;
      if (!_fitsDrive(b)) continue;
      final label = site.label;
      final vertical = label == Face.rear;
      final mid = b.center;
      if (model.plan['case'] != null) {
        if (c.lowerBay) _driveShelf(b);
        if (vertical) {
          if (_needsBoardPower && _boardLead(b) == null) continue;
          if (!_mountBracket(b)) continue;
          _bracketDrive = b;
        }
      }
      _box(
        key,
        mid.x,
        mid.y,
        mid.z,
        b.size.x,
        b.size.y,
        b.size.z,
        Finish.frame,
        text: badge,
        sides: {
          label: finish,
          if (label == Face.top || label == Face.back) Face.side: Finish.disk,
          if (!unknown) vertical ? Face.side : Face.rear: Finish.sataPins,
        },
      );
      if (!unknown) {
        // 与端面绘制的 15 针供电口中心一致，竖装时端面顺时针旋转
        final pin = depth * .2 + 15 * 1.4 / 2;
        driveConnectors[key] = vertical
            ? Vec3(mid.x, b.high.y - pin, b.high.z)
            : label == Face.top
            ? Vec3(b.low.x, mid.y, b.low.z + pin)
            : Vec3(b.low.x, b.high.y - pin, mid.z);
        _routeDriveCables(key, b, label);
      }
      if (!unknown || !c.lowerBay) drivePositions[key] = site.location;
      offsets[key] = switch (label) {
        Face.back => Vec3(-36.0, 80.0 - 30 * index, -261.0 - 14 * index),
        Face.rear => const Vec3(12, 40, 225),
        _ => Vec3(143, -45.0 + index * 21, 168 + index * 28.0),
      };
      return true;
    }

    final type = unknown
        ? ''
        : big
        ? ' 3.5 英寸'
        : ' 2.5 英寸';
    driveWarnings[key] = '当前机箱布局没有可用的$type硬盘位';
    drivePositions[key] = '机箱前方单独展示，暂未接线';
    _box(
      key,
      c.front + 28 + length / 2,
      c.roof - 14 - depth / 2 - 112 * loose,
      c.centerZ,
      length,
      depth,
      thickness,
      Finish.frame,
      text: badge,
      sides: {Face.side: finish, if (!unknown) Face.rear: Finish.sataPins},
    );
    offsets[key] = const Vec3(137, 0, 65);
    return false;
  }

  bool _mountBracket(Bounds3 disk) {
    final psu = _powerBox;
    final high = psu.high.y + 4;
    final low = disk.low.y + 3;
    final depth =
        math.min(psu.high.z, disk.high.z) - math.max(psu.low.z, disk.low.z) - 6;
    final z = math.min(psu.high.z, disk.high.z) - 3 - depth / 2;
    if (depth <= 0) return false;
    final center = Vec3(disk.high.x + 1, (high + low) / 2, z);
    if (!_fitsDrive(Bounds3(center, Vec3(2, high - low, depth)))) return false;
    _box(
      'case',
      center.x,
      center.y,
      center.z,
      2,
      high - low,
      depth,
      Finish.metal,
      sides: const {Face.rear: Finish.grille},
    );
    return true;
  }

  void _driveShelf(Bounds3 disk) {
    final z = disk.center.z;
    final end = disk.high.x;
    // 开放机架的托板伸到前横梁，其余托板直接固定在底板上
    final extension = chassis.open ? 20.0 : 0.0;
    final y = disk.low.y - 4;
    _box(
      'case',
      end - 74 + extension / 2,
      y + 2,
      z,
      148 + extension,
      4,
      109,
      Finish.grille,
      sides: const {Face.side: Finish.metal},
    );
    if (y <= chassis.floor + .01) return;
    for (final x in [end - 17, end - 120]) {
      for (final edge in [z - 53, z + 53]) {
        _box('case', x, y - 13, edge, 13, 26, 3, Finish.metal);
      }
    }
  }
}
