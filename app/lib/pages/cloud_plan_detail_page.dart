import 'package:flutter/material.dart';

import '../cloud/auth_service.dart';
import '../cloud/cloud_sync.dart';
import '../data/hardware_library.dart';
import '../models/cloud_plan.dart';
import '../storage/build_plan_store.dart';
import '../theme/app_theme.dart';
import '../utils/category_icons.dart';
import '../utils/copy_model.dart';
import 'build_plan_page.dart' show kBuildSlots;
import 'radar_chart_page.dart';

/// 云方案详情：展示方案名、日期、点赞数与完整配件清单；支持看雷达图与一键复制到我的方案；本人上传的可删除
class CloudPlanDetailPage extends StatefulWidget {
  const CloudPlanDetailPage({
    super.key,
    required this.plan,
    this.onOpenPlanTab,
    this.heroKey,
  });

  final CloudPlan plan;

  /// 复制到我的方案后，用户点击「去看看」时切到整机方案页的回调
  final VoidCallback? onOpenPlanTab;
  final String? heroKey;

  @override
  State<CloudPlanDetailPage> createState() => _CloudPlanDetailPageState();
}

class _CloudPlanDetailPageState extends State<CloudPlanDetailPage> {
  final _planStore = BuildPlanStore();
  bool _deleting = false;
  bool _copying = false;
  bool _openingRadar = false;

  bool get _isOwner =>
      AuthService.instance.uid != null &&
      AuthService.instance.uid == widget.plan.owner;

  /// 用当前硬件库直接打开这套云方案的六维雷达图（无需先复制）
  Future<void> _openRadar([BuildContext? originContext]) async {
    if (_openingRadar) return;
    final origin = rectFromContext(originContext);
    setState(() => _openingRadar = true);
    try {
      final lib = await loadHardwareLibrary();
      if (!mounted) return;
      final prefix = widget.heroKey ?? 'cloud_detail_${widget.plan.id}';
      await Navigator.push(
        context,
        GlassPageRoute(
          originRect: origin,
          originRadius: kCardRadius,
          builder: (_) => RadarChartPage(
            plan: widget.plan.plan,
            library: lib,
            heroPrefix: prefix,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _openingRadar = false);
    }
  }

  /// 一键把云方案复制成自己的本地整机方案（价格标为参考价，方便后续改为实付价）
  Future<void> _copyToMyPlans() async {
    if (_copying) return;
    setState(() => _copying = true);
    try {
      final existing = await _planStore.loadAll();
      final cloned = cloneCloudPlanToLocal(
        widget.plan,
        existingNames: existing.map((e) => e.name),
      );
      final updated = [cloned, ...existing];
      await _planStore.saveAll(updated);
      await _planStore.saveCurrentId(cloned.id);
      if (!mounted) return;
      final onOpen = widget.onOpenPlanTab;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已复制「${cloned.name}」到我的方案（价格已标为参考价）'),
          action: onOpen == null
              ? null
              : SnackBarAction(
                  label: '去编辑',
                  onPressed: () {
                    Navigator.pop(context);
                    onOpen();
                  },
                ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('复制失败：${e.toString().replaceFirst('Exception: ', '')}')),
      );
    } finally {
      if (mounted) setState(() => _copying = false);
    }
  }

  Future<void> _delete() async {
    final plan = widget.plan;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('删除云方案'),
        content: Text('确定删除「${plan.name}」吗？删除后无法恢复'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: capsuleButtonStyle(Theme.of(context), fullWidth: false),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _deleting = true);
    try {
      await CloudSync.deleteCloudPlan(plan.id);
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _deleting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final plan = widget.plan;
    final hk = widget.heroKey ?? 'cloud_detail_${plan.id}';
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassAppBar(
        title: TextHero(
          tag: '${hk}_name',
          text: plan.name,
          style: theme.appBarTheme.titleTextStyle ??
              theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        ),
        actions: [
          if (_isOwner)
            IconButton(
              onPressed: _deleting ? null : _delete,
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          glassAppBarClearance(context) + 16,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          Row(
            children: [
              Text(
                plan.date,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const Spacer(),
              Icon(
                Icons.favorite,
                color: context.appColors.like,
                size: 18,
              ),
              const SizedBox(width: 4),
              Text('${plan.likeCount}', style: theme.textTheme.bodyMedium),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('总价', style: theme.textTheme.titleMedium),
              const SizedBox(width: 8),
              Text(
                '¥${_fmt(plan.total)}',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.primary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: GlassPressFeedback(
                  clipRadius: kPillRadius,
                  child: FilledButton.icon(
                    onPressed: _copying ? null : _copyToMyPlans,
                    style: capsuleButtonStyle(theme),
                    icon: const Icon(Icons.copy_all_outlined, size: 18),
                    label: Text(_copying ? '复制中…' : '复制到我的方案'),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GlassPressFeedback(
                  clipRadius: kPillRadius,
                  child: Builder(
                    builder: (btnCtx) => OutlinedButton.icon(
                      onPressed: _openingRadar
                          ? null
                          : () => _openRadar(btnCtx),
                      style: capsuleOutlinedButtonStyle(theme),
                      icon: const Icon(Icons.radar, size: 18),
                      label: const Text('看雷达图'),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Card(
            child: Column(children: _rows(context, theme)),
          ),
        ],
      ),
    );
  }

  /// 按槽位顺序列出已选配件（跳过空槽位），行间用分割线隔开
  List<Widget> _rows(BuildContext context, ThemeData theme) {
    final p = widget.plan.plan;
    final rows = <Widget>[];
    for (final slot in kBuildSlots) {
      if (slot.key == 'storage') {
        for (final c in p.storages) {
          rows.add(_row(context, theme, '硬盘', c.model, c.brand, c.price));
        }
        continue;
      }
      final c = p[slot.key];
      if (c == null) continue;
      rows.add(_row(context, theme, slot.category, c.model, c.brand, c.price));
    }
    final out = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      if (i > 0) out.add(const Divider(indent: 52, endIndent: 16));
      out.add(rows[i]);
    }
    return out;
  }

  Widget _row(
    BuildContext context,
    ThemeData theme,
    String category,
    String model,
    String brand,
    double price,
  ) {
    return InkWell(
      onTap: () => copyHardwareModel(context, model, brand: brand),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            CategoryBadge(category: category),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    model,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (brand.isNotEmpty)
                    Text(
                      brand,
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                ],
              ),
            ),
            Text(
              '¥${_fmt(price)}',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.primary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 4),
            CopyModelButton(model: model, brand: brand),
          ],
        ),
      ),
    );
  }
}

String _fmt(double p) =>
    p == p.roundToDouble() ? p.toStringAsFixed(0) : p.toStringAsFixed(2);
