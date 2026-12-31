import '../models/build_plan.dart';
import '../models/custom_item.dart';

String _normalize(String source) => source.trim().replaceAllMapped(
  RegExp(r'[０-９．，：]'),
  (match) => String.fromCharCode(match[0]!.codeUnitAt(0) - 0xfee0),
);

double? parseCustomScore(String input, {required bool game}) {
  final unit = game
      ? RegExp(r'(?:fps|帧(?:/秒)?)$', caseSensitive: false)
      : RegExp(r'分$');
  final text = _normalize(input).replaceFirst(unit, '').trim();
  if (text.contains(',') &&
      !RegExp(r'^\d{1,3}(?:,\d{3})+(?:\.\d+)?$').hasMatch(text)) {
    return null;
  }
  final value = double.tryParse(text.replaceAll(',', ''));
  return value != null && value.isFinite && value > 0 ? value : null;
}

// 只接受明确的平均帧率目标，避免将分辨率、刷新率和跑分记录当成目标
final _fpsTarget = RegExp(
  r'(?:^|[\s,、;；（(])(?:目标\s*(平均帧率|均帧|帧率|fps)?|'
  r'(平均帧率|均帧|帧率|fps)\s*目标)\s*[:=]?\s*'
  r'(\d+(?:\.\d+)?)\s*(fps|帧(?:/秒)?)?(?=\s*(?:$|[,、;；）)]))',
  caseSensitive: false,
);
final _otherMetric = RegExp(
  r'\d\s*(?:fps|帧)|(?:低|最低|最小|峰值)帧|\d\s*%\s*low',
  caseSensitive: false,
);

double? customFpsTarget(String description) {
  final text = _normalize(description);
  final match = _fpsTarget.firstMatch(text);
  if (match == null || '目标'.allMatches(text).length != 1) return null;
  if (match[1] == null && match[2] == null && match[4] == null) return null;
  if (_otherMetric.hasMatch(text.replaceRange(match.start, match.end, ' '))) {
    return null;
  }
  final value = double.tryParse(match[3]!);
  return value != null && value.isFinite && value > 0 ? value : null;
}

String customScoreText(double n) =>
    n.toString().replaceFirst(RegExp(r'\.0$'), '');

String _price(double n) =>
    n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toStringAsFixed(2);

class CustomResult {
  final BuildPlan plan;
  final double? score;
  final double price;

  final int _position;
  CustomResult(this.plan, CustomItem item, this._position)
    : score = item.scoreOf(plan.id),
      price = plan.total;

  String get name => plan.name.trim().isEmpty ? '未命名方案' : plan.name;
  String get priceLabel {
    if (!price.isFinite || price <= 0) return '待补价格';
    return '${plan.hasRefPrices ? '参考价 ' : ''}¥${_price(price)}';
  }

  double? get index {
    if (score == null || !price.isFinite || price <= 0) return null;
    final value = score! / price * 1000;
    return value.isFinite && value > 0 ? value : null;
  }
}

class CustomComparison {
  final CustomItem item;
  final List<CustomResult> rows;
  final double? target;

  CustomComparison(List<BuildPlan> plans, this.item)
    : target = item.category == '游戏' ? customFpsTarget(item.description) : null,
      rows = [
        for (final (i, plan) in plans.indexed) CustomResult(plan, item, i),
      ] {
    rows.sort((a, b) {
      final byIndex = (b.index ?? 0).compareTo(a.index ?? 0);
      if (byIndex != 0) return byIndex;
      final byScore = (b.score ?? 0).compareTo(a.score ?? 0);
      if (byScore != 0) return byScore;
      return a._position.compareTo(b._position);
    });
  }

  String get summary {
    final scored = rows.where((r) => r.score != null);
    final game = item.category == '游戏';
    final goal = target;
    if (scored.isEmpty) {
      if (item.category == '工程项目') {
        return '填每秒完成量或跑分，别填耗时，点 ✓ 保存';
      }
      if (!game) return '按同一标准打分，越高越好，点 ✓ 保存';
      final prefix = goal == null ? '' : '目标 ${customScoreText(goal)} 帧，';
      return '$prefix同画质填平均帧率，点 ✓ 保存';
    }

    final fastest = scored.reduce((a, b) => b.score! > a.score! ? b : a);
    final value = customScoreText(fastest.score!);
    if (goal != null) {
      final targetLabel = customScoreText(goal);
      final qualified = scored.where((r) => r.score! >= goal);
      if (qualified.isEmpty) {
        final gap = goal - fastest.score!;
        final shortfall = gap < 0.01
            ? '差不到 0.01'
            : '还差 ${customScoreText(double.parse(gap.toStringAsFixed(2)))}';
        return '${fastest.name}均帧最高 $value，距 $targetLabel 帧$shortfall 帧';
      }
      final priced = qualified.where((r) => r.index != null);
      final count = '${qualified.length} 套均帧达到 $targetLabel';
      if (priced.isEmpty) return '$count，补齐价格后可比价';
      final cheapest = priced.reduce((a, b) => b.price < a.price ? b : a);
      return '$count，${cheapest.name}已填总价最低（${cheapest.priceLabel}）';
    }

    final metric = game ? '均帧' : '得分';
    final high = '${fastest.name}$metric最高 $value';
    final best = rows.first;
    if (best.index == null) return '$high，补齐价格后可比价';
    if (rows.where((r) => r.index != null).length == 1) {
      final unit = game ? '帧' : '分';
      return '${best.name} 每千元 ${best.index!.toStringAsFixed(1)} $unit';
    }
    if (best == fastest) return '$high，性价比也最高';
    return '$high，${best.name}性价比最高';
  }
}
