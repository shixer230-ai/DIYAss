import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../cloud/auth_service.dart';
import '../cloud/cloud_sync.dart';
import '../data/gpu_frame_generation.dart';
import '../data/hardware_catalog.dart';
import '../data/hardware_library.dart';
import '../models/cloud_plan.dart';
import '../models/hardware_spec.dart';
import '../theme/app_theme.dart';
import 'catalog_detail_page.dart';
import 'cloud_plan_detail_page.dart';
import 'user_spec_form_page.dart';

/// 硬件库：顶部关键词搜索；按品类分 Tab，左右滑动切换；首个 Tab 是「我的添加」
/// 预置型号在各品类内按品牌分组展示（主流品牌 + 其它）
class CatalogPage extends StatefulWidget {
  const CatalogPage({super.key, this.onOpenPlanTab});

  /// 从云方案详情复制到「我的方案」后，点击「去编辑」切到整机方案的回调
  final VoidCallback? onOpenPlanTab;

  @override
  State<CatalogPage> createState() => _CatalogPageState();
}

class _CatalogPageState extends State<CatalogPage>
    with SingleTickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  final _outer = ScrollController();
  final _searchController = TextEditingController();
  LibrarySnapshot? _snapshot;
  List<HardwareSpec> _userSpecs = const [];
  List<HardwareSpec> _cloudSpecs = const [];
  // 按快照版本缓存各品类品牌分组与「我的添加」分组，避免每次 build 重复过滤排序
  int _groupedRevision = -1;
  Map<String, List<({String brand, List<HardwareSpec> specs})>>
      _categorySectionsCache = const {};
  List<({String brand, List<HardwareSpec> specs})> _mineSectionsCache =
      const [];
  // 缓存当前搜索结果，避免开关筛选或父层重建重复扫描
  String _cachedSearchQuery = '';
  int _cachedSearchRevision = -1;
  List<HardwareSpec> _cachedSearchResults = const [];
  bool _cloudSynced = false;
  String _query = '';

  // 云方案本地搜索关键字、预算筛选与排序方式
  final _cloudSearchController = TextEditingController();
  String _cloudQuery = '';
  CloudPlanBudgetFilter _cloudBudget = CloudPlanBudgetFilter.all;
  CloudPlanSort _cloudSort = CloudPlanSort.mostLiked;
  // 当前展开的筛选面板：'sort' / 'budget' / null
  String? _openFilter;

  // 公开的云方案列表（用户上传到「云方案」栏目）
  List<CloudPlan> _cloudPlans = [];
  bool _loadingPlans = false;
  // 重新上传自己云方案的防连点
  bool _republishing = false;

  // 预置库的品类顺序（即各 Tab 的顺序）
  static const _categories = ['CPU', '显卡', '主板', '内存', '硬盘', '电源', '机箱'];

  // 搜索结果的品类展示顺序（含用户自定义可能用到的品类）
  static const _searchCategories = [
    'CPU',
    '显卡',
    '主板',
    '内存',
    '硬盘',
    '电源',
    '机箱',
    '其他',
  ];

  late final TabController _tabController;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _categories.length + 2, vsync: this);
    _searchController.addListener(_onQueryChanged);
    _load();
  }

  @override
  void dispose() {
    _outer.dispose();
    _tabController.dispose();
    _searchController.dispose();
    _cloudSearchController.dispose();
    super.dispose();
  }

  void _onQueryChanged() {
    if (!mounted) return;
    setState(() => _query = _searchController.text);
  }

  Future<void> _load() async {
    final snap = await HardwareLibraryRepository.instance.loadSnapshot();
    if (!mounted) return;
    setState(() => _applySnapshot(snap));
    _refreshCloud();
    _loadCloudPlans();
  }

  void _applySnapshot(LibrarySnapshot snap) {
    _snapshot = snap;
    _userSpecs = snap.userSpecs;
    _cloudSpecs = snap.cloudSpecs;
    if (_groupedRevision != snap.revision) {
      _groupedRevision = snap.revision;
      final baseSpecs = [...kHardwareCatalog, ...snap.cloudSpecs];
      final byCat = <String, List<HardwareSpec>>{};
      for (final s in baseSpecs) {
        byCat.putIfAbsent(s.category, () => <HardwareSpec>[]).add(s);
      }
      _categorySectionsCache = {
        for (final c in _categories)
          c: _brandSections(c, byCat[c] ?? const <HardwareSpec>[]),
      };
      _mineSectionsCache = _mineBrandSections();
    }
  }

  /// 后台拉最新云端硬件并刷新（每次进入硬件库只同步一次）
  Future<void> _refreshCloud() async {
    if (_cloudSynced) return;
    _cloudSynced = true;
    await syncHardwareCatalogFromCloud();
    final snap = await HardwareLibraryRepository.instance.loadSnapshot();
    if (!mounted) return;
    if (_snapshot?.revision == snap.revision) return;
    setState(() => _applySnapshot(snap));
  }

  Future<void> _openDetail(
    HardwareSpec spec, {
    String? heroKey,
    BuildContext? originContext,
  }) async {
    await Navigator.push(
      context,
      GlassPageRoute(
        originRect: rectFromContext(originContext),
        originRadius: kInnerRadius,
        builder: (_) => CatalogDetailPage(spec: spec, heroKey: heroKey),
      ),
    );
    // 返回后刷新，可能增删了「我的添加」
    _load();
  }

  Future<void> _openCustomForm([BuildContext? originContext]) async {
    final saved = await Navigator.push<HardwareSpec>(
      context,
      GlassPageRoute(
        builder: (_) => const UserSpecFormPage(),
      ),
    );
    if (saved != null) _load();
  }

  /// 拉取公开的云方案列表；失败保持现状（可能未登录或无网络）
  Future<void> _loadCloudPlans() async {
    if (_loadingPlans) return;
    setState(() => _loadingPlans = true);
    try {
      final plans = await CloudSync.downloadCloudPlans();
      if (!mounted) return;
      setState(() => _cloudPlans = plans);
    } catch (_) {
      // 拉取失败保持现状
    } finally {
      if (mounted) setState(() => _loadingPlans = false);
    }
  }

  /// 下拉刷新云方案：拉取与至少 2 秒等待并行，保证刷新动画完整展示
  Future<void> _refreshCloudPlans() async {
    await Future.wait([
      _downloadCloudPlans(),
      Future.delayed(const Duration(seconds: 2)),
    ]);
  }

  /// 拉取最新云方案并更新列表（失败静默保持现状）
  Future<void> _downloadCloudPlans() async {
    try {
      final plans = await CloudSync.downloadCloudPlans();
      if (!mounted) return;
      setState(() => _cloudPlans = plans);
    } catch (_) {
      // 刷新失败保持现状
    }
  }

  Future<void> _openCloudPlan(
    CloudPlan p, {
    String? heroKey,
    BuildContext? originContext,
  }) async {
    final deleted = await Navigator.push<bool>(
      context,
      GlassPageRoute(
        originRect: rectFromContext(originContext),
        originRadius: kInnerRadius,
        builder: (_) => CloudPlanDetailPage(
          plan: p,
          onOpenPlanTab: widget.onOpenPlanTab,
          heroKey: heroKey,
        ),
      ),
    );
    if (deleted == true) _loadCloudPlans();
  }

  /// 删除自己上传的云方案（长按卡片触发）
  Future<void> _deleteCloudPlan(CloudPlan p) async {
    if (!AuthService.instance.isLoggedIn) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先在「我的」页登录，再删除')),
      );
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('删除云方案'),
        content: Text('确定删除「${p.name}」吗？删除后无法恢复'),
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
    try {
      await CloudSync.deleteCloudPlan(p.id);
      if (!mounted) return;
      setState(() => _cloudPlans.removeWhere((x) => x.id == p.id));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已删除')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  /// 重新上传自己已发布的云方案：重新发布后删除旧条目，刷新日期与点赞
  Future<void> _republishCloudPlan(CloudPlan p) async {
    if (_republishing) return;
    if (!AuthService.instance.isLoggedIn) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先在「我的」页登录，再重新上传')),
      );
      return;
    }
    setState(() => _republishing = true);
    try {
      await CloudSync.publishPlan(p.plan);
      // 重新发布成功后再删旧条目，避免重复；删除失败不阻断
      try {
        await CloudSync.deleteCloudPlan(p.id);
      } catch (_) {}
      if (!mounted) return;
      setState(() => _cloudPlans.removeWhere((x) => x.id == p.id));
      await _loadCloudPlans();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已重新上传')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) setState(() => _republishing = false);
    }
  }

  Future<void> _toggleLike(CloudPlan p) async {
    if (!AuthService.instance.isLoggedIn) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先在「我的」页登录，再点赞')),
      );
      return;
    }
    final uid = AuthService.instance.uid!;
    try {
      final r = await CloudSync.likePlan(p.id);
      if (!mounted) return;
      setState(() {
        final newLikers = List<String>.from(p.likers);
        if (r.liked) {
          if (!newLikers.contains(uid)) newLikers.add(uid);
        } else {
          newLikers.remove(uid);
        }
        final i = _cloudPlans.indexWhere((x) => x.id == p.id);
        if (i >= 0) _cloudPlans[i] = p.copyWith(likers: newLikers);
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  Widget _buildCloudPlansTab(double topClearance) {
    if (_loadingPlans && _cloudPlans.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    final others = _filterPlans(_otherCloudPlans);
    final mine = _filterPlans(_myCloudPlans);

    return Column(
      children: [
        SizedBox(height: topClearance),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: GlassField(
            child: TextField(
              controller: _cloudSearchController,
              onChanged: (v) => setState(() => _cloudQuery = v),
              decoration: InputDecoration(
                hintText: '搜索方案名 / 配件',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _cloudQuery.trim().isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        tooltip: '清空',
                        onPressed: () {
                          _cloudSearchController.clear();
                          setState(() => _cloudQuery = '');
                        },
                      )
                    : null,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ),
        ),
        _cloudFilterBar(),
        _cloudFilterDrawer(),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refreshCloudPlans,
            child: _cloudPlanBody(others, mine),
          ),
        ),
      ],
    );
  }

  /// 云方案筛选栏：排序与价位分布两个可展开胶囊
  Widget _cloudFilterBar() {
    final theme = Theme.of(context);
    final budgetLabel = _cloudBudget == CloudPlanBudgetFilter.all
        ? '全部价位'
        : _cloudBudget.label;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
      child: Row(
        children: [
          Expanded(
            child: _filterCapsule(
              theme,
              icon: Icons.sort,
              label: _cloudSort.label,
              open: _openFilter == 'sort',
              active: _openFilter == 'sort',
              onTap: () => setState(
                () => _openFilter = _openFilter == 'sort' ? null : 'sort',
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _filterCapsule(
              theme,
              icon: Icons.payments_outlined,
              label: budgetLabel,
              open: _openFilter == 'budget',
              active: _openFilter == 'budget' ||
                  _cloudBudget != CloudPlanBudgetFilter.all,
              onTap: () => setState(
                () => _openFilter = _openFilter == 'budget' ? null : 'budget',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _filterCapsule(
    ThemeData theme, {
    required IconData icon,
    required String label,
    required bool open,
    required bool active,
    required VoidCallback onTap,
  }) {
    final scheme = theme.colorScheme;
    final fg = active ? scheme.primary : scheme.onSurface;
    return GlassPressFeedback(
      clipRadius: kPillRadius,
      child: GlassSurface(
        radius: kPillRadius,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(kPillRadius),
            onTap: onTap,
            child: SizedBox(
              height: 42,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Icon(icon, size: 16, color: fg),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: fg,
                        ),
                      ),
                    ),
                    AnimatedRotation(
                      turns: open ? 0.5 : 0.0,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 18,
                        color: active ? scheme.primary : scheme.onSurfaceVariant,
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

  /// 排序与价位分布共用原地展开面板，与全站胶囊展开交互一致
  Widget _cloudFilterDrawer() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget? content;
    if (_openFilter == 'sort') {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < CloudPlanSort.values.length; i++) ...[
            if (i > 0) const Divider(indent: 16, endIndent: 16),
            _filterOptionRow(
              theme,
              scheme,
              label: CloudPlanSort.values[i].label,
              selected: _cloudSort == CloudPlanSort.values[i],
              onTap: () => setState(() {
                _cloudSort = CloudPlanSort.values[i];
                _openFilter = null;
              }),
            ),
          ],
        ],
      );
    } else if (_openFilter == 'budget') {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < CloudPlanBudgetFilter.values.length; i++) ...[
            if (i > 0) const Divider(indent: 16, endIndent: 16),
            _filterOptionRow(
              theme,
              scheme,
              label: CloudPlanBudgetFilter.values[i] == CloudPlanBudgetFilter.all
                  ? '全部价位'
                  : CloudPlanBudgetFilter.values[i].label,
              selected: _cloudBudget == CloudPlanBudgetFilter.values[i],
              onTap: () => setState(() {
                _cloudBudget = CloudPlanBudgetFilter.values[i];
                _openFilter = null;
              }),
            ),
          ],
        ],
      );
    }

    return AnimatedSize(
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: content == null
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
              child: GlassSurface(radius: kCardRadius, child: content),
            ),
    );
  }

  Widget _filterOptionRow(
    ThemeData theme,
    ColorScheme scheme, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          color: selected ? scheme.primary.withValues(alpha: 0.08) : null,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                    color: selected ? scheme.primary : scheme.onSurface,
                  ),
                ),
              ),
              if (selected)
                Icon(Icons.check_rounded, size: 18, color: scheme.primary),
            ],
          ),
        ),
      ),
    );
  }

  bool get _hasCloudFilter =>
      _cloudQuery.trim().isNotEmpty || _cloudBudget != CloudPlanBudgetFilter.all;

  void _resetCloudFilters() {
    _cloudSearchController.clear();
    setState(() {
      _cloudQuery = '';
      _cloudBudget = CloudPlanBudgetFilter.all;
    });
  }

  /// 云方案列表主体：无数据 / 搜索无结果 / 正常列表三种状态，正常与无数据都支持下拉刷新
  Widget _cloudPlanBody(List<CloudPlan> others, List<CloudPlan> mine) {
    if (_cloudPlans.isEmpty) return _emptyCloudPlans();
    if (others.isEmpty && mine.isEmpty) {
      final q = _cloudQuery.trim();
      final hint = q.isNotEmpty
          ? '没有找到「$q」且符合当前预算的云方案'
          : '「${_cloudBudget.label}」预算区间暂时没有云方案';
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(hint, style: TextStyle(color: context.mutedText)),
            if (_hasCloudFilter) ...[
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _resetCloudFilters,
                style: capsuleButtonStyle(Theme.of(context), fullWidth: false),
                child: const Text('清空筛选'),
              ),
            ],
          ],
        ),
      );
    }
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.fromLTRB(
        12,
        8,
        12,
        12 + bottomNavClearance(context),
      ),
      children: [
        if (others.isNotEmpty) ...[
          _sectionHeader('大家的方案'),
          _cloudPlanGroup(others),
        ],
        if (mine.isNotEmpty) ...[
          _sectionHeader('我上传的方案'),
          _myCloudPlanGroup(mine),
        ],
      ],
    );
  }

  /// 自己上传的云方案（登录后按 owner 匹配，用于下方单独展示）
  List<CloudPlan> get _myCloudPlans {
    final uid = AuthService.instance.uid;
    if (uid == null) return const [];
    return _cloudPlans.where((p) => p.owner == uid).toList();
  }

  /// 其他人上传的云方案（云方案主列表，按点赞数排序）
  List<CloudPlan> get _otherCloudPlans {
    final uid = AuthService.instance.uid;
    if (uid == null) return _cloudPlans;
    return _cloudPlans.where((p) => p.owner != uid).toList();
  }

  /// 按本地关键字、预算档位过滤并排序云方案：命中方案名或任一配件的型号/品牌/品类即保留
  List<CloudPlan> _filterPlans(List<CloudPlan> source) {
    final q = _cloudQuery.trim().toLowerCase();
    final matched = q.isEmpty
        ? source
        : source.where((p) => _cloudPlanMatches(p, q)).toList();
    return filterAndSortCloudPlans(
      matched,
      budget: _cloudBudget,
      sort: _cloudSort,
    );
  }

  bool _cloudPlanMatches(CloudPlan p, String q) {
    if (p.name.toLowerCase().contains(q)) return true;
    for (final c in p.plan.components.values) {
      if (_compMatches(c.model, q) ||
          _compMatches(c.brand, q) ||
          _compMatches(c.category, q)) {
        return true;
      }
    }
    for (final c in p.plan.storages) {
      if (_compMatches(c.model, q) ||
          _compMatches(c.brand, q) ||
          _compMatches(c.category, q)) {
        return true;
      }
    }
    return false;
  }

  bool _compMatches(String value, String q) =>
      value.toLowerCase().contains(q);

  Widget _emptyCloudPlans() {
    // 空状态也做成可滚动，让下拉刷新在无数据时同样能触发
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: SizedBox(
          height: constraints.maxHeight,
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.only(top: 48),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    "啊嘞，这里还没有数据，创建第一个数据吧 (●'◡'●)",
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: context.mutedText,
                        ),
                  ),
                  if (widget.onOpenPlanTab != null) ...[
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: widget.onOpenPlanTab,
                      style: capsuleButtonStyle(
                        Theme.of(context),
                        fullWidth: false,
                      ),
                      child: const Text('分享我的方案'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 其他人的云方案放进同一个面板，行与行之间用细线分隔
  Widget _cloudPlanGroup(List<CloudPlan> plans) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        children: [
          for (var i = 0; i < plans.length; i++) ...[
            if (i > 0) const Divider(indent: 54, endIndent: 16),
            Builder(
              builder: (rowCtx) {
                final hk = 'cloud_other_${i}_${plans[i].id}';
                return InkWell(
                  onTap: () => _openCloudPlan(
                    plans[i],
                    heroKey: hk,
                    originContext: rowCtx,
                  ),
                  child: _cloudPlanRow(plans[i], heroKey: hk),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  /// 自己上传的云方案合并进一个面板，右侧菜单提供重传与删除
  Widget _myCloudPlanGroup(List<CloudPlan> plans) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        children: [
          for (var i = 0; i < plans.length; i++) ...[
            if (i > 0) const Divider(indent: 54, endIndent: 16),
            Builder(
              builder: (rowCtx) {
                final hk = 'cloud_mine_${i}_${plans[i].id}';
                return InkWell(
                  onTap: () => _openCloudPlan(
                    plans[i],
                    heroKey: hk,
                    originContext: rowCtx,
                  ),
                  child: _cloudPlanRow(
                    plans[i],
                    showOwnerMenu: true,
                    heroKey: hk,
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _cloudPlanRow(
    CloudPlan p, {
    bool showOwnerMenu = false,
    String? heroKey,
  }) {
    final theme = Theme.of(context);
    final uid = AuthService.instance.uid;
    final liked = uid != null && p.likedBy(uid);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 12, showOwnerMenu ? 4 : 12, 12),
      child: Row(
        children: [
          Icon(
            Icons.folder,
            color: theme.colorScheme.primary,
            size: 26,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextHero(
                  tag: heroKey == null ? null : '${heroKey}_name',
                  text: p.name,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${p.filledCount} 件  ${p.date}',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '¥${_fmtPrice(p.total)}',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
              color: theme.colorScheme.primary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 8),
          _likeButton(theme, p, liked),
          if (showOwnerMenu)
            GlassMoreMenuButton(
              tooltip: '更多',
              iconColor: theme.colorScheme.onSurfaceVariant,
              width: 168,
              itemsBuilder: (_) => [
                GlassMenuAction(
                  icon: Icons.cloud_upload_outlined,
                  label: _republishing ? '重传中…' : '重传',
                  enabled: !_republishing,
                  onTap: () => _republishCloudPlan(p),
                ),
                GlassMenuAction(
                  icon: Icons.delete_outline_rounded,
                  label: '删除',
                  isDestructive: true,
                  onTap: () => _deleteCloudPlan(p),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _likeButton(ThemeData theme, CloudPlan p, bool liked) {
    return InkWell(
      borderRadius: BorderRadius.circular(kPillRadius),
      onTap: () => _toggleLike(p),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              liked ? Icons.favorite : Icons.favorite_border,
              size: 20,
              color: liked
                  ? context.appColors.like
                  : theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 2),
            Text(
              '${p.likeCount}',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  String _fmtPrice(double p) =>
      p == p.roundToDouble() ? p.toStringAsFixed(0) : p.toStringAsFixed(2);

  bool get _searching => _query.trim().isNotEmpty;

  List<HardwareSpec> get _searchResults {
    final rev = _snapshot?.revision ?? -2;
    if (_cachedSearchQuery == _query && _cachedSearchRevision == rev) {
      return _cachedSearchResults;
    }
    _cachedSearchQuery = _query;
    _cachedSearchRevision = rev;
    final snap = _snapshot;
    if (snap != null) {
      _cachedSearchResults = snap.catalogSearchIndex.search(_query);
    } else {
      _cachedSearchResults =
          kHardwareCatalog.where((s) => hardwareMatches(s, _query)).toList();
    }
    final byFrame = frameFilter(_query);
    if (byFrame != null) {
      _cachedSearchResults = <HardwareSpec>{
        ..._cachedSearchResults,
        ...kHardwareCatalog.where(byFrame),
        if (snap != null) ...snap.cloudSpecs.where(byFrame),
        if (snap != null) ...snap.userSpecs.where(byFrame),
      }.toList();
    }
    return _cachedSearchResults;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final text = Theme.of(context).textTheme.bodyLarge;
    final fontSize = text?.fontSize ?? 16;
    final scaled = MediaQuery.textScalerOf(context).scale(fontSize);
    final extra =
        (scaled - fontSize).clamp(0.0, double.infinity) * (text?.height ?? 1.5);
    final headerClearance = (_searching ? 68.0 : 114.0) + extra;
    return Scaffold(
      // 列表只卷走标题栏，状态栏始终留在搜索框上方
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          SafeArea(
            bottom: false,
            child: NestedScrollView(
              controller: _outer,
              headerSliverBuilder: (_, _) => const [
                SliverToBoxAdapter(child: SizedBox(height: kToolbarHeight)),
              ],
              body: _searching
                  ? _buildSearchResults(headerClearance)
                  : TabBarView(
                      controller: _tabController,
                      children: [
                        _buildCloudPlansTab(headerClearance),
                        _buildMineTab(headerClearance),
                        for (final c in _categories)
                          _buildCategoryTab(c, headerClearance),
                      ],
                    ),
            ),
          ),
          Positioned(top: 0, left: 0, right: 0, child: _header(context)),
        ],
      ),
    );
  }

  Widget _header(BuildContext context) {
    final controls = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListenableBuilder(
          listenable: _outer,
          // 标题处起手的拖动仍交给下面的滚动视图
          child: IgnorePointer(
            ignoring: ModalRoute.canPopOf(context) != true,
            child: SizedBox(
              height: kToolbarHeight,
              child: AppBar(
                primary: false,
                backgroundColor: Colors.transparent,
                surfaceTintColor: Colors.transparent,
                title: const Text('硬件库'),
              ),
            ),
          ),
          builder: (_, title) {
            final offset = _outer.hasClients ? _outer.offset : 0.0;
            return ClipRect(
              child: Align(
                alignment: Alignment.bottomCenter,
                heightFactor: (1 - offset / kToolbarHeight).clamp(0.0, 1.0),
                child: title,
              ),
            );
          },
        ),
        _searchBar(),
        if (!_searching)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
            child: TabBar(
              controller: _tabController,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              // 选中分类用圆角胶囊高亮，避免默认的直角矩形指示器
              indicatorSize: TabBarIndicatorSize.tab,
              indicatorPadding: const EdgeInsets.symmetric(
                horizontal: 4,
                vertical: 8,
              ),
              indicator: BoxDecoration(
                color: Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(kPillRadius),
              ),
              labelColor: Theme.of(context).colorScheme.primary,
              unselectedLabelColor: Theme.of(context)
                  .colorScheme
                  .onSurfaceVariant,
              dividerColor: Colors.transparent,
              tabs: [
                const Tab(text: '云方案'),
                const Tab(text: '我的添加'),
                for (final c in _categories) Tab(text: c),
              ],
            ),
          ),
      ],
    );

    // 同一条模糊带从屏幕顶边开始，只采样控件后方的列表和背景
    if (ui.ImageFilter.isShaderFilterSupported) {
      return GlassTopChrome(featherHeight: 14, child: controls);
    }
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: ClipRect(
              child: BackdropFilter(
                enabled: !GlassTransitionScope.isTransitioningOf(context),
                filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
        SafeArea(bottom: false, child: controls),
      ],
    );
  }

  Widget _searchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: GlassField(
        child: TextField(
          controller: _searchController,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _searching
                ? IconButton(
                    icon: const Icon(Icons.clear),
                    tooltip: '清空',
                    onPressed: _searchController.clear,
                  )
                : null,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            // 去掉 isDense，用显式上下内边距让输入文字在玻璃框内垂直居中
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
          ),
        ),
      ),
    );
  }

  Widget _buildSearchResults(double topClearance) {
    final results = _searchResults;
    if (results.isEmpty) {
      return Center(
        child: Text(
          '没有找到「${_query.trim()}」',
          style: TextStyle(color: context.mutedText),
        ),
      );
    }
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(
        12,
        topClearance + 8,
        12,
        12 + bottomNavClearance(context),
      ),
      children: [
        for (final category in _searchCategories)
          ..._searchSection(category, results),
      ],
    );
  }

  List<Widget> _searchSection(String category, List<HardwareSpec> results) {
    final list = results.where((s) => s.category == category).toList();
    if (list.isEmpty) return const [];
    return [_brandGroupCard(category, list, heroPrefix: 'spec_search_$category')];
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.bold,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }

  Widget _buildMineTab(double topClearance) {
    final sections = _mineSectionsCache;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(
        12,
        topClearance + 8,
        12,
        12 + bottomNavClearance(context),
      ),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '我的添加',
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
            Builder(
              builder: (btnCtx) => TextButton.icon(
                onPressed: () => _openCustomForm(btnCtx),
                icon: const Icon(Icons.add),
                label: const Text('自定义添加'),
              ),
            ),
          ],
        ),
        if (_userSpecs.isEmpty)
          _emptyMine(context)
        else
          for (final sec in sections)
            _brandGroupCard(sec.brand, sec.specs, heroPrefix: 'spec_mine'),
      ],
    );
  }

  /// 「我的添加」按品牌堆叠：主流品牌在前（跨品类去重），其余归「其它」
  List<({String brand, List<HardwareSpec> specs})> _mineBrandSections() {
    final order = <String>[
      for (final mains in kBrandGroups.values) ...mains,
      '其它',
    ];
    final seen = <String>{};
    final unique = order.where((b) => seen.add(b)).toList();
    final sections = <({String brand, List<HardwareSpec> specs})>[];
    for (final brand in unique) {
      final list =
          _userSpecs
              .where((s) => brandGroupOf(s.category, s.brand) == brand)
              .toList()
            ..sort((a, b) => a.model.compareTo(b.model));
      if (list.isNotEmpty) sections.add((brand: brand, specs: list));
    }
    return sections;
  }

  Widget _buildCategoryTab(String category, double topClearance) {
    final sections = _categorySectionsCache[category] ??
        _brandSections(
          category,
          [...kHardwareCatalog, ..._cloudSpecs]
              .where((s) => s.category == category)
              .toList(),
        );
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final groupDecoration = BoxDecoration(
      color: scheme.surface.withValues(alpha: isDark ? 0.52 : 0.7),
      borderRadius: BorderRadius.circular(kCardRadius),
      border: Border.all(
        color: isDark
            ? Colors.white.withValues(alpha: 0.12)
            : Colors.white.withValues(alpha: 0.72),
        width: 0.75,
      ),
    );
    final bottomSpace = 12 + bottomNavClearance(context);

    return CustomScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        SliverToBoxAdapter(child: SizedBox(height: topClearance + 8)),
        for (final sec in sections)
          SliverPadding(
            key: ValueKey('cat_${category}_${sec.brand}'),
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            sliver: DecoratedSliver(
              decoration: groupDecoration,
              sliver: SliverList.builder(
                itemCount: sec.specs.length + 2,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Text(
                        sec.brand,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: scheme.primary,
                        ),
                      ),
                    );
                  }
                  if (index == sec.specs.length + 1) {
                    return const SizedBox(height: 4);
                  }
                  final i = index - 1;
                  final spec = sec.specs[i];
                  final isLast = i == sec.specs.length - 1;
                  final tile = _specTile(
                    context,
                    spec,
                    heroKey: 'spec_${category}_${sec.brand}_${i}_${spec.id}',
                    borderRadius: isLast
                        ? const BorderRadius.vertical(
                            bottom: Radius.circular(kCardRadius),
                          )
                        : null,
                  );
                  if (i == 0) return tile;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Divider(indent: 16),
                      tile,
                    ],
                  );
                },
              ),
            ),
          ),
        SliverToBoxAdapter(child: SizedBox(height: bottomSpace)),
      ],
    );
  }

  /// 按品牌把某品类的型号分组：主流品牌在前（按 kBrandGroups 顺序），其余归「其它」
  List<({String brand, List<HardwareSpec> specs})> _brandSections(
    String category,
    List<HardwareSpec> specs,
  ) {
    final mains = kBrandGroups[category] ?? const <String>[];
    final order = [...mains, '其它'];
    final sections = <({String brand, List<HardwareSpec> specs})>[];
    for (final brand in order) {
      final list =
          specs.where((s) => brandGroupOf(category, s.brand) == brand).toList()
            ..sort((a, b) => a.model.compareTo(b.model));
      if (list.isNotEmpty) sections.add((brand: brand, specs: list));
    }
    return sections;
  }

  Widget _emptyMine(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
      child: Center(
        child: Text(
          "啊嘞，这里还没有数据，创建第一个数据吧 (●'◡'●)",
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: context.mutedText,
              ),
        ),
      ),
    );
  }

  Widget _specTile(
    BuildContext context,
    HardwareSpec spec, {
    required String heroKey,
    BorderRadius? borderRadius,
  }) {
    final theme = Theme.of(context);
    final frames = frameGenerationFor(spec)?.summary;
    return Builder(
      builder: (rowCtx) => ListTile(
        shape: borderRadius == null
            ? null
            : RoundedRectangleBorder(borderRadius: borderRadius),
        title: TextHero(
          tag: '${heroKey}_model',
          text: spec.model,
          style: theme.textTheme.bodyLarge,
        ),
        subtitle: Text(frames == null ? spec.brand : '${spec.brand}   $frames'),
        trailing: Icon(Icons.chevron_right, color: context.mutedText),
        onTap: () => _openDetail(
          spec,
          heroKey: heroKey,
          originContext: rowCtx,
        ),
      ),
    );
  }

  Widget _brandGroupCard(
    String brand,
    List<HardwareSpec> specs, {
    required String heroPrefix,
  }) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              brand,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          for (var i = 0; i < specs.length; i++) ...[
            if (i > 0) const Divider(indent: 16),
            _specTile(
              context,
              specs[i],
              heroKey: '${heroPrefix}_${brand}_${i}_${specs[i].id}',
            ),
          ],
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}
