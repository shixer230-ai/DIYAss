import 'dart:convert';

import 'package:diy_helper/analysis/custom_comparison.dart';
import 'package:diy_helper/analysis/value_index.dart';
import 'package:diy_helper/models/build_plan.dart';
import 'package:diy_helper/models/custom_item.dart';
import 'package:flutter_test/flutter_test.dart';

BuildPlan _plan(String name, double price, {bool reference = false}) =>
    BuildPlan(
      id: name,
      name: name,
      components: {
        'cpu': PlanComponent(
          category: 'CPU',
          brand: '',
          model: 'CPU',
          price: price,
          platform: '',
          isRefPrice: reference,
        ),
      },
    );

CustomItem _game(
  Map<String, double> scores, [
  String desc = '2K 高画质，目标 120 帧',
]) => CustomItem(category: '游戏', name: '测试', description: desc, scores: scores);

void main() {
  test('目标只从明确的帧率要求读取，兼容中英文单位和全角数字', () {
    for (final text in [
      '2K 高画质，关闭插帧，目标 120 帧',
      '目标１２０fps',
      '目标：120 FPS',
      '1440P 目标帧率 120',
      '平均帧率目标=120',
      '2K（均帧目标120帧）',
      '目标 120 帧/秒，原生分辨率',
      '目标FPS 120',
    ]) {
      expect(customFpsTarget(text), 120, reason: text);
    }
    expect(customFpsTarget('目标均帧 59.94'), 59.94);
  });

  test('不猜测分辨率、显示器、实测记录、范围、低帧或多个目标', () {
    for (final text in [
      '',
      '2K 高画质',
      '3840×2160 144Hz',
      '目标 144 Hz',
      '目标 1080p',
      '实测 120 FPS',
      '120 帧',
      '锁帧 60',
      '目标 120',
      '目标 0 帧',
      '目标 -60 帧',
      '目标 60-90 帧',
      '目标 60 至 90 FPS',
      '目标 60 帧 / 90 帧',
      '目标 60 帧，目标 120 帧',
      '目标均帧 60 帧，90 FPS',
      '1% Low 目标 60 FPS',
      '最低帧 目标 60 帧',
      '非目标 60 帧',
      '无目标 90 帧',
      '目标 60 帧以下',
      '60 帧生成',
    ]) {
      expect(customFpsTarget(text), isNull, reason: text);
    }
  });

  test('粘贴分数接受单位与千分位，拒绝非有限、混合单位及描述', () {
    expect(parseCustomScore(' １２０．５ FPS ', game: true), 120.5);
    expect(parseCustomScore('59.99 帧/秒', game: true), 59.99);
    expect(parseCustomScore('16,588.25分', game: false), 16588.25);
    expect(parseCustomScore('120 FPS', game: false), isNull);
    expect(parseCustomScore('120分', game: true), isNull);
    for (final text in [
      '',
      '0',
      '-1',
      'Infinity',
      'NaN',
      '1e999',
      '1,25',
      '60 帧 80 帧',
      '120Hz',
      '2k 60fps',
      '1% Low 42',
    ]) {
      expect(parseCustomScore(text, game: true), isNull, reason: text);
    }
  });

  test('低价未达到目标不能获推荐，达标按最低总价，列表仍按性价比', () {
    final plans = [_plan('入门', 2300), _plan('电竞', 5200), _plan('旗舰', 7000)];
    final item = _game({'入门': 119.999, '电竞': 120, '旗舰': 175});
    final result = CustomComparison(plans, item);
    expect(result.summary, '2 套均帧达到 120，电竞已填总价最低（¥5200）');
    expect(result.rows.first.name, '入门');
    expect(
      rankCustomPlans(plans, item).map((e) => e.planName),
      equals(result.rows.map((e) => e.name)),
    );
    expect(item.scores['入门'], 119.999);
    expect(customScoreText(item.scores['入门']!), '119.999');
  });

  test('无人达到均帧时显示最高成绩和差距，微小差值不四舍五入成达标', () {
    final plans = [_plan('甲', 4800), _plan('乙', 4000)];
    final item = _game({'甲': 118.65, '乙': 110});
    expect(
      CustomComparison(plans, item).summary,
      contains('甲均帧最高 118.65，距 120 帧还差 1.35 帧'),
    );
    item.setScore('甲', 119.999);
    expect(CustomComparison(plans, item).summary, contains('差不到 0.01 帧'));
  });

  test('零总价和无效总价保留成绩，避免冒充最低价，参考价单独标明', () {
    final plans = [
      _plan('无价', 0),
      _plan('负价', -2),
      _plan('错误', double.nan),
      _plan('参考方案', 5200, reference: true),
    ];
    final item = _game({'无价': 165, '负价': 135, '错误': 150});
    expect(CustomComparison(plans, item).summary, contains('补齐价格'));
    expect(rankCustomPlans(plans, item), isEmpty);
    item.setScore('参考方案', 120);
    expect(
      CustomComparison(plans, item).summary,
      '4 套均帧达到 120，参考方案已填总价最低（参考价 ¥5200）',
    );
    expect(rankCustomPlans(plans, item).single.index, closeTo(120 / 5.2, 1e-9));
  });

  test('没有手填成绩时不给推测，无价格也不生成性价比', () {
    final item = _game({'已经删除的方案': 300});
    final plans = [_plan('乙', 0), _plan('甲', 100)];
    final result = CustomComparison(plans, item);
    expect(result.rows.map((row) => row.name), ['乙', '甲']);
    expect(result.summary, contains('填平均帧率'));
    expect(result.summary, isNot(contains('达到')));
    expect(rankCustomPlans(plans, item), isEmpty);
  });

  test('含零价配件的正总价只比较已填部分，保留原成本和排序', () {
    final reused = _plan('利旧', 3000);
    reused.set(
      'gpu',
      const PlanComponent(
        category: '显卡',
        brand: '',
        model: '显卡',
        price: 0,
        platform: '',
      ),
    );
    final plans = [reused, _plan('新机', 5800)];
    final item = _game({'利旧': 122, '新机': 140});
    final result = CustomComparison(plans, item);
    expect(result.summary, contains('利旧已填总价最低（¥3000）'));
    expect(rankCustomPlans(plans, item).first.price, 3000);
  });

  test('工程项目明确高值优先，其他项目提示统一打分标准', () {
    final plans = [_plan('主流', 4800)];
    String hint(String category) => CustomComparison(
      plans,
      CustomItem(category: category, name: '项目'),
    ).summary;
    expect(hint('工程项目'), contains('别填耗时'));
    expect(hint('其它'), contains('越高越好'));
  });

  test('无目标或非游戏的已填成绩，区分最高分和性价比', () {
    final plans = [_plan('旗舰', 10000), _plan('主流', 4000)];
    final item = _game({'旗舰': 156, '主流': 115}, '4K 高画质，144Hz');
    expect(CustomComparison(plans, item).summary, '旗舰均帧最高 156，主流性价比最高');
    for (final category in ['工程项目', '其它']) {
      final work = CustomItem(
        category: category,
        name: '项目',
        scores: item.scores,
        description: '目标 120 帧',
      );
      final comparison = CustomComparison(plans, work);
      expect(comparison.target, isNull);
      expect(comparison.summary, '旗舰得分最高 156，主流性价比最高');
      expect(work.scoreLabel, '性能分');
    }
  });

  test('兼容原五字段与字符串分数，跳过不可序列化分数，编辑不污染旧对象', () {
    final saved = CustomItem.fromJson({
      'id': 'c1',
      'category': '游戏',
      'name': '旧项目',
      'description': '原画质',
      'scores': {'p1': '126.875', 'p2': 84, 'p3': 'NaN', 'p4': 'Infinity'},
    });
    final edit = _game(saved.scores);
    edit.setScore('p1', 42);
    saved.setScore('p1', double.infinity);
    saved.setScore('p2', double.nan);
    expect(saved.scoreOf('p1'), 126.875);
    expect(saved.scoreOf('p2'), 84);
    expect(saved.scoreOf('p3'), isNull);
    expect(jsonDecode(jsonEncode(saved.toJson())), {
      'id': 'c1',
      'category': '游戏',
      'name': '旧项目',
      'description': '原画质',
      'scores': {'p1': 126.875, 'p2': 84},
    });
  });
}
