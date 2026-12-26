import 'package:flutter/material.dart';

import '../data/hardware_catalog.dart';
import '../data/hardware_library.dart';
import '../models/build_plan.dart';
import '../models/hardware_item.dart';
import '../models/hardware_spec.dart';
import '../storage/hardware_store.dart';
import '../storage/market_price_store.dart';
import '../theme/app_theme.dart';
import '../utils/category_icons.dart';

/// 为某个槽位选配件：从硬件库、清单，或手动填价格
/// 返回 (是否清空, 配件)；null 表示取消
class ComponentPickerPage extends StatefulWidget {
  const ComponentPickerPage({
    super.key,
    required this.slotLabel,
    required this.category,
    required this.current,
    this.preferredSocket,
    this.badgeHeroTag,
  });

  final String slotLabel;
  final String category;
  final PlanComponent? current;

  /// 选主板时传入的 CPU 插槽（如 LGA1700 / AM5），用于把插槽匹配的主板排在前面
  final String? preferredSocket;
  final Object? badgeHeroTag;

  @override
  State<ComponentPickerPage> createState() => _ComponentPickerPageState();
}

class _ComponentPickerPageState extends State<ComponentPickerPage> {
  final _store = HardwareStore();
  final _searchController = TextEditingController();
  List<HardwareItem> _items = [];
  List<HardwareSpec> _library = [];
  HardwareSearchIndex? _librarySearchIndex;
  List<HardwareSpec> _cachedMatching = const [];
  List<({String brand, List<HardwareSpec> specs})> _cachedOtherSections =
      const [];
  List<({String brand, List<HardwareItem> items})> _cachedItemSections =
      const [];
  String _query = '';

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onQueryChanged);
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _onQueryChanged() {
    if (!mounted) return;
    setState(() => _query = _searchController.text);
  }

  bool get _searching => _query.trim().isNotEmpty;

  /// 清单条目关键词匹配（型号/品牌/平台/备注）
  bool _itemMatches(HardwareItem item, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return false;
    if (item.model.toLowerCase().contains(q)) return true;
    if (item.brand.toLowerCase().contains(q)) return true;
    if (item.platform.toLowerCase().contains(q)) return true;
    if (item.spec.toLowerCase().contains(q)) return true;
    return false;
  }

  List<HardwareSpec> get _visibleLibrary {
    final list = _searching
        ? (_librarySearchIndex?.search(_query) ??
            _library.where((s) => hardwareMatches(s, _query)).toList())
        : List<HardwareSpec>.of(_library);
    final socket = widget.preferredSocket;
    if (socket != null) {
      // 插槽匹配 CPU 的型号排在前面（搜索结果里同样优先）
      list.sort((a, b) {
        final am = _socketOf(a) == socket ? 0 : 1;
        final bm = _socketOf(b) == socket ? 0 : 1;
        return am.compareTo(bm);
      });
    }
    return list;
  }

  List<HardwareItem> get _visibleItems => _searching
      ? _items.where((i) => _itemMatches(i, _query)).toList()
      : _items;

  /// 读取型号的插槽规格值（如 LGA1700 / AM5）
  String? _socketOf(HardwareSpec spec) {
    for (final e in spec.specs) {
      if (e.label == '插槽') return e.value;
    }
    return null;
  }

  Future<void> _load() async {
    final allItems = await _store.loadAll();
    final lib = await loadHardwareLibrary();
    if (!mounted) return;
    final items = allItems.where((e) => e.category == widget.category).toList();
    final library = lib.where((s) => s.category == widget.category).toList();
    final socket = widget.preferredSocket;
    final matching = socket == null
        ? const <HardwareSpec>[]
        : library.where((s) => _socketOf(s) == socket).toList();
    final others = socket == null
        ? library
        : library.where((s) => _socketOf(s) != socket).toList();
    setState(() {
      _items = items;
      _library = library;
      _librarySearchIndex = HardwareSearchIndex(library);
      _cachedMatching = matching;
      _cachedOtherSections = _specBrandSections(others);
      _cachedItemSections = _itemBrandSections(items);
    });
  }

  void _pickItem(HardwareItem item) {
    Navigator.pop(
      context,
      (
        false,
        PlanComponent(
          category: item.category,
          brand: item.brand,
          model: item.model,
          price: item.price,
          platform: item.platform,
        ),
      ),
    );
  }

  void _pickSpec(HardwareSpec spec) {
    // 优先带入最新同步/校准行情，其次内置市场参考价（标记 isRefPrice = true），未收录则留空待填
    final info = MarketPriceStore.instance.effectivePriceFor(spec);
    final ref = info?.price;
    final comp = PlanComponent(
      category: spec.category,
      brand: spec.brand,
      model: spec.model,
      price: ref ?? 0,
      platform: '',
      isRefPrice: ref != null,
    );
    Navigator.pop(context, (false, comp));
  }

  void _clear() {
    Navigator.pop(context, (true, null));
  }

  Future<void> _manual() async {
    final result = await showDialog<(double, String, String)>(
      context: context,
      builder: (context) => _ManualEntryDialog(slotLabel: widget.slotLabel),
    );
    if (result == null) return;
    final (price, model, brand) = result;
    if (!mounted) return;
    Navigator.pop(
      context,
      (
        false,
        PlanComponent(
          category: widget.category,
          brand: brand,
          model: model,
          price: price,
          platform: '',
        ),
      ),
    );
  }

  String _fmt(double p) =>
      p == p.roundToDouble() ? p.toStringAsFixed(0) : p.toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final topClearance = MediaQuery.paddingOf(context).top + kToolbarHeight + 64;
    return Scaffold(
      // 搜索框位于顶部，键盘弹出时不推起底栏并跳过整页重排
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          _searching
              ? _searchList(theme, topClearance)
              : _allList(theme, topClearance),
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
                      title: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ElementHero(
                            tag: widget.badgeHeroTag,
                            child: CategoryBadge(category: widget.category),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              '选择${widget.slotLabel}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      actions: [
                        if (widget.current != null)
                          TextButton(
                            onPressed: _clear,
                            child: const Text('清空此项'),
                          ),
                      ],
                    ),
                  ),
                  _searchBar(),
                ],
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: GlassBottomChrome(
              child: _floatingManualButton(theme),
            ),
          ),
        ],
      ),
    );
  }

  /// 底部悬浮的「手动填写」按钮：液态玻璃材质，与底部导航同一套玻璃
  Widget _floatingManualButton(ThemeData theme) {
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      child: GlassPressFeedback(
        clipRadius: kNavBarRadius,
        child: GlassSurface(
          radius: kNavBarRadius,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(kNavBarRadius),
              onTap: _manual,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.edit, size: 20, color: scheme.primary),
                    const SizedBox(width: 8),
                    Text(
                      '手动填写型号和价格',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: scheme.primary,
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

  Widget _searchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      // 与硬件库搜索框统一：玻璃半透明底 + 胶囊圆角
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
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
          ),
        ),
      ),
    );
  }

  Widget _allList(ThemeData theme, double topClearance) {
    final matching = _cachedMatching;
    final otherSections = _cachedOtherSections;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      // 顶部留出标题+搜索栏、底部留出悬浮按钮高度，滚动内容平滑穿行其后方
      padding: EdgeInsets.fromLTRB(
        12,
        topClearance + 10,
        12,
        12 + bottomNavClearance(context),
      ),
      children: [
        _sectionTitle(theme, '从硬件库选'),
        if (_library.isEmpty)
          _emptyHint(theme, "啊嘞，这里还没有「${widget.category}」 (●'◡'●)")
        else ...[
          if (matching.isNotEmpty) ...[
            _sectionTitle(theme, '匹配 CPU（插槽 ${widget.preferredSocket}）'),
            _specBrandCard(theme, '推荐', matching),
            if (otherSections.isNotEmpty)
              _sectionTitle(theme, '其它${widget.category}'),
          ],
          for (final sec in otherSections)
            _specBrandCard(theme, sec.brand, sec.specs),
        ],
        const SizedBox(height: 8),
        _sectionTitle(theme, '从我的清单选'),
        if (_items.isEmpty)
          _emptyHint(theme, "啊嘞，这里还没有「${widget.category}」 (●'◡'●)")
        else
          for (final sec in _cachedItemSections)
            _itemBrandCard(theme, sec.brand, sec.items),
      ],
    );
  }

  /// 硬件库型号按品牌分组（主流品牌在前，其余归「其它」）
  List<({String brand, List<HardwareSpec> specs})> _specBrandSections(
    List<HardwareSpec> specs,
  ) {
    final mains = kBrandGroups[widget.category] ?? const <String>[];
    final sections = <({String brand, List<HardwareSpec> specs})>[];
    for (final brand in [...mains, '其它']) {
      final list =
          specs
              .where((s) => brandGroupOf(widget.category, s.brand) == brand)
              .toList()
            ..sort((a, b) => a.model.compareTo(b.model));
      if (list.isNotEmpty) sections.add((brand: brand, specs: list));
    }
    return sections;
  }

  List<({String brand, List<HardwareItem> items})> _itemBrandSections(
    List<HardwareItem> items,
  ) {
    final mains = kBrandGroups[widget.category] ?? const <String>[];
    final sections = <({String brand, List<HardwareItem> items})>[];
    for (final brand in [...mains, '其它']) {
      final list =
          items
              .where((i) => brandGroupOf(widget.category, i.brand) == brand)
              .toList()
            ..sort((a, b) => a.model.compareTo(b.model));
      if (list.isNotEmpty) sections.add((brand: brand, items: list));
    }
    return sections;
  }

  /// 品牌分组大圆角卡片（硬件库型号）
  Widget _specBrandCard(ThemeData theme, String brand, List<HardwareSpec> specs) {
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
            if (i > 0) const Divider(indent: 16, endIndent: 16),
            _specTile(theme, specs[i]),
          ],
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  Widget _itemBrandCard(ThemeData theme, String brand, List<HardwareItem> items) {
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
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const Divider(indent: 16, endIndent: 16),
            _itemTile(theme, items[i]),
          ],
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  Widget _searchList(ThemeData theme, double topClearance) {
    final lib = _visibleLibrary;
    final items = _visibleItems;
    if (lib.isEmpty && items.isEmpty) {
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
        topClearance + 10,
        12,
        12 + bottomNavClearance(context),
      ),
      children: [
        if (lib.isNotEmpty) ...[
          _sectionTitle(theme, '硬件库'),
          Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: Column(
              children: [
                for (var i = 0; i < lib.length; i++) ...[
                  if (i > 0) const Divider(indent: 16, endIndent: 16),
                  _specTile(theme, lib[i]),
                ],
              ],
            ),
          ),
        ],
        if (items.isNotEmpty) ...[
          _sectionTitle(theme, '我的清单'),
          Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: Column(
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0) const Divider(indent: 16, endIndent: 16),
                  _itemTile(theme, items[i]),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _sectionTitle(ThemeData theme, String t) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        t,
        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
      ),
    );
  }

  Widget _emptyHint(ThemeData theme, String t) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        t,
        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      ),
    );
  }

  Widget _specTrailing(ThemeData theme, HardwareSpec spec) {
    final info = MarketPriceStore.instance.effectivePriceFor(spec);
    if (info == null) return const Icon(Icons.chevron_right);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '约 ¥${_fmt(info.price)}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: info.isLive
                ? theme.colorScheme.primary
                : theme.colorScheme.onSurfaceVariant,
            fontWeight: info.isLive ? FontWeight.w600 : null,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(width: 4),
        const Icon(Icons.chevron_right),
      ],
    );
  }

  Widget _specTile(ThemeData theme, HardwareSpec spec) {
    return ListTile(
      title: Text(spec.model),
      subtitle: Text(spec.brand),
      trailing: _specTrailing(theme, spec),
      onTap: () => _pickSpec(spec),
    );
  }

  Widget _itemTile(ThemeData theme, HardwareItem item) {
    return ListTile(
      title: Text(item.model),
      subtitle: Text(
        item.brand.isEmpty ? item.platform : '${item.brand}  ${item.platform}',
      ),
      trailing: Text(
        '¥${_fmt(item.price)}',
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.bold,
          color: theme.colorScheme.primary,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      onTap: () => _pickItem(item),
    );
  }
}

/// 手动填写型号 + 品牌 + 价格，返回 (价格, 型号, 品牌)
class _ManualEntryDialog extends StatefulWidget {
  const _ManualEntryDialog({required this.slotLabel});

  final String slotLabel;

  @override
  State<_ManualEntryDialog> createState() => _ManualEntryDialogState();
}

class _ManualEntryDialogState extends State<_ManualEntryDialog> {
  final _formKey = GlobalKey<FormState>();
  final _model = TextEditingController();
  final _brand = TextEditingController();
  final _price = TextEditingController();

  @override
  void dispose() {
    _model.dispose();
    _brand.dispose();
    _price.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final price = double.parse(_price.text.trim());
    Navigator.pop(context, (price, _model.text.trim(), _brand.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    InputDecoration plain(String label, {String? hint, String? prefix}) =>
        InputDecoration(
          labelText: label,
          hintText: hint,
          prefixText: prefix,
          filled: false,
          border: const UnderlineInputBorder(),
          enabledBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: scheme.outlineVariant),
          ),
          focusedBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: scheme.primary, width: 1.5),
          ),
        );

    return AlertDialog(
      title: Text('手动填写${widget.slotLabel}'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _model,
              autofocus: true,
              decoration: plain('型号 *'),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? '请填写型号' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _brand,
              decoration: plain('品牌', hint: '选填'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _price,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: plain('价格（元）*', prefix: '¥ '),
              validator: (v) {
                final t = v?.trim() ?? '';
                if (t.isEmpty) return '请填写价格';
                final n = double.tryParse(t);
                if (n == null || n <= 0) return '价格格式不对';
                if (n > kMaxPrice) return '价格不能超过 $kMaxPrice';
                return null;
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          style: capsuleButtonStyle(Theme.of(context), fullWidth: false),
          child: const Text('确定'),
        ),
      ],
    );
  }
}
