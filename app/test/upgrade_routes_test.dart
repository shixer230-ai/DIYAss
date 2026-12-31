import 'dart:convert';

import 'package:diy_helper/analysis/workload_report.dart';
import 'package:diy_helper/data/default_plans.dart';
import 'package:diy_helper/data/hardware_catalog.dart';
import 'package:diy_helper/main.dart';
import 'package:diy_helper/models/custom_item.dart';
import 'package:diy_helper/pages/build_duel_page.dart';
import 'package:diy_helper/pages/radar_chart_page.dart';
import 'package:diy_helper/pages/radar_workloads.dart';
import 'package:diy_helper/storage/build_plan_store.dart';
import 'package:diy_helper/storage/custom_item_store.dart';
import 'package:diy_helper/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.tap(f.hitTestable().first);
  await t.pumpAndSettle();
}

Future<void> _reveal(WidgetTester t, String name) async {
  final f = find.text(name);
  await Scrollable.ensureVisible(t.element(f.first), alignment: 0.32);
  await t.pumpAndSettle();
}

void _screen(WidgetTester t, Size size, {double scale = 1}) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  t.view.padding = const FakeViewPadding(top: 28, bottom: 20);
  t.view.viewPadding = t.view.padding;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(() {
    t.view.reset();
    t.platformDispatcher.clearTextScaleFactorTestValue();
  });
}

final _current = kDefaultPlans.first;
final _saved = CustomItem(
  category: '游戏',
  name: '我的回放',
  description: '1080p 中，目标 120 帧',
  scores: {_current.id: 119.999, kDefaultPlans[1].id: 140},
);

Future<void> _open(WidgetTester t, {double scale = 1}) async {
  _screen(
    t,
    scale > 1.8 ? const Size(430, 900) : const Size(390, 844),
    scale: scale,
  );
  final store = BuildPlanStore();
  await store.saveAll(kDefaultPlans);
  await store.saveCurrentId(_current.id);
  await t.pumpWidget(const DiyAssApp());
  await t.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('方案详情只展示本方案的成绩，过滤待删项目，展开证据后返回不改记录', (t) async {
    final custom = CustomItemStore();
    await custom.saveAll([
      _saved,
      CustomItem(
        category: '游戏',
        name: '别的方案成绩',
        scores: {kDefaultPlans[1].id: 60},
      ),
      CustomItem(
        id: 'gone',
        category: '游戏',
        name: '待删项目',
        scores: {_current.id: 99},
      ),
    ]);
    await custom.savePendingDeleteIds({'gone'});
    final before = jsonEncode(
      (await custom.loadAll()).map((e) => e.toJson()).toList(),
    );
    await _open(t);
    await _tap(t, find.text('雷达图'));
    expect(find.byType(RadarChartPage), findsOneWidget);
    await _tap(t, find.text('场景六维'));
    await t.dragFrom(const Offset(190, 650), const Offset(0, -490));
    await t.pumpAndSettle();
    expect(find.text('我的记录'), findsOneWidget);
    expect(find.text('我的回放'), findsOneWidget);
    expect(find.textContaining('119.999 帧，未达 120 帧'), findsOneWidget);
    expect(find.text('别的方案成绩'), findsNothing);
    expect(find.text('待删项目'), findsNothing);
    await _reveal(t, 'CS2');
    await _tap(t, find.text('CS2'));
    expect(find.textContaining('7950X3D'), findsOneWidget);
    expect(find.textContaining('ComputerBase 2024-04'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(
      jsonEncode((await custom.loadAll()).map((e) => e.toJson()).toList()),
      before,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('从分享方案入口展示同 id 的雷达时不读取本地自定义项目', (t) async {
    _screen(t, const Size(390, 844));
    await CustomItemStore().saveAll([_saved]);
    await t.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        home: RadarChartPage(plan: _current, library: kHardwareCatalog),
      ),
    );
    await t.pumpAndSettle();
    await _tap(t, find.text('场景六维'));
    await t.dragFrom(const Offset(200, 650), const Offset(0, -500));
    await t.pumpAndSettle();
    expect(find.text('画质建议'), findsOneWidget);
    expect(find.text('我的记录'), findsNothing);
    expect(find.text('我的回放'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('更多菜单用两份清单副本，当前方案与待删除方案不作对手，来回不改价', (t) async {
    await BuildPlanStore().savePendingDeleteIds({kDefaultPlans[1].id});
    await _open(t, scale: 2);
    final prefs = await SharedPreferences.getInstance();
    final before = prefs.getString('build_plans');
    final more = find.descendant(
      of: find.byType(SliverAppBar),
      matching: find.byTooltip('更多'),
    );
    await _tap(t, more);
    final entry = find.text('配置斗蛐蛐');
    expect(t.renderObject<RenderParagraph>(entry).didExceedMaxLines, isFalse);
    expect(find.text('3D 装机'), findsOneWidget);
    await _tap(t, entry);
    final duel = t.widget<BuildDuelPage>(find.byType(BuildDuelPage));
    expect(duel.plan.id, _current.id);
    expect(
      duel.opponents.map((p) => p.id),
      kDefaultPlans.skip(2).map((p) => p.id),
    );
    await t.tap(find.text('开始对比'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 970));
    await _tap(t, find.text('跳过'));
    await t.pageBack();
    await t.pumpAndSettle();
    expect(prefs.getString('build_plans'), before);
    expect(prefs.getString('build_plan_current_id'), _current.id);
  });

  for (final (size, scale, dark, wall) in [
    (const Size(320, 680), 2.0, true, true),
    (const Size(360, 740), 1.5, false, false),
    (const Size(430, 900), 1.0, true, false),
    (const Size(880, 670), 1.0, false, true),
  ]) {
    testWidgets('解读展开与原文入口 $size × $scale，暗色 $dark，透明背景 $wall', (t) async {
      _screen(t, size, scale: scale);
      final theme = dark
          ? buildDarkTheme(transparentBackground: wall)
          : buildLightTheme(transparentBackground: wall);
      final report = describeWorkloads(_current, kHardwareCatalog);
      await t.pumpWidget(
        MaterialApp(
          theme: theme,
          home: ColoredBox(
            color: theme.colorScheme.surfaceContainer,
            child: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  RadarWorkloads(
                    report: report,
                    planId: _current.id,
                    records: [_saved],
                    scenario: false,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await _tap(t, find.text('这套配置能跑什么'));
      for (final title in [
        '我的回放',
        'CS2',
        '对马岛之魂',
        'Premiere',
        'Lightroom AI 降噪',
        '怎样判断流畅',
      ]) {
        await _reveal(t, title);
        await _tap(t, find.text(title));
        if (title == 'CS2') {
          final link = find.widgetWithText(TextButton, 'ComputerBase 2024-04');
          expect(link, findsOneWidget);
          expect(t.getSize(link).height, greaterThanOrEqualTo(48));
        }
        expect(t.takeException(), isNull, reason: title);
      }
    });
  }
}
