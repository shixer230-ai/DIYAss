import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:diy_helper/assembly/assembly_model.dart';
import 'package:diy_helper/assembly/assembly_painter.dart';
import 'package:diy_helper/assembly/assembly_style.dart';
import 'package:diy_helper/assembly/geometry.dart';
import 'package:diy_helper/assembly/surfaces.dart';
import 'package:diy_helper/data/default_plans.dart';
import 'package:diy_helper/assembly/assembly_catalog.dart';
import 'package:diy_helper/models/build_plan.dart';
import 'package:diy_helper/pages/preview_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final plan = BuildPlan.fromJson(kDefaultPlans.first.toJson())
    ..set('cooler', previewCoolers.first);
  final scene = AssemblyGeometry(AssemblyModel.fromPlan(plan, assemblyCatalog));
  final palette = AssemblyStyle.forCase(scene.chassis.fanCount);
  const cell = Size(380, 410);

  late SurfaceLibrary library;
  setUp(() => library = SurfaceLibrary());
  tearDown(() => library.dispose());

  Future<Uint8List> render(
    Set<String> visible, {
    bool rear = false,
    bool wires = true,
    double spread = 0,
  }) async {
    final recorder = ui.PictureRecorder();
    final camera = scene.cameraFor(
      cell,
      yaw: rear ? -math.pi / 2 : 0.59,
      pitch: rear ? 0 : 0.2,
      spread: spread,
    );
    AssemblyPainter(
      camera: camera,
      geometry: scene,
      visible: visible,
      surfaces: library,
      scheme: const ColorScheme.light(),
      selected: null,
      style: palette.copyWith(cables: wires),
      guides: false,
    ).paint(Canvas(recorder), cell);
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      cell.width.toInt(),
      cell.height.toInt(),
    );
    final rgba = (await image.toByteData())!.buffer.asUint8List();
    image.dispose();
    picture.dispose();
    return rgba;
  }

  test('先装空机箱，再逐步装上主板、显卡和电源，背面接口依次出现', () async {
    final bare = await render({'case'}, rear: true);
    for (final part in ['motherboard', 'gpu', 'psu']) {
      final withPart = await render({'case', part}, rear: true);
      expect(listEquals(withPart, bare), isFalse, reason: part);
    }
    expect(listEquals(await render({'case'}, rear: true), bare), isTrue);
  });

  test('移开显卡或主板时不留下悬空线束，水冷管仍和散热器一起分解', () async {
    const subset = {'gpu', 'psu'};
    final connected = await render(subset);
    expect(listEquals(connected, await render(subset, wires: false)), isFalse);
    for (final keys in [
      subset,
      {'motherboard', 'psu'},
      scene.keys,
    ]) {
      final apart = await render(keys, spread: 0.12);
      expect(
        listEquals(apart, await render(keys, spread: 0.12, wires: false)),
        isTrue,
      );
    }
    final cooling = await render({'cooler'}, spread: 0.48);
    expect(
      listEquals(cooling, await render({'cooler'}, wires: false, spread: 0.48)),
      isTrue,
    );
    expect(scene.hoses, hasLength(2));
  });
}
