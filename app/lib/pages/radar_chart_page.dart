import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../analysis/radar_axis.dart';
import '../analysis/workload_report.dart';
import '../models/build_plan.dart';
import '../models/custom_item.dart';
import '../models/hardware_spec.dart';
import '../theme/app_theme.dart';
import '../utils/copy_model.dart';
import 'radar_workloads.dart';

/// 六维雷达图页：展示某个方案在六个维度上的得分轮廓
/// 六维：单核 / 多核 / 显卡 / 功耗 / 性价比 / 兼容性，越靠外越好
class RadarChartPage extends StatefulWidget {
  const RadarChartPage({
    super.key,
    required this.plan,
    required this.library,
    this.heroPrefix,
    this.records = const [],
  });

  final BuildPlan plan;
  final List<HardwareSpec> library;
  final String? heroPrefix;
  final List<CustomItem> records;

  @override
  State<RadarChartPage> createState() => _RadarChartPageState();
}

class _RadarChartPageState extends State<RadarChartPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _grow;
  late final RadarSummary _summary;
  late final WorkloadReport _workloads;
  final _RadarLabelCache _labelCache = _RadarLabelCache();
  int _tab = 0;

  /// 当前板块对应的轴：0 = 性能六维，1 = 场景六维
  List<RadarAxis> get _currentAxes =>
      _tab == 0 ? _summary.perfAxes : _summary.capAxes;

  CompatLevel get _compat => _summary.compat;

  @override
  void initState() {
    super.initState();
    _summary = computeRadarSummary(widget.plan, widget.library);
    _workloads = describeWorkloads(widget.plan, widget.library, summary: _summary);
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    _grow = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    _controller.forward();
  }

  @override
  void dispose() {
    _labelCache.dispose();
    _grow.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = widget.plan.name.isEmpty ? '未命名方案' : widget.plan.name;
    final prefix = widget.heroPrefix;
    final priceText = '¥${widget.plan.total.toStringAsFixed(0)}';
    final topClearance =
        MediaQuery.paddingOf(context).top + kToolbarHeight + kGlassSegmentedHeight;
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          ListView(
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              16,
              topClearance + 12,
              16,
              24 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Expanded(
                    child: TextHero(
                      tag: prefix == null ? null : '${prefix}_name',
                      text: name,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (widget.plan.total > 0) ...[
                    const SizedBox(width: 10),
                    Text(
                      priceText,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: theme.colorScheme.primary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: Align(
                  key: ValueKey(_tab),
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _tab == 0 ? '越靠外越好，功耗越低越满' : '越靠外越适合该场景',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              _hardwareCard(theme),
              const SizedBox(height: 8),
              SizedBox(
                height: 360,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // 静态网格与同价均衡参考虚线层：生长动画 168 帧内零重绘
                    RepaintBoundary(
                      child: CustomPaint(
                        size: Size.infinite,
                        painter: _RadarGridPainter(
                          axes: _currentAxes,
                          scheme: theme.colorScheme,
                        ),
                      ),
                    ),
                    // 动态数据多边形与计数标签层：直接由 CustomPainter.repaint 驱动，跳过 Widget 重建
                    RepaintBoundary(
                      child: CustomPaint(
                        size: Size.infinite,
                        painter: _RadarDataPainter(
                          axes: _currentAxes,
                          animation: _grow,
                          scheme: theme.colorScheme,
                          colors: context.appColors,
                          textTheme: theme.textTheme,
                          textScaler: MediaQuery.textScalerOf(context),
                          labelCache: _labelCache,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOutCubic,
                child: Column(
                  key: ValueKey('details-$_tab'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _radarKeyAndFocus(theme),
                    if (_tab == 0) ...[
                      const SizedBox(height: 10),
                      _compatStatus(theme),
                    ],
                    const SizedBox(height: 10),
                    RadarWorkloads(
                      report: _workloads,
                      planId: widget.plan.id,
                      records: widget.records,
                      scenario: _tab == 1,
                    ),
                    if (_visibleNotes.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      _notesSection(theme, _visibleNotes),
                    ],
                    const SizedBox(height: 12),
                    AnimatedBuilder(
                      animation: _grow,
                      builder: (context, _) => _legendCard(theme, _grow.value),
                    ),
                    const SizedBox(height: 12),
                    _explainCard(theme),
                  ],
                ),
              ),
            ],
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: GlassTopChrome(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: kToolbarHeight,
                    child: AppBar(
                      primary: false,
                      backgroundColor: Colors.transparent,
                      surfaceTintColor: Colors.transparent,
                      elevation: 0,
                      scrolledUnderElevation: 0,
                      title: const Text('雷达图'),
                    ),
                  ),
                  GlassSegmentedBar(
                    labels: const ['性能六维', '场景六维'],
                    selectedIndex: _tab,
                    onSelected: (i) {
                      if (i == _tab) return;
                      setState(() => _tab = i);
                      _controller.forward(from: 0);
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 硬件型号卡片：列出方案各槽位的硬件型号，方便对照雷达图查看
  Widget _hardwareCard(ThemeData theme) {
    const order = ['cpu', 'cooler', 'gpu', 'motherboard', 'ram', 'psu', 'case'];
    final parts = <PlanComponent>[
      for (final key in order)
        if (widget.plan[key] != null) widget.plan[key]!,
      ...widget.plan.storages,
    ];
    if (parts.isEmpty) return const SizedBox.shrink();

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '硬件型号',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            for (final c in parts)
              InkWell(
                borderRadius: BorderRadius.circular(kInnerRadius),
                onTap: () => copyHardwareModel(context, c.model, brand: c.brand),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 56,
                        child: Text(
                          c.category,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(c.model, style: theme.textTheme.bodyMedium),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        Icons.copy_rounded,
                        size: 15,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 图例标识 + 基于同价均衡参考推导出的配置重点（无框轻量排版）
  Widget _radarKeyAndFocus(ThemeData theme) {
    final scheme = theme.colorScheme;
    final colors = context.appColors;
    final refPrice = _summary.referencePrice;
    final focus = analyzeRadarFocus(_currentAxes);
    final hasHighlights = focus.highlights.isNotEmpty;
    final accent = hasHighlights
        ? colors.danger
        : (refPrice == null ? scheme.onSurfaceVariant : scheme.primary);

    Widget dotKey(Color color, String text) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
            Text(
              text,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        );

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (refPrice != null) ...[
            Wrap(
              spacing: 14,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: [
                dotKey(scheme.primary, '当前配置'),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 14,
                      height: 8,
                      child: CustomPaint(
                        painter: _DashKeyPainter(
                          scheme.onSurfaceVariant.withValues(alpha: 0.65),
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '¥${refPrice.round()} 均衡参考',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                dotKey(colors.danger, '超参考亮点'),
              ],
            ),
            const SizedBox(height: 12),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(
                hasHighlights
                    ? Icons.north_east_rounded
                    : Icons.balance_rounded,
                size: 18,
                color: accent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  focus.headline,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
          if (hasHighlights)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 26),
              child: Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  for (final a in focus.highlights)
                    Text(
                      '${a.label} +${a.deltaVsRef}%',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: a.over ? colors.bonus : colors.danger,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// 每根轴的原始值、得分百分比及相对同价参考差值
  Widget _legendCard(ThemeData theme, double progress) {
    final colors = context.appColors;
    final scheme = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Column(
          children: [
            for (var i = 0; i < _currentAxes.length; i++) ...[
              if (i > 0) const Divider(),
              _legendRow(theme, scheme, colors, _currentAxes[i], progress),
            ],
          ],
        ),
      ),
    );
  }

  Widget _legendRow(
    ThemeData theme,
    ColorScheme scheme,
    AppColors colors,
    RadarAxis a,
    double progress,
  ) {
    final scoreColor = !a.available
        ? scheme.onSurfaceVariant
        : a.over
            ? colors.bonus
            : (a.beatsRef ? colors.danger : scheme.primary);
    final labelColor = !a.available
        ? scheme.onSurfaceVariant
        : a.over
            ? colors.bonus
            : (a.beatsRef ? colors.danger : scheme.onSurface);
    final delta = a.deltaVsRef;
    final ref = a.refScore;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    a.label,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: a.beatsRef || a.over
                          ? FontWeight.w700
                          : FontWeight.w600,
                      color: labelColor,
                    ),
                  ),
                ),
                if (a.beatsRef) ...[
                  const SizedBox(width: 4),
                  Icon(
                    Icons.north_east_rounded,
                    size: 14,
                    color: a.over ? colors.bonus : colors.danger,
                  ),
                ],
              ],
            ),
          ),
          Text(
            a.animatedRaw(progress),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 14),
          SizedBox(
            width: 78,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  a.available ? '${(a.score * 100 * progress).round()}%' : '待测',
                  textAlign: TextAlign.right,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: scoreColor,
                  ),
                ),
                if (a.available && ref != null && delta != null)
                  Text(
                    a.beatsRef
                        ? '超参考 +$delta%'
                        : '参考 ${(ref * 100).round()}%',
                    textAlign: TextAlign.right,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: a.beatsRef
                          ? (a.over ? colors.bonus : colors.danger)
                          : scheme.onSurfaceVariant,
                      fontWeight:
                          a.beatsRef ? FontWeight.w600 : FontWeight.normal,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 兼容性结论：纯展示不套胶囊框
  Widget _compatStatus(ThemeData theme) {
    final hasIssue = _compat.issues.isNotEmpty;
    final colors = context.appColors;
    final accent = hasIssue ? colors.warning : colors.success;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                hasIssue ? Icons.error_outline : Icons.check_circle_outline,
                color: accent,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '兼容性 ${_compat.level} 级  ${_compat.note}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
          for (final msg in _compat.issues)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 26),
              child: Text(
                msg,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.warning),
              ),
            ),
        ],
      ),
    );
  }

  List<String> get _visibleNotes => [
        ..._summary.notes,
        if (_tab == 1 && _summary.backendHint != null) _summary.backendHint!,
      ];

  /// 评分提示：无框轻量展示，减少页面框层
  Widget _notesSection(ThemeData theme, List<String> notes) {
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              Icons.info_outline,
              size: 16,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final n in notes)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text(
                      n,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 算法说明：收起为液态玻璃胶囊，点击原地平滑展开
  Widget _explainCard(ThemeData theme) {
    final cap = _tab == 1;
    return GlassExpandable(
      header: Text(
        '评分怎么算的',
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (cap) ...[
              _explainLine(theme, '3A 游戏', kRadarAxisDescriptions['aaa']!),
              _explainLine(theme, '网游', kRadarAxisDescriptions['esports']!),
              _explainLine(theme, '视频创作', kRadarAxisDescriptions['video']!),
              _explainLine(theme, '综合性能', kRadarAxisDescriptions['general']!),
              _explainLine(theme, 'AI 创作', kRadarAxisDescriptions['ai']!),
              _explainLine(theme, '稳定性', kRadarAxisDescriptions['stability']!),
              _explainLine(theme, '基准与缺失', '采用固定参考基准，超过 100% 亮金色附加分，缺关键参数标「待测」'),
              _explainLine(theme, '同价均衡参考', '虚线轮廓代表同价位主流均衡配置，领先参考 ≥3% 的维度会高亮并标为配置重点'),
            ] else ...[
              _explainLine(theme, '单核', kRadarAxisDescriptions['single']!),
              _explainLine(theme, '多核', kRadarAxisDescriptions['multi']!),
              _explainLine(theme, '显卡', kRadarAxisDescriptions['gpu']!),
              _explainLine(theme, '功耗', kRadarAxisDescriptions['power']!),
              _explainLine(theme, '性价比', kRadarAxisDescriptions['value']!),
              _explainLine(theme, '兼容性', kRadarAxisDescriptions['compat']!),
              _explainLine(theme, '同价均衡参考', '虚线轮廓代表同价位主流均衡配置，领先参考 ≥3% 的维度会高亮并标为配置重点'),
              const SizedBox(height: 8),
              _explainHeader(theme, '性价比排行'),
              _explainLine(theme, '跑分项目', '跑分 ÷ 整机总价 × 1000，越大越划算'),
              _explainLine(theme, 'CPU-Z 单核', '指数加权再除以总价，更突出单核差距'),
              _explainLine(theme, '整机功耗', 'CPU + 显卡功耗，越低越省电'),
              _explainLine(theme, '自定义项目', '自填分数 ÷ 整机总价 × 1000'),
            ],
          ],
        ),
      ),
    );
  }

  Widget _explainHeader(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        title,
        style: theme.textTheme.bodyMedium?.copyWith(
          fontWeight: FontWeight.w700,
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  Widget _explainLine(ThemeData theme, String title, String body) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: RichText(
        text: TextSpan(
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
          children: [
            TextSpan(
              text: '$title：',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            TextSpan(text: body),
          ],
        ),
      ),
    );
  }
}

/// 雷达图标签 TextPainter 生命周期缓存：仅在文案或样式变化时重新 layout，并在页面销毁时释放底层 Paragraph
class _RadarLabelCache {
  final Map<String, ({String text, TextStyle? titleStyle, TextStyle? rawStyle, TextScaler scaler, TextPainter painter})>
      _axisLabels = {};
  final Map<String, ({String text, TextStyle? style, TextScaler scaler, TextPainter painter})>
      _overLabels = {};

  TextPainter axisLabel({
    required String key,
    required String title,
    required String raw,
    required TextStyle? titleStyle,
    required TextStyle? rawStyle,
    required TextScaler scaler,
  }) {
    final fullKey = '$title\n$raw';
    final cached = _axisLabels[key];
    if (cached != null &&
        cached.text == fullKey &&
        cached.titleStyle == titleStyle &&
        cached.rawStyle == rawStyle &&
        cached.scaler == scaler) {
      return cached.painter;
    }
    cached?.painter.dispose();
    final tp = TextPainter(
      text: TextSpan(
        children: [
          TextSpan(text: '$title\n', style: titleStyle),
          TextSpan(text: raw, style: rawStyle),
        ],
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    _axisLabels[key] = (
      text: fullKey,
      titleStyle: titleStyle,
      rawStyle: rawStyle,
      scaler: scaler,
      painter: tp,
    );
    return tp;
  }

  TextPainter overLabel({
    required String key,
    required String text,
    required TextStyle? style,
    required TextScaler scaler,
  }) {
    final cached = _overLabels[key];
    if (cached != null &&
        cached.text == text &&
        cached.style == style &&
        cached.scaler == scaler) {
      return cached.painter;
    }
    cached?.painter.dispose();
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    _overLabels[key] = (
      text: text,
      style: style,
      scaler: scaler,
      painter: tp,
    );
    return tp;
  }

  void dispose() {
    for (final entry in _axisLabels.values) {
      entry.painter.dispose();
    }
    _axisLabels.clear();
    for (final entry in _overLabels.values) {
      entry.painter.dispose();
    }
    _overLabels.clear();
  }
}

/// 雷达图静态背景画笔：4 层同心网格环 + 轴线 + 同价均衡参考虚线多边形（生长动画期零重绘）
class _RadarGridPainter extends CustomPainter {
  _RadarGridPainter({
    required this.axes,
    required this.scheme,
  });

  final List<RadarAxis> axes;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final n = axes.length;
    if (n == 0) return;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 44;
    final step = 2 * math.pi / n;

    Offset pointAt(int i, double r) {
      final angle = -math.pi / 2 + i * step;
      return center + Offset(math.cos(angle) * r, math.sin(angle) * r);
    }

    final gridPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = scheme.onSurface.withValues(alpha: 0.10);
    final outerGridPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..color = scheme.onSurface.withValues(alpha: 0.18);
    final ringWash = Paint()
      ..style = PaintingStyle.fill
      ..color = scheme.primary.withValues(alpha: 0.035);
    final axisPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = scheme.onSurface.withValues(alpha: 0.16);

    // 4 层同心网格环（由外向内画，交替微着色增强层次）
    for (var ring = 4; ring >= 1; ring--) {
      final r = radius * ring / 4;
      final path = Path();
      for (var i = 0; i < n; i++) {
        final p = pointAt(i, r);
        i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      path.close();
      if (ring.isEven) canvas.drawPath(path, ringWash);
      canvas.drawPath(path, ring == 4 ? outerGridPaint : gridPaint);
    }
    for (var i = 0; i < n; i++) {
      canvas.drawLine(center, pointAt(i, radius), axisPaint);
    }

    // 同等价位均衡参考虚线多边形（置于数据多边形下方，一眼对照突出项）
    final hasRef = axes.any((a) => a.refScore != null);
    if (hasRef) {
      final refPts = <Offset>[
        for (var i = 0; i < n; i++)
          pointAt(i, radius * (axes[i].refScore ?? 0.0).clamp(0.0, 1.28)),
      ];
      final refPath = Path();
      for (var i = 0; i < n; i++) {
        i == 0
            ? refPath.moveTo(refPts[i].dx, refPts[i].dy)
            : refPath.lineTo(refPts[i].dx, refPts[i].dy);
      }
      refPath.close();
      canvas.drawPath(
        refPath,
        Paint()..color = scheme.onSurface.withValues(alpha: 0.035),
      );
      _drawDashedPolygon(
        canvas,
        refPts,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..strokeCap = StrokeCap.round
          ..color = scheme.onSurfaceVariant.withValues(alpha: 0.55),
      );
    }
  }

  void _drawDashedPolygon(Canvas canvas, List<Offset> pts, Paint paint) {
    const dashLen = 5.0;
    const gapLen = 4.0;
    for (var i = 0; i < pts.length; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % pts.length];
      final diff = b - a;
      final dist = diff.distance;
      if (dist <= 0) continue;
      final dir = diff / dist;
      var cur = 0.0;
      while (cur < dist) {
        final end = math.min(cur + dashLen, dist);
        canvas.drawLine(a + dir * cur, a + dir * end, paint);
        cur += dashLen + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RadarGridPainter old) =>
      old.axes != axes || old.scheme != scheme;
}

/// 雷达图动态数据画笔：数据多边形（随 animation 从中心长出）+ 超参考光束 + 顶点 + 缓存标签
class _RadarDataPainter extends CustomPainter {
  _RadarDataPainter({
    required this.axes,
    required this.animation,
    required this.scheme,
    required this.colors,
    required this.textTheme,
    required this.textScaler,
    required this.labelCache,
  }) : super(repaint: animation) {
    _haloStroke
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeJoin = StrokeJoin.round
      ..color = scheme.primary.withValues(alpha: 0.16);
    _dataStroke
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeJoin = StrokeJoin.round
      ..color = scheme.primary;
    _beamPaint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round;
    _dotPaint.color = scheme.primary;
    _dotCore.color = scheme.surface;
    _missingStroke
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = scheme.onSurfaceVariant;
    _bonusGlow.color = colors.bonus.withValues(alpha: 0.28);
    _bonusDot.color = colors.bonus;
    _dangerGlow.color = colors.danger.withValues(alpha: 0.28);
    _dangerDot.color = colors.danger;
    _whiteDot.color = Colors.white;
  }

  final List<RadarAxis> axes;
  final Animation<double> animation;
  final ColorScheme scheme;
  final AppColors colors;
  final TextTheme textTheme;
  final TextScaler textScaler;
  final _RadarLabelCache labelCache;

  final Paint _fillPaint = Paint();
  final Paint _haloStroke = Paint();
  final Paint _dataStroke = Paint();
  final Paint _beamPaint = Paint();
  final Paint _dotPaint = Paint();
  final Paint _dotCore = Paint();
  final Paint _missingStroke = Paint();
  final Paint _bonusGlow = Paint();
  final Paint _bonusDot = Paint();
  final Paint _dangerGlow = Paint();
  final Paint _dangerDot = Paint();
  final Paint _whiteDot = Paint();

  Size? _lastFillSize;
  ui.Shader? _cachedFillShader;

  @override
  void paint(Canvas canvas, Size size) {
    final n = axes.length;
    if (n == 0) return;
    final progress = animation.value;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 44;
    final step = 2 * math.pi / n;

    Offset pointAt(int i, double r) {
      final angle = -math.pi / 2 + i * step;
      return center + Offset(math.cos(angle) * r, math.sin(angle) * r);
    }

    // 数据多边形（视觉绘制半径限制在 1.28 倍内避免极端超分压住标签；缺失轴按 0 占位）
    double visualScore(RadarAxis a) =>
        a.available ? a.score.clamp(0.0, 1.28).toDouble() : 0.0;

    final dataPath = Path();
    for (var i = 0; i < n; i++) {
      final r = radius * visualScore(axes[i]) * progress;
      final p = pointAt(i, r);
      i == 0 ? dataPath.moveTo(p.dx, p.dy) : dataPath.lineTo(p.dx, p.dy);
    }
    dataPath.close();

    // 中心透亮、边缘饱和的径向玻璃渐变填充 + 外圈柔光晕（尺寸未变时复用 Shader）
    if (_cachedFillShader == null || _lastFillSize != size) {
      _lastFillSize = size;
      _cachedFillShader = ui.Gradient.radial(
        center,
        math.max(radius * 1.15, 1),
        [
          scheme.primary.withValues(alpha: 0.08),
          scheme.primary.withValues(alpha: 0.28),
        ],
      );
      _fillPaint.shader = _cachedFillShader;
    }
    canvas.drawPath(dataPath, _fillPaint);
    canvas.drawPath(dataPath, _haloStroke);
    canvas.drawPath(dataPath, _dataStroke);

    // 超出同价均衡参考的轴段加亮光束，突出配置重点
    for (var i = 0; i < n; i++) {
      final axis = axes[i];
      if (!axis.beatsRef || axis.refScore == null) continue;
      final rRef = radius * axis.refScore!.clamp(0.0, 1.28);
      final rVal = radius * visualScore(axis) * progress;
      if (rVal <= rRef) continue;
      final accent = axis.over ? colors.bonus : colors.danger;
      _beamPaint.color = accent.withValues(alpha: 0.78);
      canvas.drawLine(pointAt(i, rRef), pointAt(i, rVal), _beamPaint);
    }

    for (var i = 0; i < n; i++) {
      final axis = axes[i];
      final r = radius * visualScore(axis) * progress;
      final p = pointAt(i, r);
      if (!axis.available) {
        canvas.drawCircle(p, 4, _dotCore);
        canvas.drawCircle(p, 4, _missingStroke);
      } else if (axis.over) {
        canvas.drawCircle(p, 11, _bonusGlow);
        canvas.drawCircle(p, 5.2, _bonusDot);
        canvas.drawCircle(p, 2, _whiteDot);
        if (progress > 0.6) _drawOverLabel(canvas, i, p, center, axis.score);
      } else if (axis.beatsRef) {
        canvas.drawCircle(p, 9.5, _dangerGlow);
        canvas.drawCircle(p, 5, _dangerDot);
        canvas.drawCircle(p, 1.9, _whiteDot);
      } else {
        canvas.drawCircle(p, 4.5, _dotPaint);
        canvas.drawCircle(p, 1.8, _dotCore);
      }
    }

    // 轴标签（在最大环外侧）：轴名 + 原始值（复用 TextPainter，仅文本变化时重新 layout）
    for (var i = 0; i < n; i++) {
      final p = pointAt(i, radius + 20);
      _drawLabel(canvas, i, axes[i], p, progress);
    }
  }

  void _drawOverLabel(
    Canvas canvas,
    int index,
    Offset p,
    Offset center,
    double score,
  ) {
    final tp = labelCache.overLabel(
      key: 'over_$index',
      text: '${(score * 100).round()}%',
      style: textTheme.labelMedium?.copyWith(
        fontWeight: FontWeight.w700,
        color: colors.bonus,
      ),
      scaler: textScaler,
    );
    // 往圆心方向偏移 18px，避免贴到顶点或溢出画布
    final dir = center - p;
    final d = dir.distance;
    final pos = d < 1 ? p : p + dir * (18 / d);
    tp.paint(canvas, pos - Offset(tp.width / 2, tp.height / 2));
  }

  void _drawLabel(
    Canvas canvas,
    int index,
    RadarAxis axis,
    Offset p,
    double progress,
  ) {
    final titleColor = axis.over
        ? colors.bonus
        : (axis.beatsRef ? colors.danger : scheme.onSurface);
    final tp = labelCache.axisLabel(
      key: 'axis_${index}_${axis.label}',
      title: axis.label,
      raw: axis.animatedRaw(progress),
      titleStyle: textTheme.labelMedium?.copyWith(
        fontWeight: axis.over || axis.beatsRef
            ? FontWeight.w700
            : FontWeight.w600,
        color: titleColor,
      ),
      rawStyle: textTheme.labelSmall?.copyWith(
        color: scheme.onSurfaceVariant,
      ),
      scaler: textScaler,
    );
    tp.paint(canvas, Offset(p.dx - tp.width / 2, p.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _RadarDataPainter old) =>
      old.axes != axes ||
      old.animation != animation ||
      old.scheme != scheme ||
      old.colors != colors ||
      old.textTheme != textTheme ||
      old.textScaler != textScaler;
}

class _DashKeyPainter extends CustomPainter {
  const _DashKeyPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final p = Paint()
      ..color = color
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(0, y), Offset(5, y), p);
    canvas.drawLine(Offset(9, y), Offset(size.width, y), p);
  }

  @override
  bool shouldRepaint(covariant _DashKeyPainter old) => old.color != color;
}
