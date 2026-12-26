import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/plan_tab_request.dart';
import 'build_plan_page.dart';
import 'hardware_list_page.dart';

/// 「清单 / 整机方案」合并页：顶部用胶囊分段控件切换两个视图
/// 原底部导航的「清单」和「整机方案」两个入口合并到这里
class ListPlanPage extends StatefulWidget {
  const ListPlanPage({super.key, this.isActive = true});

  /// 当前是否为底部导航选中的标签页；切回来时用于刷新对应分段的数据
  final bool isActive;

  @override
  State<ListPlanPage> createState() => _ListPlanPageState();
}

class _ListPlanPageState extends State<ListPlanPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tab;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 2, vsync: this);
    _tab.addListener(_onTabChanged);
    PlanTabRequest.listenable.addListener(_onPlanTabRequest);
  }

  @override
  void dispose() {
    PlanTabRequest.listenable.removeListener(_onPlanTabRequest);
    _tab.dispose();
    super.dispose();
  }

  void _onTabChanged() {
    if (!mounted || _tab.index == _index) return;
    setState(() => _index = _tab.index);
  }

  /// 从「我的」导入图片或从「云方案」复制方案成功后，切到「整机方案」分段
  void _onPlanTabRequest() {
    if (!mounted) return;
    _tab.animateTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final topClearance =
        MediaQuery.paddingOf(context).top + kGlassSegmentedHeight;
    return Scaffold(
      // 不在容器壳层随键盘重排两个 Tab，交由当前活跃子页单独避让键盘
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 将 MediaQuery 顶部占位覆盖隔离在子视图内，避免键盘动画期间无谓重建顶部液态玻璃分段条
          _TopClearanceScope(
            topClearance: topClearance,
            child: TabBarView(
              controller: _tab,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                HeroMode(
                  enabled: _index == 0,
                  child: BuildPlanPage(isActive: widget.isActive && _index == 0),
                ),
                HeroMode(
                  enabled: _index == 1,
                  child: HardwareListPage(
                    onOpenPlan: () => _tab.animateTo(0),
                    isActive: widget.isActive && _index == 1,
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: GlassTopChrome(
              child: GlassSegmentedBar(
                labels: const ['整机方案', '硬件清单'],
                selectedIndex: _index,
                onSelected: (i) => _tab.animateTo(i),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TopClearanceScope extends StatelessWidget {
  const _TopClearanceScope({
    required this.topClearance,
    required this.child,
  });

  final double topClearance;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return MediaQuery(
      data: mq.copyWith(
        padding: mq.padding.copyWith(top: topClearance),
      ),
      child: child,
    );
  }
}
