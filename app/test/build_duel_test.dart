import 'dart:convert';

import 'package:diy_helper/analysis/build_duel.dart';
import 'package:diy_helper/data/default_plans.dart';
import 'package:diy_helper/data/hardware_catalog.dart';
import 'package:diy_helper/models/build_plan.dart';
import 'package:flutter_test/flutter_test.dart';

BuildPlan _copy(BuildPlan source) =>
    BuildPlan.fromJson({...source.toJson(), 'id': 'copy'});

void main() {
  final a = kDefaultPlans[0];
  final b = kDefaultPlans[1];
  BuildDuel compare(BuildPlan plan) => BuildDuel(a, plan, kHardwareCatalog);

  test('每项独立计分，功耗只用 CPU TDP 和显卡功耗，含参考价时标注', () {
    final duel = compare(b);
    expect(duel.warnings, isEmpty);
    expect(duel.hasReferencePrice, isTrue);
    expect(duel.rounds.map((r) => r.left), [890, 15000, 20500, 345, a.total]);
    expect(duel.rounds.map((r) => r.right), [710, 7700, 19000, 383, b.total]);
    expect(duel.scoreAt(0), (0, 0));
    expect(duel.scoreAt(3), (3, 0));
    expect(duel.scoreAt(99), (4, 1));
    expect(duel.outcome, DuelOutcome.left);
    expect(duel.rounds[3].margin, '少 38 W');
    expect(duel.rounds[4].outcome, DuelOutcome.right);
    expect(duel.takeaway, '左侧显卡跑分高 7.9%，右侧省 ¥3419');
  });

  test('五套内置方案两两对决，交换左右分数和优势份额互换，无持久化副作用', () {
    final saved = jsonEncode(kDefaultPlans);
    for (final x in kDefaultPlans) {
      for (final y in kDefaultPlans.where((e) => e.id != x.id)) {
        final first = BuildDuel(x, y, kHardwareCatalog);
        final second = BuildDuel(y, x, kHardwareCatalog);
        expect(first.warnings, isEmpty, reason: '${x.name} / ${y.name}');
        final (l, r) = first.scoreAt(5);
        expect(second.scoreAt(5), (r, l));
        for (int i = 0; i < 5; i++) {
          expect(
            first.rounds[i].share + second.rounds[i].share,
            closeTo(1, 1e-10),
          );
        }
      }
    }
    expect(jsonEncode(kDefaultPlans), saved);
  });

  test('同款平局，价格差一分有且仅有一项胜出', () {
    final copy = _copy(a);
    expect(compare(copy).outcome, DuelOutcome.draw);
    expect(compare(copy).scoreAt(5), (0, 0));
    copy.set('cpu', copy['cpu']!.copyWith(price: copy['cpu']!.price - .01));
    final duel = compare(copy);
    expect(duel.scoreAt(5), (0, 1));
    expect(duel.outcome, DuelOutcome.right);
    expect(duel.rounds.last.margin, '省 ¥0.01');
    expect(duel.takeaway, '跑分和核心功耗持平，右侧省 ¥0.01');
    expect(duel.rounds.last.share, lessThan(.5));
  });

  test('同一方案、重复记录与空编号不可重复参赛', () {
    expect(compare(a).ranked, isFalse);
    expect(
      duelOpponents(a, [a, b, BuildPlan(id: b.id), BuildPlan(id: ' '), a]),
      [b],
    );
    expect(duelName(BuildPlan(name: '   ')), '未命名方案');
  });

  test('零价、负价、非有限数与超过上限的报价不会因低价拿分', () {
    for (final price in [
      0.0,
      -10.0,
      double.nan,
      double.infinity,
      kMaxPrice + 1,
    ]) {
      final plan = _copy(a);
      plan.set('gpu', a['gpu']!.copyWith(price: price));
      final duel = compare(plan);
      expect(duel.ranked, isFalse);
      expect(duel.outcome, DuelOutcome.unknown);
      expect(duel.rounds.last.right, isNull);
      expect(duel.rounds.last.outcome, DuelOutcome.unknown);
      expect(duel.scoreAt(5), (0, 0));
    }
  });

  test('缺件、无独显、缺硬盘与明显不兼容只展示可比项', () {
    final noGpu = _copy(a)..set('gpu', null);
    final noDisk = _copy(a)..storages.clear();
    final wrong = _copy(a)..set('motherboard', b['motherboard']);
    for (final plan in [noGpu, noDisk, wrong, BuildPlan()]) {
      final duel = compare(plan);
      expect(duel.outcome, DuelOutcome.unknown);
      expect(duel.scoreAt(5), (0, 0));
      expect(duel.warnings, isNotEmpty);
    }
    expect(compare(noGpu).rounds[2].right, isNull);
    expect(compare(noGpu).rounds[3].right, isNull);
    expect(compare(noDisk).rounds.last.right, isNull);
    expect(compare(wrong).warnings.single, contains('插槽'));
  });

  test('移动显卡和未指定容量的多显存版本不借用其他卡的数字', () {
    for (final name in [
      'RTX 4070 Laptop',
      'RTX 5060 Ti',
      'RTX 4090 魔改',
      '未知显卡',
    ]) {
      final other = _copy(a)..set('gpu', a['gpu']!.copyWith(model: name));
      final duel = compare(other);
      expect(duel.ranked, isFalse, reason: name);
      expect(duel.rounds[2].right, isNull, reason: name);
      expect(duel.rounds[3].right, isNull);
      expect(duel.rounds[0].outcome, DuelOutcome.draw);
    }
  });

  test('极端跑分和无效数字仍能安全绘制动画', () {
    for (final x in [0.0, -1.0, double.infinity, double.nan, null]) {
      final r = DuelRound(DuelMetric.single, x, 25);
      expect(r.outcome, DuelOutcome.unknown);
      expect(r.share, .5);
    }
    final huge = DuelRound(
      DuelMetric.single,
      double.maxFinite,
      double.maxFinite,
    );
    expect(huge.share, .5);
    expect(huge.margin, '持平');
  });
}
