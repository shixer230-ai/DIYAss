import 'package:diy_helper/assembly/assembly_model.dart';
import 'package:diy_helper/assembly/assembly_painter.dart';
import 'package:diy_helper/assembly/assembly_style.dart';
import 'package:diy_helper/assembly/geometry.dart';
import 'package:diy_helper/assembly/viewport.dart';
import 'package:diy_helper/data/default_plans.dart';
import 'package:diy_helper/assembly/assembly_catalog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AssemblyGeometry scene;
  late GlobalKey<AssemblyViewportState> key;
  final style = AssemblyStyle.initial();

  setUp(() {
    key = GlobalKey<AssemblyViewportState>();
    scene = AssemblyGeometry(
      AssemblyModel.fromPlan(kDefaultPlans.first, assemblyCatalog),
    );
  });

  Future<AssemblyPainter> view(
    WidgetTester t, {
    bool orbit = false,
    bool exploded = false,
    bool reduced = false,
    String? isolate,
    AssemblyStyle? look,
    Set<String>? visible,
  }) async {
    await t.pumpWidget(
      MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: AssemblyViewport(
            key: key,
            geometry: scene,
            visible: visible ?? (isolate == null ? {...scene.keys} : {isolate}),
            style: look ?? style,
            selected: null,
            design: !exploded,
            orbit: orbit,
            exploded: exploded,
            isolate: isolate,
            onPick: (_) {},
          ),
        ),
      ),
    );
    return current(t);
  }

  testWidgets('转台旋转后单看显卡应正对风扇，退出时恢复整机的角度和缩放', (t) async {
    await view(t, orbit: true);
    key.currentState!.zoomBy(1.5);
    await t.pump(const Duration(milliseconds: 4500));
    final original = current(t).camera;
    expect(original.yaw, greaterThan(1.5));
    final single = await view(t, isolate: 'gpu');
    expect(single.camera.yaw, closeTo(0.23, 1e-6));
    expect(single.camera.pitch, lessThan(-1));
    final restored = await view(t);
    expect(restored.camera.yaw, closeTo(original.yaw, 1e-6));
    expect(restored.camera.scale, closeTo(original.scale, 1e-6));
  });

  testWidgets('单看期间启动转台后返回整机，旋转量只属于配件', (t) async {
    final before = await view(t);
    await view(t, isolate: 'gpu', orbit: true);
    await t.pump();
    await t.pump(const Duration(seconds: 3));
    final after = await view(t);
    expect(after.camera.yaw, closeTo(before.camera.yaw, 1e-6));
    expect(after.camera.pitch, closeTo(before.camera.pitch, 1e-6));
  });

  testWidgets('只调背景角度时不重绘硬件，显卡颜色和隐藏范围变化时正常重绘', (t) async {
    final first = await view(t);
    final changed = await view(
      t,
      look: style.copyWith(studio: Studio.blend, backdropAngle: 217),
    );
    expect(changed.shouldRepaint(first), isFalse);
    expect(changed.camera, same(first.camera));
    final recolored = await view(
      t,
      look: changed.style.recolor('gpu', const Color(0xFF00AACA)),
    );
    expect(recolored.shouldRepaint(changed), isTrue);
    expect(recolored.paintOrder, same(first.paintOrder));
    final hidden = await view(
      t,
      look: recolored.style,
      visible: {...scene.keys}..remove('gpu'),
    );
    expect(hidden.shouldRepaint(recolored), isTrue);
    expect(hidden.paintOrder, isNot(same(first.paintOrder)));
    expect(hidden.paintOrder.any((part) => part.key == 'gpu'), isFalse);
  });

  testWidgets('隐藏整套硬件时暂停转台，重新显示时从原角度继续', (t) async {
    await view(t, orbit: true);
    await t.pump(const Duration(seconds: 3));
    final yaw = current(t).camera.yaw;
    await view(t, orbit: true, visible: {});
    await t.pump();
    expect(t.binding.hasScheduledFrame, isFalse);
    await t.pump(const Duration(seconds: 4));
    final resumed = await view(t, orbit: true);
    expect(resumed.camera.yaw, closeTo(yaw, 1e-6));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(current(t).camera.yaw, greaterThan(yaw));
    await view(t);
  });

  testWidgets('单看带灯条的主板时继续灯效，切回无灯条主板后停止刷新', (t) async {
    final look = style.copyWith(mode: GlowMode.flow);
    scene = AssemblyGeometry(scene.model, boardDesign: BoardDesign.circuit);
    await view(t, isolate: 'motherboard', look: look);
    await t.pump(const Duration(milliseconds: 280));
    expect(current(t).phase, greaterThan(0));
    scene = AssemblyGeometry(scene.model, boardDesign: BoardDesign.classic);
    await view(t, isolate: 'motherboard', look: look);
    await t.pump();
    expect(t.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('分解过渡中打开系统减少动态效果时直接到达终点并停止动画', (t) async {
    await view(t);
    await view(t, exploded: true);
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    expect(current(t).camera.spread, inExclusiveRange(0, 1));
    final stopped = await view(t, exploded: true, reduced: true);
    expect(stopped.camera.spread, 1);
    await t.pump();
    expect(t.binding.hasScheduledFrame, isFalse);
  });
}

AssemblyPainter current(WidgetTester t) =>
    t
            .widget<CustomPaint>(
              find.byWidgetPredicate(
                (w) => w is CustomPaint && w.painter is AssemblyPainter,
              ),
            )
            .painter!
        as AssemblyPainter;
