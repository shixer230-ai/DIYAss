import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:diy_helper/main.dart';
import 'package:diy_helper/theme/app_theme.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('整机方案列表到详情、选件、雷达图与 AI 装机衔接动画无报错', (tester) async {
    await tester.pumpWidget(const DiyAssApp());
    await tester.pumpAndSettle();

    // 1. 首页 AI 装机主入口 → AI 装机页（Hero 衔接）并返回
    await tester.tap(find.text('AI 装机'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    await tester.pumpAndSettle();
    expect(find.text('说说你的预算和用途'), findsOneWidget);

    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pumpAndSettle();
    expect(find.text('我的方案'), findsOneWidget);

    // 2. 方案列表 → 方案详情（同页共享元素滑入与景深切换）
    await tester.tap(find.text('高端 Intel 游戏主机'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pumpAndSettle();
    expect(find.text('整机总价'), findsOneWidget);

    // 3. 方案详情槽位 → 配件选择页（品类图标 Hero）并返回
    await tester.tap(find.text('CPU'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    await tester.pumpAndSettle();
    expect(find.text('选择CPU'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();

    // 4. 方案详情 → 六维雷达图（方案名 + 总价 Hero）并返回
    await tester.tap(find.text('雷达图'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    await tester.pumpAndSettle();
    expect(find.text('性能六维'), findsOneWidget);

    await tester.tap(find.text('场景六维'));
    await tester.pumpAndSettle();

    await tester.pageBack();
    await tester.pumpAndSettle();

    // 5. 返回方案列表
    await tester.tap(find.byTooltip('返回方案列表'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    await tester.pumpAndSettle();
    expect(find.text('我的方案'), findsOneWidget);
  });

  testWidgets('分析页分段切换与雷达图、硬件库详情、我的二级页衔接动画无 Hero 冲突', (tester) async {
    await tester.pumpWidget(const DiyAssApp());
    await tester.pumpAndSettle();

    // 1. 分析页三段方向切换 + 进入六维雷达图并返回
    await tester.tap(find.text('分析'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('六维雷达图'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();

    await tester.tap(find.text('高端 Intel 游戏主机'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    await tester.pumpAndSettle();
    expect(find.text('性能六维'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();

    // 2. 硬件库 → 型号详情（型号 GPU 缩放 Hero + 容器展开），逐帧抽样确认无字体突跳与报错
    await tester.tap(find.text('硬件库'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('CPU'));
    await tester.pumpAndSettle();

    final firstTile = find.byType(ListTile).first;
    await tester.tap(firstTile);
    for (final ms in [16, 48, 96, 160, 240, 320]) {
      await tester.pump(Duration(milliseconds: ms));
    }
    await tester.pumpAndSettle();
    expect(find.text('参数规格'), findsOneWidget);

    await tester.pageBack();
    for (final ms in [16, 60, 120, 200, 280]) {
      await tester.pump(Duration(milliseconds: ms));
    }
    await tester.pumpAndSettle();

    // 3. 我的 → 免责声明 / 版本更新日志 Hero 衔接并返回
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();

    final profileScroll = find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byType(Scrollable),
    );
    await tester.drag(profileScroll.last, const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.drag(profileScroll.last, const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.tap(find.text('免责声明'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    await tester.pumpAndSettle();
    expect(find.text('一、分析与 AI 装机结果'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('版本更新日志'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    await tester.pumpAndSettle();
    expect(find.text('版本更新日志'), findsWidgets);

    await tester.pageBack();
    await tester.pumpAndSettle();
  });

  test('几何曲线对称单调且容器锚点终点精确归零', () {
    expect(glassGeometry(0.0), 0.0);
    expect(glassGeometry(1.0), 1.0);
    var prev = -1.0;
    for (var i = 0; i <= 1000; i++) {
      final p = i / 1000.0;
      final g = glassGeometry(p);
      expect(g, greaterThanOrEqualTo(prev - 1e-12));
      expect(g + glassGeometry(1.0 - p), closeTo(1.0, 1e-9));
      prev = g;
    }

    // 点屏幕底部卡片时：起点处目标页顶部锚点落在卡片顶部（消除窗帘感），终点位移归零
    const fullRect = Rect.fromLTWH(0, 0, 412, 890);
    const bottomCard = Rect.fromLTWH(16, 720, 380, 96);
    const topInset = 44.0;
    final start = ContainerBloom.computeFrame(
      originRect: bottomCard,
      fullRect: fullRect,
      originRadius: 24,
      q: 0.0,
      topInset: topInset,
    );
    final end = ContainerBloom.computeFrame(
      originRect: bottomCard,
      fullRect: fullRect,
      originRadius: 24,
      q: 1.0,
      topInset: topInset,
    );
    const targetAnchor = Offset(16, topInset + 12);
    final mappedStartTop = start.translation + targetAnchor * start.scale;
    expect(mappedStartTop.dy, closeTo(bottomCard.top + 12, 1e-6));
    expect(end.translation.dx, closeTo(0.0, 1e-6));
    expect(end.translation.dy, closeTo(0.0, 1e-6));
    expect(end.scale, closeTo(1.0, 1e-6));
    expect(end.radius, closeTo(0.0, 1e-6));
  });

  testWidgets('SharedAxisSwitcher 切换与连点全程严格单分支互斥，零双页内容重叠', (tester) async {
    var idx = 0;
    var prevIdx = 0;
    late StateSetter setHostState;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return Scaffold(
              body: SharedAxisSwitcher(
                index: idx,
                previousIndex: prevIdx,
                child: Center(
                  key: ValueKey('tab-$idx'),
                  child: Text('PANEL_$idx'),
                ),
              ),
            );
          },
        ),
      ),
    );
    expect(find.text('PANEL_0'), findsOneWidget);

    // 切到 1，逐帧抽样确认同一时刻绝不同时存在两份面板文字
    setHostState(() {
      prevIdx = idx;
      idx = 1;
    });
    for (var step = 0; step < 20; step++) {
      await tester.pump(const Duration(milliseconds: 14));
      final visible = [
        if (find.text('PANEL_0').evaluate().isNotEmpty) '0',
        if (find.text('PANEL_1').evaluate().isNotEmpty) '1',
        if (find.text('PANEL_2').evaluate().isNotEmpty) '2',
      ];
      expect(visible.length, 1, reason: 'step=$step 同时出现多个面板：$visible');
    }
    expect(find.text('PANEL_1'), findsOneWidget);

    // 快速连点 1 -> 2 -> 0，同样始终只挂载单份面板
    setHostState(() {
      prevIdx = idx;
      idx = 2;
    });
    await tester.pump(const Duration(milliseconds: 30));
    setHostState(() {
      prevIdx = idx;
      idx = 0;
    });
    for (var step = 0; step < 20; step++) {
      await tester.pump(const Duration(milliseconds: 14));
      final count = find.textContaining('PANEL_').evaluate().length;
      expect(count, 1, reason: '连点 step=$step 出现重叠面板');
    }
    await tester.pumpAndSettle();
    expect(find.text('PANEL_0'), findsOneWidget);
  });

  testWidgets('SharedAxisSwitcher 切回子面板全程仅挂载一次 State，柱状条入场不二次闪烁', (tester) async {
    var idx = 1;
    var prevIdx = 1;
    var mode0InitCount = 0;
    var mode0DisposeCount = 0;
    late StateSetter setHostState;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            return Scaffold(
              body: SharedAxisSwitcher(
                index: idx,
                previousIndex: prevIdx,
                child: idx == 0
                    ? _MountSpyPage(
                        key: const ValueKey('mode-0'),
                        onInit: () => mode0InitCount++,
                        onDispose: () => mode0DisposeCount++,
                      )
                    : const Center(
                        key: ValueKey('mode-1'),
                        child: Text('AI_MODE'),
                      ),
              ),
            );
          },
        ),
      ),
    );
    expect(mode0InitCount, 0);

    // 模拟从「AI 分析」切到「性价比排行」并走到稳态完成
    setHostState(() {
      prevIdx = idx;
      idx = 0;
    });
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();

    expect(mode0InitCount, 1, reason: '动画结束不应卸载重建子面板导致柱状条闪两次');
    expect(mode0DisposeCount, 0);
  });

  testWidgets('路由转场与返回期间：旧页不套 FadeTransition 且入场页自带不透明同源底板', (tester) async {
    await tester.pumpWidget(const DiyAssApp());
    await tester.pumpAndSettle();

    // 1) Container Transform：点击首页 AI 装机卡片，检查动画中段
    await tester.tap(find.text('AI 装机'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    // 入场路由与根背景各自持有 AppBackdropWall（至少 2 份不透明底板，彻底遮蔽旧页）
    expect(find.byType(AppBackdropWall), findsAtLeastNWidgets(2));
    // 返回动画中段同样保持入场页不透明底板
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byType(AppBackdropWall), findsAtLeastNWidgets(2));
    await tester.pumpAndSettle();

    // 2) Depth Slide：我的 → 免责声明，检查侧滑动画中段同样具备不透明同源底板
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    final profileScroll = find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byType(Scrollable),
    );
    await tester.drag(profileScroll.last, const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.drag(profileScroll.last, const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.tap(find.text('免责声明'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(AppBackdropWall), findsAtLeastNWidgets(2));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
  });

  testWidgets('快速侧滑返回与进退场全程不卸载重建页面 State，且松手提交不闪回 1.0', (tester) async {
    for (final useBloom in [true, false]) {
      var initCount = 0;
      var disposeCount = 0;
      GlassPageRoute<void>? pushedRoute;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(transparentBackground: true),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    pushedRoute = GlassPageRoute<void>(
                      originRect:
                          useBloom ? const Rect.fromLTWH(20, 420, 320, 96) : null,
                      builder: (_) => _MountSpyPage(
                        onInit: () => initCount++,
                        onDispose: () => disposeCount++,
                      ),
                    );
                    Navigator.push(ctx, pushedRoute!);
                  },
                  child: const Text('OPEN_TEST_ROUTE'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OPEN_TEST_ROUTE'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      await tester.pumpAndSettle();
      // Push 到达稳态 p=1.0 时绝不能卸载重建子页 State
      expect(initCount, 1, reason: 'useBloom=$useBloom push 完成不应重建 State');
      expect(disposeCount, 0);

      // 模拟快速预测性侧滑返回：1.0 -> 0.70 -> 松手 commit
      final route = pushedRoute!;
      route.handleStartBackGesture(progress: 0.92);
      await tester.pump();
      expect(initCount, 1, reason: 'useBloom=$useBloom 侧滑首帧不应重建 State');
      expect(disposeCount, 0);

      route.handleUpdateBackGestureProgress(progress: 0.70);
      await tester.pump();
      expect(route.animation!.value, closeTo(0.70, 1e-6));

      route.handleCommitBackGesture();
      await tester.pump();
      // 关键断言：提交后绝不闪回 1.0（修复 Flutter 默认 reverse(from: upperBound) 闪屏）
      var prev = route.animation!.value;
      expect(prev, lessThanOrEqualTo(0.70 + 1e-6));
      for (var i = 0; i < 16; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        final cur = route.animation!.value;
        expect(
          cur,
          lessThanOrEqualTo(prev + 1e-6),
          reason: 'useBloom=$useBloom 侧滑提交后出现回弹闪屏：$prev -> $cur',
        );
        prev = cur;
      }
      await tester.pumpAndSettle();
      expect(initCount, 1);
      expect(disposeCount, 1);
    }
  });

  testWidgets('转场期间通过 GlassTransitionScope 暂关渐进模糊且 ContainerBloom 零分数 Opacity',
      (tester) async {
    GlassPageRoute<void>? pushedRoute;
    bool? observedTransitioning;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(transparentBackground: true),
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () {
                  pushedRoute = GlassPageRoute<void>(
                    originRect: const Rect.fromLTWH(20, 420, 320, 96),
                    builder: (_) => _MountSpyPage(
                      onInit: _noop,
                      onDispose: _noop,
                      onBuildTransitionState: (v) => observedTransitioning = v,
                    ),
                  );
                  Navigator.push(ctx, pushedRoute!);
                },
                child: const Text('OPEN_PERF_ROUTE'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OPEN_PERF_ROUTE'));
    await tester.pump();
    // 抽样进场动画中段：GlassTransitionScope 处于运动态（暂关实时模糊），且零分数 Opacity
    for (var step = 0; step < 8; step++) {
      await tester.pump(const Duration(milliseconds: 30));
      final p = pushedRoute!.animation!.value;
      if (p < 0.999) {
        expect(
          observedTransitioning,
          isTrue,
          reason: '进场动画 p=$p 应标记转场运动态以暂关渐进模糊',
        );
        for (final op in tester.widgetList<Opacity>(find.byType(Opacity))) {
          expect(
            op.opacity == 0.0 || op.opacity == 1.0,
            isTrue,
            reason: '进场动画 p=$p 出现分数 Opacity(${op.opacity}) 会触发整页 saveLayer',
          );
        }
      }
    }

    await tester.pumpAndSettle();
    // 稳态后自动恢复实时渐进模糊，且全透明标题栏挂载了 ProgressiveEdgeBlur
    expect(observedTransitioning, isFalse);
    expect(find.byType(ProgressiveEdgeBlur), findsOneWidget);

    // 返回动画中段同样切入运动态且零分数 Opacity
    final route = pushedRoute!;
    route.handleStartBackGesture(progress: 0.90);
    await tester.pump();
    expect(observedTransitioning, isTrue);
    route.handleUpdateBackGestureProgress(progress: 0.50);
    await tester.pump();
    for (final op in tester.widgetList<Opacity>(find.byType(Opacity))) {
      expect(op.opacity == 0.0 || op.opacity == 1.0, isTrue);
    }
    route.handleCommitBackGesture();
    await tester.pumpAndSettle();
  });
}

void _noop() {}

class _MountSpyPage extends StatefulWidget {
  const _MountSpyPage({
    super.key,
    required this.onInit,
    required this.onDispose,
    this.onBuildTransitionState,
  });

  final VoidCallback onInit;
  final VoidCallback onDispose;
  final ValueChanged<bool>? onBuildTransitionState;

  @override
  State<_MountSpyPage> createState() => _MountSpyPageState();
}

class _MountSpyPageState extends State<_MountSpyPage> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = GlassTransitionScope.isTransitioningOf(context);
    widget.onBuildTransitionState?.call(active);
    return const Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassAppBar(title: Text('SPY_PAGE')),
      body: Center(child: Text('SPY_BODY')),
    );
  }
}
