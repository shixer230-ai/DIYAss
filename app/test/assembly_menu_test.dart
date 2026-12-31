import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:diy_helper/assembly/viewport.dart';
import 'package:diy_helper/main.dart';
import 'package:diy_helper/models/build_plan.dart';
import 'package:diy_helper/pages/assembly_page.dart';
import 'package:diy_helper/pages/preview_picker.dart';
import 'package:diy_helper/storage/build_plan_store.dart';
import 'package:diy_helper/theme/app_theme.dart';

PlanComponent _part(String category, String model, double price) =>
    PlanComponent(
      category: category,
      brand: '',
      model: model,
      price: price,
      platform: '京东',
    );

BuildPlan _plan() => BuildPlan(
  id: 'home-pc',
  name: '书房电脑',
  customPower: 341,
  components: {
    'cpu': _part('CPU', '锐龙 7 9700X', 1579),
    'cooler': _part('散热', '单塔风冷', 99),
  },
  storages: [_part('硬盘', 'M.2 1TB', 399), _part('硬盘', 'SATA 2TB', 643)],
);

BuildPlan _preview(WidgetTester tester) => tester
    .widget<AssemblyViewport>(find.byType(AssemblyViewport))
    .geometry
    .model
    .plan;

Future<void> _tap(WidgetTester tester, Finder finder) async {
  if (finder.hitTestable().evaluate().isEmpty) {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
  }
  await tester.tap(finder.hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _openPlan(
  WidgetTester tester,
  BuildPlan plan, {
  double scale = 1,
  Size screen = const Size(360, 780),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = screen;
  tester.view.padding = const FakeViewPadding(top: 28, bottom: 20);
  tester.view.viewPadding = tester.view.padding;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  await BuildPlanStore().saveAll([plan]);
  await tester.pumpWidget(const DiyAssApp());
  await tester.pumpAndSettle();
  expect(find.text('3D 装机'), findsNothing);
  await _tap(tester, find.text(plan.name));
  expect(find.text('整机总价'), findsOneWidget);
}

Future<void> _openPreview(WidgetTester tester, {bool empty = false}) async {
  // 方案列表在详情背后保活，只有标题栏中的更多菜单属于当前方案
  final more = find.descendant(
    of: find.byType(SliverAppBar),
    matching: find.byTooltip('更多'),
  );
  await _tap(tester, more);
  expect(find.byType(GlassMenuPanel), findsOneWidget);
  expect(find.text('上传到云方案'), findsOneWidget);
  expect(find.text('清空方案'), empty ? findsNothing : findsOneWidget);
  final entry = find.text('3D 装机');
  expect(entry.hitTestable(), findsOneWidget);
  expect(
    tester.renderObject<RenderParagraph>(entry).didExceedMaxLines,
    isFalse,
  );
  final row = find.ancestor(of: entry, matching: find.byType(InkWell));
  expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
  await _tap(tester, entry);
  expect(find.byType(GlassMenuPanel), findsNothing);
  expect(find.byType(AssemblyPage), findsOneWidget);
  expect(find.text('切换方案'), findsNothing);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('从方案菜单试换散热和第二块硬盘，返回和重进均保留原方案与实付价', (tester) async {
    final original = _plan();
    await _openPlan(tester, original);
    await _openPreview(tester);
    expect(_preview(tester).toJson(), original.toJson());

    await _tap(tester, find.text('散热'));
    await _tap(tester, find.text('更换'));
    await _tap(tester, find.text('240 一体水冷'));
    expect(_preview(tester)['cooler']!.model, '240 一体水冷');
    expect(
      tester
          .widget<AssemblyViewport>(find.byType(AssemblyViewport))
          .geometry
          .model
          .radiatorSize,
      240,
    );

    await _tap(tester, find.byTooltip('返回配件列表'));
    expect(find.text('仅本次试装'), findsOneWidget);
    expect(find.textContaining('¥'), findsNothing);
    await _tap(tester, find.text('硬盘 2'));
    await _tap(tester, find.text('更换'));
    final search = find.descendant(
      of: find.byType(PreviewPicker),
      matching: find.byType(TextField),
    );
    await tester.enterText(search, '990 PRO 2TB');
    await tester.pumpAndSettle();
    await _tap(tester, find.text('三星 990 PRO 2TB'));
    final trial = _preview(tester);
    expect(trial.storages, hasLength(2));
    expect(trial.storages.first.toJson(), original.storages.first.toJson());
    expect(trial.storages.last.model, '990 PRO 2TB');
    expect(trial['cooler']!.model, '240 一体水冷');
    expect(trial.customPower, original.customPower);
    expect(
      (await BuildPlanStore().loadAll()).single.toJson(),
      original.toJson(),
    );

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(AssemblyPage), findsNothing);
    expect(find.text('单塔风冷'), findsOneWidget);
    expect(find.text('SATA 2TB'), findsOneWidget);
    expect(find.text('¥2720').hitTestable(), findsOneWidget);
    expect(await BuildPlanStore().loadCurrentId(), original.id);
    await _openPreview(tester);
    expect(_preview(tester).toJson(), original.toJson());
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip('返回方案列表'));
    expect(find.text('是否保存修改'), findsNothing);
    expect(find.text('我的方案'), findsOneWidget);
    expect(
      (await BuildPlanStore().loadAll()).single.toJson(),
      original.toJson(),
    );
  });

  testWidgets('预览保留详情内未保存的改价，取消选件不会清掉编辑状态', (tester) async {
    final original = _plan();
    await _openPlan(tester, original);
    final price = find.descendant(
      of: find.byKey(ValueKey('${original.id}-cpu')),
      matching: find.byType(TextField),
    );
    await tester.enterText(price, '1500');
    await tester.pumpAndSettle();
    await _openPreview(tester);
    expect(_preview(tester)['cpu']!.price, 1500);
    await _tap(tester, find.text('CPU'));
    await _tap(tester, find.text('更换'));
    expect(find.byType(PreviewPicker), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(_preview(tester)['cpu']!.price, 1500);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(price).controller!.text, '1500');
    await _tap(tester, find.byTooltip('返回方案列表'));
    expect(find.text('是否保存修改'), findsOneWidget);
    await _tap(tester, find.text('不保存'));
    expect(
      (await BuildPlanStore().loadAll()).single.toJson(),
      original.toJson(),
    );
  });

  testWidgets('双倍字号下 3D 装机入口可完整显示并返回原方案', (tester) async {
    final empty = BuildPlan(id: 'empty', name: '备用机');
    await _openPlan(tester, empty, scale: 2, screen: const Size(430, 900));
    await _openPreview(tester, empty: true);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('整机总价'), findsOneWidget);
  });

  testWidgets('大字下空方案能从菜单进入装机，添加的配件仅在预览中出现', (tester) async {
    final empty = BuildPlan(id: 'blank', name: '备用机');
    await _openPlan(tester, empty, scale: 1.6);
    await _openPreview(tester, empty: true);
    expect(_preview(tester).filledCount, 0);
    await _tap(tester, find.text('选择配件'));
    await _tap(tester, find.text('未选择散热'));
    await _tap(tester, find.text('双塔风冷'));
    expect(_preview(tester)['cooler']!.model, '双塔风冷');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('0 / 8'), findsOneWidget);
    expect((await BuildPlanStore().loadAll()).single.toJson(), empty.toJson());
  });
}
