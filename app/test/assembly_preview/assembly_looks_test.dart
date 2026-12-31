import 'package:diy_helper/assembly/assembly_style.dart';
import 'package:diy_helper/assembly/build_looks.dart';
import 'package:diy_helper/assembly/style_code.dart';
import 'package:diy_helper/data/default_plans.dart';
import 'package:diy_helper/assembly/assembly_catalog.dart';
import 'package:diy_helper/models/build_plan.dart';
import 'package:diy_helper/pages/assembly_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('整机搭配覆盖全部显卡、主板样式，套用后保留本地照片、取景和铭牌', () {
    expect(buildLooks, hasLength(GpuDesign.values.length - 1));
    expect(
      buildLooks.map((s) => s.style.gpuDesign).toSet(),
      GpuDesign.values.skip(1).toSet(),
    );
    expect(
      buildLooks.map((s) => s.style.boardDesign).toSet(),
      BoardDesign.values.skip(1).toSet(),
    );
    expect(
      buildLooks.map((s) => s.style.rotorDesign).toSet(),
      RotorDesign.values.toSet(),
    );
    expect(
      buildLooks.map((s) => s.style.coolerDesign).toSet(),
      CoolerDesign.values.toSet(),
    );
    expect(
      buildLooks.map((s) => s.style.ramDesign).toSet(),
      RamDesign.values.toSet(),
    );
    expect(
      buildLooks.map((s) => s.style.cableDesign).toSet(),
      CableDesign.values.toSet(),
    );
    expect(
      buildLooks.map((s) => s.label).toSet(),
      hasLength(buildLooks.length),
    );
    final original = AssemblyStyle.initial().copyWith(
      photoId: '1796047118135412',
      photoDim: 0.52,
      photoX: -0.52,
      photoY: 0.65,
      photoScale: 1.78,
      photoBlur: 6,
      nameplate: '私用',
    );
    for (final look in buildLooks) {
      final result = original.applyLook(look.style);
      expect(result.nameplate, '私用');
      expect(result.photoId, original.photoId);
      expect(result.photoDim, original.photoDim);
      expect(result.photoX, original.photoX);
      expect(result.photoY, original.photoY);
      expect(result.photoScale, original.photoScale);
      expect(result.photoBlur, original.photoBlur);
      expect(StyleCode.encode(result), look.code);
      expect(StyleCode.decode(look.code)!.toJson(), look.style.toJson());
    }
  });

  testWidgets('点图切换整套外观，撤销一步可恢复，切回单独调色不动造型', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 780);
    addTearDown(t.view.reset);
    final plan = BuildPlan.fromJson(kDefaultPlans.first.toJson());
    final before = plan.toJson();
    final store = AssemblyStyleStore();
    final start = AssemblyStyle.initial().copyWith(
      nameplate: '我的主机',
      studio: Studio.sakura,
    );
    await store.save(plan.id, start);
    await t.pumpWidget(
      MaterialApp(
        home: AssemblyPage(plan: plan, library: assemblyCatalog),
      ),
    );
    await t.pumpAndSettle();

    Future<void> tap(Finder item) async {
      await t.ensureVisible(item);
      await t.pumpAndSettle();
      await t.tap(item);
      await t.pumpAndSettle();
    }

    await tap(find.text('配色'));
    await tap(find.text('整机搭配'));
    for (final look in buildLooks) {
      await tap(find.text(look.label));
      final current = await store.load(plan.id);
      expect(current.toJson(), start.applyLook(look.style).toJson());
    }
    await tap(find.byTooltip('撤销配色'));
    expect(
      (await store.load(plan.id)).toJson(),
      start.applyLook(buildLooks[buildLooks.length - 2].style).toJson(),
    );
    await tap(find.byTooltip('重做配色'));
    await tap(find.byTooltip('返回配色套装'));
    await tap(find.text('冰川白'));
    final changed = await store.load(plan.id);
    expect(changed.presetName, '冰川白');
    final last = buildLooks.last.style;
    expect(changed.gpuDesign, last.gpuDesign);
    expect(changed.boardDesign, last.boardDesign);
    expect(changed.studio, last.studio);
    expect(changed.rotorDesign, last.rotorDesign);
    expect(changed.coolerDesign, last.coolerDesign);
    expect(changed.ramDesign, last.ramDesign);
    expect(changed.cableDesign, last.cableDesign);
    expect(changed.nameplate, '我的主机');
    expect(plan.toJson(), before);
  });
}
