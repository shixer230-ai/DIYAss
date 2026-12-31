import 'package:diy_helper/data/gpu_frame_generation.dart';
import 'package:diy_helper/data/hardware_catalog.dart';
import 'package:diy_helper/data/hardware_library.dart';
import 'package:diy_helper/models/hardware_spec.dart';
import 'package:diy_helper/pages/catalog_detail_page.dart';
import 'package:diy_helper/pages/catalog_page.dart';
import 'package:diy_helper/storage/user_spec_store.dart';
import 'package:diy_helper/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

HardwareSpec _custom(
  String model, {
  String category = '显卡',
  String brand = '微星',
}) => HardwareSpec(
  id: 'gpu_rtx5090',
  category: category,
  brand: brand,
  model: model,
  specs: const [],
  benchmarks: const [],
);

HardwareSpec _preset(String name) =>
    kHardwareCatalog.singleWhere((s) => s.model == name);

Future<void> _open(
  WidgetTester tester,
  Widget home, {
  bool dark = false,
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 780);
  tester.view.padding = const FakeViewPadding(top: 28, bottom: 20);
  tester.view.viewPadding = tester.view.padding;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearAllTestValues();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: dark
          ? buildDarkTheme(transparentBackground: false)
          : buildLightTheme(transparentBackground: false),
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    HardwareLibraryRepository.instance.invalidate();
  });

  test('预置显卡全量分组，其他品类保持原始参数和清单备注', () {
    final counts = <GpuFrames, int>{};
    for (final spec in kHardwareCatalog) {
      final before = spec.toJson();
      final summary = spec.summary();
      final profile = frameGenerationFor(spec);
      if (spec.category == '显卡') {
        expect(
          profile,
          isNot(anyOf(isNull, GpuFrames.unknown)),
          reason: spec.model,
        );
        expect(profile!.summary, isNotEmpty);
        counts.update(profile, (n) => n + 1, ifAbsent: () => 1);
      } else {
        expect(profile, isNull, reason: spec.model);
      }
      expect(spec.toJson(), before);
      expect(spec.summary(), summary);
    }
    expect(counts, {
      GpuFrames.rtx50: 10,
      GpuFrames.rtx40: 9,
      GpuFrames.rtx30: 11,
      GpuFrames.rtx20: 8,
      GpuFrames.rx9000: 5,
      GpuFrames.rx7000: 7,
      GpuFrames.rx6000: 12,
      GpuFrames.rx5000: 4,
      GpuFrames.arc: 6,
      GpuFrames.conditional: 15,
      GpuFrames.legacy: 42,
    });
  });

  test('型号由内容识别，复用 ID、跨品牌矛盾、专业卡和组合条目不继承消费卡档位', () {
    expect(
      frameGenerationFor(_custom('NVIDIA GeForce RTX 5090 D V2 24GB')),
      GpuFrames.rtx50,
    );
    expect(
      frameGenerationFor(_custom('RTX4070 Ti SUPER 16G')),
      GpuFrames.rtx40,
    );
    expect(
      frameGenerationFor(_custom('AMD Radeon RX 6750 GRE 12GB')),
      GpuFrames.rx6000,
    );
    expect(frameGenerationFor(_custom('Intel Arc B580 12GB')), GpuFrames.arc);
    for (final model in [
      'RTX 5000 Ada',
      'RTX 5000',
      'RTX 50900',
      'RTX 5080 Laptop GPU',
      'RTX 4090 / 5090',
      'RTX 5070 + 9700X',
      'RX 580 2048SP',
      'B580 主板',
    ]) {
      expect(
        frameGenerationFor(_custom(model)),
        GpuFrames.unknown,
        reason: model,
      );
    }
    expect(
      frameGenerationFor(_custom('RTX 5090', brand: 'AMD')),
      GpuFrames.unknown,
    );
    expect(
      frameGenerationFor(_custom('RX 9070 XT', brand: 'NVIDIA')),
      GpuFrames.unknown,
    );
    expect(frameGenerationFor(_custom('RTX 5090', category: 'CPU')), isNull);
  });

  test('技术版本对应各自可选倍率，DLSS 超分与帧生成分离', () {
    Set<GpuFrames?> results(String q) =>
        kHardwareCatalog.where(frameFilter(q)!).map(frameGenerationFor).toSet();
    for (final q in ['6倍帧生成', '帧生成6×', '6x', '5X', 'DLSS 4.5 6x', '动态多帧生成']) {
      expect(results(q), {GpuFrames.rtx50}, reason: q);
    }
    expect(results('DLSS'), {GpuFrames.rtx40, GpuFrames.rtx50});
    expect(results('DLSS 4.5 2倍'), {GpuFrames.rtx40, GpuFrames.rtx50});
    expect(results('DLSS 3 4倍'), isEmpty);
    expect(results('多帧生成'), {GpuFrames.rtx50, GpuFrames.arc});
    expect(results('XeSS 3 4X'), {GpuFrames.arc});
    expect(results('FSR 4'), {GpuFrames.rx9000});
    expect(results('FSR 4.1'), isEmpty);
    expect(results('FSR 3.1 6x'), isEmpty);
    expect(results('AFMF2.1'), {
      GpuFrames.rx9000,
      GpuFrames.rx7000,
      GpuFrames.rx6000,
    });
    expect(results('smooth motion'), {GpuFrames.rtx50, GpuFrames.rtx40});
    expect(
      results('FSR 3.1'),
      containsAll([GpuFrames.rtx20, GpuFrames.rtx30, GpuFrames.rx5000]),
    );
    expect(results('XeSS 2.1'), contains(GpuFrames.conditional));
    expect(results('帧生成'), isNot(contains(GpuFrames.legacy)));
    for (final key in [
      '',
      '4',
      '3.1',
      '5090',
      '6GB',
      'RTX 5060',
      '3060 ti',
      '8×',
    ]) {
      expect(frameFilter(key), isNull, reason: key);
    }
  });

  testWidgets('搜索列表能按倍率找到型号并进入原详情，收藏保留原始规格', (t) async {
    await _open(t, const CatalogPage());
    final search = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == null,
    );
    await t.enterText(search, '6倍帧生成');
    await t.pumpAndSettle();
    final subtitle = find.textContaining('DLSS 4.5 多帧生成 最高 6×');
    expect(subtitle, findsWidgets);
    expect(find.textContaining('RTX 4090'), findsNothing);
    await t.tap(subtitle.hitTestable().first);
    await t.pumpAndSettle();
    final page = t.widget<CatalogDetailPage>(find.byType(CatalogDetailPage));
    expect(frameGenerationFor(page.spec), GpuFrames.rtx50);
    expect(find.text('帧生成'), findsOneWidget);
    expect(find.text('2×、3×、4×、5×、6×'), findsOneWidget);
    expect(find.text('Smooth Motion（驱动）'), findsOneWidget);
    final save = find.text('加入「我的添加」');
    await t.scrollUntilVisible(
      save,
      250,
      scrollable: find.byType(Scrollable).last,
    );
    await t.tap(save);
    await t.pumpAndSettle();
    final entry = (await UserSpecStore().loadAll()).single;
    expect(entry.toJson(), page.spec.toJson());
    expect(t.takeException(), isNull);
  });

  for (final (model, expected, dark, scale) in [
    ('GeForce RTX 3060', 'FSR 3.1', true, 1.5),
    ('GeForce RTX 4070 Ti Super', 'DLSS 3 / 4 / 4.5', false, 2.0),
    ('Radeon RX 9070 XT', 'FSR 4.0.2', false, 1.0),
    ('Radeon RX 6700 XT', 'AFMF 2.1（驱动）', true, 1.2),
    ('Arc A380 6GB', '2×、3×、4×', true, 1.0),
    ('GeForce GTX 780', '未查到这款显卡的官方帧生成档位', false, 1.0),
  ]) {
    testWidgets('显卡详情 $model 明暗主题及文字缩放 $scale', (t) async {
      final spec = _preset(model);
      await _open(
        t,
        CatalogDetailPage(spec: spec),
        dark: dark,
        scale: scale,
      );
      await t.scrollUntilVisible(find.text(expected), 180);
      expect(find.text(expected), findsOneWidget);
      await t.scrollUntilVisible(find.text('加入「我的添加」'), 200);
    });
  }
}
