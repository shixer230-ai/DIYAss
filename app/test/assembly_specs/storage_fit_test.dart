import 'dart:math' as math;
import 'dart:ui' show Size;

import 'package:diy_helper/assembly/assembly_catalog.dart' show assemblyCatalog;
import 'package:diy_helper/assembly/assembly_model.dart';
import 'package:diy_helper/assembly/chassis.dart';
import 'package:diy_helper/assembly/geometry.dart';
import 'package:diy_helper/assembly/projection.dart';
import 'package:diy_helper/data/default_plans.dart';
import 'package:diy_helper/models/build_plan.dart';
import 'package:flutter_test/flutter_test.dart';

PlanComponent _pick(String id) {
  final entry = assemblyCatalog.singleWhere((e) => e.id == id);
  return PlanComponent(
    category: entry.category,
    brand: entry.brand,
    model: entry.model,
    price: 0,
    platform: '',
  );
}

PlanComponent _drive(String model) => PlanComponent(
  category: '硬盘',
  brand: 'DIY',
  model: model,
  price: 0,
  platform: '',
);

final _hdd = _pick('hdd_seagate_barracuda_4tb');
final _ssd = _drive('SATA 2.5寸 SSD 1TB');
final _long = _drive('NVMe M.2 22110 2TB');
final _short = _drive('NVMe M.2 2280 1TB');

AssemblyGeometry _build(
  String id,
  List<PlanComponent> drives, {
  bool vertical = false,
  bool liquid = false,
  bool matx = false,
  bool? sfx,
}) {
  final c = Chassis.resolve(id, '', null);
  final board = c.bay == PowerBay.compact
      ? 'preview_mb_b760i_edge'
      : c.compact
      ? 'mb_b760m_mortar'
      : 'mb_z790_a';
  final p = BuildPlan.fromJson(kDefaultPlans.first.toJson())
    ..set('case', _pick(id))
    ..set('motherboard', _pick(matx ? 'mb_b760m_mortar' : board));
  if (sfx ?? c.bay == PowerBay.compact) {
    p.set('psu', _pick('preview_psu_sf750'));
  }
  if (liquid) {
    p.set(
      'cooler',
      PlanComponent(
        category: '散热',
        brand: 'DIY',
        model: '240 一体式水冷',
        price: 0,
        platform: '',
      ),
    );
  }
  p.storages
    ..clear()
    ..addAll(drives);
  return AssemblyGeometry(
    AssemblyModel.fromPlan(p, assemblyCatalog),
    verticalGpu: vertical,
    frameFans: 3,
  );
}

PlacedSolid _disk(AssemblyGeometry g, int i) =>
    g.place(0, {'storage:$i'}).single;
String? _warning(AssemblyGeometry g, int i) =>
    g.warningFor(g.model.part('storage:$i'));

void _checkFit(AssemblyGeometry g, String detail) {
  final placed = g.place(0, g.keys);
  final c = g.chassis;
  for (final item in placed.where((p) => p.key.startsWith('storage:'))) {
    final box = item.box;
    final desc = '$detail ${item.key}';
    final part = g.model.part(item.key);
    for (final other in placed) {
      if (other.key == item.key) continue;
      final overlap = [
        for (var i = 0; i < 3; i++)
          math.min(box.high[i], other.box.high[i]) -
              math.max(box.low[i], other.box.low[i]),
      ].reduce(math.min);
      expect(
        overlap,
        lessThanOrEqualTo(.001),
        reason: '$desc / ${other.key} ${other.solid.material}',
      );
    }
    if (g.warningFor(part) == null) {
      expect(box.low.x, greaterThanOrEqualTo(c.rear), reason: desc);
      expect(box.high.x, lessThanOrEqualTo(c.front), reason: desc);
      expect(box.low.y, greaterThanOrEqualTo(c.floor), reason: desc);
      expect(box.high.y, lessThanOrEqualTo(c.roof), reason: desc);
      expect(box.low.z, greaterThanOrEqualTo(c.back), reason: desc);
      expect(box.high.z, lessThanOrEqualTo(c.side), reason: desc);
      if (part.drive == DriveMount.bay) {
        final port = g.driveConnectors[item.key];
        expect(port, isNotNull, reason: desc);
        final pins = item.solid.faces.entries
            .singleWhere((e) => e.value == Finish.sataPins)
            .key;
        if (pins == Face.side) {
          expect(port!.z, box.high.z, reason: desc);
          expect(port.x, box.center.x, reason: desc);
        } else {
          expect(pins, Face.rear, reason: desc);
          expect(port!.x, box.low.x, reason: desc);
        }
        final along = box.size.z > box.size.y && pins == Face.rear
            ? port.z - box.low.z
            : box.high.y - port.y;
        expect(
          along,
          closeTo(part.magnetic ? 30.82 : 24.47, .001),
          reason: desc,
        );
      }
    } else {
      expect(box.low.x > c.front || box.high.y < c.floor, isTrue, reason: desc);
      expect(g.driveConnectors.containsKey(item.key), isFalse, reason: desc);
      expect(g.positionFor(part), contains('单独展示'), reason: desc);
    }
  }
}

Iterable<Vec3> _sampleCable(List<Vec3> curve) sync* {
  for (var i = 0; i <= 80; i++) {
    final t = i / 80, s = 1 - t;
    yield curve[0] * (s * s * s) +
        curve[1] * (3 * s * s * t) +
        curve[2] * (3 * s * t * t) +
        curve[3] * (t * t * t);
  }
}

double _gap(Vec3 point, Bounds3 box) => [
  for (var i = 0; i < 3; i++)
    math.max(box.low[i] - point[i], point[i] - box.high[i]),
].reduce(math.max);

void main() {
  test('侧向 SATA 插口先离开盘体再折向盘底，两束线均留出侧板余量', () {
    for (final (id, disks, index) in [
      ('case_sama_quzao', [_hdd], 0),
      ('case_sama_quzao', [_ssd], 0),
      ('case_cm_nr200p', [_hdd, _hdd], 1),
      ('case_jonsbo_d31', [_hdd, _ssd, _ssd], 0),
      ('case_jonsbo_d40', [_ssd, _ssd, _hdd], 2),
      ('case_lianli_a3', [_hdd, _ssd, _ssd], 0),
    ]) {
      final g = _build(id, disks);
      final disk = _disk(g, index);
      final box = disk.box;
      expect(disk.solid.faces[Face.side], Finish.sataPins, reason: id);
      final cables = g.driveCables[disk.key]!;
      final obstacles = g.place(0, {
        'gpu',
        ...g.driveConnectors.keys.where((k) => k != disk.key),
      });
      expect(cables.power.first.first, same(g.driveConnectors[disk.key]));
      expect(cables.power.last.last.y, g.powerBounds.low.y);
      expect(
        cables.data.first.first.y,
        closeTo(cables.power.first.first.y - 23.4, .001),
      );
      expect(cables.data.last.last.z, -81);
      for (final (curves, radius) in [
        (cables.power, 2.0),
        (cables.data, 1.7),
      ]) {
        expect(curves.length, greaterThanOrEqualTo(2));
        expect(curves.first.first.z, box.high.z);
        expect(curves.first.last.y, lessThan(box.low.y - radius));
        for (final (i, curve) in curves.indexed) {
          if (i > 0) expect(curve.first, same(curves[i - 1].last));
          for (final other in obstacles) {
            final clearance = _sampleCable(curve)
                .map((p) => _gap(p, other.box))
                .reduce(math.min);
            expect(
              clearance,
              greaterThanOrEqualTo(radius),
              reason: '$id / ${other.key} / $i',
            );
          }
          for (final p in _sampleCable(curve)) {
            final reason = '$id $index $i (${p.x}, ${p.y}, ${p.z})';
            expect(
              p.z + radius,
              lessThanOrEqualTo(g.chassis.side),
              reason: reason,
            );
            if (i == 0) {
              expect(
                p.z,
                greaterThanOrEqualTo(box.high.z - .001),
                reason: reason,
              );
            } else {
              expect(
                _gap(p, box),
                greaterThanOrEqualTo(radius),
                reason: reason,
              );
            }
          }
        }
      }
    }
  });

  test('同一台趣造换 M-ATX 后给 24 针线留位，电源外置时仍能接数据线', () {
    final g = _build('case_sama_quzao', [_hdd, _ssd], matx: true);
    expect(g.boardStaged, isFalse);
    expect(g.model.powerStaged, isFalse);
    expect(_warning(g, 0), contains('3.5 英寸'));
    expect(g.driveCables.containsKey('storage:0'), isFalse);
    expect(_warning(g, 1), isNull);
    expect(g.driveCables['storage:1']!.power, isNotEmpty);
    _checkFit(g, '趣造 M-ATX');
    final staged = _build('case_sama_quzao', [_hdd], matx: true, sfx: false);
    expect(staged.model.powerStaged, isTrue);
    expect(_warning(staged, 0), isNull);
    final cable = staged.driveCables['storage:0']!;
    expect(cable.power, isEmpty);
    expect(cable.data, isNotEmpty);
    expect(cable.data.last.last.x, 45);
    _checkFit(staged, '趣造 M-ATX 箱外电源');
  });

  test('主板供电线束和过线孔同步避开盘体，包含 6 股圆线和扁线', () {
    for (final (id, drives, matx) in [
      ('case_jonsbo_d31', [_hdd, _ssd, _ssd], false),
      ('case_jonsbo_d40', [_hdd, _ssd, _ssd], false),
      ('case_jonsbo_d40', [_ssd, _ssd], false),
      ('case_lianli_a3', [_hdd, _ssd, _ssd], false),
      ('case_sama_quzao', [_hdd], false),
      ('case_sama_quzao', [_ssd], true),
    ]) {
      final g = _build(id, drives, matx: matx);
      final disks = g.place(0, g.driveConnectors.keys.toSet());
      expect(disks, hasLength(drives.length), reason: id);
      final pcb = g
          .place(0, {'motherboard'})
          .singleWhere((p) => p.solid.faces[Face.side] == Finish.motherboard);
      for (final (spacing, radius) in [(5.0, 2.5), (3.7, 2.25)]) {
        for (var i = 0; i < 6; i++) {
          final curve = g.boardCableTurn((i - 2.5) * spacing);
          expect(curve.last.x, g.boardCablePassX);
          expect(curve.first.x, g.boardPlugX);
          for (final disk in [...disks, pcb]) {
            final closest = _sampleCable(curve)
                .map((p) => _gap(p, disk.box))
                .reduce(math.min);
            expect(
              closest,
              greaterThanOrEqualTo(radius),
              reason: '$id $i ${disk.key}',
            );
          }
        }
      }
    }
  });

  test('ITX 长盘先装背面，短盘仍可用正面，超额盘保持原下标和主板警告', () {
    final disks = [_ssd, _long, _short, _short];
    final g = _build('case_cm_nr200p', disks);
    expect(_disk(g, 1).box.low.z, -92);
    expect(_disk(g, 1).solid.faces[Face.back], Finish.m2);
    expect(_disk(g, 2).box.low.z, -81);
    expect(_disk(g, 2).solid.faces[Face.side], Finish.m2);
    expect(_warning(g, 1), isNull);
    expect(_warning(g, 2), isNull);
    expect(_warning(g, 3), contains('2 个 M.2'));
    expect(g.driveWarnings.containsKey('storage:3'), isFalse);
    expect(g.positionFor(g.model.part('storage:1')), contains('主板背面'));
    for (var i = 0; i < disks.length; i++) {
      final item = _disk(g, i);
      expect(g.model.part(item.key).component, same(disks[i]));
      if (i > 0) expect(item.box.high.x, -71);
      final camera = g.cameraFor(const Size(390, 430), isolate: item.key);
      expect(
        g.hitTest(camera.project(item.box.center), camera, {item.key}),
        item.key,
      );
    }
    _checkFit(g, 'NR200P');
  });

  test('两块 22110 不在 ITX 背面重叠，ATX 四条 M.2 保持插口端坐标', () {
    final itx = _build('case_cm_nr200p', [_long, _long]);
    expect(_warning(itx, 0), isNull);
    expect(_warning(itx, 1), contains('空闲 M.2'));
    _checkFit(itx, 'ITX 双长盘');
    final atx = _build('case_lianli_o11d', [
      _long,
      _short,
      _drive('M.2 2230'),
      _drive('M.2 2242'),
    ]);
    for (var i = 0; i < 4; i++) {
      expect(_warning(atx, i), isNull);
      expect(_disk(atx, i).box.high.x, -42);
      expect(_disk(atx, i).box.size.x, [110, 80, 30, 42][i]);
    }
    _checkFit(atx, 'ATX 4 M.2');
  });

  test('主板未标插槽数量时，背面只铺一层，额外的 M.2 不伸入主板托盘', () {
    final plan = BuildPlan.fromJson(kDefaultPlans.first.toJson())
      ..set('case', _pick('case_lianli_216'))
      ..set('motherboard', _pick('mb_b760m_mortar'));
    plan.storages
      ..clear()
      ..addAll(List.filled(7, _short));
    final catalog = assemblyCatalog.where((s) => s.category != '主板').toList();
    final g = AssemblyGeometry(AssemblyModel.fromPlan(plan, catalog));
    final rear = g
        .place(0, g.keys)
        .where((p) => p.solid.faces[Face.back] == Finish.m2);
    expect(rear, hasLength(2));
    expect(rear.map((p) => p.box.low.z), everyElement(-92));
    expect(rear.map((p) => p.box.center.y).toSet(), hasLength(2));
    expect(g.driveWarnings, hasLength(3));
    _checkFit(g, '无插槽规格');
  });

  test('实际盘位分别贴合下置盘架、双舱托盘、前吊支架，T8 不虚设 3.5 英寸盘位', () {
    final lower = _build('case_lianli_216', [_hdd, _hdd, _ssd, _hdd]);
    expect(
      lower.driveConnectors.keys,
      unorderedEquals(['storage:0', 'storage:1', 'storage:2']),
    );
    expect(_warning(lower, 3), contains('3.5 英寸'));
    _checkFit(lower, '216');
    final dual = _build('case_lianli_o11d', [_hdd, _hdd, _hdd]);
    for (var i = 0; i < 2; i++) {
      expect(_disk(dual, i).box.high.z, -100);
      expect(_warning(dual, i), isNull);
    }
    expect(_warning(dual, 2), isNotNull);
    _checkFit(dual, 'O11');
    for (final id in ['case_jonsbo_d31', 'case_lianli_a3', 'case_jonsbo_d40']) {
      final front = _build(id, [_hdd, _ssd, _ssd, _hdd]);
      expect(
        _disk(front, 0).box.high.x,
        front.powerBounds.low.x - 2,
        reason: id,
      );
      for (var i = 0; i < 3; i++) {
        expect(_warning(front, i), isNull, reason: '$id $i');
      }
      expect(_warning(front, 3), isNotNull);
      _checkFit(front, id);
    }
    final t8 = _build('case_jonsbo_t8plus', [_hdd, _ssd]);
    expect(_warning(t8, 0), contains('3.5 英寸'));
    expect(_warning(t8, 1), isNull);
    _checkFit(t8, 'T8 Plus');
  });

  test('全机箱横竖装混合多盘，已装硬盘不穿模，超限盘单独展示且不接线', () {
    for (final spec in assemblyCatalog.where((e) => e.category == '机箱')) {
      for (final vertical in [false, true]) {
        for (final liquid in [false, true]) {
          final g = _build(
            spec.id,
            [
              _hdd,
              _long,
              _ssd,
              _hdd,
              _short,
              _ssd,
              _short,
              _hdd,
              _short,
              _short,
            ],
            vertical: vertical,
            liquid: liquid,
          );
          expect(
            g.place(0, g.keys).where((s) => s.key.startsWith('storage:')),
            hasLength(10),
          );
          _checkFit(g, '${spec.id} vertical=$vertical liquid=$liquid');
        }
      }
    }
  });

  test('新增硬盘托架连接箱体并避开电源、显卡和其他硬盘', () {
    for (final spec in assemblyCatalog.where((e) => e.category == '机箱')) {
      for (final liquid in [false, true]) {
        final plain = _build(spec.id, [], liquid: liquid);
        final g = _build(spec.id, [_hdd, _hdd, _hdd, _ssd], liquid: liquid);
        final count = plain.place(0, {'case'}).length;
        final all = g.place(0, g.keys);
        final shell = all.where((p) => p.key == 'case').toList();
        final fixed = shell.take(count).toSet();
        final more = shell.skip(count).toSet();
        final desc = '${spec.id} liquid=$liquid';
        double overlap(PlacedSolid a, PlacedSolid b) => [
          for (var i = 0; i < 3; i++)
            math.min(a.box.high[i], b.box.high[i]) -
                math.max(a.box.low[i], b.box.low[i]),
        ].reduce(math.min);
        for (final support in more) {
          for (final other in all.where((p) => p != support)) {
            expect(
              overlap(support, other),
              lessThanOrEqualTo(.001),
              reason: '$desc /${other.key} ${other.solid.material}',
            );
          }
        }
        while (more.isNotEmpty) {
          final linked = more
              .where((a) => fixed.any((b) => overlap(a, b) >= -.001))
              .toList();
          expect(linked, isNotEmpty, reason: desc);
          fixed.addAll(linked);
          more.removeAll(linked);
        }
        for (final disk in all.where(
          (p) => g.driveConnectors.containsKey(p.key),
        )) {
          expect(
            fixed.any((part) => overlap(disk, part).abs() < .001),
            isTrue,
            reason: '$desc ${disk.key}',
          );
        }
      }
    }
  });
}
