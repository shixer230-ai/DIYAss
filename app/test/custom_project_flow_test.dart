import 'package:diy_helper/models/build_plan.dart';
import 'package:diy_helper/models/custom_item.dart';
import 'package:diy_helper/pages/analysis_page.dart';
import 'package:diy_helper/pages/custom_item_form_page.dart';
import 'package:diy_helper/storage/build_plan_store.dart';
import 'package:diy_helper/storage/custom_item_store.dart';
import 'package:diy_helper/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

BuildPlan _plan(String id, String name, double total) => BuildPlan(
  id: id,
  name: name,
  components: {
    'cpu': PlanComponent(
      category: 'CPU',
      brand: '',
      model: '',
      price: total,
      platform: '',
    ),
  },
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('建项目、粘贴成绩、重排、编辑目标和清空成绩都按原方案保存', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await BuildPlanStore().saveAll([
      _plan('p2', '入门', 3500),
      _plan('p1', '主流', 5200),
    ]);
    final store = CustomItemStore();
    final old = CustomItem(
      id: 'old',
      category: '其它',
      name: '旧项目',
      scores: {'p1': 98.125},
    );
    await store.add(old);
    await tester.pumpWidget(
      MaterialApp(theme: buildLightTheme(), home: const AnalysisPage()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('新建自定义项目'));
    await tester.pumpAndSettle();
    expect(find.byType(CustomItemFormPage), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, '测试游戏');
    await tester.enterText(find.byType(TextFormField).last, '2K 高画质，目标 120 帧');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('目标 120 帧，同画质'), findsOneWidget);
    for (final width in [320.0, 360.0, 430.0, 600.0, 390.0]) {
      await tester.binding.setSurfaceSize(Size(width, 844));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'width $width');
    }
    final id = (await store.loadAll()).last.id;
    Finder child(String plan, Finder finder) =>
        find.descendant(of: find.byKey(ValueKey((id, plan))), matching: finder);
    Finder field(String plan) => child(plan, find.byType(TextField));
    Future<void> save(String plan) async {
      await tester.tap(child(plan, find.byTooltip('保存')));
      await tester.pumpAndSettle();
    }

    await tester.enterText(field('p2'), '119.999');
    await tester.enterText(field('p1'), '１２０．５ FPS');
    await save('p1');
    expect(find.textContaining('主流已填总价最低（¥5200）'), findsOneWidget);
    expect(tester.widget<TextField>(field('p2')).controller!.text, '119.999');
    await save('p2');
    expect(find.textContaining('1 套均帧达到 120'), findsOneWidget);
    expect(find.textContaining('119.999 未达标'), findsOneWidget);
    expect(find.textContaining('120.5 达标'), findsOneWidget);
    expect((await store.loadAll()).last.scores, {'p1': 120.5, 'p2': 119.999});

    await tester.tap(find.byTooltip('编辑此项目'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '2K 高画质，目标 90 帧');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 套均帧达到 90，入门已填总价最低'), findsOneWidget);
    await tester.enterText(field('p2'), 'NaN');
    await save('p2');
    expect(find.text('请输入大于 0 的数字'), findsOneWidget);
    expect((await store.loadAll()).last.scoreOf('p2'), 119.999);

    await tester.enterText(field('p2'), '');
    await save('p2');
    expect(find.textContaining('1 套均帧达到 90，主流已填总价最低'), findsOneWidget);
    final after = await store.loadAll();
    expect(after.first.toJson(), old.toJson());
    expect(after.last.id, id);
    expect(after.last.scores, {'p1': 120.5});
  });

  testWidgets('暗色下保留旧项目并校验新名称、画质长度', (tester) async {
    final old = CustomItem(
      id: 'legacy',
      category: '游戏',
      name: '旧' * 51,
      description: '图' * 201,
      scores: {'prior': 123.456},
    );
    CustomItem? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildDarkTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await Navigator.push<CustomItem>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CustomItemFormPage(initial: old),
                  ),
                );
              },
              child: const Text('编辑'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '新' * 51);
    await tester.enterText(find.byType(TextFormField).last, '新画质' * 80);
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(find.text('名称最多 50 字'), findsOneWidget);
    expect(find.text('画质描述最多 200 字'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, old.name);
    await tester.enterText(find.byType(TextFormField).last, old.description);
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(result?.toJson(), old.toJson());
  });
}
