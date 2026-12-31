import 'dart:ui';

import 'package:diy_helper/assembly/assembly_catalog.dart';
import 'package:diy_helper/assembly/assembly_model.dart';
import 'package:diy_helper/assembly/geometry.dart';
import 'package:diy_helper/assembly/part_design.dart';
import 'package:diy_helper/assembly/projection.dart';
import 'package:diy_helper/data/default_plans.dart';
import 'package:diy_helper/models/build_plan.dart';
import 'package:flutter_test/flutter_test.dart';

PlanComponent _component(String category, String model, [String brand = '']) =>
    PlanComponent(
      category: category,
      model: model,
      brand: brand,
      price: 0,
      platform: '',
    );

// 接口接触不算穿过表面
bool _intersects(Bounds3 a, Bounds3 b) {
  const error = 0.001;
  for (var axis = 0; axis < 3; axis++) {
    if (a.low[axis] >= b.high[axis] - error ||
        b.low[axis] >= a.high[axis] - error) {
      return false;
    }
  }
  return true;
}

void _checkBoard(AssemblyGeometry scene, String name) {
  for (var percent = 0; percent <= 100; percent++) {
    final placed = scene.place(percent / 100, scene.keys);
    final board = placed.where((s) => s.key == 'motherboard');
    for (final a in board) {
      for (final b in placed) {
        if (b.key == 'motherboard' || !_intersects(a.box, b.box)) continue;
        fail(
          '$name $percent% 主板 ${a.solid.material} 与 ${b.key} ${b.solid.material} 相交',
        );
      }
    }
  }
}

void main() {
  test('默认方案在整个拆装过程中不穿过机箱，完全分解后板框在默认视角分开', () {
    for (final plan in kDefaultPlans) {
      final scene = AssemblyGeometry(
        AssemblyModel.fromPlan(plan, assemblyCatalog),
      );
      expect(scene.boardStaged, isFalse);
      _checkBoard(scene, plan.name);
      final camera = scene.cameraFor(const Size(360, 320), spread: 1);
      final placed = scene.place(1, scene.keys);
      Rect rect(String key) => placed
          .where((s) => s.key == key)
          .map((s) => camera.projectBox(s.box))
          .reduce((a, b) => a.expandToInclude(b));
      expect(
        rect('motherboard').right,
        lessThan(rect('case').left),
        reason: plan.name,
      );
      final body = placed.firstWhere(
        (s) => s.solid.faces[Face.side] == Finish.motherboard,
      );
      expect(
        scene.hitTest(camera.project(body.box.center), camera, scene.keys),
        'motherboard',
        reason: plan.name,
      );
    }
  });

  test('不同机箱开口、主板尺寸、显卡朝向和冷排组合逐格检查主板间隙', () {
    final boards = <String, PlanComponent>{};
    for (final h in assemblyCatalog.where((h) => h.category == '主板')) {
      final size = h.specs.where((s) => s.label == '板型').firstOrNull?.value;
      if (size != null) {
        boards.putIfAbsent(
          size,
          () => _component(h.category, h.model, h.brand),
        );
      }
    }
    expect(boards.keys, containsAll(['ATX', 'M-ATX', 'Mini-ITX']));
    final enclosures = assemblyCatalog.where((h) => h.category == '机箱');
    expect(enclosures.length, greaterThanOrEqualTo(25));
    var staged = 0;
    var installed = 0;
    for (final enclosure in enclosures) {
      for (final board in boards.entries) {
        for (final cooler in ['双塔风冷', '360 水冷', '下压风冷']) {
          final plan = BuildPlan.fromJson(kDefaultPlans.first.toJson())
            ..set('motherboard', board.value)
            ..set('case', _component('机箱', enclosure.model, enclosure.brand))
            ..set('cooler', _component('散热', cooler));
          plan.storages.addAll([
            _component('硬盘', 'M.2 2280 SSD'),
            _component('硬盘', 'SATA SSD 1TB'),
            _component('硬盘', '3.5 寸 HDD'),
          ]);
          final model = AssemblyModel.fromPlan(plan, assemblyCatalog);
          final scene = AssemblyGeometry(
            model,
            verticalGpu: model.liquid,
            frameFans: 3,
          );
          if (scene.boardStaged) {
            staged++;
            expect(scene.warningFor(model.part('case')), isNotNull);
            expect(
              scene.positionFor(model.part('motherboard')),
              contains('机箱外'),
            );
          } else {
            installed++;
          }
          _checkBoard(scene, '${enclosure.id} ${board.key} $cooler');
        }
      }
    }
    expect(staged, greaterThan(0));
    expect(installed, greaterThan(staged));
  });

  test('板载部件的指引线随板移动，无机箱时参考框不会跟着退让', () {
    final plan = BuildPlan.fromJson(kDefaultPlans.first.toJson());
    final scene = AssemblyGeometry(
      AssemblyModel.fromPlan(plan, assemblyCatalog),
    );
    for (final value in [.2, .57, 1.0]) {
      final board = scene.shiftFor('motherboard', value);
      final frame = scene.shiftFor('case', value);
      for (final key in [
        'cpu',
        'ram',
        'storage:0',
        'gpu',
        'psu',
        'motherboard',
      ]) {
        final origin = scene.guideOrigin(key, value, scene.keys);
        final expected = key == 'psu' || key == 'motherboard' ? frame : board;
        for (var axis = 0; axis < 3; axis++) {
          expect(origin[axis], expected[axis]);
        }
      }
    }
    plan.set('case', null);
    final bare = AssemblyGeometry(
      AssemblyModel.fromPlan(plan, assemblyCatalog),
    );
    expect(bare.guideOrigin('motherboard', 1, bare.keys), Vec3.zero);
  });

  test('换主板外观和反复折返不会改变原装配坐标', () {
    final model = AssemblyModel.fromPlan(kDefaultPlans.first, assemblyCatalog);
    for (final appearance in BoardDesign.values) {
      final scene = AssemblyGeometry(model, boardDesign: appearance);
      _checkBoard(scene, appearance.name);
      for (final key in scene.keys) {
        final first = scene.shiftFor(key, .27);
        final end = scene.shiftFor(key, 1);
        final back = scene.shiftFor(key, .27);
        final start = scene.shiftFor(key, 0);
        for (var axis = 0; axis < 3; axis++) {
          expect(first[axis], back[axis]);
          expect(end[axis], closeTo(scene.offsets[key]![axis], 1e-6));
          expect(start[axis], 0);
        }
      }
    }
  });
}
