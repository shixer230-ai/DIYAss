import 'dart:ui' as ui;

import 'package:diy_helper/assembly/assembly_catalog.dart' show assemblyCatalog;
import 'package:diy_helper/assembly/assembly_model.dart';
import 'package:diy_helper/assembly/assembly_painter.dart';
import 'package:diy_helper/assembly/assembly_style.dart';
import 'package:diy_helper/assembly/geometry.dart';
import 'package:diy_helper/assembly/part_thumbnail.dart';
import 'package:diy_helper/assembly/projection.dart';
import 'package:diy_helper/assembly/surfaces.dart';
import 'package:diy_helper/data/default_plans.dart';
import 'package:diy_helper/data/retail_graphics.dart';
import 'package:diy_helper/models/build_plan.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _PanelProbe extends SurfaceLibrary {
  final panels = <String, List<String>>{};

  @override
  void draw(
    Canvas canvas,
    Finish finish,
    Size size,
    String text,
    String slot,
    AssemblyStyle style,
    double phase, {
    required GpuDesign gpu,
    required BoardDesign board,
    double? fanDiameter,
    Vec3? faceEye,
  }) {
    if (slot != 'case') return;
    final fields = text.split('|');
    if (fields.first != 'rear' && fields.first != 'tray') return;
    panels[fields.first] = fields;
    super.draw(
      canvas,
      finish,
      size,
      text,
      slot,
      style,
      phase,
      gpu: gpu,
      board: board,
      fanDiameter: fanDiameter,
      faceEye: faceEye,
    );
  }
}

AssemblyGeometry _panelScene(
  String gpu,
  String board, {
  bool vertical = false,
  bool compact = false,
}) {
  final plan = BuildPlan.fromJson(kDefaultPlans.first.toJson());
  for (final (key, model) in [
    ('motherboard', board),
    ('gpu', gpu),
    if (compact) ('case', '酷冷至尊 NR200P ITX'),
  ]) {
    final item = assemblyCatalog.firstWhere((h) => h.model == model);
    plan.set(
      key,
      PlanComponent(
        brand: item.brand,
        model: item.model,
        category: item.category,
        price: 0,
        platform: '',
      ),
    );
  }
  return AssemblyGeometry(
    AssemblyModel.fromPlan(plan, assemblyCatalog),
    verticalGpu: vertical,
  );
}

void main() {
  test('实卡的 DP 和 HDMI 输出口随横竖装一致，手选造型单独使用示意挡板', () {
    for (final card in retailGraphics) {
      final outputs = card.specs.singleWhere((spec) => spec.label == '视频输出');
      for (final up in [false, true]) {
        final geometry = _panelScene(
          card.model,
          'MPG B760I EDGE WIFI',
          vertical: up,
        );
        String label(AssemblyGeometry g) => g.solids
            .singleWhere(
              (s) => s.key == 'gpu' && s.faces[Face.rear] == Finish.port,
            )
            .inscription;
        final ports = label(geometry);
        final dp = 'D'.allMatches(ports).length;
        final hdmi = 'H'.allMatches(ports).length;
        expect('DP × $dp，HDMI × $hdmi', outputs.value, reason: card.model);
        expect(
          label(
            AssemblyGeometry(
              geometry.model,
              verticalGpu: up,
              gpuDesign: GpuDesign.triple,
            ),
          ),
          isEmpty,
        );
      }
    }
  });

  testWidgets('背面接口与实际显卡挡板对齐，插座压板随板型移动，外置和拆下时清空', (t) async {
    const size = Size(420, 440);
    final probe = _PanelProbe();
    addTearDown(probe.dispose);
    Map<String, List<String>> paint(
      AssemblyGeometry scene, {
      double spread = 0,
      bool empty = false,
    }) {
      final recorder = ui.PictureRecorder();
      probe.panels.clear();
      AssemblyPainter(
        camera: scene.cameraFor(size, yaw: -2.38, pitch: 0, spread: spread),
        geometry: scene,
        visible: empty ? {'case'} : {'case', 'motherboard', 'gpu'},
        surfaces: probe,
        scheme: const ColorScheme.light(),
        selected: null,
        guides: false,
        style: AssemblyStyle.initial().copyWith(
          cables: false,
          verticalGpu: scene.verticalGpu,
        ),
      ).paint(Canvas(recorder), size);
      recorder.endRecording().dispose();
      return probe.panels;
    }

    const itx = 'MPG B760I EDGE WIFI';
    const short = 'GeForce RTX 4060 OC Low Profile 8G';
    const long = 'GeForce RTX 5080 16G SUPRIM SOC';
    for (final (board, gpu) in [(itx, short), ('X99-A', long)]) {
      for (final vertical in [false, true]) {
        final scene = _panelScene(gpu, board, vertical: vertical);
        final plate = scene.solids.singleWhere(
          (s) => s.key == 'gpu' && s.faces[Face.rear] == Finish.port,
        );
        final tray = scene.solids.singleWhere(
          (s) => s.inscription.startsWith('tray|'),
        );
        final labels = paint(scene);
        expect(plate.inscription, gpu == short ? 'DDHH' : 'DDDH');
        expect(labels['rear']![12], plate.inscription);
        final rear = labels['rear']!.skip(7).take(4).map(double.parse).toList();
        expect(rear, hasLength(4), reason: '$board / $gpu / $vertical');
        expect(
          rear[0] + rear[2] / 2,
          closeTo(plate.center.z - scene.chassis.back, 0.001),
        );
        expect(
          rear[1] + rear[3] / 2,
          closeTo(scene.roof - plate.center.y, 0.001),
        );
        expect(Size(rear[2], rear[3]), Size(plate.size.z, plate.size.y));
        final mount = labels['tray']!;
        expect(
          double.parse(mount[7]),
          closeTo(tray.center.x + tray.size.x / 2 - scene.socketX, 0.001),
        );
        expect(
          double.parse(mount[8]),
          closeTo(scene.roof - scene.socketY, 0.001),
        );
        expect(paint(scene, spread: 0.2)['rear']![4], 'empty');
        expect(paint(scene, empty: true)['rear']![4], 'empty');
        expect(paint(scene, empty: true)['tray']![6], 'empty');
      }
    }
    final outside = _panelScene(long, itx, compact: true);
    expect(outside.gpuOutside, isTrue);
    expect(paint(outside)['rear']![4], 'empty');
  });
  test('型号中的结构描述优先于功耗和通用风扇数量', () {
    for (final (raw, expected) in [
      ('RTX 4060 DUAL Low Profile', GpuDesign.lowProfile),
      ('专业涡轮 单槽 16GB', GpuDesign.workstation),
      ('QUAD FAN 双 BIOS', GpuDesign.quad),
      ('RTX 5090 Water Block', GpuDesign.waterBlock),
      ('复古双扇', GpuDesign.retro),
    ]) {
      expect(GpuDesign.auto.resolve(raw, watts: 240), expected);
      expect(GpuDesign.mini.resolve(raw, watts: 240), GpuDesign.mini);
    }
    expect(GpuDesign.auto.resolve('Quadro 8GB'), GpuDesign.triple);
    expect(GpuDesign.auto.resolve('GT 1030 LP'), GpuDesign.lowProfile);
    expect(GpuDesign.auto.resolve('GT 1030 LP PASSIVE'), GpuDesign.copper);
    expect(GpuDesign.auto.resolve('ITX 半高'), GpuDesign.lowProfile);
    expect(GpuDesign.waterBlock.fans, 0);
    expect(GpuDesign.workstation.centrifugal, isTrue);
    expect(GpuDesign.lowProfile.height, lessThan(GpuDesign.mini.height));
    expect(
      GpuDesign.workstation.thickness,
      lessThan(GpuDesign.blower.thickness),
    );
    expect(GpuDesign.quad.fans, 4);
  });

  test('主板造型既能按型号优先识别也能手动选定', () {
    for (final (raw, expected) in [
      ('PRO WS W790', BoardDesign.workstation),
      ('X570 主动散热', BoardDesign.active),
      ('陶瓷装甲', BoardDesign.ceramic),
      ('B760 露板供电', BoardDesign.open),
      ('复古插槽', BoardDesign.retro),
    ]) {
      expect(BoardDesign.auto.resolve(raw), expected);
      expect(BoardDesign.copper.resolve(raw), BoardDesign.copper);
    }
  });

  test('同一机位在不同风框平面的观察方向与绘制坐标一致', () {
    for (final (face, u, v, expected) in [
      (Face.side, Vec3.right, -Vec3.up, const Vec3(17, -29, 43)),
      (Face.front, -Vec3.front, -Vec3.up, const Vec3(-43, -29, 17)),
      (Face.rear, Vec3.front, -Vec3.up, const Vec3(43, -29, 17)),
      (Face.back, -Vec3.right, -Vec3.up, const Vec3(-17, -29, 43)),
      (Face.top, Vec3.right, Vec3.front, const Vec3(17, 43, 29)),
      (Face.bottom, Vec3.right, -Vec3.front, const Vec3(17, -43, 29)),
    ]) {
      const origin = Vec3(10, 10, 10);
      const eye = Vec3(27, 39, 53);
      final actual = SurfaceLibrary.fanEye(
        Finish.graphicsFans,
        face,
        eye,
        origin,
        u,
        v,
      )!;
      expect(
        (actual.x, actual.y, actual.z),
        (expected.x, expected.y, expected.z),
      );
      expect(
        SurfaceLibrary.fanEye(Finish.frame, face, eye, origin, u, v),
        isNull,
      );
    }
  });

  testWidgets('缩略图只在换件或改变结构时重建几何，整机预设保留细节', (t) async {
    final model = AssemblyModel.fromPlan(
      BuildPlan.fromJson(kDefaultPlans.first.toJson()),
      assemblyCatalog,
    );
    final original = AssemblyStyle.initial();
    Future<AssemblyGeometry> scene(Widget thumb) async {
      await t.pumpWidget(
        MaterialApp(
          home: Center(child: SizedBox(width: 200, height: 160, child: thumb)),
        ),
      );
      final canvas = t.widget<CustomPaint>(
        find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is AssemblyPainter,
        ),
      );
      return (canvas.painter! as AssemblyPainter).geometry;
    }

    final start = await scene(
      PartThumbnail(model: model, style: original, gpu: GpuDesign.waterBlock),
    );
    final recolored = original.copyWith(colors: finishPresets.last.palette);
    expect(
      await scene(
        PartThumbnail(
          model: model,
          style: recolored,
          gpu: GpuDesign.waterBlock,
        ),
      ),
      same(start),
    );
    final alternate = await scene(
      PartThumbnail(model: model, style: recolored, gpu: GpuDesign.quad),
    );
    expect(alternate.gpuDesign, GpuDesign.quad);
    final preset = recolored.copyWith(
      nameplate: '藏蓝',
      verticalGpu: true,
      fanCount: 2,
      boardDesign: BoardDesign.retro,
      ramDesign: RamDesign.walnut,
      coolerDesign: CoolerDesign.gauge,
    );
    final full = await scene(
      PartThumbnail.assembled(model: model, style: preset),
    );
    expect(full.ramDesign, RamDesign.walnut);
    expect(full.coolerDesign, CoolerDesign.gauge);
    expect(full.nameplate, '藏蓝');
    expect(full.boardDesign, BoardDesign.retro);
    expect(full.verticalGpu, isTrue);
    expect(full.frameFans, 2);
  });

  testWidgets('切换相同尺寸的装甲和转子后立即换材质，切回时图案一致', (t) async {
    final library = SurfaceLibrary();
    addTearDown(library.dispose);
    final style = AssemblyStyle.initial().copyWith(
      rotateFans: true,
      mode: GlowMode.off,
    );
    Future<Uint8List> face(
      Finish finish,
      Size size,
      String zone, {
      BoardDesign board = BoardDesign.active,
      GpuDesign gpu = GpuDesign.retro,
      RotorDesign rotor = RotorDesign.auto,
      Vec3? eye,
      double phase = 0,
      String label = '',
    }) async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      library.draw(
        canvas,
        finish,
        size,
        label,
        zone,
        style.copyWith(rotorDesign: rotor),
        phase,
        gpu: gpu,
        board: board,
        faceEye: eye,
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(
        size.width.round(),
        size.height.round(),
      );
      final pixels = await image.toByteData();
      image.dispose();
      picture.dispose();
      return pixels!.buffer.asUint8List();
    }

    await t.runAsync(() async {
      const plate = Size(49, 48);
      Future<Uint8List> board(BoardDesign design, [double phase = 0]) => face(
        Finish.boardArmor,
        plate,
        'motherboard',
        board: design,
        phase: phase,
      );
      final active = await board(BoardDesign.active);
      final spinning = await board(BoardDesign.active, 0.027);
      final passive = await board(BoardDesign.ceramic);
      expect(listEquals(active, spinning), isFalse);
      expect(listEquals(active, passive), isFalse);
      expect(
        listEquals(passive, await board(BoardDesign.ceramic, 0.027)),
        isTrue,
      );
      expect(listEquals(active, await board(BoardDesign.active)), isTrue);
      const blades = Size(120, 120);
      final cooler = await face(Finish.fan, blades, 'cooler');
      final oblique = await face(
        Finish.fan,
        blades,
        'cooler',
        eye: const Vec3(700, 60, 410),
      );
      expect(listEquals(cooler, oblique), isFalse);
      final topRail = 120 * 4 * 6;
      expect(
        listEquals(cooler.sublist(0, topRail), oblique.sublist(0, topRail)),
        isTrue,
      );
      final replacement = await face(
        Finish.fan,
        blades,
        'cooler',
        rotor: RotorDesign.sweep,
      );
      expect(listEquals(cooler, replacement), isFalse);
      expect(
        listEquals(cooler, await face(Finish.fan, blades, 'cooler')),
        isTrue,
      );
      const card = Size(251, 124);
      final gpu = await face(Finish.graphicsFans, card, 'gpu');
      final differentCaseFans = await face(
        Finish.graphicsFans,
        card,
        'gpu',
        rotor: RotorDesign.sweep,
      );
      expect(listEquals(gpu, differentCaseFans), isTrue);
      expect(
        listEquals(
          gpu,
          await face(
            Finish.graphicsFans,
            card,
            'gpu',
            gpu: GpuDesign.lowProfile,
          ),
        ),
        isFalse,
      );
      expect(
        listEquals(gpu, await face(Finish.graphicsFans, card, 'gpu')),
        isTrue,
      );
      for (final (finish, size, tag) in [
        (Finish.graphicsFans, const Size(173, 69), 'RTX 4060'),
        (Finish.graphics, const Size(173, 33), 'RTX 4060'),
        (Finish.graphicsTop, const Size(173, 69), 'vertical'),
        (Finish.graphicsTop, const Size(173, 69), ''),
      ]) {
        Future<Uint8List> stamp(String suffix) => face(
          finish,
          size,
          'gpu',
          gpu: GpuDesign.triple,
          label: '$tag$suffix',
        );
        final plain = await stamp('');
        final branded = await stamp('|GIGABYTE LOW PROFILE');
        expect(listEquals(plain, branded), isFalse);
        expect(listEquals(plain, await stamp('|')), isTrue);
      }
      Future<Uint8List> connector(String spec) =>
          face(Finish.powerSocket, const Size(22, 10), 'gpu', label: spec);
      final twelve = await connector('12V-2x6 × 1');
      expect(listEquals(twelve, await connector('16-pin × 1')), isTrue);
      expect(listEquals(twelve, await connector('8-pin × 2')), isFalse);
      for (final plate in [
        const Size(69, 36),
        const Size(36, 69),
        const Size(125, 46),
      ]) {
        Future<Uint8List> outputs(String ports) =>
            face(Finish.port, plate, 'gpu', label: ports);
        final dual = await outputs('DDHH');
        expect(listEquals(dual, await outputs('DDDH')), isFalse);
        expect(listEquals(dual, await outputs('DHH')), isFalse);
        expect(listEquals(dual, await outputs('DDHH')), isTrue);
      }
      const back = Size(244, 244);
      final plate1 = await face(
        Finish.boardBack,
        back,
        'motherboard',
        label: '96|79|4|191',
      );
      final plate2 = await face(
        Finish.boardBack,
        back,
        'motherboard',
        label: '118|79|8|191',
      );
      expect(listEquals(plate1, plate2), isFalse);
      expect(
        listEquals(
          plate1,
          await face(
            Finish.motherboard,
            back,
            'motherboard',
            label: '96|79|4|191',
          ),
        ),
        isFalse,
      );
    });
  });
}
