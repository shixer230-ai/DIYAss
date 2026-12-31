import 'dart:math' as math;
import 'dart:ui' show Size;

import 'package:diy_helper/assembly/assembly_catalog.dart' show assemblyCatalog;
import 'package:diy_helper/assembly/assembly_model.dart';
import 'package:diy_helper/assembly/chassis.dart';
import 'package:diy_helper/assembly/geometry.dart';
import 'package:diy_helper/assembly/part_design.dart';
import 'package:diy_helper/assembly/projection.dart';
import 'package:diy_helper/data/default_plans.dart';
import 'package:diy_helper/models/build_plan.dart';
import 'package:diy_helper/models/hardware_spec.dart';
import 'package:flutter_test/flutter_test.dart';

final _cases = assemblyCatalog.where((e) => e.category == '机箱');
Chassis _case(String id) => Chassis.resolve('case_$id', '', null);

AssemblyGeometry _assemble(
  HardwareSpec spec, {
  int? size,
  int fans = 0,
  bool vertical = false,
  bool? sfx,
}) {
  final c = Chassis.resolve(spec.id, spec.model, null);
  final board = c.bay == PowerBay.compact
      ? 'preview_mb_b760i_edge'
      : c.compact
      ? 'mb_b760m_mortar'
      : 'mb_z790_a';
  PlanComponent use(HardwareSpec item) => PlanComponent(
    category: item.category,
    brand: item.brand,
    model: item.model,
    price: 0,
    platform: '',
  );
  final plan = BuildPlan.fromJson(kDefaultPlans.first.toJson())
    ..set('case', use(spec))
    ..set(
      'motherboard',
      use(assemblyCatalog.singleWhere((e) => e.id == board)),
    );
  if (size != null) {
    plan.set(
      'cooler',
      PlanComponent(
        category: '散热',
        brand: 'DIY',
        model: '$size 一体式水冷',
        price: 0,
        platform: '',
      ),
    );
  }
  if (sfx ?? c.sfxBracket) {
    plan.set(
      'psu',
      use(assemblyCatalog.singleWhere((e) => e.id == 'preview_psu_sf750')),
    );
  }
  final model = AssemblyModel.fromPlan(plan, assemblyCatalog);
  return AssemblyGeometry(
    model,
    frameFans: fans,
    verticalGpu: vertical,
    nameplate: 'DIY',
    gpuDesign: GpuDesign.mini,
  );
}

double _separation(Bounds3 a, Bounds3 b) => [
  for (var i = 0; i < 3; i++)
    math.min(a.high[i], b.high[i]) - math.max(a.low[i], b.low[i]),
].reduce(math.min);

String _tag(PlacedSolid p) {
  final c = p.box.center;
  return '${p.key} ${p.solid.material} (${c.x},${c.y},${c.z})';
}

void main() {
  test('机尾接口只在外板，内外扇面的同一点都能选中风扇', () {
    final g = _assemble(_cases.singleWhere((e) => e.id == 'case_lianli_216'));
    final c = g.chassis;
    final wall = g.solids.where((s) => s.faces.containsValue(Finish.exhaust));
    final outer = wall.singleWhere((s) => s.faces[Face.rear] == Finish.exhaust);
    final inner = wall.singleWhere(
      (s) => s.faces[Face.front] == Finish.exhaust,
    );
    expect(outer.inscription, startsWith('rear|'));
    expect(inner.inscription, startsWith('inside|'));
    final fan = fanPosition(
      Finish.exhaust,
      c.width,
      outer.size.y,
      1,
      0,
      diameter: c.rearFanDiameter,
    );
    for (final (yaw, x) in [(-math.pi / 2, c.rear - 4), (0.9, c.rear + 4)]) {
      final camera = g.cameraFor(const Size(380, 420), yaw: yaw, pitch: 0);
      final point = Vec3(
        x,
        c.roof - fan.center.dy,
        c.back + fan.center.dx + fan.radius * 0.65,
      );
      expect(
        g.hitTest(camera.project(point), camera, {'case'}, designFanCount: 2),
        'fans',
        reason: 'yaw=$yaw',
      );
    }
  });

  test('硬件库里的机箱按型号解析，D31 面板和 ATX 托盘口径独立', () {
    expect(_cases.length, greaterThanOrEqualTo(25));
    expect(
      _cases.map((s) => Chassis.resolve(s.id, s.model, null)).toSet().length,
      _cases.length,
    );
    expect(_case('lianli_216').fanDiameter, 160);
    expect(_case('lianli_o11d').bay, PowerBay.rear);
    expect(_case('lianli_o11d').rearFanDiameter, 0);
    expect(_case('jonsbo_d31').face, Fascia.solid);
    expect(_case('jonsbo_d31mesh').face, Fascia.perforated);
    expect(_case('jonsbo_d40').bay, PowerBay.front);
    expect(_case('jonsbo_d40').floor, lessThanOrEqualTo(-121));
    expect(_case('sama_pingtouge').deckTop, lessThanOrEqualTo(-60));
    expect(_case('jonsbo_t8plus').handle, isTrue);
  });

  test('同一冷排在顶置、前置、侧置、底部和外置之间切换', () {
    expect(_case('lianli_216').radiatorMount(360), RadiatorMount.top);
    expect(_case('corsair_4000d').radiatorMount(360), RadiatorMount.front);
    expect(_case('corsair_5000d').radiatorMount(360), RadiatorMount.top);
    expect(_case('phanteks_p400a').radiatorMount(360), RadiatorMount.front);
    expect(_case('nzxt_h510').radiatorMount(280), RadiatorMount.front);
    expect(_case('nzxt_h510').radiatorMount(360), RadiatorMount.outside);
    expect(_case('jonsbo_t8plus').radiatorMount(240), RadiatorMount.outside);
    expect(_case('nzxt_h1v2').radiatorMount(140), RadiatorMount.side);
    expect(
      _case('nzxt_h1v2').radiatorMount(140, vertical: true),
      RadiatorMount.outside,
    );
    final nr = _case('cm_nr200p');
    expect(nr.radiatorMount(280), RadiatorMount.side);
    expect(nr.radiatorMount(240, vertical: true), RadiatorMount.bottom);
    for (final size in [0, 140, 280, 360, 420]) {
      expect(nr.radiatorMount(size, vertical: true), RadiatorMount.outside);
    }
  });

  test('开放机架按选择装入风扇和支架', () {
    final spec = _cases.singleWhere((e) => e.id == 'case_salvage_openframe');
    for (var count = 0; count <= 3; count++) {
      final g = _assemble(spec, fans: count);
      expect(g.caseHasFans, count > 0);
      expect(
        g.solids.where((p) => p.faces[Face.front] == Finish.intake).length,
        count == 0 ? 0 : 1,
      );
    }
  });

  test('外框、托盘、支架、脚垫和电源互相连接，部件之间不穿插', () {
    final problems = <String>[];
    for (final spec in _cases) {
      final g = _assemble(spec, fans: 2, size: 240);
      final parts = g.place(0, {'case', 'psu'});
      final shell = parts.where((p) => p.key == 'case');
      final c = g.chassis;
      final extents = [c.length, c.height + (c.handle ? 32 : 0), c.width];
      for (var axis = 0; axis < 3; axis++) {
        final maximum = shell.map((p) => p.box.high[axis]).reduce(math.max);
        final minimum = shell.map((p) => p.box.low[axis]).reduce(math.min);
        expect(
          maximum - minimum,
          closeTo(extents[axis], 0.01),
          reason: '${spec.id} axis=$axis',
        );
      }
      final connected = <int>{0};
      final edges = <int, Set<int>>{};
      for (final (i, a) in parts.indexed) {
        for (var j = i + 1; j < parts.length; j++) {
          final b = parts[j];
          final span = _separation(a.box, b.box);
          if (span > 0.01) {
            problems.add('${spec.id} 冲突 ${_tag(a)} / ${_tag(b)}');
          }
          if (span >= -0.01) {
            edges.putIfAbsent(i, () => {}).add(j);
            edges.putIfAbsent(j, () => {}).add(i);
          }
        }
      }
      final queue = [0];
      while (queue.isNotEmpty) {
        final index = queue.removeLast();
        for (final next in edges[index] ?? const <int>{}) {
          if (connected.add(next)) queue.add(next);
        }
      }
      for (final (i, p) in parts.indexed) {
        if (!connected.contains(i)) problems.add('${spec.id} 悬空 ${_tag(p)}');
      }
    }
    expect(problems, isEmpty);
  });

  test('固定 SFX 支架不缩小普通电源，换电源不移动原有托盘和支架', () {
    const brackets = {'case_cm_nr200p', 'case_sama_quzao', 'case_nzxt_h1v2'};
    for (final spec in _cases) {
      final g = _assemble(spec, sfx: false);
      final outside = brackets.contains(spec.id);
      expect(g.model.powerStaged, outside, reason: spec.id);
      if (!outside) continue;
      final psu = g.model.part('psu');
      expect(g.warningFor(psu), contains('SFX'));
      expect(g.positionFor(psu), contains('机箱后方'));
      expect(g.positionFor(psu), contains('750W'));
      expect(g.model.ratedWatts, 750);
      for (final t in [0.0, 0.5, 1.0]) {
        final box = g.place(t, {'psu'}).single.box;
        expect([box.size.x, box.size.y, box.size.z], [86, 168, 150]);
        expect(box.high.x, lessThan(g.chassis.rear));
        for (final part in g.place(t, g.keys.difference({'psu'}))) {
          expect(
            _separation(box, part.box),
            lessThanOrEqualTo(0.01),
            reason: '${spec.id} 分解 $t 与 ${part.key} 重叠',
          );
        }
      }
      final sfx = _assemble(spec, sfx: true);
      expect(sfx.model.powerStaged, isFalse);
      expect(sfx.model.part('psu').warning, isNull);
      final original = sfx.place(0, {'case'});
      final shell = g.place(0, {'case'});
      expect(shell.length, original.length);
      for (final (i, p) in shell.indexed) {
        for (var axis = 0; axis < 3; axis++) {
          expect(p.box.low[axis], original[i].box.low[axis]);
          expect(p.box.high[axis], original[i].box.high[axis]);
        }
      }
    }
  });

  test('外置电源保留功率告警，缺少电源或名称为 SFX-L 不误当标准 SFX', () {
    final spec = _cases.singleWhere((e) => e.id == 'case_cm_nr200p');
    final plan = _assemble(spec).model.plan;
    final source = plan['psu']!;
    AssemblyModel change(PlanComponent? item) => AssemblyModel.fromPlan(
      BuildPlan.fromJson(plan.toJson())..set('psu', item),
      assemblyCatalog,
    );
    final weak = change(source.copyWith(model: '额定 200W 电源'));
    expect(weak.part('psu').warning, contains('SFX'));
    expect(weak.part('psu').warning, contains('电源额定'));
    final long = change(source.copyWith(model: 'SFX-L 750W'));
    expect(long.sfxPower, isFalse);
    expect(long.powerStaged, isTrue);
    final empty = change(null);
    expect(empty.powerStaged, isFalse);
    expect(empty.part('psu').warning, isNull);
    expect(AssemblyGeometry(empty).keys, isNot(contains('psu')));
  });

  test('SFX 电源竖放与平放均维持真实外廓、出线方向和支架接触', () {
    for (final spec in _cases) {
      final g = _assemble(spec, sfx: true, size: 240);
      final c = g.chassis;
      final p = g.powerBounds;
      expect(g.model.sfxPower, isTrue);
      expect([p.size.x, p.size.y, p.size.z]..sort(), [63.5, 100, 125]);
      final upright = c.bay == PowerBay.compact || c.bay == PowerBay.front;
      final enclosure = g.place(0, {'case'});
      expect(
        enclosure.map((a) => _separation(a.box, p)).reduce(math.max),
        closeTo(0, 0.01),
        reason: spec.id,
      );
      expect(
        g.solids.singleWhere((a) => a.key == 'psu').faces[upright
            ? Face.bottom
            : Face.front],
        Finish.plug,
      );
      if (c.sideRadiator) expect(p.high.z, lessThanOrEqualTo(c.side - 56));
      if (c.bay == PowerBay.rear || c.lowerBay && !c.open) {
        expect(p.low.x, c.rear + 4);
      }
    }
  });

  test('小板、短卡和受支持的冷排不与机箱或电源重叠', () {
    final problems = <String>{};
    for (final spec in _cases) {
      final c = Chassis.resolve(spec.id, spec.model, null);
      for (final vertical in [false, true]) {
        for (final size in [120, 140, 240, 280, 360, 420]) {
          final mount = c.radiatorMount(size, vertical: vertical);
          final g = _assemble(spec, size: size, fans: 2, vertical: vertical);
          final note =
              '${spec.id} size=$size vertical=$vertical nominal=$mount';
          expect(g.chassis, same(c));
          final board = g.place(0, {'motherboard', 'ram'});
          final actual = g.radiatorMount;
          if (actual != mount) {
            expect(mount, RadiatorMount.top, reason: note);
            final d = size % 140 == 0 ? 140.0 : 120.0;
            final depth = c.headroom < 38 || d > 120 && c.headroom < 47
                ? 15.0
                : 24.0;
            final x = c.rear + 25 + size / 2;
            final z = c.side - 3 - d / 2;
            final core = Bounds3(
              Vec3(x, c.roof - 14, z),
              Vec3(size + 22.0, 26, d),
            );
            final fans = Bounds3(
              Vec3(x, c.roof - 27 - depth / 2, z),
              Vec3(size.toDouble(), depth, d),
            );
            expect(
              board.any(
                (s) =>
                    _separation(s.box, core) > 0.01 ||
                    _separation(s.box, fans) > 0.01,
              ),
              isTrue,
              reason: note,
            );
            expect(
              actual,
              c.maxFrontRadiator >= size
                  ? RadiatorMount.front
                  : RadiatorMount.outside,
              reason: note,
            );
          }
          final cooler = g.model.part('cooler');
          expect(
            g.warningFor(cooler),
            actual == RadiatorMount.outside ? contains('${size}mm') : isNull,
            reason: note,
          );
          for (final part in g.place(0, {'cooler'})) {
            final finishes = part.solid.faces.values;
            if (!finishes.contains(Finish.radiatorSide) &&
                !finishes.contains(Finish.radiator)) {
              continue;
            }
            if (actual == RadiatorMount.outside) {
              expect(
                part.box.low.y,
                greaterThan(c.roof + c.rail),
                reason: note,
              );
            } else {
              expect(
                board.any((s) => _separation(s.box, part.box) > 0.01),
                isFalse,
                reason: note,
              );
            }
          }
          final assembly = g.place(0, g.keys.difference({'case', 'psu'}));
          for (final a in g.place(0, {'case', 'psu'})) {
            for (final b in assembly) {
              if (_separation(a.box, b.box) > 0.01) {
                problems.add('$note actual=$actual ${_tag(a)} / ${_tag(b)}');
              }
            }
          }
        }
      }
    }
    expect(problems, isEmpty);
  });
}
