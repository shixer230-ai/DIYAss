import 'dart:ui' as ui;

import 'package:diy_helper/data/hardware_library.dart';
import 'package:diy_helper/pages/catalog_page.dart';
import 'package:diy_helper/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Finder get _search => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.hintText == null,
);

Finder get _blur => find.byType(
  ui.ImageFilter.isShaderFilterSupported ? ProgressiveEdgeBlur : BackdropFilter,
);

Future<void> _show(
  WidgetTester tester, {
  required Size size,
  required double top,
  bool dark = false,
  double scale = 1,
  Widget? wallpaper,
  ValueNotifier<bool>? motion,
  Key? boundary,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding(top: top, bottom: 20);
  tester.view.viewPadding = tester.view.padding;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearAllTestValues();
  });
  await tester.pumpWidget(
    RepaintBoundary(
      key: boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? buildDarkTheme() : buildLightTheme(),
        home: Stack(
          fit: StackFit.expand,
          children: [
            wallpaper ?? const AppBackdropWall(),
            if (motion != null)
              GlassTransitionScope(notifier: motion, child: const CatalogPage())
            else
              const CatalogPage(),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.tap(target.hitTestable().first);
  await tester.pumpAndSettle();
}

void _checkHeader(WidgetTester tester, double fieldY, {bool tabs = true}) {
  final controls = tester.getRect(_search);
  expect(controls.top, closeTo(fieldY, 0.1));
  expect(_search.hitTestable(), findsOneWidget);
  expect(_blur, findsOneWidget);
  final band = tester.getRect(_blur);
  expect(band.top, 0);
  expect(band.width, tester.view.physicalSize.width);
  expect(band.bottom, greaterThanOrEqualTo(controls.bottom));
  if (tabs) {
    final categories = tester.getRect(find.byType(TabBar));
    expect(categories.top, greaterThan(controls.bottom));
    expect(band.bottom, greaterThanOrEqualTo(categories.bottom));
  } else {
    expect(find.byType(TabBar), findsNothing);
    expect(band.bottom - controls.bottom, lessThan(24));
  }
  expect(tester.takeException(), isNull);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    HardwareLibraryRepository.instance.invalidate();
  });

  for (final (width, top, dark, scale) in [
    (390.0, 28.0, false, 1.0),
    (360.0, 48.0, true, 1.5),
    (430.0, 38.0, false, 2.0),
    (600.0, 0.0, true, 1.0),
  ]) {
    testWidgets('硬件库标题收起、切分类和清空搜索时保持安全间距 $width / $scale', (tester) async {
      await _show(
        tester,
        size: Size(width, 844),
        top: top,
        dark: dark,
        scale: scale,
      );
      final expanded = top + kToolbarHeight + 8;
      final collapsed = top + 8;
      _checkHeader(tester, expanded);
      final cloudSearch = find.widgetWithText(TextField, '搜索方案名 / 配件');
      expect(
        tester.getTopLeft(cloudSearch).dy,
        greaterThanOrEqualTo(tester.getBottomRight(find.byType(TabBar)).dy),
      );
      await _tap(tester, find.text('CPU'));
      _checkHeader(tester, expanded);
      await tester.dragFrom(const Offset(210, 610), const Offset(0, -245));
      await tester.pumpAndSettle();
      _checkHeader(tester, collapsed);
      await tester.dragFrom(const Offset(290, 510), Offset(-width * 0.83, 0));
      await tester.pumpAndSettle();
      _checkHeader(tester, collapsed);
      expect(find.text('NVIDIA'), findsWidgets);
      await tester.enterText(_search, 'RTX');
      await tester.pumpAndSettle();
      _checkHeader(tester, collapsed, tabs: false);
      await tester.dragFrom(const Offset(180, 625), const Offset(0, -227));
      await tester.pumpAndSettle();
      _checkHeader(tester, collapsed, tabs: false);
      await _tap(tester, find.byTooltip('清空'));
      _checkHeader(tester, collapsed);
      await tester.dragFrom(const Offset(155, 334), const Offset(0, 260));
      await tester.pumpAndSettle();
      _checkHeader(tester, expanded);
    });
  }

  testWidgets('硬件库半收起时模糊带从屏幕顶边开始', (tester) async {
    await _show(tester, size: const Size(390, 820), top: 32);
    await _tap(tester, find.text('CPU'));
    final controller = tester
        .widget<NestedScrollView>(find.byType(NestedScrollView))
        .controller!;
    for (final delta in [16.0, 40.0, kToolbarHeight, 30.0, 0.0]) {
      controller.jumpTo(delta);
      await tester.pumpAndSettle();
      _checkHeader(tester, 32 + kToolbarHeight + 8 - delta);
    }
  });

  testWidgets('从硬件库标题起拖仍可收起，键盘和安全区变化不会覆盖输入框', (tester) async {
    await _show(tester, size: const Size(390, 840), top: 38);
    await _tap(tester, find.text('CPU'));
    await tester.dragFrom(const Offset(180, 88), const Offset(0, -90));
    await tester.pumpAndSettle();
    _checkHeader(tester, 46);
    await tester.enterText(_search, 'RTX');
    tester.view.viewInsets = const FakeViewPadding(bottom: 285);
    await tester.pumpAndSettle();
    _checkHeader(tester, 46, tabs: false);
    tester.view.viewInsets = FakeViewPadding.zero;
    tester.view.physicalSize = const Size(840, 390);
    tester.view.padding = const FakeViewPadding(left: 38, bottom: 16);
    tester.view.viewPadding = tester.view.padding;
    await tester.pumpAndSettle();
    _checkHeader(tester, 8, tabs: false);
    expect(tester.getTopLeft(_search).dx, greaterThanOrEqualTo(38));
  });

  testWidgets('自定义背景只在控件背后模糊，过场时暂停并恢复', (tester) async {
    final key = GlobalKey();
    final motion = ValueNotifier<bool>(false);
    addTearDown(motion.dispose);
    final scheme = buildDarkTheme().colorScheme;
    final stripe = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: const Alignment(-0.95, 0),
          tileMode: TileMode.repeated,
          colors: [scheme.surface, scheme.onSurface, scheme.surface],
        ),
      ),
    );
    await _show(
      tester,
      size: const Size(400, 830),
      top: 44,
      wallpaper: stripe,
      dark: true,
      motion: motion,
      boundary: key,
    );
    _checkHeader(tester, 44 + kToolbarHeight + 8);
    if (ui.ImageFilter.isShaderFilterSupported) return;
    Future<int> contrast() async {
      final result = await tester.runAsync(() async {
        final render =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await render.toImage();
        final pixels = await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        final values = [
          for (int x = 90; x < 310; x++)
            pixels!.getUint8((20 * image.width + x) * 4),
        ]..sort();
        image.dispose();
        return values.last - values.first;
      });
      return result!;
    }

    final resting = await contrast();
    motion.value = true;
    await tester.pumpAndSettle();
    expect(tester.widget<BackdropFilter>(_blur).enabled, isFalse);
    final paused = await contrast();
    expect(paused, greaterThan(90));
    expect(resting, lessThan(paused / 2));
    motion.value = false;
    await tester.pumpAndSettle();
    expect(tester.widget<BackdropFilter>(_blur).enabled, isTrue);
    expect(await contrast(), lessThan(paused / 2));
  });
}
