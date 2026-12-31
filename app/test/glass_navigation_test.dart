import 'package:diy_helper/pages/home_shell.dart';
import 'package:diy_helper/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_bottom_navbar_plus/liquid_glass_bottom_navbar_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

Finder _pillIn(Finder bar) => find.descendant(
  of: bar,
  matching: find.byWidgetPredicate(
    (w) => w is Positioned && w.width != null && w.height != null,
  ),
);

void main() {
  testWidgets('底部导航按住其他栏目时胶囊先移动放大，松开后才切页', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.pumpWidget(
      MaterialApp(theme: buildLightTheme(), home: const HomeShell()),
    );
    await t.pumpAndSettle();
    final nav = find.byWidgetPredicate(
      (w) => w is LiquidGlassBottomBar && w.items.first.label == '清单',
    );
    final pill = _pillIn(nav);
    final size = t.getSize(pill);
    final target = find.descendant(of: nav, matching: find.text('分析'));
    final gesture = await t.startGesture(t.getCenter(target));
    await t.pump(const Duration(milliseconds: 150));
    await t.pumpAndSettle();

    expect(t.widget<LiquidGlassBottomBar>(nav).selectedIndex, 0);
    expect(t.getCenter(pill).dx, closeTo(t.getCenter(target).dx, 0.5));
    expect(t.getSize(pill).width, closeTo(size.width * 1.40, 0.1));
    expect(t.getSize(pill).height, closeTo(size.height * 1.18, 0.1));
    final feedback = find.ancestor(
      of: nav,
      matching: find.byType(GlassPressFeedback),
    );
    expect(t.widget<GlassPressFeedback>(feedback).scale, 0.97);

    await gesture.up();
    await t.pumpAndSettle();
    expect(t.widget<LiquidGlassBottomBar>(nav).selectedIndex, 1);
    expect(t.getSize(pill).width, closeTo(size.width, 0.1));
    expect(t.getSize(pill).height, closeTo(size.height, 0.1));
  });

  testWidgets('分段条识别拖动后跟随手指，松手只选一次并回弹到对应中心', (t) async {
    final picks = <int>[];
    var selected = 1;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: StatefulBuilder(
                builder: (_, update) => GlassSegmentedBar(
                  labels: const ['整机', '分解', '装配', '配色'],
                  padding: EdgeInsets.zero,
                  selectedIndex: selected,
                  onSelected: (i) {
                    picks.add(i);
                    update(() => selected = i);
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final bar = find.byType(GlassSegmentedBar);
    final pill = _pillIn(bar);
    final track = t.renderObject<RenderBox>(find.byType(LiquidGlassBottomBar));
    final left = t.getTopLeft(bar).dx;
    final start = t.getCenter(pill);
    final gesture = await t.startGesture(start);
    await gesture.moveBy(const Offset(28, 0));
    await t.pump();
    for (final x in [158, 180, 222, 204, 177]) {
      await gesture.moveTo(Offset(left + x, start.dy));
      await t.pump(const Duration(milliseconds: 16));
      // 整条按压时一起缩放，比较胶囊在条内的实际位置。
      expect(track.globalToLocal(t.getCenter(pill)).dx, closeTo(x, 0.1));
      expect(picks, isEmpty);
    }
    await gesture.up();
    await t.pumpAndSettle();
    expect(picks, [2]);
    expect(t.getCenter(pill).dx, closeTo(left + 200, 0.1));
  });
}
