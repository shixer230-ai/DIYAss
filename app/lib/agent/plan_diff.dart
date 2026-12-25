import '../analysis/radar_axis.dart';
import '../models/build_plan.dart';

/// 单个配件槽位的改动类型
enum PlanChangeKind {
  replaced,
  added,
  removed,
  priceChanged,
}

/// 单个槽位的具体改动明细
class PlanSlotChange {
  const PlanSlotChange({
    required this.slotKey,
    required this.slotLabel,
    required this.kind,
    this.beforeModel,
    this.afterModel,
    this.beforePriceYuan = 0,
    this.afterPriceYuan = 0,
  });

  final String slotKey;
  final String slotLabel;
  final PlanChangeKind kind;
  final String? beforeModel;
  final String? afterModel;
  final int beforePriceYuan;
  final int afterPriceYuan;

  int get priceDeltaYuan => afterPriceYuan - beforePriceYuan;
}

/// 六维能力单项变化（百分点）
class PlanAxisDelta {
  const PlanAxisDelta({
    required this.label,
    required this.deltaPct,
  });

  final String label;
  final int deltaPct;
}

/// 两套配置之间的结构化改动记录
class PlanDiff {
  const PlanDiff({
    required this.beforeTotalYuan,
    required this.afterTotalYuan,
    required this.changes,
    this.axisDeltas = const [],
  });

  final int beforeTotalYuan;
  final int afterTotalYuan;
  final List<PlanSlotChange> changes;
  final List<PlanAxisDelta> axisDeltas;

  int get totalDeltaYuan => afterTotalYuan - beforeTotalYuan;

  bool get hasChanges => changes.isNotEmpty || totalDeltaYuan != 0;

  /// 一行紧凑摘要，用于历史卡片与保存确认提示
  String get compactSummary {
    if (!hasChanges) return '配置未变动';
    final labels = <String>[];
    for (final c in changes) {
      if (!labels.contains(c.slotLabel)) labels.add(c.slotLabel);
    }
    final priceText = formatSignedYuan(totalDeltaYuan);
    if (labels.isEmpty) return '总价 $priceText';
    final head = labels.length <= 3
        ? labels.join('、')
        : '${labels.take(3).join('、')}等';
    return totalDeltaYuan == 0
        ? '改动 ${changes.length} 项：$head'
        : '改动 ${changes.length} 项：$head  $priceText';
  }
}

/// 格式化带正负号的差价文案（如 -¥500 / +¥300 / 差价 ¥0）
String formatSignedYuan(int deltaYuan) {
  if (deltaYuan < 0) return '-¥${-deltaYuan}';
  if (deltaYuan > 0) return '+¥$deltaYuan';
  return '总价不变';
}

const List<(String, String)> _kDiffSlots = [
  ('cpu', 'CPU'),
  ('gpu', '显卡'),
  ('motherboard', '主板'),
  ('ram', '内存'),
  ('psu', '电源'),
  ('cooler', '散热'),
  ('case', '机箱'),
];

String _normModel(String? s) =>
    (s ?? '').trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

PlanSlotChange? _diffComponent({
  required String slotKey,
  required String slotLabel,
  required PlanComponent? before,
  required PlanComponent? after,
}) {
  if (before == null && after == null) return null;
  if (before == null && after != null) {
    return PlanSlotChange(
      slotKey: slotKey,
      slotLabel: slotLabel,
      kind: PlanChangeKind.added,
      afterModel: after.model,
      afterPriceYuan: after.price.round(),
    );
  }
  if (before != null && after == null) {
    return PlanSlotChange(
      slotKey: slotKey,
      slotLabel: slotLabel,
      kind: PlanChangeKind.removed,
      beforeModel: before.model,
      beforePriceYuan: before.price.round(),
    );
  }
  final b = before!;
  final a = after!;
  final bp = b.price.round();
  final ap = a.price.round();
  if (_normModel(b.model) != _normModel(a.model)) {
    return PlanSlotChange(
      slotKey: slotKey,
      slotLabel: slotLabel,
      kind: PlanChangeKind.replaced,
      beforeModel: b.model,
      afterModel: a.model,
      beforePriceYuan: bp,
      afterPriceYuan: ap,
    );
  }
  if (bp != ap) {
    return PlanSlotChange(
      slotKey: slotKey,
      slotLabel: slotLabel,
      kind: PlanChangeKind.priceChanged,
      beforeModel: b.model,
      afterModel: a.model,
      beforePriceYuan: bp,
      afterPriceYuan: ap,
    );
  }
  return null;
}

/// 对比两套配置（支持传入精确估算总价与六维雷达图），输出逐槽位变动明细与能力变化
PlanDiff computePlanDiff({
  required BuildPlan before,
  required BuildPlan after,
  int? beforeTotalYuan,
  int? afterTotalYuan,
  RadarSummary? beforeRadar,
  RadarSummary? afterRadar,
}) {
  final changes = <PlanSlotChange>[];

  for (final (key, label) in _kDiffSlots) {
    final c = _diffComponent(
      slotKey: key,
      slotLabel: label,
      before: before[key],
      after: after[key],
    );
    if (c != null) changes.add(c);
  }

  // 硬盘支持多块，按槽位顺序逐块对比
  final maxStorages = before.storages.length > after.storages.length
      ? before.storages.length
      : after.storages.length;
  for (var i = 0; i < maxStorages; i++) {
    final b = i < before.storages.length ? before.storages[i] : null;
    final a = i < after.storages.length ? after.storages[i] : null;
    final c = _diffComponent(
      slotKey: i == 0 ? 'storage' : 'storage:$i',
      slotLabel: maxStorages == 1 ? '硬盘' : '硬盘 ${i + 1}',
      before: b,
      after: a,
    );
    if (c != null) changes.add(c);
  }

  final axisDeltas = <PlanAxisDelta>[];
  if (beforeRadar != null && afterRadar != null) {
    final beforeByLabel = <String, RadarAxis>{
      for (final ax in beforeRadar.capAxes) ax.label: ax,
    };
    for (final afterAx in afterRadar.capAxes) {
      final beforeAx = beforeByLabel[afterAx.label];
      if (beforeAx == null || !beforeAx.available || !afterAx.available) {
        continue;
      }
      final diffPct =
          (afterAx.score * 100).round() - (beforeAx.score * 100).round();
      if (diffPct.abs() >= 3) {
        axisDeltas.add(PlanAxisDelta(label: afterAx.label, deltaPct: diffPct));
      }
    }
    axisDeltas.sort((a, b) => b.deltaPct.abs().compareTo(a.deltaPct.abs()));
  }

  return PlanDiff(
    beforeTotalYuan: beforeTotalYuan ?? before.total.round(),
    afterTotalYuan: afterTotalYuan ?? after.total.round(),
    changes: changes,
    axisDeltas: axisDeltas.take(3).toList(growable: false),
  );
}
