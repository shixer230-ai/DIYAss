import 'package:flutter/material.dart';

import '../ai/ai_analysis.dart';
import '../analysis/custom_comparison.dart';
import '../analysis/value_index.dart';
import '../cloud/auth_service.dart';
import '../cloud/cloud_sync.dart';
import '../data/hardware_library.dart';
import '../models/build_plan.dart';
import '../models/custom_item.dart';
import '../models/hardware_spec.dart';
import '../storage/build_plan_store.dart';
import '../storage/custom_item_store.dart';
import '../theme/app_theme.dart';
import 'ai_analysis_page.dart';
import 'custom_item_form_page.dart';
import 'radar_chart_page.dart';

/// 分析页：按所选「性价比项目」（内置跑分/功耗 + 自定义项目）给整机方案排行
class AnalysisPage extends StatefulWidget {
  const AnalysisPage({super.key, this.isActive = true});

  /// 当前是否为底部导航选中的标签页；切回来时用于刷新方案数据
  final bool isActive;

  @override
  State<AnalysisPage> createState() => _AnalysisPageState();
}

class _AnalysisPageState extends State<AnalysisPage>
    with AutomaticKeepAliveClientMixin {
  final _planStore = BuildPlanStore();
  final _customStore = CustomItemStore();

  List<BuildPlan> _plans = [];
  List<HardwareSpec> _library = [];
  List<CustomItem> _customItems = [];
  ValueItem _builtin = kValueItems.first; // 选中的内置项目
  String? _customId; // 选中的自定义项目 id（null = 没选自定义）
  bool _loading = true;
  bool _syncing = false; // 云同步防连点
  int _mode = 0; // 0=性价比排行，1=AI 分析，2=六维雷达图
  int _prevMode = 0;
  Set<String> _pendingDeletes = {}; // 待补删云端的自定义项目 id
  Set<String> _planPendingDeletes = {}; // 待补删云端的方案 id（与整机方案页共用墓碑）

  // 缓存当前内置项目的排行结果，避免 Dropdown 展开/主题切换/常规重建时在 build 内重复算全库匹配
  List<BuildPlan>? _rankedPlansRef;
  ValueItem? _rankedItemRef;
  List<HardwareSpec>? _rankedLibRef;
  List<PlanValue> _rankedCache = const [];

  List<PlanValue> _getRankedResults() {
    if (identical(_rankedPlansRef, _plans) &&
        identical(_rankedItemRef, _builtin) &&
        identical(_rankedLibRef, _library)) {
      return _rankedCache;
    }
    _rankedPlansRef = _plans;
    _rankedItemRef = _builtin;
    _rankedLibRef = _library;
    _rankedCache = rankPlans(_plans, _builtin, _library);
    return _rankedCache;
  }

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant AnalysisPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 从其他标签页切回来时刷新方案/配件数据，避免排行滞后
    if (widget.isActive && !oldWidget.isActive) _load();
  }

  Future<void> _load() async {
    final plans = await _planStore.loadAll();
    final lib = await loadHardwareLibrary();
    final customs = await _customStore.loadAll();
    final pending = await _customStore.loadPendingDeleteIds();
    final planPending = await _planStore.loadPendingDeleteIds();
    if (!mounted) return;
    setState(() {
      _plans = plans;
      _library = lib;
      _customItems = customs;
      _pendingDeletes = pending;
      _planPendingDeletes = planPending;
      _loading = false;
    });

    // 已登录时自动从云同步（替代原先手动点「从云恢复」按钮）
    if (AuthService.instance.isLoggedIn) {
      _restoreFromCloud(silent: true);
    }
  }

  Future<void> _reloadCustoms() async {
    final customs = await _customStore.loadAll();
    if (!mounted) return;
    setState(() => _customItems = customs);
  }

  CustomItem? get _custom {
    for (final c in _customItems) {
      if (c.id == _customId) return c;
    }
    return null;
  }

  bool get _isCustom => _custom != null;

  /// 是否为「整机功耗」这类数值越小越好的整机指标
  bool get _isPower => _builtin.category == '整机';

  List<_Choice> get _choices => [
    for (final item in kValueItems) _Choice.builtin(item),
    for (final c in _customItems) _Choice.custom(c),
  ];

  _Choice get _selectedChoice =>
      _isCustom ? _Choice.custom(_custom!) : _Choice.builtin(_builtin);

  void _onChoiceChanged(_Choice? choice) {
    if (choice == null) return;
    setState(() {
      if (choice.isCustom) {
        _customId = choice.custom!.id;
      } else {
        _builtin = choice.builtin!;
        _customId = null;
      }
    });
  }

  Future<void> _addCustom() async {
    final result = await Navigator.push<CustomItem>(
      context,
      GlassPageRoute(builder: (_) => const CustomItemFormPage()),
    );
    if (result == null) return;
    await _customStore.add(result);
    await _reloadCustoms();
    if (!mounted) return;
    setState(() => _customId = result.id);
    _uploadCustom(result);
  }

  Future<void> _editCustom() async {
    final item = _custom;
    if (item == null) return;
    final result = await Navigator.push<CustomItem>(
      context,
      GlassPageRoute(builder: (_) => CustomItemFormPage(initial: item)),
    );
    if (result == null) return;
    await _customStore.update(result);
    await _reloadCustoms();
    _uploadCustom(result);
  }

  Future<void> _deleteCustom() async {
    final item = _custom;
    if (item == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除自定义项目'),
        content: Text('确定删除「${item.fullLabel}」吗？已填的分数会一并删除'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _customStore.remove(item.id);
    if (_customId == item.id) _customId = null;
    await _reloadCustoms();

    // 记墓碑 + 尽力删云端（离线/失败稍后自动补删）
    _pendingDeletes.add(item.id);
    await _customStore.savePendingDeleteIds(_pendingDeletes);
    if (!AuthService.instance.isLoggedIn) return;
    try {
      await CloudSync.deleteCustomItem(item.id);
    } catch (_) {
      // 删不掉就留着墓碑，下次恢复时过滤掉
    }
  }

  /// 新建/编辑后尽力上传到云（不阻断本地流程）
  Future<void> _uploadCustom(CustomItem item) async {
    if (!AuthService.instance.isLoggedIn) return;
    try {
      await CloudSync.uploadCustomItem(item);
    } catch (_) {
      _snack('本地已保存；云端同步失败');
    }
  }

  /// 从云拉取数据：先恢复整机方案（分析排行要用），再恢复自定义项目（分数按方案 id 关联）
  /// 两边都按 id 去重并入本地，墓碑里的条目会被过滤
  Future<void> _restoreFromCloud({bool silent = false}) async {
    if (!AuthService.instance.isLoggedIn) {
      if (!silent) _snack('请先在「我的」页登录');
      return;
    }
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      // 1) 恢复整机方案
      for (final id in _planPendingDeletes.toList()) {
        try {
          await CloudSync.deletePlan(id);
        } catch (_) {}
      }
      final cloudPlans = await CloudSync.downloadPlans();
      final cloudPlanIds = cloudPlans.map((p) => p.id).toSet();
      _planPendingDeletes.removeWhere((id) => !cloudPlanIds.contains(id));
      await _planStore.savePendingDeleteIds(_planPendingDeletes);
      final visiblePlans = cloudPlans
          .where((p) => !_planPendingDeletes.contains(p.id))
          .toList();
      final existingPlanIds = _plans.map((p) => p.id).toSet();
      final freshPlans = visiblePlans
          .where((p) => !existingPlanIds.contains(p.id))
          .toList();

      // 2) 恢复自定义项目
      for (final id in _pendingDeletes.toList()) {
        try {
          await CloudSync.deleteCustomItem(id);
        } catch (_) {}
      }
      final cloud = await CloudSync.downloadCustomItems();
      final cloudIds = cloud.map((c) => c.id).toSet();
      _pendingDeletes.removeWhere((id) => !cloudIds.contains(id));
      await _customStore.savePendingDeleteIds(_pendingDeletes);
      final visible = cloud
          .where((c) => !_pendingDeletes.contains(c.id))
          .toList();
      final existing = _customItems.map((c) => c.id).toSet();
      var added = 0;
      for (final c in visible) {
        if (!existing.contains(c.id)) {
          await _customStore.add(c);
          added++;
        }
      }

      // 落盘并刷新界面（_reloadCustoms 的 setState 会一并带上新的 _plans）
      if (freshPlans.isNotEmpty) {
        _plans = [..._plans, ...freshPlans];
        await _planStore.saveAll(_plans);
      }
      await _reloadCustoms();

      if (!silent) {
        final parts = <String>[
          if (freshPlans.isNotEmpty) '${freshPlans.length} 个方案',
          if (added > 0) '$added 个项目',
        ];
        _snack(parts.isEmpty ? '云端数据已在本地' : '已从云恢复 ${parts.join('、')}');
      }
    } catch (e) {
      if (!silent) _snack(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// 打开 AI 分析（需登录；分析用户选中的某个方案）
  /// API Key 在云函数里，这里不再解析 key，直接进分析页由云函数代调用
  void _openAiAnalysis(
    BuildPlan plan, {
    required String mode,
    Object? titleHeroTag,
  }) {
    if (!AuthService.instance.isLoggedIn) {
      _snack('AI 分析需要登录，请先在「我的」页注册/登录');
      return;
    }
    final prompt = mode == 'reliability'
        ? buildReliabilityPrompt(plan)
        : buildPlanPrompt(plan);
    Navigator.push(
      context,
      GlassPageRoute(
        builder: (_) => AiAnalysisPage(
          title: plan.name.isEmpty ? '未命名方案' : plan.name,
          prompt: prompt,
          mode: mode,
        ),
      ),
    );
  }

  Future<void> _saveScore(CustomItem item, String planId, double? value) async {
    item.setScore(planId, value);
    setState(() {});
    await _customStore.saveAll(_customItems);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final topClearance = MediaQuery.paddingOf(context).top + kGlassSegmentedHeight;
    return Scaffold(
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Stack(
              fit: StackFit.expand,
              children: [
                SharedAxisSwitcher(
                  index: _mode,
                  previousIndex: _prevMode,
                  child: _mode == 0
                      ? KeyedSubtree(
                          key: const ValueKey('analysis-mode-0'),
                          child: _body(theme, topClearance),
                        )
                      : _mode == 1
                          ? KeyedSubtree(
                              key: const ValueKey('analysis-mode-1'),
                              child: _aiView(theme, topClearance),
                            )
                          : KeyedSubtree(
                              key: const ValueKey('analysis-mode-2'),
                              child: _radarView(theme, topClearance),
                            ),
                ),
                // 顶部半透明渐进模糊托盘：让滚动卡片柔焦潜入分段条后方，消除一刀切割裂感
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: GlassTopChrome(
                    child: GlassSegmentedBar(
                      labels: const ['性价比排行', 'AI 分析', '六维雷达图'],
                      selectedIndex: _mode,
                      onSelected: (i) {
                        if (i == _mode) return;
                        setState(() {
                          _prevMode = _mode;
                          _mode = i;
                        });
                      },
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  /// AI 分析模式：列出所有方案，点一个弹出「AI 分析 / 可靠性分析」两种选择
  Widget _aiView(ThemeData theme, double topClearance) => _planPicker(
        theme,
        topClearance: topClearance,
        icon: Icons.auto_awesome,
        hint: '选一个方案，做常规分析或可靠性排查',
        heroPrefix: 'an_ai',
        onTap: (plan, hk, _) => _openAiChoice(plan, titleHeroTag: '${hk}_name'),
      );

  /// 六维雷达图模式：列出所有方案，点一个进入雷达图
  Widget _radarView(ThemeData theme, double topClearance) => _planPicker(
        theme,
        topClearance: topClearance,
        icon: Icons.radar,
        hint: '选一个方案看它的六维轮廓',
        heroPrefix: 'an_radar',
        onTap: (plan, hk, ctx) => _openRadar(
          plan,
          heroKey: hk,
          originContext: ctx,
        ),
      );

  /// 方案选择列表（AI 分析 / 六维雷达图共用）：一行一个方案，点按进入对应分析
  Widget _planPicker(
    ThemeData theme, {
    required double topClearance,
    required IconData icon,
    required String hint,
    required String heroPrefix,
    required void Function(BuildPlan, String heroKey, BuildContext ctx) onTap,
  }) {
    if (_plans.isEmpty) {
      return ListView(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        padding: EdgeInsets.fromLTRB(
          12,
          topClearance + 12,
          12,
          12 + bottomNavClearance(context),
        ),
        children: [_empty(theme)],
      );
    }
    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.fromLTRB(
        12,
        topClearance + 12,
        12,
        12 + bottomNavClearance(context),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text(
            hint,
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              for (var i = 0; i < _plans.length; i++) ...[
                if (i > 0) const Divider(indent: 56, endIndent: 16),
                _planRow(
                  theme,
                  _plans[i],
                  '${heroPrefix}_${i}_${_plans[i].id}',
                  onTap,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _planRow(
    ThemeData theme,
    BuildPlan plan,
    String heroKey,
    void Function(BuildPlan, String heroKey, BuildContext ctx) onTap,
  ) {
    final name = plan.name.isEmpty ? '未命名方案' : plan.name;
    final count = plan.components.length;
    return Builder(
      builder: (rowCtx) => ListTile(
        onTap: () => onTap(plan, heroKey, rowCtx),
        leading: Icon(Icons.folder, color: theme.colorScheme.primary, size: 26),
        title: TextHero(
          tag: '${heroKey}_name',
          text: name,
          style: theme.textTheme.bodyLarge,
        ),
        subtitle: Text('$count 个配件'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '¥${_fmt(plan.total)}',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.primary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.chevron_right,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }

  /// 弹出统一液态玻璃浮层选择「AI 分析 / 可靠性分析」，再进入对应分析
  void _openAiChoice(BuildPlan plan, {Object? titleHeroTag}) {
    final planTitle = plan.name.isEmpty ? '选择分析方式' : plan.name;
    showGlassChoiceDialog<String>(
      context: context,
      title: planTitle,
      options: const [
        GlassChoiceOption(
          value: 'general',
          icon: Icons.auto_awesome,
          title: 'AI 分析',
          subtitle: '亮点、侧重、局限与超频稳定性',
        ),
        GlassChoiceOption(
          value: 'reliability',
          icon: Icons.verified_user_outlined,
          title: '可靠性分析',
          subtitle: '功耗稳定性、魔改 CPU 与矿卡等硬件风险',
        ),
      ],
    ).then((mode) {
      if (mode != null && mounted) {
        _openAiAnalysis(plan, mode: mode, titleHeroTag: titleHeroTag);
      }
    });
  }

  /// 打开六维雷达图（无需登录）
  void _openRadar(
    BuildPlan plan, {
    String? heroKey,
    BuildContext? originContext,
  }) {
    Navigator.push(
      context,
      GlassPageRoute(
        originRect: rectFromContext(originContext),
        originRadius: kInnerRadius,
        builder: (_) => RadarChartPage(
          plan: plan,
          library: _library,
          records: [
            for (final item in _customItems)
              if (!_pendingDeletes.contains(item.id) && item.scoreOf(plan.id) != null)
                item,
          ],
          heroPrefix: heroKey,
        ),
      ),
    );
  }

  Widget _selector(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = _isCustom &&
                    constraints.maxWidth <
                        104 + MediaQuery.textScalerOf(context).scale(100);
                return GlassDropdown<_Choice>(
                  initialValue: _selectedChoice,
                  menuMaxHeight: 280,
                  decoration: InputDecoration(
                    labelText: compact ? null : '分析项目',
                    prefixIcon: compact && constraints.maxWidth < 96
                        ? null
                        : const Icon(Icons.tune),
                  ),
                  items: [
                    for (final c in _choices)
                      DropdownMenuItem(
                        value: c,
                        child: Text(c.label, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: _onChoiceChanged,
                );
              },
            ),
          ),
          SizedBox(
            height: 48,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.auto_awesome),
                  tooltip: 'AI 分析',
                  onPressed: () => setState(() {
                    _prevMode = _mode;
                    _mode = 1;
                  }),
                ),
                IconButton(
                  icon: const Icon(Icons.add),
                  tooltip: '新建自定义项目',
                  onPressed: _addCustom,
                ),
                if (_isCustom)
                  IconButton(
                    icon: const Icon(Icons.edit_outlined),
                    tooltip: '编辑此项目',
                    onPressed: _editCustom,
                  ),
                if (_isCustom)
                  IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: '删除此项目',
                    onPressed: _deleteCustom,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(ThemeData theme, double topClearance) {
    if (_isCustom) return _customBody(theme, topClearance);

    final results = _getRankedResults();
    final skipped = _plans.length - results.length;
    final topIndex = results.isEmpty ? 0.0 : results.first.index;
    final topPrice = results.isEmpty ? 0.0 : results.first.price;
    // 第一名与后续方案价差 ≥30% 时，只在顶部提示一次
    final showPriceWarn = !_isPower &&
        topPrice > 0 &&
        results.skip(1).any((r) => (r.price - topPrice).abs() >= topPrice * 0.30);
    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.fromLTRB(
        12,
        topClearance + 4,
        12,
        12 + bottomNavClearance(context),
      ),
      children: [
        _selector(theme),
        const SizedBox(height: 8),
        if (showPriceWarn) _priceWarnBanner(theme),
        if (results.isEmpty)
          _empty(theme)
        else
          for (var i = 0; i < results.length; i++)
            _FlyIn(
              key: ValueKey('b-${_builtin.label}-$i'),
              index: i,
              child: _capsule(theme, results[i], topIndex, rank: i + 1),
            ),
        if (results.isNotEmpty && skipped > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _isPower
                  ? '另有 $skipped 个方案未上榜（功耗数据未匹配）'
                  : '另有 $skipped 个方案未上榜（缺少「${_builtin.category}」或型号未匹配）',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
      ],
    );
  }

  Widget _customBody(ThemeData theme, double topClearance) {
    final custom = _custom!;
    if (_plans.isEmpty) {
      return ListView(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
        padding: EdgeInsets.fromLTRB(
          12,
          topClearance + 4,
          12,
          12 + bottomNavClearance(context),
        ),
        children: [
          _selector(theme),
          _empty(theme),
        ],
      );
    }

    final comparison = CustomComparison(_plans, custom);
    final ordered = comparison.rows;
    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.fromLTRB(
        12,
        topClearance + 4,
        12,
        12 + bottomNavClearance(context),
      ),
      children: [
        _selector(theme),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Text(
            comparison.summary,
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              for (var i = 0; i < ordered.length; i++) ...[
                if (i > 0) const Divider(indent: 16, endIndent: 16),
                _CustomScoreCard(
                  key: ValueKey((custom.id, ordered[i].plan.id)),
                  row: ordered[i],
                  item: custom,
                  target: comparison.target,
                  onSave: (v) => _saveScore(custom, ordered[i].plan.id, v),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _empty(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
      child: Column(
        children: [
          Text(
            _plans.isEmpty ? "啊嘞，这里还没有数据，创建第一个数据吧 (●'◡'●)" : '没有可评分的方案',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          Text(
            _plans.isEmpty
                ? '先在整机方案里建一个，选好 CPU 和显卡'
                : _isPower
                ? '这些配件还没有功耗数据'
                : '方案里缺少「${_builtin.label}」需要的配件',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  /// 第一名与后续方案价差 ≥ 30% 时提醒一次
  Widget _priceWarnBanner(ThemeData theme) {
    final warning = context.appColors.warning;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
      child: Row(
        children: [
          Icon(Icons.error_outline, color: warning, size: 16),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '方案价位差距大，性价比仅供参考',
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: warning),
            ),
          ),
        ],
      ),
    );
  }

  /// 性价比条：第一名满宽，其余按相对百分比缩短，最短 32% 保证方案名可读
  Widget _capsule(
    ThemeData theme,
    PlanValue v,
    double topIndex, {
    required int rank,
  }) {
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isTop = rank == 1;
    final ratio = topIndex <= 0
        ? 1.0
        : (_isPower ? topIndex / v.index : v.index / topIndex);
    final clamped = ratio < 0.32 ? 0.32 : ratio;
    final value = _isPower ? '${_fmt(v.index)}W' : v.index.toStringAsFixed(1);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Align(
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: clamped,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(kPillRadius),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: [
                    scheme.primary.withValues(
                      alpha: isTop
                          ? (isDark ? 0.32 : 0.24)
                          : (isDark ? 0.22 : 0.16),
                    ),
                    scheme.primary.withValues(
                      alpha: isTop
                          ? (isDark ? 0.18 : 0.12)
                          : (isDark ? 0.10 : 0.07),
                    ),
                  ],
                ),
                borderRadius: BorderRadius.circular(kPillRadius),
              ),
              child: Container(
                height: 46,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(kPillRadius),
                  border: Border.all(
                    color: scheme.primary.withValues(
                      alpha: isTop ? 0.42 : 0.24,
                    ),
                    width: 0.75,
                  ),
                  // 终点用透明白避免渐变中段发灰
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.45],
                    colors: [
                      Colors.white.withValues(alpha: isDark ? 0.08 : 0.28),
                      Colors.white.withValues(alpha: 0),
                    ],
                  ),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 20,
                      child: Text(
                        '$rank',
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: isTop
                              ? context.appColors.bonus
                              : scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        v.planName,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: isTop ? FontWeight.w700 : FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      value,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: scheme.primary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 从底部向上飞入的入场动画包装：滑动 + 淡入，带随索引递增的错峰
class _FlyIn extends StatefulWidget {
  const _FlyIn({super.key, required this.child, required this.index});

  final Widget child;
  final int index;

  @override
  State<_FlyIn> createState() => _FlyInState();
}

class _FlyInState extends State<_FlyIn> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _curved;
  late final Animation<Offset> _slide;
  late final Animation<double> _fade;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 560),
    );
    // 每条柱子比上一条晚约 70ms 起飞，形成从下往上依次飞入
    final start = (widget.index * 0.07).clamp(0.0, 0.8).toDouble();
    _curved = CurvedAnimation(
      parent: _controller,
      curve: Interval(start, 1.0, curve: Curves.easeOutCubic),
    );
    _slide = Tween<Offset>(
      begin: const Offset(0, 1.6),
      end: Offset.zero,
    ).animate(_curved);
    _fade = Tween<double>(begin: 0.0, end: 1.0).animate(_curved);
    _controller.forward();
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SlideTransition(
      position: _slide,
      child: FadeTransition(opacity: _fade, child: widget.child),
    );
  }
}

/// 选择器里的一个选项：内置项目或自定义项目
class _Choice {
  final ValueItem? builtin;
  final CustomItem? custom;

  const _Choice.builtin(ValueItem v) : builtin = v, custom = null;
  const _Choice.custom(CustomItem c) : builtin = null, custom = c;

  bool get isCustom => custom != null;
  String get label => isCustom ? custom!.fullLabel : builtin!.label;

  @override
  bool operator ==(Object other) =>
      other is _Choice &&
      identical(builtin, other.builtin) &&
      custom?.id == other.custom?.id;

  @override
  int get hashCode => isCustom ? custom!.id.hashCode : builtin.hashCode;
}

class _CustomScoreCard extends StatefulWidget {
  const _CustomScoreCard({
    super.key,
    required this.row,
    required this.item,
    required this.target,
    required this.onSave,
  });

  final CustomResult row;
  final CustomItem item;
  final double? target;
  final ValueChanged<double?> onSave;

  @override
  State<_CustomScoreCard> createState() => _CustomScoreCardState();
}

class _CustomScoreCardState extends State<_CustomScoreCard> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    final v = widget.row.score;
    _controller = TextEditingController(
      text: v == null ? '' : customScoreText(v),
    );
  }

  @override
  void didUpdateWidget(covariant _CustomScoreCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.row.score;
    final current = widget.row.score;
    if (old != current &&
        _controller.text == (old == null ? '' : customScoreText(old))) {
      _controller.text = current == null ? '' : customScoreText(current);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final t = _controller.text.trim();
    if (t.isEmpty) {
      widget.onSave(null);
      return;
    }
    final n = parseCustomScore(t, game: widget.item.category == '游戏');
    if (n == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请输入大于 0 的数字')));
      return;
    }
    _controller.text = customScoreText(n);
    widget.onSave(n);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final score = widget.row.score;
    final index = widget.row.index;
    final target = widget.target;
    final label = target == null ? widget.item.scoreLabel : '均帧';
    final status = target == null || score == null
        ? ''
        : score >= target ? ' 达标' : ' 未达标';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.row.name,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (score != null)
                  Text(
                    '${widget.row.priceLabel}  $label ${customScoreText(score)}$status',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 132,
            child: TextField(
              controller: _controller,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                hintText: widget.item.scoreLabel,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                border: const OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(kPillRadius)),
                ),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.check, size: 18),
                  tooltip: '保存',
                  onPressed: _save,
                ),
              ),
              onSubmitted: (_) => _save(),
            ),
          ),
          const SizedBox(width: 10),
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                transitionBuilder: (child, anim) =>
                    FadeTransition(opacity: anim, child: child),
                child: Text(
                  index == null ? '—' : index.toStringAsFixed(1),
                  key: ValueKey(index),
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.primary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Text(
                '性价比',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String _fmt(double p) =>
    p == p.roundToDouble() ? p.toStringAsFixed(0) : p.toStringAsFixed(2);
