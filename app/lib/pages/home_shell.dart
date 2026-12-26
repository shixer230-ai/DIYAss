import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:liquid_glass_bottom_navbar_plus/liquid_glass_bottom_navbar_plus.dart';

import '../cloud/auth_service.dart';
import '../theme/app_theme.dart';
import '../utils/plan_tab_request.dart';
import 'analysis_page.dart';
import 'catalog_page.dart';
import 'list_plan_page.dart';
import 'profile_page.dart';

/// 底部导航壳：清单 / 硬件库 / 分析 / 我的
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _index = 0;
  // 仅挂载已访问过的 Tab，冷启动首帧跳过其余三个重型页的加载与云请求，切入后保活状态
  final Set<int> _visited = {0};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(AuthService.instance.refreshDonatorIfNeeded());
    }
  }

  /// 必须即时切换，淡入过渡会让底部玻璃导航背后的内容短暂露白
  void _switchTo(int i) {
    if (i == _index) return;
    setState(() {
      _index = i;
      _visited.add(i);
    });
    if (i == 3) {
      unawaited(AuthService.instance.refreshDonatorIfNeeded());
    }
  }

  /// 「我的」页导入图片成功后跳过来：切到清单 tab，再通知清单页切到整机方案分段
  void _openPlanTab() {
    setState(() {
      _index = 0;
      _visited.add(0);
    });
    PlanTabRequest.request();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final navLabel = theme.textTheme.labelSmall ?? const TextStyle();
    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    final pages = [
      TickerMode(
        key: const ValueKey('tab-list-plan'),
        enabled: _index == 0,
        child: HeroMode(
          enabled: _index == 0,
          child: ListPlanPage(isActive: _index == 0),
        ),
      ),
      TickerMode(
        key: const ValueKey('tab-analysis'),
        enabled: _index == 1,
        child: _visited.contains(1)
            ? HeroMode(
                enabled: _index == 1,
                child: AnalysisPage(isActive: _index == 1),
              )
            : const SizedBox.shrink(),
      ),
      TickerMode(
        key: const ValueKey('tab-catalog'),
        enabled: _index == 2,
        child: _visited.contains(2)
            ? HeroMode(
                enabled: _index == 2,
                child: CatalogPage(onOpenPlanTab: _openPlanTab),
              )
            : const SizedBox.shrink(),
      ),
      TickerMode(
        key: const ValueKey('tab-profile'),
        enabled: _index == 3,
        child: _visited.contains(3)
            ? HeroMode(
                enabled: _index == 3,
                child: ProfilePage(onOpenPlanTab: _openPlanTab),
              )
            : const SizedBox.shrink(),
      ),
    ];
    return Scaffold(
      extendBody: true,
      // 键盘弹出时不抬升底部液态玻璃导航，避免逐帧重绘折射着色器造成卡顿，子页自行避让键盘
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: IndexedStack(index: _index, children: pages),
          ),
          // 主页面尾部零接缝渐进模糊：与顶部同等强度，让滚动卡片在进入底部悬浮导航栏前平滑柔焦
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: bottomNavClearance(context) + 32,
            child: const IgnorePointer(
              child: ProgressiveEdgeBlur(
                direction: ProgressiveBlurDirection.bottom,
                maxRadius: 22.0,
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: RepaintBoundary(
        child: GlassPressFeedback(
          clipInsets: EdgeInsets.fromLTRB(12, 8, 12, 12 + safeBottom),
          child: LiquidGlassBottomBar(
            items: _kNavItems,
            selectedIndex: _index,
            onDestinationSelected: _switchTo,
            height: 68,
            margin: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            theme: LiquidGlassBarTheme(
              iconColor: scheme.onSurfaceVariant,
              selectedIconColor: scheme.primary,
              labelStyle: navLabel.copyWith(fontWeight: FontWeight.w500),
              selectedLabelStyle: navLabel.copyWith(fontWeight: FontWeight.w600),
              pillColor: scheme.primary.withValues(alpha: 0.14),
              showLabels: true,
            ),
          ),
        ),
      ),
    );
  }
}

/// 底部导航项：图标 + 文案（Lucide 线性图标）
const _kNavItems = <LiquidGlassBarItem>[
  LiquidGlassBarItem(icon: Icon(LucideIcons.clipboard_list), label: '清单'),
  LiquidGlassBarItem(icon: Icon(LucideIcons.chart_bar), label: '分析'),
  LiquidGlassBarItem(icon: Icon(LucideIcons.library), label: '硬件库'),
  LiquidGlassBarItem(icon: Icon(LucideIcons.user), label: '我的'),
];
