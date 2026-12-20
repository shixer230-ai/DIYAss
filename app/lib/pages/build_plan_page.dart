import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../ai/ai_analysis.dart';
import '../ai/img_import.dart';
import '../analysis/compat_check.dart';
import '../cloud/auth_service.dart';
import '../cloud/cloud_sync.dart';
import '../analysis/value_index.dart';
import '../data/hardware_library.dart';
import '../models/build_plan.dart';
import '../models/hardware_item.dart';
import '../models/hardware_spec.dart';
import '../storage/build_plan_store.dart';
import '../storage/hardware_store.dart';
import '../theme/app_theme.dart';
import '../utils/category_icons.dart';
import '../utils/copy_model.dart';
import 'ai_analysis_page.dart';
import 'component_picker_page.dart';
import 'profile_page.dart' show configText;
import 'radar_chart_page.dart';

/// 整机方案的一个槽位
class BuildSlot {
  final String key;
  final String label;
  final String category;
  final bool required;

  const BuildSlot(this.key, this.label, this.category, {this.required = true});
}

/// 默认散热器型号：原装散热（0 元，随 CPU 附赠）
const kStockCoolerModel = '原装散热';

const kBuildSlots = [
  BuildSlot('cpu', 'CPU', 'CPU'),
  BuildSlot('cooler', '散热', '散热', required: false),
  BuildSlot('gpu', '显卡', '显卡', required: false),
  BuildSlot('motherboard', '主板', '主板'),
  BuildSlot('ram', '内存', '内存'),
  BuildSlot('storage', '硬盘', '硬盘'),
  BuildSlot('psu', '电源', '电源'),
  BuildSlot('case', '机箱', '机箱', required: false),
];

/// 整机方案：支持多个方案（新建/切换/重命名/删除），按槽位选配件自动汇总总金额
class BuildPlanPage extends StatefulWidget {
  const BuildPlanPage({super.key, this.isActive = true});

  /// 当前是否为底部导航选中的标签页；从清单页点方案切过来时用于刷新当前方案
  final bool isActive;

  @override
  State<BuildPlanPage> createState() => _BuildPlanPageState();
}

class _BuildPlanPageState extends State<BuildPlanPage>
    with AutomaticKeepAliveClientMixin {
  final _store = BuildPlanStore();
  List<BuildPlan> _plans = [];
  String? _currentId;
  bool _loading = true;

  // 云同步防连点
  bool _syncing = false;

  // 上传到云方案的防连点
  bool _publishing = false;

  // 进入方案编辑时的快照 + 是否有未保存改动（退出时据此询问是否保存）
  BuildPlan? _editSnapshot;
  bool _dirty = false;

  // 离线删除时没删掉的云端方案 id（墓碑），下次登录时补删
  Set<String> _pendingDeletes = {};

  // 长按进入删除多选时记录的槽位键（普通槽位如 'cpu'，硬盘如 'storage:0'）
  final Set<String> _selectedForDelete = {};
  bool get _selectingDelete => _selectedForDelete.isNotEmpty;

  // 硬件库（预置 + 我的添加），用于计算默认的 CPU+显卡 功耗
  List<HardwareSpec> _library = [];

  @override
  bool get wantKeepAlive => true;

  BuildPlan? get _current {
    if (_currentId == null) return null;
    for (final p in _plans) {
      if (p.id == _currentId) return p;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant BuildPlanPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 从清单页点某个方案跳过来时，重新读取当前方案 id
    if (widget.isActive && !oldWidget.isActive && !_dirty) _load();
  }

  Future<void> _load() async {
    final plans = await _store.loadAll();
    final currentId = await _store.loadCurrentId();
    final pending = await _store.loadPendingDeleteIds();
    final lib = await loadHardwareLibrary();
    if (!mounted) return;
    setState(() {
      _plans = plans;
      _currentId = currentId;
      _pendingDeletes = pending;
      _library = lib;
      _loading = false;
    });

    // 已登录时自动从云同步（替代原先手动点「从云恢复」按钮）
    if (AuthService.instance.isLoggedIn) {
      _autoSyncFromCloud();
    }
  }

  Future<void> _createPlan() async {
    if (_plans.length >= CloudSync.kMaxCloudPlans) {
      _snack('方案数量已达上限（${CloudSync.kMaxCloudPlans} 个）');
      return;
    }
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(
        title: '新建方案',
        initial: _nextName(_plans),
        forbidden: _takenNames(null),
      ),
    );
    if (name == null) return;
    final plan = BuildPlan(name: name)
      // 默认散热器：原装散热 0 元，之后可在方案里点开更换或删除
      ..set(
        'cooler',
        const PlanComponent(
          category: '散热',
          brand: '',
          model: kStockCoolerModel,
          price: 0,
          platform: '',
        ),
      );
    setState(() {
      _plans.add(plan);
      _currentId = plan.id;
      _editSnapshot = _copyPlan(plan);
      _dirty = false;
    });
    await _store.saveAll(_plans);
    await _store.saveCurrentId(plan.id);
  }

  /// 从相册选图一键导入方案：选图 → 识别 → 命名 → 生成 → 进详情
  Future<void> _importFromImage() async {
    final plan = await importPlanFromGallery(context);
    if (plan == null || !mounted) return;
    await _load();
    if (!mounted) return;
    await _openPlan(plan);
  }

  Future<void> _openPlan(BuildPlan plan) async {
    setState(() {
      _currentId = plan.id;
      _editSnapshot = _copyPlan(plan);
      _dirty = false;
      _selectedForDelete.clear();
    });
    await _store.saveCurrentId(plan.id);
  }

  Future<void> _backToList() async {
    if (_selectingDelete) {
      setState(() => _selectedForDelete.clear());
      return;
    }
    if (_dirty) {
      final action = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('是否保存修改'),
          content: const Text('有未保存的修改，要保存吗？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, 'discard'),
              child: const Text('不保存'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, 'save'),
              style: capsuleButtonStyle(Theme.of(context), fullWidth: false),
              child: const Text('保存'),
            ),
          ],
        ),
      );
      if (action == null) return; // 点外部取消，留在编辑页
      final plan = _current;
      if (action == 'save') {
        await _store.saveAll(_plans);
        if (plan != null) await _autoUpload(plan);
      } else {
        // 不保存：还原进入编辑前的快照
        if (plan != null && _editSnapshot != null) {
          setState(() => _replace(plan.id, _editSnapshot!));
        }
      }
    }
    setState(() {
      _currentId = null;
      _dirty = false;
    });
    await _store.saveCurrentId(null);
  }

  /// 现有方案名（trim + 小写归一化）用于查重；重命名时排除自身，允许保留原名
  Set<String> _takenNames(String? excludeId) => {
        for (final p in _plans)
          if (p.id != excludeId) p.name.trim().toLowerCase(),
      };

  Future<void> _rename(BuildPlan plan) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(
        title: '重命名',
        initial: plan.name,
        forbidden: _takenNames(plan.id),
      ),
    );
    if (name == null) return;
    final updated = BuildPlan(
      id: plan.id,
      name: name,
      components: plan.components,
      storages: plan.storages,
      customPower: plan.customPower,
    );
    setState(() {
      final i = _plans.indexWhere((p) => p.id == plan.id);
      _plans[i] = updated;
    });
    await _store.saveAll(_plans);
    await _autoUpload(updated);
  }

  Future<void> _delete(BuildPlan plan) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除方案'),
        content: Text('确定删除「${_planName(plan)}」吗？'),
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
    setState(() {
      _selectedForDelete.clear();
      _plans.removeWhere((p) => p.id == plan.id);
      if (_currentId == plan.id) _currentId = null;
    });
    await _store.saveAll(_plans);
    await _store.saveCurrentId(_currentId);

    // 无论如何先记墓碑：这个方案「本地已删，云端也不该再回来」
    // 墓碑要等下次恢复时确认云端真的没了才清除，防止云端删除刚提交、
    // 读取还有短暂延迟时又把它拉回来
    _pendingDeletes.add(plan.id);
    await _store.savePendingDeleteIds(_pendingDeletes);

    if (!AuthService.instance.isLoggedIn) {
      _snack('已删除「${_planName(plan)}」');
      return;
    }
    try {
      await CloudSync.deletePlan(plan.id);
      _snack('已删除「${_planName(plan)}」（本地与云端）');
    } catch (_) {
      _snack('本地已删除；云端删除失败，稍后自动重试');
    }
  }

  Future<void> _clearAll() async {
    final plan = _current;
    if (plan == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空方案'),
        content: const Text('确定清空这个方案里的所有配件吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      _selectedForDelete.clear();
      _replace(plan.id, BuildPlan(id: plan.id, name: plan.name));
      _dirty = true;
    });
  }

  Future<void> _pick(BuildSlot slot) async {
    final plan = _current;
    if (plan == null) return;
    final result = await Navigator.push<(bool, PlanComponent?)>(
      context,
      MaterialPageRoute(
        builder: (_) => ComponentPickerPage(
          slotLabel: slot.label,
          category: slot.category,
          current: plan[slot.key],
          // 选主板时，把已选 CPU 的插槽传过去，优先展示插槽匹配的主板
          preferredSocket:
              slot.key == 'motherboard' ? _cpuSocket(plan) : null,
        ),
      ),
    );
    if (result == null) return; // 取消，不改动
    final updated = BuildPlan(
      id: plan.id,
      name: plan.name,
      components: Map.of(plan.components),
      storages: List.of(plan.storages),
      customPower: plan.customPower,
    );
    updated.set(slot.key, result.$1 ? null : result.$2);
    setState(() {
      _replace(plan.id, updated);
      _dirty = true;
    });
  }

  void _startSelectDelete(String key) {
    HapticFeedback.mediumImpact();
    setState(() => _selectedForDelete.add(key));
  }

  void _toggleSelectDelete(String key) {
    setState(() {
      if (!_selectedForDelete.remove(key)) {
        _selectedForDelete.add(key);
      }
    });
  }

  void _cancelSelectDelete() {
    setState(() => _selectedForDelete.clear());
  }

  /// 批量移除长按多选的配件（普通槽位 + 指定序号硬盘）
  void _deleteSelected() {
    final plan = _current;
    if (plan == null || _selectedForDelete.isEmpty) return;
    final comps = Map<String, PlanComponent>.of(plan.components);
    final storages = List<PlanComponent>.of(plan.storages);
    final storageIndices = <int>[];
    var removed = 0;

    for (final key in _selectedForDelete) {
      if (key.startsWith('storage:')) {
        final idx = int.tryParse(key.substring('storage:'.length));
        if (idx != null && idx >= 0 && idx < storages.length) {
          storageIndices.add(idx);
        }
      } else if (comps.remove(key) != null) {
        removed++;
      }
    }
    storageIndices.sort((a, b) => b.compareTo(a));
    for (final idx in storageIndices) {
      storages.removeAt(idx);
      removed++;
    }
    if (removed == 0) {
      setState(() => _selectedForDelete.clear());
      return;
    }
    final updated = BuildPlan(
      id: plan.id,
      name: plan.name,
      components: comps,
      storages: storages,
      customPower: plan.customPower,
    );
    setState(() {
      _replace(plan.id, updated);
      _dirty = true;
      _selectedForDelete.clear();
    });
    _snack('已删除 $removed 个配件');
  }

  /// 在方案详情页内联改某槽位配件的价格（实时刷新总价）
  Future<void> _setPrice(BuildSlot slot, double price) async {
    final plan = _current;
    if (plan == null) return;
    final comp = plan[slot.key];
    if (comp == null) return;
    final updated = BuildPlan(
      id: plan.id,
      name: plan.name,
      components: Map.of(plan.components),
      storages: List.of(plan.storages),
      customPower: plan.customPower,
    );
    updated.components[slot.key] = PlanComponent(
      category: comp.category,
      brand: comp.brand,
      model: comp.model,
      price: price,
      platform: comp.platform,
    );
    setState(() {
      _replace(plan.id, updated);
      _dirty = true;
    });
  }

  Future<void> _pickStorage() async {
    final plan = _current;
    if (plan == null) return;
    final result = await Navigator.push<(bool, PlanComponent?)>(
      context,
      MaterialPageRoute(
        builder: (_) => const ComponentPickerPage(
          slotLabel: '硬盘',
          category: '硬盘',
          current: null,
        ),
      ),
    );
    if (result == null || result.$1 || result.$2 == null) return;
    final updated = BuildPlan(
      id: plan.id,
      name: plan.name,
      components: Map.of(plan.components),
      storages: [...plan.storages, result.$2!],
      customPower: plan.customPower,
    );
    setState(() {
      _replace(plan.id, updated);
      _dirty = true;
    });
  }

  Future<void> _setStoragePrice(int index, double price) async {
    final plan = _current;
    if (plan == null || index < 0 || index >= plan.storages.length) return;
    final c = plan.storages[index];
    final storages = List.of(plan.storages);
    storages[index] = PlanComponent(
      category: c.category,
      brand: c.brand,
      model: c.model,
      price: price,
      platform: c.platform,
    );
    final updated = BuildPlan(
      id: plan.id,
      name: plan.name,
      components: Map.of(plan.components),
      storages: storages,
      customPower: plan.customPower,
    );
    setState(() {
      _replace(plan.id, updated);
      _dirty = true;
    });
  }

  Future<void> _saveToItems() async {
    final plan = _current;
    if (plan == null || plan.components.isEmpty) return;
    if (plan.total <= 0) {
      _snack('整机价格不能为 0，请先为配件填写价格');
      return;
    }

    final name = _planName(plan);

    // 先落盘当前方案（含内联改的价格），「硬件清单」里的整机方案总价才会跟着更新；
    // 顺带同步到云端（若已登录），并清掉「未保存」标记
    await _store.saveAll(_plans);
    await _autoUpload(plan);
    if (!mounted) return;
    setState(() => _dirty = false);

    final store = HardwareStore();
    final items = await store.loadAll();
    if (!mounted) return;

    // 优先按方案 id 查重；否则按名称查重，避免「方案删了再建同名方案」时
    // 清单里残留旧条目、又新增一条，造成重名
    var existingIndex = items.indexWhere((e) => e.planId == plan.id);
    if (existingIndex < 0) {
      existingIndex = items.indexWhere(
        (e) => e.category == '整机方案' && e.model == name,
      );
    }

    // 首次保存（既无同方案也无同名条目）：直接新增
    if (existingIndex < 0) {
      await store.add(_newItem(plan, name));
      _snack('已把「$name」加入清单');
      return;
    }

    // 已有同名 / 同方案条目：覆盖，保留原 id 与录入时间
    final old = items[existingIndex];
    items[existingIndex] = HardwareItem(
      id: old.id,
      category: '整机方案',
      brand: '',
      model: name,
      price: plan.total,
      platform: '',
      spec: _summary(plan),
      planId: plan.id,
      createdAt: old.createdAt,
    );
    await store.saveAll(items);
    _snack('已更新清单里的「$name」');
  }

  /// 上传方案到公开的「云方案」栏目（登录 + 内容合规由云函数处理）
  Future<void> _publishPlan(BuildPlan plan) async {
    if (!AuthService.instance.isLoggedIn) {
      _snack('请先在「我的」页登录，再上传方案');
      return;
    }
    if (plan.components.isEmpty) {
      _snack('方案还没有配件，无法上传');
      return;
    }
    if (plan.total <= 0) {
      _snack('整机价格不能为 0，请先为配件填写价格');
      return;
    }
    setState(() => _publishing = true);
    try {
      await CloudSync.publishPlan(plan);
      if (!mounted) return;
      _snack('上传成功，已发布到「硬件库 → 云方案」');
    } catch (e) {
      if (!mounted) return;
      _snack(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _publishing = false);
    }
  }

  /// 按槽位顺序列出配件摘要「品类 型号」（硬盘多块逐个列出）
  String _summary(BuildPlan plan) {
    final parts = <String>[];
    for (final s in kBuildSlots) {
      if (s.key == 'storage') {
        for (final c in plan.storages) {
          parts.add('${c.category} ${c.model}');
        }
      } else {
        final c = plan[s.key];
        if (c != null) parts.add('${c.category} ${c.model}');
      }
    }
    return parts.join('、');
  }

  HardwareItem _newItem(BuildPlan plan, String model) {
    return HardwareItem(
      id: '${DateTime.now().microsecondsSinceEpoch}',
      category: '整机方案',
      brand: '',
      model: model,
      price: plan.total,
      platform: '',
      spec: _summary(plan),
      planId: plan.id,
      createdAt: DateTime.now(),
    );
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// 保存后自动上传到云（尽力而为，失败不打断本地流程）
  Future<void> _autoUpload(BuildPlan plan) async {
    if (!AuthService.instance.isLoggedIn) return;
    try {
      await CloudSync.uploadPlan(plan);
    } catch (_) {
      // 自动上传失败静默处理，下次保存会再试
    }
  }

  BuildPlan _copyPlan(BuildPlan plan) => BuildPlan(
        id: plan.id,
        name: plan.name,
        components: Map.of(plan.components),
        storages: List.of(plan.storages),
        customPower: plan.customPower,
      );

  /// 已登录时自动从云拉取方案，按 id 去重并入本地；墓碑里的方案会被过滤
  Future<void> _autoSyncFromCloud() async {
    if (!AuthService.instance.isLoggedIn || _syncing) return;
    setState(() => _syncing = true);
    try {
      // 先把墓碑里的方案尽力从云端删掉（真正删干净）
      for (final id in _pendingDeletes.toList()) {
        try {
          await CloudSync.deletePlan(id);
        } catch (_) {}
      }
      final cloudPlans = await CloudSync.downloadPlans();
      final cloudIds = cloudPlans.map((p) => p.id).toSet();
      // 墓碑里已经不在云端的（删干净了），从墓碑移除
      _pendingDeletes.removeWhere((id) => !cloudIds.contains(id));
      await _store.savePendingDeleteIds(_pendingDeletes);
      // 还在云端的墓碑方案（删除还没生效）过滤掉，避免刚删的又冒出来
      final existing = _plans.map((p) => p.id).toSet();
      final fresh = cloudPlans
          .where((p) =>
              !_pendingDeletes.contains(p.id) && !existing.contains(p.id))
          .toList();
      if (fresh.isNotEmpty) {
        setState(() => _plans.addAll(fresh));
        await _store.saveAll(_plans);
      }
    } catch (_) {
      // 自动同步失败不打断本地使用
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  /// 自动的 CPU+显卡 功耗（匹配不到返回 null）
  double? _autoPower(BuildPlan plan) => totalPower(plan, _library);

  /// 读取当前方案 CPU 的插槽（如 LGA1700 / AM5），用于主板筛选；找不到返回 null
  String? _cpuSocket(BuildPlan plan) {
    final cpu = plan['cpu'];
    if (cpu == null) return null;
    final spec = findSpec('CPU', cpu.model, _library);
    if (spec == null) return null;
    for (final e in spec.specs) {
      if (e.label == '插槽') return e.value;
    }
    return null;
  }

  Widget _powerCard(BuildPlan plan) {
    return _PowerEditor(
      plan: plan,
      autoPower: _autoPower(plan),
      onSave: (v) => _savePower(plan, v),
    );
  }

  Future<void> _savePower(BuildPlan plan, double? value) async {
    final updated = BuildPlan(
      id: plan.id,
      name: plan.name,
      components: plan.components,
      storages: plan.storages,
      customPower: value,
    );
    setState(() {
      _replace(plan.id, updated);
      _dirty = true;
    });
    _snack(value == null ? '已清空自定义功耗' : '已设置整机功耗 ${_fmt(value)} W');
  }

  void _replace(String id, BuildPlan updated) {
    final i = _plans.indexWhere((p) => p.id == id);
    if (i >= 0) _plans[i] = updated;
  }

  String _fmt(double p) =>
      p == p.roundToDouble() ? p.toStringAsFixed(0) : p.toStringAsFixed(2);

  Widget _planTitle(BuildContext context, BuildPlan plan) {
    return Text(
      _planName(plan),
      overflow: TextOverflow.ellipsis,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final plan = _current;
    return Scaffold(
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : NestedScrollView(
              headerSliverBuilder: (context, innerBoxIsScrolled) => [
                SliverAppBar(
                  pinned: false,
                  floating: false,
                  backgroundColor: Colors.transparent,
                  surfaceTintColor: Colors.transparent,
                  // 编辑态显示返回按钮（回到文件夹列表）；列表态不显示
                  leading: plan == null
                      ? null
                      : IconButton(
                          onPressed: _backToList,
                          tooltip: '返回方案列表',
                          icon: const Icon(Icons.arrow_back),
                        ),
                  title: plan == null
                      ? const Text('整机方案')
                      : _planTitle(context, plan),
                  actions: [
                    if (plan == null)
                      IconButton(
                        onPressed: _createPlan,
                        tooltip: '新建方案',
                        icon: const Icon(Icons.add),
                      ),
                    if (plan != null)
                      PopupMenuButton<String>(
                        tooltip: '更多',
                        onSelected: (v) {
                          if (v == 'publish') _publishPlan(plan);
                          if (v == 'clear') _clearAll();
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'publish',
                            enabled: !_publishing,
                            child: const Text('上传到云方案'),
                          ),
                          if (plan.components.isNotEmpty ||
                              plan.storages.isNotEmpty)
                            const PopupMenuItem(
                              value: 'clear',
                              child: Text('清空方案'),
                            ),
                        ],
                      ),
                  ],
                ),
              ],
              body: plan == null ? _folderList(context) : _planBody(plan),
            ),
    );
  }

  /// 方案列表：顶部是图片导入入口，下面所有方案放进同一个面板
  Widget _folderList(BuildContext context) {
    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.fromLTRB(
        12,
        4,
        12,
        12 + bottomNavClearance(context),
      ),
      children: [
        _imageImportEntry(context),
        if (_plans.isNotEmpty)
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                for (var i = 0; i < _plans.length; i++) ...[
                  if (i > 0) const Divider(indent: 56, endIndent: 16),
                  _folderRow(context, _plans[i]),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _imageImportEntry(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: GlassPressFeedback(
        clipRadius: kPillRadius,
        child: GlassSurface(
          radius: kPillRadius,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(kPillRadius),
              onTap: _importFromImage,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                child: Row(
                  children: [
                    Icon(
                      Icons.document_scanner_outlined,
                      size: 20,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '图片导入',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.primary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '识别电商截图生成方案',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right,
                      size: 20,
                      color: scheme.onSurfaceVariant,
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

  /// 方案列表摘要：优先展示 CPU 与显卡型号，空方案回退到件数
  String _planSubtitle(BuildPlan plan) {
    final picks = <String>[];
    final cpu = plan['cpu'];
    final gpu = plan['gpu'];
    if (cpu != null && cpu.model.isNotEmpty) picks.add(cpu.model);
    if (gpu != null && gpu.model.isNotEmpty) picks.add(gpu.model);
    if (picks.isNotEmpty) return picks.join('  ');
    return '${plan.filledCount} 件';
  }

  Widget _folderRow(BuildContext context, BuildPlan plan) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: () => _openPlan(plan),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 4, 14),
        child: Row(
          children: [
            Icon(
              Icons.folder,
              color: theme.colorScheme.primary,
              size: 28,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _planName(plan),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _planSubtitle(plan),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '¥${_fmt(plan.total)}',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.primary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            PopupMenuButton<String>(
              tooltip: '更多',
              onSelected: (v) {
                if (v == 'rename') _rename(plan);
                if (v == 'delete') _delete(plan);
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'rename', child: Text('重命名')),
                PopupMenuItem(value: 'delete', child: Text('删除')),
              ],
              icon: Icon(
                Icons.more_vert,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _planBody(BuildPlan plan) {
    final theme = Theme.of(context);
    final filled = kBuildSlots
        .where((s) =>
            s.key == 'storage' ? plan.storages.isNotEmpty : plan[s.key] != null)
        .length;
    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.fromLTRB(
        12,
        12,
        12,
        12 + bottomNavClearance(context),
      ),
      children: [
        _totalLine(theme, filled, plan.total),
        if (_selectingDelete)
          _selectionDeleteBar(theme)
        else
          _quickActionsBar(theme, plan),
        if (plan.hasRefPrices && !_selectingDelete) _refPriceBanner(theme),
        _compatCard(theme, plan),
        const SizedBox(height: 4),
        _slotsCard(plan),
        if (plan.filledCount > 0 && !_selectingDelete)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
            child: Text(
              '长按配件可选择删除',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.72),
              ),
            ),
          )
        else
          const SizedBox(height: 12),
        _powerCard(plan),
        const SizedBox(height: 16),
        GlassPressFeedback(
          clipRadius: kPillRadius,
          child: FilledButton.icon(
            onPressed: plan.components.isEmpty ? null : _saveToItems,
            icon: const Icon(Icons.save_alt),
            label: const Text('保存到我的清单'),
            style: capsuleButtonStyle(theme),
          ),
        ),
      ],
    );
  }

  Widget _totalLine(ThemeData theme, int filled, double total) {
    final scheme = theme.colorScheme;
    final progress = kBuildSlots.isEmpty ? 0.0 : filled / kBuildSlots.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '整机总价',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 2),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 240),
                transitionBuilder: (child, anim) =>
                    FadeTransition(opacity: anim, child: child),
                child: Text(
                  '¥${_fmt(total)}',
                  key: ValueKey(total),
                  style: theme.textTheme.displaySmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: scheme.primary,
                    height: 1.1,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const Spacer(),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '$filled / ${kBuildSlots.length}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 6),
              SizedBox(
                width: 68,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(kPillRadius),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 4,
                    backgroundColor: scheme.primary.withValues(alpha: 0.14),
                    color: scheme.primary,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 长按配件进入删除多选时的玻璃操作条
  Widget _selectionDeleteBar(ThemeData theme) {
    final danger = context.appColors.danger;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GlassSurface(
        radius: kPillRadius,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '已选 ${_selectedForDelete.length} 项',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton(
                onPressed: _cancelSelectDelete,
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: _deleteSelected,
                child: Text(
                  '删除',
                  style: TextStyle(color: danger, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 顶部单条液态玻璃工具栏：雷达图 / AI 分析 / 分享
  Widget _quickActionsBar(ThemeData theme, BuildPlan plan) {
    final scheme = theme.colorScheme;
    Widget segment({
      required IconData icon,
      required String label,
      required VoidCallback onTap,
    }) {
      return Expanded(
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 44,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 17, color: scheme.primary),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: scheme.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget sep() => Container(
          width: 0.5,
          height: 18,
          color: scheme.outlineVariant.withValues(alpha: 0.45),
        );

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GlassPressFeedback(
        clipRadius: kPillRadius,
        child: GlassSurface(
          radius: kPillRadius,
          child: Row(
            children: [
              segment(
                icon: Icons.radar,
                label: '雷达图',
                onTap: () => _openRadar(plan),
              ),
              sep(),
              segment(
                icon: Icons.auto_awesome,
                label: 'AI 分析',
                onTap: () => _pickAiAnalysis(plan),
              ),
              sep(),
              segment(
                icon: Icons.ios_share,
                label: '分享',
                onTap: () => _sharePlan(plan),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 在方案详情内直接查看当前方案的六维雷达图
  Future<void> _openRadar(BuildPlan plan) async {
    if (plan.filledCount == 0) {
      _snack('先选几个配件');
      return;
    }
    final lib = _library.isNotEmpty ? _library : await loadHardwareLibrary();
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RadarChartPage(plan: plan, library: lib),
      ),
    );
  }

  /// 在方案详情内选择「常规分析」或「可靠性分析」直达 AI 分析页
  Future<void> _pickAiAnalysis(BuildPlan plan) async {
    if (plan.filledCount == 0) {
      _snack('先选几个配件');
      return;
    }
    if (!AuthService.instance.isLoggedIn) {
      _snack('登录后可用 AI 分析');
      return;
    }
    final mode = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '选择分析方式',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                ListTile(
                  shape: const StadiumBorder(),
                  leading: Icon(Icons.auto_awesome, color: theme.colorScheme.primary),
                  title: const Text('常规分析'),
                  subtitle: const Text('亮点、方案侧重、瓶颈与搭配建议'),
                  onTap: () => Navigator.pop(ctx, 'general'),
                ),
                ListTile(
                  shape: const StadiumBorder(),
                  leading: Icon(Icons.verified_user_outlined, color: theme.colorScheme.primary),
                  title: const Text('可靠性分析'),
                  subtitle: const Text('排查魔改 CPU、矿卡、供电与稳定性风险'),
                  onTap: () => Navigator.pop(ctx, 'reliability'),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (mode == null || !mounted) return;
    final prompt = mode == 'reliability'
        ? buildReliabilityPrompt(plan)
        : buildPlanPrompt(plan);
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AiAnalysisPage(
          title: _planName(plan),
          prompt: prompt,
          mode: mode,
        ),
      ),
    );
  }

  /// 一键分享当前整机方案文本（格式与「我的 → 导入配置单」完全兼容）
  Future<void> _sharePlan(BuildPlan plan) async {
    if (plan.filledCount == 0) {
      _snack('先选几个配件');
      return;
    }
    final name = _planName(plan);
    await SharePlus.instance.share(
      ShareParams(text: configText(plan), subject: '$name 配置单'),
    );
  }

  /// 方案里仍有参考价配件时温和提醒，改为实付价后消失
  Widget _refPriceBanner(ThemeData theme) {
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '浅色为参考价，点价格直接修改',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 兼容性隐患只提醒不阻断保存
  Widget _compatCard(ThemeData theme, BuildPlan plan) {
    final issues = checkCompatibility(plan, _library);
    if (issues.isEmpty) return const SizedBox.shrink();
    final warning = context.appColors.warning;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(Icons.error_outline, color: warning, size: 18),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final issue in issues)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      issue.message,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: warning,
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

  Widget _slotsCard(BuildPlan plan) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        children: [
          for (var i = 0; i < kBuildSlots.length; i++) ...[
            if (i > 0) const Divider(indent: 52, endIndent: 16),
            if (kBuildSlots[i].key == 'storage')
              _StorageSlot(
                key: ValueKey('${plan.id}-storage'),
                storages: plan.storages,
                selecting: _selectingDelete,
                selectedKeys: _selectedForDelete,
                onPick: _pickStorage,
                onStartSelect: (idx) => _startSelectDelete('storage:$idx'),
                onToggleSelect: (idx) => _toggleSelectDelete('storage:$idx'),
                onPriceChanged: _setStoragePrice,
              )
            else
              _SlotRow(
                key: ValueKey('${plan.id}-${kBuildSlots[i].key}'),
                slot: kBuildSlots[i],
                comp: plan[kBuildSlots[i].key],
                selecting: _selectingDelete,
                selected: _selectedForDelete.contains(kBuildSlots[i].key),
                onPick: () => _pick(kBuildSlots[i]),
                onStartSelect: () => _startSelectDelete(kBuildSlots[i].key),
                onToggleSelect: () => _toggleSelectDelete(kBuildSlots[i].key),
                onPriceChanged: (price) => _setPrice(kBuildSlots[i], price),
              ),
          ],
        ],
      ),
    );
  }
}

String _planName(BuildPlan plan) => plan.name.isEmpty ? '未命名方案' : plan.name;

String _nextName(List<BuildPlan> plans) {
  var n = 1;
  while (plans.any((p) => p.name == '方案 $n')) {
    n++;
  }
  return '方案 $n';
}

String _fmt(double p) =>
    p == p.roundToDouble() ? p.toStringAsFixed(0) : p.toStringAsFixed(2);

/// 整机功耗编辑器：显示自动计算的 CPU+显卡 功耗，允许用户自定义（不低于自动值）
class _PowerEditor extends StatefulWidget {
  const _PowerEditor({
    required this.plan,
    required this.autoPower,
    required this.onSave,
  });

  final BuildPlan plan;
  final double? autoPower;
  final Future<void> Function(double? value) onSave;

  @override
  State<_PowerEditor> createState() => _PowerEditorState();
}

class _PowerEditorState extends State<_PowerEditor> {
  late final TextEditingController _c = TextEditingController(
    text: widget.plan.customPower == null ? '' : _fmt(widget.plan.customPower!),
  );

  @override
  void didUpdateWidget(covariant _PowerEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.plan.id != widget.plan.id) {
      _c.text = widget.plan.customPower == null
          ? ''
          : _fmt(widget.plan.customPower!);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _submit(String raw) async {
    final t = raw.trim();
    double? value;
    if (t.isEmpty) {
      value = null;
    } else {
      value = double.tryParse(t);
      if (value == null || value <= 0) {
        _toast('功耗格式不对，请输入数字（W）');
        return;
      }
      final auto = widget.autoPower;
      if (auto != null && value < auto) {
        _toast('自定义功耗不能低于 CPU+显卡功耗 ${_fmt(auto)} W');
        return;
      }
    }
    await widget.onSave(value);
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(
        controller: _c,
        keyboardType: const TextInputType.numberWithOptions(
          decimal: true,
        ),
        onSubmitted: _submit,
        decoration: InputDecoration(
          labelText: '自定义功耗',
          hintText: '选填',
          border: const OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(kPillRadius)),
          ),
          isDense: true,
          suffixIcon: IconButton(
            onPressed: () => _submit(_c.text),
            tooltip: '保存功耗',
            icon: const Icon(Icons.check),
          ),
        ),
      ),
    );
  }
}

/// 槽位行：显示品类图标 + 槽位名 + 型号，右侧无框内联改价，长按进入删除选择
class _SlotRow extends StatefulWidget {
  const _SlotRow({
    super.key,
    required this.slot,
    required this.comp,
    required this.selecting,
    required this.selected,
    required this.onPick,
    required this.onStartSelect,
    required this.onToggleSelect,
    required this.onPriceChanged,
  });

  final BuildSlot slot;
  final PlanComponent? comp;
  final bool selecting;
  final bool selected;
  final VoidCallback onPick;
  final VoidCallback onStartSelect;
  final VoidCallback onToggleSelect;
  final ValueChanged<double> onPriceChanged;

  @override
  State<_SlotRow> createState() => _SlotRowState();
}

class _SlotRowState extends State<_SlotRow> {
  late final TextEditingController _price = TextEditingController(
    text: _priceText(widget.comp),
  );

  static String _priceText(PlanComponent? comp) {
    if (comp == null) return '';
    if (comp.price <= 0) {
      // 原装散热默认 0 元，明确显示「0」；其它配件价格留空待填
      return comp.model == kStockCoolerModel ? '0' : '';
    }
    return _fmt(comp.price);
  }

  @override
  void didUpdateWidget(covariant _SlotRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 只有换型号（重新选择）才重置价格框；用户自己改价时不打断输入
    final modelChanged = oldWidget.comp?.model != widget.comp?.model ||
        (oldWidget.comp == null) != (widget.comp == null);
    if (modelChanged) {
      _price.text = _priceText(widget.comp);
    }
  }

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  void _onPriceChanged(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return; // 空 / 中间态不提交
    final n = double.tryParse(t);
    if (n == null || n <= 0) return;
    if (n > kMaxPrice) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('价格不能超过 8388608，请重新输入')),
      );
      return;
    }
    widget.onPriceChanged(n);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final comp = widget.comp;
    final danger = context.appColors.danger;
    return InkWell(
      onTap: widget.selecting
          ? (comp == null ? null : widget.onToggleSelect)
          : widget.onPick,
      onLongPress: !widget.selecting && comp != null
          ? widget.onStartSelect
          : null,
      child: Container(
        color: widget.selected ? danger.withValues(alpha: 0.08) : null,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            CategoryBadge(category: widget.slot.category),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.slot.required
                        ? widget.slot.label
                        : '${widget.slot.label}（可选）',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    comp == null
                        ? '未选择'
                        : comp.brand.isEmpty
                            ? comp.model
                            : '${comp.brand} ${comp.model}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (comp != null && widget.selecting)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Icon(
                  widget.selected
                      ? Icons.check_circle
                      : Icons.radio_button_unchecked,
                  color: widget.selected ? danger : scheme.onSurfaceVariant,
                  size: 22,
                ),
              )
            else if (comp != null) ...[
              SizedBox(
                width: 82,
                child: TextField(
                  controller: _price,
                  textAlign: TextAlign.right,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: comp.isRefPrice
                        ? scheme.onSurfaceVariant
                        : scheme.primary,
                  ),
                  onChanged: _onPriceChanged,
                  decoration: InputDecoration(
                    prefixText: '¥',
                    prefixStyle: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: comp.isRefPrice
                          ? scheme.onSurfaceVariant
                          : scheme.primary,
                    ),
                    hintText: comp.isRefPrice ? '参考价' : '价格',
                    hintStyle: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
                    ),
                    isDense: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: scheme.primary, width: 1.2),
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 6),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              CopyModelButton(model: comp.model, brand: comp.brand),
            ],
          ],
        ),
      ),
    );
  }
}

/// 硬盘槽位（支持多块）：头部带「添加硬盘」，每块硬盘支持无框改价与长按选择删除
class _StorageSlot extends StatelessWidget {
  const _StorageSlot({
    super.key,
    required this.storages,
    required this.selecting,
    required this.selectedKeys,
    required this.onPick,
    required this.onStartSelect,
    required this.onToggleSelect,
    required this.onPriceChanged,
  });

  final List<PlanComponent> storages;
  final bool selecting;
  final Set<String> selectedKeys;
  final VoidCallback onPick;
  final ValueChanged<int> onStartSelect;
  final ValueChanged<int> onToggleSelect;
  final void Function(int index, double price) onPriceChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            children: [
              const CategoryBadge(category: '硬盘'),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '硬盘',
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              if (!selecting)
                TextButton.icon(
                  onPressed: onPick,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('添加硬盘'),
                ),
            ],
          ),
        ),
        if (storages.isEmpty)
          InkWell(
            onTap: selecting ? null : onPick,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(52, 0, 12, 12),
              child: Row(
                children: [
                  Text(
                    '未选择',
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        for (var i = 0; i < storages.length; i++)
          _StorageDriveRow(
            key: ValueKey('${storages[i].model}-$i'),
            comp: storages[i],
            selecting: selecting,
            selected: selectedKeys.contains('storage:$i'),
            onStartSelect: () => onStartSelect(i),
            onToggleSelect: () => onToggleSelect(i),
            onPriceChanged: (p) => onPriceChanged(i, p),
          ),
      ],
    );
  }
}

/// 硬盘槽位里的单块硬盘：型号 + 无框内联改价，长按进入删除选择
class _StorageDriveRow extends StatefulWidget {
  const _StorageDriveRow({
    super.key,
    required this.comp,
    required this.selecting,
    required this.selected,
    required this.onStartSelect,
    required this.onToggleSelect,
    required this.onPriceChanged,
  });

  final PlanComponent comp;
  final bool selecting;
  final bool selected;
  final VoidCallback onStartSelect;
  final VoidCallback onToggleSelect;
  final ValueChanged<double> onPriceChanged;

  @override
  State<_StorageDriveRow> createState() => _StorageDriveRowState();
}

class _StorageDriveRowState extends State<_StorageDriveRow> {
  late final TextEditingController _price = TextEditingController(
    text: widget.comp.price <= 0 ? '' : _fmt(widget.comp.price),
  );

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  void _onPriceChanged(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return;
    final n = double.tryParse(t);
    if (n == null || n <= 0) return;
    if (n > kMaxPrice) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('价格不能超过 8388608，请重新输入')),
      );
      return;
    }
    widget.onPriceChanged(n);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final comp = widget.comp;
    final danger = context.appColors.danger;
    return InkWell(
      onTap: widget.selecting ? widget.onToggleSelect : null,
      onLongPress: widget.selecting ? null : widget.onStartSelect,
      child: Container(
        color: widget.selected ? danger.withValues(alpha: 0.08) : null,
        padding: const EdgeInsets.fromLTRB(52, 4, 12, 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                comp.brand.isEmpty ? comp.model : '${comp.brand} ${comp.model}',
                style: theme.textTheme.bodySmall,
              ),
            ),
            if (widget.selecting)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Icon(
                  widget.selected
                      ? Icons.check_circle
                      : Icons.radio_button_unchecked,
                  color: widget.selected ? danger : scheme.onSurfaceVariant,
                  size: 22,
                ),
              )
            else ...[
              SizedBox(
                width: 82,
                child: TextField(
                  controller: _price,
                  textAlign: TextAlign.right,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: comp.isRefPrice
                        ? scheme.onSurfaceVariant
                        : scheme.primary,
                  ),
                  onChanged: _onPriceChanged,
                  decoration: InputDecoration(
                    prefixText: '¥',
                    prefixStyle: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: comp.isRefPrice
                          ? scheme.onSurfaceVariant
                          : scheme.primary,
                    ),
                    hintText: comp.isRefPrice ? '参考价' : '价格',
                    hintStyle: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
                    ),
                    isDense: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: scheme.primary, width: 1.2),
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 6),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              CopyModelButton(model: comp.model, brand: comp.brand),
            ],
          ],
        ),
      ),
    );
  }
}

/// 输入方案名称的对话框，返回名称（非空）；与已有方案重名时不关闭并提示
class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    this.initial = '',
    this.forbidden = const {},
  });

  final String title;
  final String initial;

  /// 不允许重名的名称集合（已归一化：trim + 小写）；重命名时不含自身
  final Set<String> forbidden;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _c = TextEditingController(
    text: widget.initial,
  );
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    final t = _c.text.trim();
    if (t.isEmpty) return;
    if (widget.forbidden.contains(t.toLowerCase())) {
      setState(() => _error = '已存在同名方案，请换一个');
      return;
    }
    Navigator.pop(context, t);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      backgroundColor: theme.colorScheme.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kCardRadius),
      ),
      title: Text(widget.title),
      content: GlassField(
        child: TextField(
          controller: _c,
          autofocus: true,
          decoration: InputDecoration(
            labelText: '名称',
            errorText: _error,
            prefixIcon: const Icon(Icons.edit_outlined, size: 20),
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 16,
            ),
          ),
          onSubmitted: (_) => _submit(),
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          style: TextButton.styleFrom(
            foregroundColor: theme.colorScheme.onSurfaceVariant,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(kCardRadius),
            ),
          ),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          style: capsuleButtonStyle(theme, fullWidth: false),
          child: const Text('确定'),
        ),
      ],
    );
  }
}
