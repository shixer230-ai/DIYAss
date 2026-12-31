import 'dart:math' as math;
import 'dart:ui';

import 'package:diy_helper/analysis/compat_check.dart' show checkCompatibility;
import 'package:diy_helper/assembly/assembly_catalog.dart'
    show assemblyCatalog, assemblyLibrary;
import 'package:diy_helper/assembly/assembly_model.dart';
import 'package:diy_helper/assembly/assembly_style.dart';
import 'package:diy_helper/assembly/chassis.dart';
import 'package:diy_helper/assembly/geometry.dart';
import 'package:diy_helper/assembly/projection.dart';
import 'package:diy_helper/data/compact_hardware.dart';
import 'package:diy_helper/data/default_plans.dart';
import 'package:diy_helper/data/hardware_catalog.dart' show kHardwareCatalog;
import 'package:diy_helper/data/retail_graphics.dart';
import 'package:diy_helper/models/build_plan.dart';
import 'package:diy_helper/models/hardware_spec.dart';
import 'package:diy_helper/pages/preview_picker.dart';
import 'package:flutter_test/flutter_test.dart';

PlanComponent _use(HardwareSpec spec) => PlanComponent(
  category: spec.category,
  brand: spec.brand,
  model: spec.model,
  price: 0,
  platform: '',
);

PlanComponent _pick(String id) =>
    _use(assemblyCatalog.singleWhere((s) => s.id == id));
BuildPlan _sample([int index = 0]) =>
    BuildPlan.fromJson(kDefaultPlans[index].toJson())
      ..set('cooler', previewCoolers[index < 2 ? 0 : 2]);
AssemblyModel _model(BuildPlan plan) =>
    AssemblyModel.fromPlan(plan, assemblyCatalog);

BuildPlan _fit(HardwareSpec spec) {
  final c = Chassis.resolve(spec.id, spec.model, null);
  final p = _sample()..set('case', _use(spec));
  if (c.bay == PowerBay.compact) {
    p.set('motherboard', _pick('preview_mb_b760i_edge'));
    p.set('psu', _pick('preview_psu_sf750'));
  }
  p.set('cooler', previewCoolers[c.handle ? 8 : 1]);
  return p;
}

final _cases = assemblyCatalog.where((s) => s.category == '机箱');

double _overlap(Bounds3 a, Bounds3 b) {
  var d = double.infinity;
  for (var i = 0; i < 3; i++) {
    d = math.min(
      d,
      math.min(a.high[i], b.high[i]) - math.max(a.low[i], b.low[i]),
    );
    if (d <= 0) return d;
  }
  return d;
}

void main() {
  test('读取原方案时保留本地板型、实付价格和手填功耗，试装告警不改原分析', () {
    const local = HardwareSpec(
      id: 'local_board_1',
      category: '主板',
      brand: 'DIY',
      model: 'B760I CUSTOM 2026',
      specs: [
        SpecEntry('插槽', 'LGA1700'),
        SpecEntry('板型', 'Mini-ITX'),
        SpecEntry('内存支持', 'DDR5（2槽）'),
        SpecEntry('M.2 接口', '2个'),
      ],
      benchmarks: [],
    );
    final library = [...kHardwareCatalog, local];
    final plan = BuildPlan.fromJson({
      ...kDefaultPlans.first.toJson(),
      'customPower': 875,
    })..set('motherboard', _use(local).copyWith(price: 876.25, platform: '本地'));
    final saved = plan.toJson();
    List<String> originalIssues() => [
      for (final issue in checkCompatibility(plan, library)) issue.message,
    ];
    final before = originalIssues();
    final model = AssemblyModel.fromPlan(plan, assemblyLibrary(library));
    final g = AssemblyGeometry(model);
    expect(g.mini, isTrue);
    expect(model.memorySlots, 2);
    expect(model.part('motherboard').component?.price, 876.25);
    expect(model.part('motherboard').component?.platform, '本地');
    expect(model.ratedWatts, 750);
    expect(g.warningFor(model.part('psu')), contains('875W'));
    expect(originalIssues(), orderedEquals(before));
    expect(plan.toJson(), saved);
  });

  test('五套原始样机的主板、散热、供电座和显卡实物相接且不穿模', () {
    for (final (i, sample) in kDefaultPlans.indexed) {
      final model = _model(_sample(i));
      expect(model.boardType, isNotNull);
      for (final vertical in [false, true]) {
        final g = AssemblyGeometry(model, verticalGpu: vertical);
        final placed = g.place(0, g.keys);
        if (!vertical) expect(g.graphicsWarning, isNull, reason: sample.name);
        expect(g.boardStaged, isFalse, reason: sample.name);
        expect(g.gpuConnectors, hasLength(1));
        final chip = placed.singleWhere((a) => a.key == 'cpu');
        expect(chip.box.high.z, closeTo(g.cpuFaceZ, 1e-6));
        final pad = placed
            .where((a) => a.key == 'cooler')
            .map((a) => a.box.low.z)
            .reduce(math.min);
        expect(pad, closeTo(g.cpuFaceZ, 1e-6));
        expect(g.riserSocket != null, vertical);
        for (final (j, a) in placed.indexed) {
          for (final b in placed.skip(j + 1)) {
            if (a.key == b.key) continue;
            if (_overlap(a.box, b.box) > 0.01) {
              fail(
                '${sample.name} $vertical ${a.key} ${a.solid.material} / ${b.key} ${b.solid.material}',
              );
            }
          }
        }
      }
    }
  });

  test('切换处理器时根据插座改变顶盖和刻字，八槽主板按左右两组装条', () {
    final intel = AssemblyGeometry(_model(_sample()));
    final amd = AssemblyGeometry(_model(_sample(1)));
    final a = intel.solids.singleWhere((s) => s.key == 'cpu');
    final b = amd.solids.singleWhere((s) => s.key == 'cpu');
    expect(a.inscription.toLowerCase(), contains('14700k'));
    expect(b.inscription, contains('7800X3D'));
    expect(a.faces[Face.side], Finish.chip);
    expect(b.faces[Face.side], Finish.am5Chip);
    expect(a.size.y, greaterThan(b.size.y));
    final board = assemblyCatalog.singleWhere((e) => e.model == 'X99-A');
    final g = AssemblyGeometry(
      _model(_sample()..set('motherboard', _use(board))),
    );
    expect(g.model.memorySlots, 8);
    final xs = g.solids.where((a) => a.key == 'ram').map((e) => e.center.x);
    expect(xs.where((e) => e < g.socketX), hasLength(1));
    expect(xs.where((e) => e > g.socketX), hasLength(1));
    expect({for (var i = 0; i < 8; i++) g.dimmX(i)}, hasLength(8));
  });

  test('实际小板换件会改变外廓与内存槽，电源按额定值标记', () {
    for (final spec in compactHardware) {
      final key = spec.category == '主板' ? 'motherboard' : 'psu';
      final p = _sample()..set(key, _use(spec));
      final g = AssemblyGeometry(_model(p));
      if (key == 'motherboard') {
        expect(g.mini, isTrue, reason: spec.model);
        expect(g.model.memorySlots, 2);
        final board = g.solids.firstWhere(
          (s) => s.faces[Face.side] == Finish.motherboard,
        );
        expect(board.size.x, 170);
        expect(board.size.y, 170);
        expect(board.faces[Face.back], Finish.boardBack);
      } else {
        expect(g.model.sfxPower, isTrue);
        expect(
          g.solids.singleWhere((s) => s.key == 'psu').inscription,
          spec.specs.singleWhere((e) => e.label == '额定功率').value,
        );
      }
    }
  });

  test('同一芯片的不同板卡按各自实测外廓计算，手动造型只改变示意', () {
    for (final spec in retailGraphics) {
      final p = _sample()..set('gpu', _use(spec));
      final model = _model(p);
      final card = model.retail!;
      for (final up in [true, false]) {
        final g = AssemblyGeometry(model, verticalGpu: up);
        expect(g.cardLength, card.length, reason: spec.model);
        expect(g.gpuDesign.fans, card.fans);
        expect(g.gpuConnectors, hasLength(card.ports));
        expect(
          g.gpuConnectors.every((s) => s.inscription == card.supply),
          isTrue,
        );
        expect(g.positionFor(model.part('gpu')), contains(card.sizeLabel));
        final shapes = g
            .place(0, {'gpu'})
            .where(
              (s) => s.solid.faces.values.any(
                (f) => const {
                  Finish.graphicsTop,
                  Finish.graphicsFans,
                  Finish.port,
                }.contains(f),
              ),
            );
        double size(int n) =>
            shapes.map((b) => b.box.high[n]).reduce(math.max) -
            shapes.map((b) => b.box.low[n]).reduce(math.min);
        expect(size(0), closeTo(card.length, 1e-5));
        expect(size(up ? 1 : 2), closeTo(card.height, 1e-5));
        expect(size(up ? 2 : 1), closeTo(card.thickness, 1e-5));
      }
      final manual = AssemblyGeometry(model, gpuDesign: GpuDesign.walnut);
      expect(manual.cardLength, GpuDesign.walnut.length);
      expect(manual.positionFor(model.part('gpu')), contains('手选'));
      expect(p['gpu']!.model, spec.model);
    }
    final g = AssemblyGeometry(
      _model(
        _sample()..set(
          'gpu',
          _use(assemblyCatalog.firstWhere((s) => s.model == 'GeForce GT 1030')),
        ),
      ),
    );
    expect(g.gpuDesign, GpuDesign.mini);
    expect(g.gpuConnector, isNull);
  });

  test('25 款机箱与 16 款零售显卡横竖安装时，供电插头和支架也必须满足示意净空', () {
    var tested = 0, placed = 0;
    final issues = <String>{};
    for (final spec in _cases) {
      final p = _fit(spec);
      for (final card in retailGraphics) {
        p.set('gpu', _use(card));
        final m = _model(p);
        for (final v in [false, true]) {
          tested++;
          final g = AssemblyGeometry(m, verticalGpu: v);
          if (g.gpuOutside) {
            expect(g.firstWarning, isNotNull);
            continue;
          }
          placed++;
          final rest = g.place(0, g.keys.difference({'gpu'}));
          for (final a in g.place(0, {'gpu'})) {
            final tag = '${spec.id} ${card.id} $v ${a.solid.material}';
            if (a.box.high.z > g.chassis.side + 0.01 ||
                a.box.low.y < g.chassis.floor - 0.01) {
              issues.add('$tag 越界');
            }
            for (final b in rest) {
              if (_overlap(a.box, b.box) > 0.01) {
                issues.add('$tag 与 ${b.key}/${b.solid.material} 相交');
              }
            }
          }
        }
      }
    }
    expect(tested, _cases.length * retailGraphics.length * 2);
    expect(placed, greaterThan(tested * 0.65));
    expect(issues, isEmpty);
  });

  test('机箱和散热选择矩阵不穿模，超高风冷和没有安装位的冷排给出提示', () {
    final issues = <String>{};
    for (final spec in _cases) {
      final p = _fit(spec);
      for (final cooler in previewCoolers) {
        p.set('cooler', cooler);
        final m = _model(p);
        for (final up in [true, false]) {
          final g = AssemblyGeometry(
            m,
            verticalGpu: up,
            gpuDesign: m.chassis.bay == PowerBay.compact
                ? GpuDesign.mini
                : GpuDesign.dual,
          );
          final tag = '${spec.id} ${cooler.model} $up';
          final parts = g.place(0, g.keys);
          if (m.liquid) {
            expect(g.hoses, hasLength(2));
            if (g.radiatorMount == RadiatorMount.outside) {
              expect(g.warningFor(m.part('cooler')), isNotNull);
            }
          }
          for (final (i, a) in parts.indexed) {
            if (a.key == 'cooler' &&
                !m.liquid &&
                a.box.high.z > g.chassis.side &&
                g.warningFor(m.part('cooler')) == null) {
              issues.add('$tag 超高');
            }
            for (final b in parts.skip(i + 1)) {
              if (a.key != b.key && _overlap(a.box, b.box) > 0.01) {
                issues.add(
                  '$tag ${a.key}/${a.solid.material} 与 ${b.key}/${b.solid.material}',
                );
              }
            }
          }
        }
      }
    }
    expect(issues, isEmpty);
  });

  test('圆柱端面中心能拾取，包围盒四角保持通透', () {
    final b = Bounds3(Vec3.zero, const Vec3(20, 20, 12), axis: RoundAxis.z);
    expect(b.intersect(const Vec3(0, 0, 90), -Vec3.front), 84);
    expect(b.intersect(const Vec3(9, 9, 90), -Vec3.front), isNull);
    expect(b.intersect(const Vec3(90, 0, 0), -Vec3.right), 80);
    expect(b.intersect(const Vec3(90, 7, 7), -Vec3.right), isNull);
    final g = AssemblyGeometry(_model(_sample()));
    final camera = g.cameraFor(const Size(390, 426), yaw: 0, pitch: 0);
    final waterBlock = g.solids.singleWhere(
      (s) => s.faces[Face.side] == Finish.pump,
    );
    expect(waterBlock.axis, RoundAxis.z);
    expect(
      g.hitTest(camera.project(waterBlock.center), camera, {'cooler'}),
      'cooler',
    );
    for (final curve in g.hoses) {
      for (final end in [curve.first, curve.last]) {
        expect(
          g
              .place(0, {'cooler'})
              .any(
                (b) =>
                    b.box.axis != null &&
                    [0, 1, 2].every(
                      (i) =>
                          end[i] >= b.box.low[i] - 1e-8 &&
                          end[i] <= b.box.high[i] + 1e-8,
                    ),
              ),
          isTrue,
        );
      }
    }
  });

  test('过大的板型单独展示，不把主板、内存和电源挤在一起', () {
    final m = _model(_sample()..set('case', _pick('case_jonsbo_t8plus')));
    final g = AssemblyGeometry(m);
    expect(g.boardStaged, isTrue);
    expect(g.firstWarning, contains('板型不兼容'));
    final psu = g.place(0, {'psu'}).single;
    expect(g.shiftFor('psu', 0).z, 0);
    for (final item in g.place(0, {'motherboard', 'ram', 'cpu'})) {
      expect(_overlap(item.box, psu.box), lessThanOrEqualTo(0));
    }
  });
}
