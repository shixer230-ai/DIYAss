import 'dart:math' as math;

import '../models/build_plan.dart';
import '../models/hardware_spec.dart';
import 'compat_check.dart';
import 'workload_hardware.dart';

enum DuelOutcome { left, right, draw, unknown }

enum DuelMetric {
  single('单核'),
  multi('多核'),
  graphics('显卡'),
  watts('核心功耗', lowerWins: true),
  price('清单总价', lowerWins: true);

  const DuelMetric(this.label, {this.lowerWins = false});
  final String label;
  final bool lowerWins;

  String format(double? value) {
    if (value == null) return '待补';
    final text = value.toStringAsFixed(
      value == value.truncateToDouble() ? 0 : 2,
    );
    return switch (this) {
      DuelMetric.watts => '$text W',
      DuelMetric.price => '¥$text',
      _ => text,
    };
  }
}

class DuelRound {
  final DuelMetric metric;
  final double? left;
  final double? right;

  DuelRound(this.metric, double? left, double? right)
    : left = _normal(left),
      right = _normal(right);

  static double? _normal(double? value) {
    if (value == null || !value.isFinite || value <= 0) return null;
    final rounded = double.parse(value.toStringAsFixed(2));
    return rounded > 0 ? rounded : null;
  }

  DuelOutcome get outcome {
    final a = left;
    final b = right;
    if (a == null || b == null) return DuelOutcome.unknown;
    if (a == b) return DuelOutcome.draw;
    return (a < b) == metric.lowerWins ? DuelOutcome.left : DuelOutcome.right;
  }

  // 同一把尺上显示优势份额，低值获胜时用对侧的数值计算
  double get share {
    final a = left;
    final b = right;
    if (a == null || b == null) return 0.5;
    final max = math.max(a, b);
    return (metric.lowerWins ? b : a) / max / (a / max + b / max);
  }

  String get margin {
    if (outcome == DuelOutcome.unknown) return '缺数据';
    if (outcome == DuelOutcome.draw) return '持平';
    final gap = (left! - right!).abs();
    if (metric == DuelMetric.price) return '省 ${metric.format(gap)}';
    if (metric == DuelMetric.watts) return '少 ${metric.format(gap)}';
    final percent = gap / math.min(left!, right!) * 100;
    if (percent < 0.1) return '高不到 0.1%';
    if (!percent.isFinite || percent >= 10000) return '领先';
    return '高 ${percent.toStringAsFixed(1)}%';
  }
}

String duelName(BuildPlan plan) =>
    plan.name.trim().isEmpty ? '未命名方案' : plan.name.trim();

List<BuildPlan> duelOpponents(BuildPlan plan, Iterable<BuildPlan> candidates) {
  final seen = {'', plan.id.trim()};
  return [
    for (final p in candidates)
      if (seen.add(p.id.trim())) p,
  ];
}

class _Side {
  final WorkloadHardware hardware;
  final List<String> issues;
  final double? total;

  _Side._(this.hardware, this.issues, this.total);

  factory _Side(BuildPlan plan, List<HardwareSpec> library) {
    final hw = WorkloadHardware.read(plan, library);
    final issues = [
      for (final item in checkCompatibility(plan, library)) item.message,
    ];
    const essential = {
      'cpu': '处理器',
      'gpu': '独显',
      'motherboard': '主板',
      'ram': '内存',
      'psu': '电源',
      'case': '机箱',
    };
    final absent = [
      for (final entry in essential.entries)
        if (plan[entry.key]?.model.trim().isNotEmpty != true) entry.value,
      if (plan.storages.every((disk) => disk.model.trim().isEmpty) &&
          plan['storage']?.model.trim().isNotEmpty != true)
        '硬盘',
    ];
    if (absent.isNotEmpty) {
      issues.add('缺${absent.join("、")}');
    } else {
      issues.addAll(hw.missing);
    }
    final parts = [...plan.components.values, ...plan.storages];
    final missingPrice = parts.any(
      (part) =>
          !part.price.isFinite || part.price < 0.01 || part.price > kMaxPrice,
    );
    if (missingPrice) issues.add('核对各配件价格');
    final total = absent.isEmpty && !missingPrice ? plan.total : null;
    return _Side._(hw, issues, total);
  }

  double? get single => hardware.verifiedCpu ? hardware.cpu!.cpuzSingle : null;
  double? get multi => hardware.verifiedCpu ? hardware.cpu!.cpuzMulti : null;
  double? get graphics =>
      hardware.card == null ? null : hardware.gpu!.gpuTimeSpy;

  double? get watts {
    final cpu = hardware.cpu?.cpuTdp;
    final gpu = hardware.gpu?.gpuWatts;
    if (!hardware.verifiedCpu ||
        hardware.card == null ||
        cpu == null ||
        gpu == null ||
        cpu <= 0 ||
        gpu <= 0) {
      return null;
    }
    return cpu + gpu;
  }
}

class BuildDuel {
  final List<DuelRound> rounds;
  final List<String> warnings;
  final bool hasReferencePrice;

  BuildDuel._(this.rounds, this.warnings, this.hasReferencePrice);

  factory BuildDuel(
    BuildPlan left,
    BuildPlan right,
    List<HardwareSpec> library,
  ) {
    final a = _Side(left, library);
    final b = _Side(right, library);
    final rounds = [
      DuelRound(DuelMetric.single, a.single, b.single),
      DuelRound(DuelMetric.multi, a.multi, b.multi),
      DuelRound(DuelMetric.graphics, a.graphics, b.graphics),
      DuelRound(DuelMetric.watts, a.watts, b.watts),
      DuelRound(DuelMetric.price, a.total, b.total),
    ];
    final warnings = [
      if (left.id.trim() == right.id.trim() ||
          left.id.trim().isEmpty ||
          right.id.trim().isEmpty)
        '请选择两套不同的方案',
      for (final side in [('左', a), ('右', b)])
        if (side.$2.issues.isNotEmpty)
          '${side.$1}侧，${side.$2.issues.join("，")}',
    ];
    if (warnings.isEmpty &&
        rounds.any((r) => r.outcome == DuelOutcome.unknown)) {
      warnings.add('补齐对应的跑分或功耗后再比');
    }
    return BuildDuel._(
      List.unmodifiable(rounds),
      List.unmodifiable(warnings),
      left.hasRefPrices || right.hasRefPrices,
    );
  }

  bool get ranked => warnings.isEmpty;

  String get takeaway {
    if (!ranked) return '';
    final price = rounds.last;
    final value = switch (price.outcome) {
      DuelOutcome.left => '左侧${price.margin}',
      DuelOutcome.right => '右侧${price.margin}',
      _ => '两套同价',
    };
    for (final round in [rounds[2], rounds[1], rounds[0], rounds[3]]) {
      if (round.outcome == DuelOutcome.draw) continue;
      final side = round.outcome == DuelOutcome.left ? '左侧' : '右侧';
      final metric = round.metric == DuelMetric.watts
          ? '核心功耗'
          : '${round.metric.label}跑分';
      return '$side$metric${round.margin}，$value';
    }
    return '跑分和核心功耗持平，$value';
  }

  (int, int) scoreAt(int revealed) {
    int a = 0, b = 0;
    if (ranked) {
      for (final round in rounds.take(revealed.clamp(0, rounds.length))) {
        if (round.outcome == DuelOutcome.left) a++;
        if (round.outcome == DuelOutcome.right) b++;
      }
    }
    return (a, b);
  }

  DuelOutcome get outcome {
    if (!ranked) return DuelOutcome.unknown;
    final (a, b) = scoreAt(rounds.length);
    if (a == b) return DuelOutcome.draw;
    return a > b ? DuelOutcome.left : DuelOutcome.right;
  }
}
