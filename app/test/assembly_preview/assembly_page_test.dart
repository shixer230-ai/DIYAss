import 'dart:ui' as ui;

import 'package:diy_helper/assembly/assembly_painter.dart';
import 'package:diy_helper/assembly/assembly_style.dart';
import 'package:diy_helper/assembly/assembly_model.dart';
import 'package:diy_helper/assembly/design_panel.dart';
import 'package:diy_helper/assembly/drag_track.dart';
import 'package:diy_helper/assembly/geometry.dart';
import 'package:diy_helper/assembly/surfaces.dart';
import 'package:diy_helper/assembly/projection.dart';
import 'package:diy_helper/assembly/sliding_selection.dart'
    show SlidingSelection;
import 'package:diy_helper/assembly/style_code.dart';
import 'package:diy_helper/assembly/style_controller.dart';
import 'package:diy_helper/assembly/studio_backdrop.dart';
import 'package:diy_helper/data/default_plans.dart';
import 'package:diy_helper/assembly/assembly_catalog.dart';
import 'package:diy_helper/theme/app_theme.dart';
import 'package:diy_helper/models/build_plan.dart';
import 'package:diy_helper/pages/assembly_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Finder get _canvas => find.byKey(const ValueKey('assembly-canvas'));
AssemblyPainter _paint(WidgetTester t) =>
    t
            .widget<CustomPaint>(
              find.descendant(
                of: _canvas,
                matching: find.byWidgetPredicate(
                  (w) => w is CustomPaint && w.painter is AssemblyPainter,
                ),
              ),
            )
            .painter!
        as AssemblyPainter;

void _setSize(WidgetTester t, Size size) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
}

Future<void> _open(
  WidgetTester t, {
  Size size = const Size(390, 844),
  double font = 1,
  bool reduced = false,
  BuildPlan? plan,
}) async {
  _setSize(t, size);
  await t.pumpWidget(
    MaterialApp(
      theme: buildDarkTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(font),
          disableAnimations: reduced,
        ),
        child: child!,
      ),
      home: AssemblyPage(
        plan: plan ?? kDefaultPlans.first,
        library: assemblyCatalog,
        onEdit: (_) async => null,
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String text) async {
  await t.tap(find.text(text).hitTestable().first);
  await t.pumpAndSettle();
}

Future<void> _tool(WidgetTester t, String label) async {
  if (const {'隐藏机箱', '复位视角', '切换背景'}.contains(label)) {
    await t.tap(find.byTooltip('更多视图选项'));
    await t.pumpAndSettle();
    await _tap(t, label);
    return;
  }
  await t.tap(find.byTooltip(label));
  await t.pumpAndSettle();
}

Future<void> _pick(WidgetTester t, String key) async {
  final painter = _paint(t);
  final slot = painter.geometry
      .place(painter.camera.spread, painter.visible)
      .firstWhere((s) => s.key == key);
  await t.tapAt(
    t.getTopLeft(_canvas) + painter.camera.project(slot.box.center),
  );
  await t.pump(const Duration(milliseconds: 350));
  await t.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('常用配色直接选，全部配色可逐一应用，返回后保留当前项和撤销记录', (t) async {
    await _open(t);
    await _tap(t, '配色');
    Finder tile(FinishPreset p) =>
        find.byKey(ValueKey('design-preset-${p.name}'));
    int count() =>
        finishPresets.where((p) => tile(p).evaluate().isNotEmpty).length;
    final plan = _paint(t).geometry.model.plan;
    final before = plan.toJson();
    expect(count(), 8);
    expect(find.text('随机搭配'), findsNothing);
    expect(find.text('我的收藏').hitTestable(), findsOneWidget);
    await _tap(t, '白金');
    expect(_paint(t).style.presetName, '白金');
    await _tap(t, '全部配色');
    expect(count(), finishPresets.length);
    for (final preset in finishPresets) {
      final box = t.getRect(tile(preset));
      expect(box.width, greaterThanOrEqualTo(48));
      expect(box.height, greaterThanOrEqualTo(48));
      expect(tile(preset).hitTestable(), findsOneWidget, reason: preset.name);
      await _tap(t, preset.name);
      expect(_paint(t).style.colors, preset.palette);
    }
    final current = finishPresets.last;
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(count(), 8);
    expect(find.text(current.name).hitTestable(), findsOneWidget);
    expect(t.widget<Semantics>(tile(current)).properties.selected, isTrue);
    await _tool(t, '撤销配色');
    expect(
      _paint(t).style.presetName,
      finishPresets[finishPresets.length - 2].name,
    );
    await _tool(t, '重做配色');
    expect(_paint(t).style.presetName, current.name);
    await _tap(t, '全部配色');
    await _tap(t, '随机搭配');
    expect(_paint(t).style.colors, isNot(current.palette));
    await _tool(t, '撤销配色');
    await _tool(t, '返回配色套装');
    expect(_paint(t).style.colors, current.palette);
    expect(plan.toJson(), before);
    expect((await AssemblyStyleStore().load(plan.id)).colors, current.palette);
  });

  testWidgets('矮屏保留一排常用色和三个入口，大字横屏收藏与返回可用', (t) async {
    await _open(t, size: const Size(320, 568));
    t.view.padding = const FakeViewPadding(top: 28, bottom: 20);
    t.view.viewPadding = t.view.padding;
    await t.pumpAndSettle();
    await _tap(t, '配色');
    final panel = t.getRect(find.byType(DesignPanel));
    for (final name in ['曜石黑', '樱花粉', '全部配色', '整机搭配', '我的收藏']) {
      final f = find.text(name);
      expect(f.hitTestable(), findsOneWidget, reason: name);
      expect(t.getRect(f).bottom, lessThan(panel.bottom));
    }
    expect(find.text('极光紫'), findsNothing);
    await _tap(t, '全部配色');
    await t.ensureVisible(find.text('极夜'));
    await t.pumpAndSettle();
    await _tap(t, '极夜');
    await _tap(t, '套装');
    expect(find.text('极夜').hitTestable(), findsOneWidget);
    expect(_paint(t).style.presetName, '极夜');
    await _tap(t, '我的收藏');
    await _open(t, size: const Size(480, 320), font: 1.65);
    expect(find.text('我的收藏'), findsOneWidget);
    expect(find.byTooltip('收藏当前配色').hitTestable(), findsOneWidget);
    await _tool(t, '返回配色套装');
    expect(find.text('极夜').hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('不同高度和字体下套装操作保持完整，拉高面板可直接选更多颜色', (t) async {
    for (final (size, scale) in [
      (const Size(320, 698), 1.0),
      (const Size(360, 720), 1.0),
      (const Size(360, 742), 1.35),
      (const Size(390, 844), 2.0),
      (const Size(480, 320), 1.65),
      (const Size(390, 844), 1.0),
    ]) {
      await _open(t, size: size, font: scale);
      t.view.padding = FakeViewPadding(
        top: size.height >= 500 ? 28 : 18,
        bottom: 20,
      );
      t.view.viewPadding = t.view.padding;
      await t.pumpAndSettle();
      await _tap(t, '配色');
      final viewport = t.getRect(
        find.descendant(
          of: find.byType(DesignPanel),
          matching: find.byType(SingleChildScrollView),
        ),
      );
      for (final action in ['全部配色', '整机搭配', '我的收藏']) {
        final button = find.ancestor(
          of: find.text(action),
          matching: find.byType(TextButton),
        );
        final rect = t.getRect(button);
        expect(rect.height, greaterThanOrEqualTo(48));
        expect(
          rect.bottom,
          lessThanOrEqualTo(viewport.bottom + .01),
          reason: '$action $size $scale',
        );
        expect(button.hitTestable(), findsOneWidget);
      }
      expect(t.takeException(), isNull);
    }
    final handle = find.byKey(const ValueKey('design-resize'));
    expect(find.text('深海蓝'), findsNothing);
    await t.drag(handle, const Offset(0, -156));
    await t.pumpAndSettle();
    await _tap(t, '深海蓝');
    await t.drag(handle, const Offset(0, 320));
    await t.pumpAndSettle();
    expect(find.text('深海蓝').hitTestable(), findsOneWidget);
    expect(_paint(t).style.presetName, '深海蓝');
    expect(find.text('我的收藏').hitTestable(), findsOneWidget);
  });

  testWidgets('部件选色只显示一次目标，微调和全屏返回后仍能看到同一部件', (t) async {
    await _open(t);
    await _tap(t, '配色');
    await _tap(t, '部件');
    expect(find.text('机箱'), findsOneWidget);
    expect(find.text('#2D3543'), findsNothing);
    expect(find.byType(SelectionSlider), findsNothing);
    final strip = find.byKey(const ValueKey('design-parts'));
    await t.drag(strip, const Offset(-620, 0));
    await t.pumpAndSettle();
    await _tap(t, '线材');
    final before = _paint(t).style;
    await _tool(t, '#D5253D');
    expect(_paint(t).style.colors, {...before.colors, 'cables': 0xD5253D});
    await _tool(t, '自定义颜色');
    expect(find.text('#D5253D'), findsOneWidget);
    expect(find.byType(SelectionSlider), findsNWidgets(3));
    await _tool(t, '全屏查看');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('#D5253D'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('#D5253D'), findsNothing);
    expect(find.text('线材').hitTestable(), findsOneWidget);
    await _tap(t, '灯光');
    await _tap(t, '部件');
    expect(find.text('线材').hitTestable(), findsOneWidget);
    t.view.physicalSize = const Size(480, 320);
    await t.pumpAndSettle();
    expect(find.text('线材').hitTestable(), findsOneWidget);
    await _tool(t, '撤销配色');
    expect(_paint(t).style.toJson(), before.toJson());
    expect(t.takeException(), isNull);
  });

  testWidgets('配色栏横滑切换，竖向调高后拖动灯光选项不改变面板尺寸', (t) async {
    await _open(t);
    await _tap(t, '配色');
    final panel = find.byType(DesignPanel);
    final resize = find.byKey(const ValueKey('design-resize'));
    final original = t.getSize(panel).height;
    final start = t.getCenter(find.text('套装'));
    final target = t.getCenter(find.text('灯光'));
    final g = await t.startGesture(start);
    await g.moveTo(target);
    await t.pump();
    expect(find.text('全局'), findsNothing);
    await g.up();
    await t.pumpAndSettle();
    expect(find.text('全局'), findsOneWidget);
    expect(t.getSize(panel).height, original);
    await t.drag(resize, const Offset(0, -135));
    await t.pumpAndSettle();
    final tall = t.getSize(panel).height;
    expect(tall, greaterThan(original + 60));
    expect(t.getSize(_canvas).height, greaterThan(48));
    Finder item(String name) => find.text(name).hitTestable().first;
    final first = t.getCenter(item('渐变'));
    final second = t.getCenter(item('常亮'));
    await t.dragFrom(first, second - first);
    await t.pumpAndSettle();
    expect(_paint(t).style.mode, GlowMode.solid);
    expect(t.getSize(panel).height, tall);
    await t.drag(resize, const Offset(0, 280));
    await t.pumpAndSettle();
    expect(t.getSize(panel).height, lessThan(original));
    expect(_paint(t).style.mode, GlowMode.solid);
    expect(t.takeException(), isNull);
  });

  testWidgets('横屏和窄屏灯光面板可直接拖亮度，灯色入口仍可用', (t) async {
    await _open(t, size: const Size(844, 390));
    t.view.padding = const FakeViewPadding(top: 28, bottom: 20);
    t.view.viewPadding = t.view.padding;
    await t.pumpAndSettle();
    await _tap(t, '配色');
    await _tap(t, '灯光');
    for (final size in [const Size(844, 390), const Size(320, 568)]) {
      t.view.physicalSize = size;
      await t.pumpAndSettle();
      final slider = find.byKey(const ValueKey('design-slider-亮度'));
      expect(slider.hitTestable(), findsOneWidget);
      expect(
        t.getRect(slider).bottom,
        lessThanOrEqualTo(t.getRect(find.byType(DesignPanel)).bottom),
      );
      expect(find.byTooltip('灯色一').hitTestable(), findsOneWidget);
      await t.tap(slider);
      await t.pumpAndSettle();
      expect(_paint(t).style.intensity, closeTo(0.5, 0.01));
    }
    await _tool(t, '灯色二');
    expect(find.text('全局灯色二'), findsOneWidget);
  });

  testWidgets('斜着上下移动面板时不触发横向选项', (t) async {
    await _open(t);
    await _tap(t, '配色');
    final panel = find.byType(DesignPanel);
    final before = t.getSize(panel).height;
    final g = await t.startGesture(t.getCenter(find.text('灯光')));
    await g.moveBy(const Offset(6, -20));
    await t.pump();
    await g.moveBy(const Offset(14, -100));
    await g.up();
    await t.pumpAndSettle();
    expect(t.getSize(panel).height, greaterThan(before + 48));
    expect(find.text('整机搭配'), findsOneWidget);
  });

  testWidgets('从调色条竖向滑动会滚动面板，不能误调颜色', (t) async {
    await _open(t);
    await _tap(t, '配色');
    await _tap(t, '部件');
    await _tool(t, '自定义颜色');
    final slider = find.byKey(const ValueKey('design-slider-饱和'));
    final old = t.getCenter(slider);
    final color = _paint(t).style.color('case');
    final g = await t.startGesture(old);
    await g.moveBy(const Offset(7, -27));
    await t.pump();
    await g.moveBy(const Offset(6, -59));
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect(t.getCenter(slider).dy, lessThan(old.dy));
    expect(_paint(t).style.color('case'), color);
  });

  testWidgets('小屏大字体下分解和调色仍有足够的横向行程', (t) async {
    await _open(t, size: const Size(320, 640), font: 2, reduced: true);
    await _tap(t, '分解');
    final bar = find.byKey(const ValueKey('assembly-spread'));
    expect(t.getSize(bar).width, greaterThanOrEqualTo(108));
    await _tap(t, '配色');
    await _tap(t, '部件');
    await _tool(t, '自定义颜色');
    for (final name in ['色相', '饱和', '明度']) {
      final slider = find.byKey(ValueKey('design-slider-$name'));
      expect(t.getSize(slider).width, greaterThanOrEqualTo(108));
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('灯光选中块有间隔，保留两排完整触控高度', (t) async {
    await _open(t);
    await _tap(t, '配色');
    await _tap(t, '灯光');
    Rect bounds(String head) {
      final row = find.byKey(ValueKey('design-row-$head'));
      expect(t.getSize(row).height, greaterThanOrEqualTo(48));
      return t.getRect(
        find.byWidget(t.widget<SlidingSelection>(row).indicator),
      );
    }

    final upper = bounds('渐变'), lower = bounds('全局');
    expect(lower.top - upper.bottom, greaterThanOrEqualTo(12));
    expect(lower.height, upper.height);
    await _tap(t, '常亮');
    expect(bounds('渐变').center.dx, closeTo(t.getCenter(find.text('常亮')).dx, 1));
  });

  testWidgets('按住调色条实时预览，松手后整段只撤销一次', (t) async {
    await _open(t);
    await _tap(t, '配色');
    await _tap(t, '部件');
    for (final hex in ['#16191F', '#F37E38', '#302238']) {
      expect(find.byTooltip(hex).hitTestable(), findsOneWidget);
    }
    await _tool(t, '自定义颜色');
    final original = _paint(t).style;
    final range = find.byKey(const ValueKey('design-slider-明度'));
    final rect = t.getRect(range);
    final init = _paint(t).geometry;
    final drag = await t.startGesture(rect.center);
    final values = <int>{};
    for (final delta in [15.0, 44.0, 30.0, -50.0]) {
      await drag.moveTo(rect.center + Offset(delta, 0));
      await t.pump(const Duration(milliseconds: 8));
      expect(t.getRect(range), rect);
      expect(_paint(t).geometry, same(init));
      final value = _paint(t).style.color('case');
      values.add(value.toARGB32());
      expect(
        t.widget<SelectionSlider>(range).value,
        closeTo(HSVColor.fromColor(value).value, .005),
      );
    }
    expect(values.length, 4);
    await drag.up();
    await t.pumpAndSettle();
    expect(_paint(t).style.toJson(), isNot(original.toJson()));
    await _tool(t, '撤销配色');
    expect(_paint(t).style.toJson(), original.toJson());
  });

  testWidgets('拖往分解距离两端，轨道不随百分比变宽或挪动', (t) async {
    await _open(t);
    await _tap(t, '分解');
    final track = find.byKey(const ValueKey('assembly-spread'));
    final rect = t.getRect(track);
    final g = await t.startGesture(rect.center);
    for (final prop in [.1, .01, .5, .98, 1.0, 0.0, .8]) {
      await g.moveTo(
        Offset(rect.left + 20 + (rect.width - 40) * prop, rect.center.dy),
      );
      await t.pump(const Duration(milliseconds: 8));
      expect(t.getRect(track), rect);
      expect(_paint(t).camera.spread, closeTo(prop, .001));
      expect(find.text('${(prop * 100).round()}%'), findsOneWidget);
    }
    await g.up();
    await t.pumpAndSettle();
    await _pick(t, 'motherboard');
    expect(_paint(t).selected, 'motherboard');
  });

  test('单风扇短卡在隔仓上方，正向观察时下沿不会被隔仓网格遮挡', () {
    final surfaces = SurfaceLibrary();
    addTearDown(surfaces.dispose);
    final plan = BuildPlan.fromJson(kDefaultPlans.first.toJson());
    plan.set(
      'cooler',
      const PlanComponent(
        category: '散热',
        brand: '',
        model: '单塔风冷',
        price: 0,
        platform: '',
      ),
    );
    final geo = AssemblyGeometry(
      AssemblyModel.fromPlan(plan, assemblyCatalog),
      gpuDesign: GpuDesign.mini,
      boardDesign: BoardDesign.classic,
      verticalGpu: true,
      nameplate: 'MINT',
    );
    for (final yaw in [0.05, 0.35, 0.52, 0.7]) {
      final scene = AssemblyPainter(
        camera: geo.cameraFor(const Size(394, 405), yaw: yaw, pitch: 0.17),
        geometry: geo,
        visible: geo.keys,
        surfaces: surfaces,
        scheme: const ColorScheme.light(),
        selected: null,
        style: AssemblyStyle.initial(),
      );
      final list = scene.paintOrder;
      final deck = list.indexWhere(
        (s) => s.key == 'case' && s.solid.faces[Face.top] == Finish.grille,
      );
      final fan = list.indexWhere(
        (s) => s.solid.faces[Face.side] == Finish.graphicsFans,
      );
      expect(deck, greaterThanOrEqualTo(0));
      expect(fan, greaterThan(deck));
    }
  });

  testWidgets('画面上的背景入口和配色页同步，纯色可自定义、撤销，保存后回读', (t) async {
    await _open(t);
    await _tool(t, '切换背景');
    expect(find.text('自选纯色'), findsOneWidget);
    for (final studio in Studio.values.where(
      (s) => s != Studio.photo && s != Studio.solid && s != Studio.blend,
    )) {
      await t.ensureVisible(find.text(studio.label));
      await t.pumpAndSettle();
      await _tap(t, studio.label);
      expect(_paint(t).style.studio, studio);
    }
    await _tap(t, '背景');
    await _tap(t, '自选纯色');
    await _tap(t, '#35445C');
    await t.enterText(find.byType(TextField), '#9AC0DB');
    await _tap(t, '确定');
    expect(_paint(t).style.backdrop, 0x9AC0DB);
    expect(_paint(t).style.studio, Studio.solid);
    await _tool(t, '撤销配色');
    expect(_paint(t).style.backdrop, 0x35445C);
    await _tool(t, '重做配色');
    expect(
      (await AssemblyStyleStore().load(kDefaultPlans.first.id)).backdrop,
      0x9AC0DB,
    );
  });

  testWidgets('自选渐变可对调、输入颜色和更改方向，撤销一次还原整次拖动', (t) async {
    await _open(t);
    await _tool(t, '切换背景');
    await _tap(t, '双色渐变');
    expect(_paint(t).style.studio, Studio.blend);
    await _tap(t, '终点颜色');
    await _tap(t, '#B099EA');
    await t.enterText(find.byType(TextField), '#984BE4');
    await _tap(t, '确定');
    await _tool(t, '返回配色选项');
    await _tool(t, '对调渐变颜色');
    expect(_paint(t).style.backdrop, 0x984BE4);
    final initial = _paint(t).style;
    await t.drag(find.byType(SelectionSlider), const Offset(80, 0));
    await t.pumpAndSettle();
    expect(_paint(t).style.backdropAngle, greaterThan(initial.backdropAngle));
    await _tool(t, '撤销配色');
    expect(_paint(t).style.toJson(), initial.toJson());
    final saved = await AssemblyStyleStore().load(kDefaultPlans.first.id);
    expect(saved.toJson(), initial.toJson());
  });

  testWidgets('照片取景参数随方案保存，重置、移除和撤销均保留正确的照片引用', (t) async {
    _setSize(t, const Size(320, 480));
    final plan = kDefaultPlans.first;
    final model = AssemblyModel.fromPlan(plan, assemblyCatalog);
    final initial = AssemblyStyle.initial().copyWith(
      studio: Studio.photo,
      photoId: '1768523456789123',
    );
    final store = AssemblyStyleStore();
    await store.save(plan.id, initial);
    final controller = StyleController(plan.id, store: store);
    await controller.load();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (_, _) => DesignPanel(
              controller: controller,
              installed: {for (final part in model.installed) part.key},
              model: model,
              focus: null,
              onFocus: (_) {},
            ),
          ),
        ),
      ),
    );
    await _tap(t, '背景');
    await _tap(t, '调整取景');
    final sliders = find.byType(SelectionSlider);
    expect(sliders, findsNWidgets(5));
    for (var index = 0; index < 5; index++) {
      await t.drag(sliders.at(index), const Offset(52, 0));
      await t.pumpAndSettle();
    }
    final adjusted = controller.value;
    expect(adjusted.photoScale, greaterThan(1));
    expect(adjusted.photoX, isPositive);
    expect(adjusted.photoY, isPositive);
    expect(adjusted.photoDim, greaterThan(0.35));
    expect(adjusted.photoBlur, greaterThan(0));
    await controller.saved;
    expect((await store.load(plan.id)).toJson(), adjusted.toJson());
    expect(
      StyleCode.encode(adjusted),
      StyleCode.encode(AssemblyStyle.initial()),
    );
    await _tap(t, '重置取景');
    expect(controller.value.toJson(), initial.toJson());
    controller.undo();
    await t.pumpAndSettle();
    await _tool(t, '返回背景选项');
    await _tap(t, '移除照片');
    expect(controller.value.photoId, isEmpty);
    controller.undo();
    await t.pumpAndSettle();
    expect(controller.value.toJson(), adjusted.toJson());
    await t.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    await controller.saved;
    expect((await store.load(plan.id)).toJson(), adjusted.toJson());
  });

  testWidgets('取景平移到边缘并虚化后，横竖屏都没有露底', (t) async {
    final key = GlobalKey();
    const testPattern = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: ColoredBox(color: Color(0xFFFF0000))),
        Expanded(child: ColoredBox(color: Color(0xFF00FF00))),
        Expanded(child: ColoredBox(color: Color(0xFF0000FF))),
      ],
    );
    for (final size in [const Size(120, 60), const Size(60, 120)]) {
      for (final shift in [-1, 0, 1]) {
        await t.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: SizedBox.fromSize(
                size: size,
                child: RepaintBoundary(
                  key: key,
                  child: StudioPhotoFrame(
                    style: AssemblyStyle.initial().copyWith(
                      photoScale: 3,
                      photoX: shift.toDouble(),
                      photoY: -shift.toDouble(),
                      photoBlur: 3,
                    ),
                    child: testPattern,
                  ),
                ),
              ),
            ),
          ),
        );
        final boundary =
            key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final bytes = await t.runAsync(() async {
          final frame = await boundary.toImage();
          final data = await frame.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          frame.dispose();
          return data!;
        });
        final middle = (size.width * (size.height / 2) + size.width / 2)
            .floor();
        expect(bytes!.getUint8(middle * 4 + shift + 1), greaterThan(245));
        for (final index in [3, bytes.lengthInBytes - 1]) {
          expect(bytes.getUint8(index), greaterThan(245));
        }
      }
    }
  });

  testWidgets('预览每种显卡主板造型，快捷单看和跟随型号不会更换硬件', (t) async {
    await _open(t);
    final plan = _paint(t).geometry.model.plan;
    final before = plan.toJson();
    await _tap(t, '配色');
    await _tap(t, '外观');
    await _tap(t, '单看显卡');
    expect(_paint(t).visible, {'gpu'});
    expect(_paint(t).camera.pitch, lessThan(-1));
    for (final gpu in GpuDesign.values.skip(1)) {
      await t.ensureVisible(find.text(gpu.label));
      await t.pumpAndSettle();
      await _tap(t, gpu.label);
      expect(_paint(t).geometry.gpuDesign, gpu);
      expect(_paint(t).style.gpuDesign, gpu);
    }
    expect(
      (await AssemblyStyleStore().load(plan.id)).gpuDesign,
      GpuDesign.values.last,
    );
    await t.ensureVisible(find.text(GpuDesign.halo.label));
    await t.pumpAndSettle();
    await _tap(t, GpuDesign.halo.label);
    await _tap(t, '主板');
    expect(_paint(t).visible, {'motherboard'});
    for (final mb in BoardDesign.values.skip(1)) {
      await t.ensureVisible(find.text(mb.label));
      await t.pumpAndSettle();
      await _tap(t, mb.label);
      expect(_paint(t).geometry.boardDesign, mb);
    }
    await t.ensureVisible(find.text('跟随型号'));
    await t.pumpAndSettle();
    await _tap(t, '跟随型号');
    expect(_paint(t).style.boardDesign, BoardDesign.auto);
    await _tap(t, '返回整机');
    expect(_paint(t).visible, hasLength(7));
    expect(_paint(t).geometry.model.plan.toJson(), before);
    await _tap(t, '整机');
    expect(_paint(t).camera.yaw, AssemblyCamera.defaultYaw);
    final saved = await AssemblyStyleStore().load(plan.id);
    expect(saved.gpuDesign, GpuDesign.halo);
  });

  testWidgets('灯色独立、全屏保持上次面板，导入与撤销外观不改铭牌和硬件', (t) async {
    await _open(t);
    final total = _paint(t).geometry.model.plan.total;
    await _tap(t, '配色');
    await _tap(t, '外观');
    await _tap(t, '机箱');
    await _tap(t, '机箱铭牌');
    await t.enterText(find.byType(TextField), 'Aurora');
    await _tap(t, '确定');
    await _tap(t, '显卡');
    await _tap(t, '显卡竖装');
    expect(_paint(t).geometry.verticalGpu, isTrue);
    expect(_paint(t).geometry.nameplate, 'Aurora');
    await _tap(t, '灯光');
    await _tap(t, '显卡');
    await _tap(t, '灯色一');
    await t.ensureVisible(find.byTooltip('#FFACC8'));
    await t.pumpAndSettle();
    await _tool(t, '#FFACC8');
    expect(
      _paint(t).style.lightColor('lightA', 'gpu'),
      const Color(0xFFFFACC8),
    );
    await _tool(t, '全屏查看');
    await _tool(t, '退出全屏');
    expect(find.text('显卡灯色一'), findsOneWidget);
    final before = _paint(t).style;
    await _tap(t, '套装');
    await _tap(t, '我的收藏');
    await _tap(t, '导入配色码');
    await t.enterText(find.byType(TextField), 'DIY3D1-abc');
    await _tap(t, '应用');
    expect(find.textContaining('配色码无效'), findsOneWidget);
    final imported = AssemblyStyle(colors: finishPresets.last.palette);
    await t.enterText(find.byType(TextField), StyleCode.encode(imported));
    await _tap(t, '应用');
    expect(_paint(t).style.colors, imported.colors);
    expect(_paint(t).geometry.nameplate, 'Aurora');
    expect(_paint(t).geometry.verticalGpu, isFalse);
    await _tool(t, '撤销配色');
    expect(_paint(t).style.toJson(), before.toJson());
    expect(_paint(t).geometry.model.plan.total, total);
  });

  testWidgets('可直接点中部件、切换单件、隐藏机箱、切换分解和装配步骤', (t) async {
    await _open(t);
    expect(_paint(t).visible, hasLength(7));
    await _pick(t, 'cpu');
    expect(_paint(t).selected, 'cpu');
    expect(find.textContaining('LGA1700'), findsOneWidget);
    await _tap(t, '单看配件');
    expect(_paint(t).visible, {'cpu'});
    await _tap(t, '返回整机');
    await _tool(t, '隐藏机箱');
    expect(_paint(t).visible, isNot(contains('case')));
    await _tap(t, '分解');
    expect(_paint(t).camera.spread, 1);
    await _tap(t, '装配');
    expect(_paint(t).visible, {'case'});
    await _tool(t, '下一步');
    expect(_paint(t).visible, {'case', 'motherboard'});
    await _tool(t, '上一步');
    expect(_paint(t).selected, 'case');
    for (var i = 0; i < 6; i++) {
      await _tool(t, '下一步');
    }
    expect(_paint(t).selected, 'gpu');
    await _tool(t, '查看整机');
    expect(_paint(t).visible, hasLength(7));
    expect(_paint(t).selected, isNull);
  });

  testWidgets('按视角查看风扇、调节分解距离和临时隐藏不修改原方案', (t) async {
    await _open(t);
    final total = _paint(t).geometry.model.plan.total;
    await _tool(t, '切换视角');
    await _tap(t, '仰视风扇');
    expect(_paint(t).camera.pitch, lessThan(0));
    await _tap(t, '分解');
    const key = ValueKey('assembly-spread');
    await t.tap(find.byKey(key));
    await t.pumpAndSettle();
    expect(_paint(t).camera.spread, closeTo(0.5, 0.03));
    await _tap(t, 'CPU');
    await _tap(t, '隐藏');
    expect(_paint(t).visible, isNot(contains('cpu')));
    expect(find.textContaining('暂时隐藏 1 项'), findsOneWidget);
    await _tap(t, 'CPU');
    expect(_paint(t).visible, contains('cpu'));
    await _tool(t, '复位视角');
    expect(_paint(t).camera.spread, 1);
    expect(_paint(t).geometry.model.plan.total, total);
  });

  testWidgets('单指旋转、双指缩放、复位和全屏返回保留当前视角', (t) async {
    await _open(t);
    await t.drag(_canvas, const Offset(97, 43));
    await t.pumpAndSettle();
    final yaw = _paint(t).camera.yaw;
    final scale = _paint(t).camera.scale;
    expect(yaw, isNot(AssemblyCamera.defaultYaw));
    final center = t.getCenter(_canvas);
    final one = await t.startGesture(center - const Offset(40, 0));
    final two = await t.startGesture(center + const Offset(40, 0));
    for (var i = 0; i < 6; i++) {
      await one.moveBy(const Offset(-9, 0));
      await two.moveBy(const Offset(9, 0));
      await t.pump();
    }
    await one.up();
    await two.up();
    await t.pumpAndSettle();
    expect(_paint(t).camera.scale, greaterThan(scale * 1.35));
    await _tool(t, '全屏查看');
    expect(find.text('3D 装机'), findsNothing);
    expect(_paint(t).camera.yaw, closeTo(yaw, 0.01));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('3D 装机'), findsOneWidget);
    expect(_paint(t).camera.yaw, closeTo(yaw, 0.01));
    await _tool(t, '复位视角');
    expect(_paint(t).camera.yaw, AssemblyCamera.defaultYaw);
  });

  testWidgets('配色套装和选件直达调色，输入色值、撤销、重做、收藏并恢复', (t) async {
    await _open(t);
    await _tap(t, '配色');
    await _tap(t, '樱花粉');
    final pink = _paint(t).style;
    expect(pink.presetName, '樱花粉');
    await _pick(t, 'cpu');
    expect(find.byTooltip('自定义颜色'), findsOneWidget);
    await _tool(t, '自定义颜色');
    await _tap(t, '#B1BBCB');
    await t.enterText(find.byType(TextField), '#xyz');
    await _tap(t, '确定');
    expect(find.textContaining('请输入 6 位'), findsOneWidget);
    await t.enterText(find.byType(TextField), '#71efda');
    await _tap(t, '确定');
    expect(_paint(t).style.colors['cpu'], 0x71efda);
    expect(_paint(t).style.colors['case'], pink.colors['case']);
    await _tool(t, '撤销配色');
    expect(_paint(t).style.toJson(), pink.toJson());
    await _tool(t, '重做配色');
    await _tap(t, '套装');
    await _tap(t, '我的收藏');
    await _tap(t, '收藏当前配色');
    await t.enterText(find.byType(TextField), '薄荷粉');
    await _tap(t, '确定');
    expect(find.text('薄荷粉'), findsOneWidget);
    await _tap(t, '外观');
    await _tap(t, '机箱');
    await _tap(t, '侧透玻璃');
    await _tap(t, '背景');
    await _tap(t, '夜景展台');
    expect(_paint(t).style.glass, isTrue);
    expect(_paint(t).style.studio, Studio.night);
    await _tap(t, '套装');
    await _tap(t, '我的收藏');
    await _tap(t, '薄荷粉');
    final result = _paint(t).style;
    expect(result.glass, isFalse);
    expect(result.colors['cpu'], 0x71efda);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    final stored = await AssemblyStyleStore().load(kDefaultPlans.first.id);
    expect(stored.toJson(), result.toJson());
  });

  testWidgets('动态灯效和转台按需启动，手动旋转会停止转台，关闭后无残留动画', (t) async {
    await _open(t);
    await t.tap(find.byTooltip('自动旋转'));
    await t.pump();
    await t.pump(const Duration(seconds: 2));
    expect(_paint(t).camera.yaw, greaterThan(AssemblyCamera.defaultYaw));
    await t.drag(_canvas, const Offset(-53, 0));
    await t.pumpAndSettle();
    expect(find.byTooltip('自动旋转'), findsOneWidget);
    await _tap(t, '配色');
    await _tap(t, '灯光');
    await t.tap(find.text('流光'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(_paint(t).phase, greaterThan(0));
    await _tap(t, '关闭');
    expect(t.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('窄屏大字与横屏下区域可滚动，系统减少动态效果时保持静止', (t) async {
    await _open(t, size: const Size(320, 568), font: 1.65, reduced: true);
    expect(find.byTooltip('自动旋转'), findsNothing);
    await _tap(t, 'CPU');
    await _tap(t, '配色');
    await _tap(t, '部件');
    await _tool(t, '自定义颜色');
    await _tap(t, '灯光');
    await _tap(t, '流光');
    await t.pump(const Duration(milliseconds: 500));
    expect(_paint(t).phase, 0);
    t.view.physicalSize = const Size(568, 320);
    await t.pumpAndSettle();
    await _tap(t, '套装');
    await _tap(t, '外观');
    await _tap(t, '装配');
    await _tool(t, '下一步');
    expect(_paint(t).selected, 'motherboard');
    expect(t.takeException(), isNull);
  });

  testWidgets('紧凑横屏可切换背景、使用折叠菜单并滑到主板末行', (t) async {
    await _open(t, size: const Size(480, 320), font: 1.65);
    t.view.padding = const FakeViewPadding(top: 28, bottom: 20);
    t.view.viewPadding = t.view.padding;
    await t.pumpAndSettle();
    await _tool(t, '更多视图选项');
    await _tap(t, '隐藏机箱');
    expect(_paint(t).visible, isNot(contains('case')));
    await _tool(t, '切换背景');
    await _tap(t, '双色渐变');
    expect(_paint(t).style.studio, Studio.blend);
    await _tap(t, '外观');
    await _tap(t, '主板');
    await t.ensureVisible(find.text('铜管散热'));
    await t.pumpAndSettle();
    await _tap(t, '铜管散热');
    expect(_paint(t).style.boardDesign, BoardDesign.copper);
    expect(t.getSize(_canvas).height, greaterThan(120));
    expect(t.takeException(), isNull);
  });

  testWidgets('空方案不制造配置，可从清单添加配件', (t) async {
    await _open(t, plan: BuildPlan());
    expect(_paint(t).visible, isEmpty);
    expect(find.textContaining('参考机箱'), findsOneWidget);
    await _tap(t, '选择配件');
    expect(find.text('未选择CPU'), findsOneWidget);
    await _tap(t, '未选择CPU');
    expect(_paint(t).visible, isEmpty);
  });
}
