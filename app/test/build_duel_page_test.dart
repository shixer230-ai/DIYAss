import 'dart:ui' as ui;

import 'package:diy_helper/data/default_plans.dart';
import 'package:diy_helper/data/hardware_catalog.dart';
import 'package:diy_helper/models/build_plan.dart';
import 'package:diy_helper/pages/build_duel_page.dart';
import 'package:diy_helper/pages/duel_versus.dart';
import 'package:diy_helper/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _open(
  WidgetTester t, {
  List<BuildPlan>? options,
  bool reduce = false,
  bool dark = false,
  Color seed = kDefaultSeed,
  double scale = 1,
  Size size = const Size(390, 844),
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  final theme = dark ? buildDarkTheme(seed: seed) : buildLightTheme(seed: seed);
  await t.pumpWidget(
    MaterialApp(
      theme: theme,
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          padding: const EdgeInsets.only(top: 28, bottom: 20),
          textScaler: TextScaler.linear(scale),
          disableAnimations: reduce,
        ),
        child: ColoredBox(
          color: theme.colorScheme.surfaceContainer,
          child: BuildDuelPage(
            plan: kDefaultPlans[0],
            opponents: options ?? kDefaultPlans,
            library: kHardwareCatalog,
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String label) async {
  final button = find.text(label).hitTestable().first;
  await t.tap(button);
  await t.pump();
}

Future<List<int>> _versusPixels(WidgetTester t) async {
  final badge = find.byKey(const ValueKey('duel-vs'));
  final boundary = t.renderObject(badge).parent! as RenderRepaintBoundary;
  return (await t.runAsync(() async {
    final image = await boundary.toImage();
    final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return pixels!.buffer.asUint8List();
  }))!;
}

void main() {
  testWidgets('双色 VS 交锋后归位，减少动画时静止', (t) async {
    await _open(t);
    final vs = find.byType(DuelVersus);
    final mark = t.widget<DuelVersus>(vs);
    expect(HSLColor.fromColor(mark.right).hue, inInclusiveRange(200, 238));
    expect(t.getSize(vs).width, greaterThanOrEqualTo(54));
    final before = await _versusPixels(t);
    await _tap(t, '开始对比');
    await t.pump(const Duration(milliseconds: 450));
    expect(await _versusPixels(t), isNot(orderedEquals(before)));
    await _tap(t, '跳过');
    await t.pumpAndSettle();
    expect(await _versusPixels(t), orderedEquals(before));
    await t.pumpWidget(const SizedBox());
    await _open(t, reduce: true, dark: true);
    final dark = await _versusPixels(t);
    await _tap(t, '开始对比');
    await t.pump(const Duration(milliseconds: 450));
    expect(await _versusPixels(t), orderedEquals(dark));
    expect(t.takeException(), isNull);
  });

  testWidgets('蓝色主题给右侧使用紫色，标志与两个方案同色且互不遮挡', (t) async {
    for (final dark in [false, true]) {
      await _open(
        t,
        seed: kSeedOptions.firstWhere((s) => s.name == '天空蓝').color,
        dark: dark,
        size: const Size(360, 780),
      );
      final vs = find.byType(DuelVersus);
      final mark = t.widget<DuelVersus>(vs);
      final first = find.text(kDefaultPlans.first.name);
      final second = find.text(kDefaultPlans[1].name);
      expect(t.widget<Text>(first).style!.color, mark.left);
      expect(t.widget<Text>(second).style!.color, mark.right);
      expect(HSLColor.fromColor(mark.right).hue, inInclusiveRange(248, 298));
      expect(t.getRect(vs).overlaps(t.getRect(first)), isFalse);
      expect(t.getRect(vs).overlaps(t.getRect(second)), isFalse);
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('排行同高的双向粗条在交锋后按比例定格，跳过和重播清除旧赛果', (t) async {
    await _open(t);
    final left = find.byKey(const ValueKey('duel-0-left'));
    final right = find.byKey(const ValueKey('duel-0-right'));
    final cup = find.byIcon(Icons.emoji_events_rounded);
    final initial = t.getSize(left);
    expect(initial.height, 46);
    expect(t.getSize(right), initial);
    expect(cup, findsNothing);
    await _tap(t, '开始对比');
    await t.pump(const Duration(milliseconds: 130));
    expect(t.getSize(left).width, lessThan(initial.width));
    await t.pump(const Duration(milliseconds: 170));
    final a = t.getRect(left);
    final b = t.getRect(right);
    expect(b.left - a.right, inInclusiveRange(0, 6));
    await t.pump(const Duration(milliseconds: 380));
    expect(cup, findsOneWidget);
    expect(
      t.getSize(left).width / t.getSize(right).width,
      closeTo(890 / 710, 0.001),
    );
    expect(
      find.descendant(of: left, matching: find.text('890')),
      findsOneWidget,
    );
    await _tap(t, '跳过');
    await t.pumpAndSettle();
    expect(cup, findsNWidgets(5));
    final priceLeft = t.getSize(find.byKey(const ValueKey('duel-4-left')));
    final priceRight = t.getSize(find.byKey(const ValueKey('duel-4-right')));
    expect(priceRight.width, greaterThan(priceLeft.width));
    await _tap(t, '再比一次');
    expect(cup, findsNothing);
    expect(t.getSize(left), initial);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('分项随动画逐一揭晓，可以跳过、再比和查看规则', (t) async {
    await _open(t);
    expect(find.text('配置斗蛐蛐'), findsOneWidget);
    expect(find.text('五项对比'), findsOneWidget);
    expect(find.text('890'), findsNothing);
    expect(find.text(kDefaultPlans[1].name), findsOneWidget);
    await _tap(t, '开始对比');
    expect(find.text('第 1 回合'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 680));
    expect(find.text('890'), findsOneWidget);
    expect(find.text('第 2 回合'), findsOneWidget);
    expect(find.text('15000'), findsNothing);
    expect(find.text('1'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 1480));
    expect(find.text('第 3 回合'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('20500'), findsNothing);
    await _tap(t, '跳过');
    await t.pumpAndSettle();
    expect(find.text('左侧胜出'), findsOneWidget);
    expect(find.text('少 38 W'), findsOneWidget);
    expect(find.text('20500'), findsOneWidget);
    expect(find.text('左侧显卡跑分高 7.9%，右侧省 ¥3419'), findsOneWidget);
    await _tap(t, '再比一次');
    expect(find.text('890'), findsNothing);
    await t.pumpAndSettle();
    expect(find.text('左侧胜出'), findsOneWidget);
    await t.ensureVisible(find.text('怎么算分'));
    await t.pumpAndSettle();
    await _tap(t, '怎么算分');
    await t.pumpAndSettle();
    expect(find.textContaining('Time Spy'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('选手去重、换对手、从旧赛果重置和平局', (t) async {
    final copy = BuildPlan.fromJson({
      ...kDefaultPlans.first.toJson(),
      'id': 'other',
      'name': '同配副本',
    });
    await _open(t, options: [...kDefaultPlans.take(2), copy, copy]);
    await _tap(t, '开始对比');
    await t.pumpAndSettle();
    await _tap(t, '换对手');
    await t.pumpAndSettle();
    expect(find.text('选择对手'), findsOneWidget);
    expect(find.text('同配副本'), findsOneWidget);
    expect(find.text(kDefaultPlans[0].name), findsOneWidget);
    await _tap(t, '同配副本');
    await t.pumpAndSettle();
    expect(find.text('五项对比'), findsOneWidget);
    expect(find.text('左侧胜出'), findsNothing);
    await _tap(t, '开始对比');
    await t.pumpAndSettle();
    expect(find.text('平分秋色'), findsOneWidget);
    expect(find.byIcon(Icons.emoji_events_rounded), findsNothing);
    expect(find.text('持平'), findsNWidgets(5));
    expect(t.takeException(), isNull);
  });

  testWidgets('减少动态效果时连按两次即时结算', (t) async {
    await _open(t, reduce: true);
    await _tap(t, '开始对比');
    expect(find.text('左侧胜出'), findsOneWidget);
    expect(find.text('跳过'), findsNothing);
    await _tap(t, '再比一次');
    expect(find.text('左侧胜出'), findsOneWidget);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('无需网络，缺对手能退出，缺配件不误报胜负', (t) async {
    await _open(t, options: [kDefaultPlans[0]]);
    expect(find.text('再建一套方案，就可以开比了'), findsOneWidget);
    expect(find.text('开始对比'), findsNothing);
    await _open(t, options: [BuildPlan()]);
    expect(find.text('未命名方案'), findsOneWidget);
    await _tap(t, '开始对比');
    await t.pumpAndSettle();
    expect(find.text('仅作对照'), findsOneWidget);
    expect(find.text('左侧胜出'), findsNothing);
    expect(find.text('缺数据'), findsNWidgets(5));
    expect(find.byIcon(Icons.emoji_events_rounded), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('长方案名、窄屏大字体、深色和大量候选可滚动', (t) async {
    final options = [
      for (int i = 0; i < 25; i++)
        BuildPlan.fromJson({
          ...kDefaultPlans[1].toJson(),
          'id': 'b$i',
          'name': '超长名称用于验收非常窄小的设备和大字显示 $i',
        }),
    ];
    await _open(
      t,
      options: options,
      dark: true,
      scale: 2,
      size: const Size(320, 630),
    );
    expect(t.takeException(), isNull);
    await t.tap(find.byTooltip('换对手'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.drag(find.byType(ListView), const Offset(0, -690));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('关闭'));
    await t.pumpAndSettle();
    await _tap(t, '开始对比');
    await t.pumpAndSettle();
    expect(find.text('左侧胜出'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('动画中返回销毁不残留定时器或回调', (t) async {
    await _open(t, dark: true);
    await _tap(t, '开始对比');
    await t.pump(const Duration(milliseconds: 2000));
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}
