import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:liquid_glass_bottom_navbar_plus/liquid_glass_bottom_navbar_plus.dart';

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

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  /// 必须即时切换，淡入过渡会让底部玻璃导航背后的内容短暂露白
  void _switchTo(int i) {
    if (i == _index) return;
    setState(() => _index = i);
  }

  /// 「我的」页导入图片成功后跳过来：切到清单 tab，再通知清单页切到整机方案分段
  void _openPlanTab() {
    setState(() => _index = 0);
    PlanTabRequest.request();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final navLabel = theme.textTheme.labelSmall ?? const TextStyle();
    final safeBottom = MediaQuery.of(context).viewPadding.bottom;
    final pages = [
      ListPlanPage(isActive: _index == 0),
      AnalysisPage(isActive: _index == 1),
      CatalogPage(onOpenPlanTab: _openPlanTab),
      ProfilePage(onOpenPlanTab: _openPlanTab),
    ];
    return Scaffold(
      extendBody: true,
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: GlassPressFeedback(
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
