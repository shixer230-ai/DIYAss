import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:diy_helper/assembly/assembly_model.dart';
import 'package:diy_helper/assembly/assembly_style.dart';
import 'package:diy_helper/assembly/geometry.dart';
import 'package:diy_helper/assembly/projection.dart';
import 'package:diy_helper/assembly/style_code.dart';
import 'package:diy_helper/assembly/style_controller.dart';
import 'package:diy_helper/assembly/studio_photos.dart';
import 'package:diy_helper/data/default_plans.dart';
import 'package:diy_helper/assembly/assembly_catalog.dart';
import 'package:diy_helper/models/build_plan.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

PlanComponent _part(String type, String name) => PlanComponent(
  category: type,
  model: name,
  price: 0,
  brand: '',
  platform: '',
);

BuildPlan _sample() => BuildPlan.fromJson(kDefaultPlans.first.toJson());
AssemblyGeometry _geometry(BuildPlan plan) =>
    AssemblyGeometry(AssemblyModel.fromPlan(plan, assemblyCatalog));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('每个预设场景与显卡、主板样式可以跨方案复现，旧版配色码兼容', () {
    final first = AssemblyStyle.initial();
    final oldCode = StyleCode.encode(first);
    expect(oldCode, startsWith('DIY3D1-'));
    expect(StyleCode.decode(oldCode)!.toJson(), first.toJson());
    for (final studio in Studio.values.where((s) => s != Studio.photo)) {
      for (final gpu in GpuDesign.values) {
        for (final board in BoardDesign.values) {
          final style = first.copyWith(
            studio: studio,
            gpuDesign: gpu,
            boardDesign: board,
            backdrop: 0x123FAC,
            glass: true,
            verticalGpu: true,
            fanCount: 1,
          );
          final code = StyleCode.encode(style);
          expect(
            code,
            startsWith(studio == Studio.blend ? 'DIY3D3-' : 'DIY3D2-'),
          );
          expect(StyleCode.decode(code)!.toJson(), style.toJson());
          expect(
            AssemblyStyle.fromJson(style.toJson()).toJson(),
            style.toJson(),
          );
        }
      }
    }
    final image = first.copyWith(
      studio: Studio.photo,
      photoId: '1234567890123456',
      photoDim: 0.76,
      photoX: 0.41,
      photoY: -0.76,
      photoScale: 2.6,
      photoBlur: 12,
      nameplate: '私人',
    );
    expect(StyleCode.encode(image), oldCode);
    expect(AssemblyStyle.fromJson(image.toJson()).toJson(), image.toJson());
    final bounded = AssemblyStyle.fromJson({
      'photoX': 2.5,
      'photoY': -1.5,
      'photoScale': -3,
      'photoBlur': 18,
      'backdropAngle': double.nan,
    });
    expect(bounded.photoX, 1);
    expect(bounded.photoY, -1);
    expect(bounded.photoScale, 1);
    expect(bounded.photoBlur, 14);
    expect(bounded.backdropAngle, 120);
    expect(
      AssemblyStyle.fromJson({'photoId': '../../photos/1', 'studio': 'photo'})
          .studio,
      Studio.auto,
    );
  });

  test('相册副本仅在没有方案或收藏引用时移除，不处理外部文件', () async {
    final folder = await Directory.systemTemp.createTemp('assembly_photos_');
    final photos = StudioPhotos(directory: folder);
    final store = AssemblyStyleStore(photos: photos);
    final original = File('${folder.path}/selected.png');
    final rec = PictureRecorder();
    Canvas(rec).drawColor(const Color(0xFF314672), BlendMode.src);
    final picture = rec.endRecording();
    final image = await picture.toImage(24, 24);
    final data = await image.toByteData(format: ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    await original.writeAsBytes(data!.buffer.asUint8List());
    final id = await photos.save(XFile(original.path));
    final saved = await photos.file(id);
    addTearDown(() async {
      if (await saved.exists()) await saved.delete();
      if (await saved.parent.exists()) await saved.parent.delete();
      await original.delete();
      await folder.delete();
    });
    expect(saved.path, isNot(original.path));
    expect(await saved.readAsBytes(), await original.readAsBytes());
    expect(photos.file('../selected.png'), throwsFormatException);
    final look = AssemblyStyle.initial().copyWith(
      studio: Studio.photo,
      photoId: id,
    );
    await store.save('chat_guest_a', look);
    await store.duplicate('chat_guest_a', 'b');
    await store.prunePreviews('chat_guest_', {'a'});
    expect((await store.load('chat_guest_a')).photoId, id);
    await store.prunePreviews('chat_guest_', {});
    expect((await store.load('chat_guest_a')).photoId, isEmpty);
    expect((await store.load('b')).photoId, id);
    expect(await saved.exists(), isTrue);
    await store.saveFavorites({'共享': look});
    await store.remove('b');
    expect(await saved.exists(), isTrue);
    final editor = StyleController('c', store: store);
    await editor.load();
    editor.removeFavorite('共享');
    editor.dispose();
    await editor.saved;
    expect(await saved.exists(), isFalse);
    expect(await original.exists(), isTrue);
  });

  test('型号决定默认外形，手动样式不改清单和实际板型', () {
    final plan = _sample()..set('gpu', _part('显卡', '涡轮显卡'));
    final model = _geometry(plan).model;
    expect(AssemblyGeometry(model).gpuDesign, GpuDesign.blower);
    expect(GpuDesign.auto.resolve('RTX 5060 ITX'), GpuDesign.mini);
    expect(GpuDesign.auto.resolve('DUAL 4060'), GpuDesign.dual);
    expect(GpuDesign.auto.resolve('被动散热 无风扇').fans, 0);
    expect(BoardDesign.auto.resolve('胡桃木饰'), BoardDesign.walnut);
    final widths = <double>{};
    for (final gpu in GpuDesign.values.skip(1)) {
      final geometry = AssemblyGeometry(model, gpuDesign: gpu);
      final shroud = geometry.solids.singleWhere(
        (s) => s.faces[Face.side] == Finish.graphics,
      );
      expect(shroud.size.x, gpu.length);
      expect(shroud.size.y, gpu.thickness);
      widths.add(shroud.size.x);
    }
    expect(widths, hasLength(GpuDesign.values.length - 1));
    for (final board in BoardDesign.values.skip(1)) {
      final geo = AssemblyGeometry(model, boardDesign: board);
      expect(geo.model.boardType, 'M-ATX');
      expect(geo.model.plan['gpu']!.model, '涡轮显卡');
      expect(
        geo.solids
            .firstWhere((s) => s.faces[Face.side] == Finish.motherboard)
            .size
            .y,
        244,
      );
    }
  });

  test('点机箱扇面可独立调色，不影响普通整机的选件命中', () {
    final geo = _geometry(_sample());
    final camera = geo.cameraFor(
      const Size(360, 390),
      yaw: math.pi / 2,
      pitch: 0,
    );
    final front = geo.solids.singleWhere(
      (s) => s.faces[Face.front] == Finish.intake,
    );
    final local = camera.project(
      front.center + Vec3.right * (front.size.x / 2),
    );
    expect(geo.hitTest(local, camera, geo.keys), 'case');
    expect(geo.hitTest(local, camera, geo.keys, designFanCount: 3), 'fans');
    expect(geo.hitTest(local, camera, geo.keys, designFanCount: 0), 'case');
  });

  test('配色码可传递独立灯色和外观参数，不携带铭牌或方案信息', () {
    var style = AssemblyStyle.initial().copyWith(
      mode: GlowMode.breathe,
      intensity: 0.531,
      speed: 2.49,
      fanCount: 2,
      verticalGpu: true,
      rotateFans: true,
      cables: false,
      glass: true,
      studio: Studio.night,
      nameplate: '私人铭牌',
      unlit: {'gpu', 'ram'},
    );
    final key = AssemblyStyle.lightKey('lightA', 'gpu');
    style = style.recolor(key, const Color(0xFFCA9891));
    expect(style.lightColor('lightA', 'gpu'), const Color(0xFFCA9891));
    expect(style.lightColor('lightB', 'gpu'), style.color('lightB'));
    expect(style.lightColor('lightA', 'ram'), style.color('lightA'));
    expect(
      style.syncLights('gpu').lightColor('lightA', 'gpu'),
      style.color('lightA'),
    );
    for (final zone in lightZones.keys) {
      for (final channel in ['lightA', 'lightB']) {
        style = style.recolor(
          AssemblyStyle.lightKey(channel, zone),
          const Color(0xFF22D81A),
        );
      }
    }
    final code = StyleCode.encode(style);
    expect(code.length, lessThanOrEqualTo(112));
    final blend = style.copyWith(
      nameplate: '',
      studio: Studio.blend,
      backdrop: 0xE4D688,
      backdropEnd: 0x372CEC,
      backdropAngle: 346,
    );
    final blendCode = StyleCode.encode(blend);
    expect(blendCode.length, 114);
    expect(StyleCode.decode(blendCode)!.toJson(), blend.toJson());
    expect(
      StyleCode.decode(blendCode.replaceFirst('DIY3D3', 'DIY3D2')),
      isNull,
    );
    expect(code, StyleCode.encode(style.copyWith(nameplate: '')));
    expect(
      StyleCode.decode(' $code ')!.toJson(),
      style.copyWith(nameplate: '').toJson(),
    );
    expect(AssemblyStyle.fromJson(style.toJson()).toJson(), style.toJson());
    expect(style.syncLights().colors, finishPresets.first.palette);
    for (final bad in [
      '',
      'DIY3D1-AAAA',
      'DIY3D1-////',
      'DIY3D2-abc',
      code.substring(0, code.length - 1),
      '${code}Q',
      code + code,
    ]) {
      expect(StyleCode.decode(bad), isNull);
    }
  });

  test('竖装显卡、机箱铭牌只改变外观，清单和金额不变', () {
    final plan = _sample();
    final before = plan.toJson();
    final model = AssemblyModel.fromPlan(plan, assemblyCatalog);
    final horizontal = AssemblyGeometry(model);
    final vertical = AssemblyGeometry(
      model,
      verticalGpu: true,
      nameplate: '冰海',
    );
    expect(horizontal.keys, vertical.keys);
    expect(
      vertical.solids.where((s) => s.inscription == '冰海').single.key,
      'case',
    );
    expect(
      vertical.solids.any((s) => s.faces[Face.side] == Finish.graphicsFans),
      isTrue,
    );
    expect(
      horizontal.solids.any((s) => s.faces[Face.side] == Finish.graphicsFans),
      isFalse,
    );
    expect(model.plan.toJson(), before);
    expect(AssemblyStyle.validNameplate('含\n换行'), isFalse);
    expect(AssemblyStyle.validNameplate('字' * 15), isFalse);
    expect(
      AssemblyStyle.fromJson({'nameplate': 'abc\u202Edef'}).nameplate,
      isEmpty,
    );
  });

  test('默认方案的模型、型号、条数与清单一致，不虚构未选的散热', () {
    final plan = _sample();
    final original = jsonEncode(plan.toJson());
    final geometry = _geometry(plan);
    final model = geometry.model;
    expect(model.installed.map((e) => e.key), [
      'case',
      'motherboard',
      'cpu',
      'ram',
      'storage:0',
      'psu',
      'gpu',
    ]);
    expect(geometry.keys, model.installed.map((p) => p.key).toSet());
    expect(model.part('storage:0').drive, DriveMount.m2);
    expect(model.part('cpu').model, contains('i7-14700K'));
    expect(model.part('cpu').position, contains('LGA1700'));
    expect(model.part('cpu').price, contains('参考价'));
    expect(geometry.solids.where((s) => s.key == 'ram'), hasLength(2));
    expect(
      geometry.solids.map((s) => s.inscription),
      containsAll(['750W', 'RTX 4070 SUPER']),
    );
    expect(jsonEncode(plan.toJson()), original);
  });

  test('无 CPU 的预填原装散热不凭空悬浮，散片则提示核对散热器', () {
    final plan = BuildPlan()..set('cooler', _part('散热', kStockCoolerModel));
    expect(_geometry(plan).keys, isEmpty);
    plan.set('cpu', _part('CPU', '锐龙 7 9700X 散片'));
    final mesh = _geometry(plan);
    expect(mesh.model.stockCooler, isTrue);
    expect(mesh.model.part('cooler').warning, contains('散片'));
    expect(mesh.keys, {'cpu', 'cooler'});
    expect(mesh.model.part('cpu').price, contains('待'));
  });

  test('多盘按真实下标绑定，接口有歧义不标 SATA，超出 M.2 槽数有提示', () {
    final plan = _sample();
    plan.storages
      ..insert(0, _part('硬盘', 'SATA HDD 2TB'))
      ..add(_part('硬盘', '未命名 1TB'))
      ..add(_part('硬盘', 'M.2 SATA 256GB'))
      ..add(_part('硬盘', 'M.2 NVMe 512GB'));
    final geo = _geometry(plan);
    for (var i = 0; i < 5; i++) {
      final part = geo.model.part('storage:$i');
      expect(part.component, same(plan.storages[i]));
      expect(part.driveIndex, i);
      expect(geo.solids.where((s) => s.key == part.key), hasLength(1));
    }
    expect(geo.model.part('storage:0').drive, DriveMount.bay);
    expect(geo.model.part('storage:2').drive, DriveMount.unknown);
    expect(
      geo.solids.singleWhere((s) => s.key == 'storage:2').inscription,
      'DRIVE',
    );
    expect(geo.model.part('storage:3').drive, DriveMount.m2);
    expect(geo.model.part('storage:3').warning, isNull);
    expect(geo.model.part('storage:4').warning, contains('2 个 M.2'));
  });

  test('水冷、风冷和短卡形态有区别，年份和峰值不冒充额定功率', () {
    final plan = _sample()
      ..set('cooler', _part('散热', '360 一体式水冷'))
      ..set('gpu', _part('显卡', 'RTX 5060 Ti 双风扇'))
      ..set('psu', _part('电源', '2025版 峰值1000W'));
    var geo = _geometry(plan);
    expect(geo.model.liquid, isTrue);
    expect(
      geo.solids
          .singleWhere((s) => s.faces[Face.bottom] == Finish.radiator)
          .size
          .x,
      greaterThan(320),
    );
    expect(
      geo.solids.singleWhere((s) => s.inscription == 'RTX 5060 TI').size.x,
      lessThan(230),
    );
    expect(geo.solids.singleWhere((s) => s.key == 'psu').inscription, 'PSU');
    plan.set('cooler', _part('散热', '风冷双塔'));
    plan.set('psu', _part('电源', '2025版 额定 650W'));
    geo = _geometry(plan);
    expect(geo.model.liquid, isFalse);
    expect(geo.solids.any((s) => s.faces[Face.front] == Finish.fan), isTrue);
    expect(geo.solids.singleWhere((s) => s.key == 'psu').inscription, '650W');
  });

  test('绕整机不同方向取景，分解过程及单件的每个角都在默认画面内', () {
    final plan = _sample()..set('cooler', _part('散热', '360 AIO'));
    plan.storages.add(_part('硬盘', 'SATA HDD 2TB'));
    final mesh = _geometry(plan);
    for (final size in [
      const Size(320, 170),
      const Size(390, 450),
      const Size(832, 320),
    ]) {
      for (final spread in [0.0, 0.35, 1.0]) {
        for (var i = 0; i < 12; i++) {
          for (final focus in <String?>[null, 'cpu', 'cooler', 'gpu']) {
            final camera = mesh.cameraFor(
              size,
              yaw: math.pi * i / 6,
              pitch: (i % 5 - 2) * 0.7,
              spread: spread,
              isolate: focus,
            );
            final frame = Offset.zero & size;
            for (final s in mesh.place(
              spread,
              focus == null ? mesh.keys : {focus},
            )) {
              final b = s.box;
              for (final x in [b.low.x, b.high.x]) {
                for (final y in [b.low.y, b.high.y]) {
                  for (final z in [b.low.z, b.high.z]) {
                    final point = camera.project(Vec3(x, y, z));
                    if (!frame.contains(point)) {
                      fail('$focus ${s.key} $point beyond $frame');
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  });

  test('按深度选中最近实体，隐藏遮挡物后可点 CPU，背景命中为空', () {
    final plan = _sample()..set('cooler', _part('散热', '塔式风冷'));
    final mesh = _geometry(plan);
    final camera = mesh.cameraFor(const Size(375, 500), yaw: 0, pitch: 0);
    final cpu = mesh.solids.firstWhere((s) => s.key == 'cpu').center;
    final point = camera.project(cpu);
    expect(mesh.hitTest(point, camera, mesh.keys), 'cooler');
    expect(
      mesh.hitTest(point, camera, {...mesh.keys}..remove('cooler')),
      'cpu',
    );
    expect(mesh.hitTest(Offset.zero, camera, mesh.keys), isNull);
    final exploded = mesh.cameraFor(const Size(395, 300), spread: 1);
    expect(
      mesh.hitTest(exploded.project(cpu + mesh.offsets['cpu']!), exploded, {
        'cpu',
      }),
      'cpu',
    );
    final rear = mesh.cameraFor(const Size(390, 410), yaw: math.pi, pitch: 0);
    expect(mesh.hitTest(rear.project(cpu), rear, mesh.keys), 'case');
  });

  test('每套预设都有完整分区，随机主题保留硬件和灯效设置', () {
    final original = AssemblyStyle.initial().copyWith(
      glass: true,
      mode: GlowMode.flow,
      fanCount: 1,
    );
    expect(finishPresets.length, greaterThanOrEqualTo(12));
    for (final p in finishPresets) {
      expect(p.palette.keys, containsAll([...zones.keys, 'lightA', 'lightB']));
      expect(original.copyWith(colors: p.palette).presetName, p.name);
    }
    final random = math.Random(33);
    final styles = List.generate(8, (_) => original.randomPalette(random));
    expect(styles.map((s) => s.colors['case']).toSet().length, greaterThan(5));
    for (final style in styles) {
      expect(style.glass, isTrue);
      expect(style.moving, isTrue);
      expect(style.fanCount, 1);
      expect(AssemblyStyle.fromJson(style.toJson()).toJson(), style.toJson());
    }
    expect(original.copyWith(unlit: lightZones.keys.toSet()).moving, isFalse);
  });

  test('损坏的本机颜色、灯效和参数安全退回默认值或边界', () async {
    SharedPreferences.setMockInitialValues({
      'assembly_style_v2.guest.look.broken': '{bad json',
    });
    expect(
      (await AssemblyStyleStore().load('broken')).presetName,
      finishPresets.first.name,
    );
    final style = AssemblyStyle.fromJson({
      'colors': {'gpu': 0x123456, 'case': -1, 'psu': 'invalid', 'extra': 2},
      'intensity': 5,
      'speed': double.nan,
      'fanCount': -2,
      'mode': 'unknown',
      'unlit': ['gpu', 3, 'x'],
      'studio': 'unknown',
    });
    expect(style.colors['case'], finishPresets.first.frame);
    expect(style.colors['gpu'], 0x123456);
    expect(style.colors.containsKey('extra'), isFalse);
    expect(style.intensity, 1);
    expect(style.speed, 1);
    expect(style.fanCount, 0);
    expect(style.unlit, {'gpu'});
    expect(style.mode, GlowMode.gradient);
  });

  test('调色拖动只产生一步撤销，撤销后新选择覆盖重做，每个方案单独记忆并共享收藏', () async {
    final a = StyleController('a');
    await a.load();
    final original = a.value;
    a.preview(a.value.copyWith(intensity: 0.3));
    a.preview(a.value.copyWith(intensity: 0.4));
    a.finishDrag();
    expect(a.canUndo, isTrue);
    a.undo();
    expect(a.value.toJson(), original.toJson());
    expect(a.canUndo, isFalse);
    a.redo();
    expect(a.value.intensity, 0.4);
    a.undo();
    a.commit(a.value.recolor('gpu', const Color(0xFF8034C1)));
    expect(a.canRedo, isFalse);
    a.favorite('桃紫');
    a.preview(a.value.copyWith(fanCount: 1));
    a.dispose();
    await a.saved;
    final b = StyleController('b');
    await b.load();
    expect(b.value.presetName, original.presetName);
    expect(b.favorites['桃紫']!.colors['gpu'], 0x8034C1);
    expect(b.favorites['桃紫']!.fanCount, 3);
    b.removeFavorite('桃紫');
    await b.saved;
    final again = StyleController('a');
    await again.load();
    expect(again.value.fanCount, 1);
    expect(again.value.colors['gpu'], 0x8034C1);
    expect(again.favorites, isEmpty);
    b.dispose();
    again.dispose();
  });
}
