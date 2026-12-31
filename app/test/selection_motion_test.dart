import 'package:diy_helper/assembly/drag_track.dart';
import 'package:diy_helper/assembly/sliding_selection.dart'
    show SlidingSelection;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('3D 配色选项', () {
    final bar = find.byType(SlidingSelection);
    late List<int> picks;
    late int selected;
    Future<void> open(
      WidgetTester t, {
      int start = 1,
      int count = 4,
      bool rtl = false,
      bool reduced = false,
      bool accept = true,
    }) async {
      picks = [];
      selected = start;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: MediaQuery(
                data: MediaQueryData(disableAnimations: reduced),
                child: Directionality(
                  textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
                  child: SizedBox(
                    width: 320,
                    height: 48,
                    child: StatefulBuilder(
                      builder: (context, update) {
                        void select(int i) {
                          picks.add(i);
                          if (accept) update(() => selected = i);
                        }

                        return SlidingSelection(
                          count: count,
                          selectedIndex: selected,
                          onSelected: select,
                          indicator: const SizedBox.expand(
                            key: ValueKey('moving-option'),
                          ),
                          builder: (_, _, _) => Row(
                            children: [
                              for (int i = 0; i < count; i++)
                                Expanded(
                                  child: TextButton(
                                    onPressed: () => select(i),
                                    child: Text('第$i项'),
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    Offset point(WidgetTester t, double dx) =>
        t.getTopLeft(bar) + Offset(dx, 24);
    double center(WidgetTester t) {
      final marker = t.widget<SlidingSelection>(bar).indicator;
      return t.getCenter(find.byWidget(marker)).dx - t.getTopLeft(bar).dx;
    }

    testWidgets('拖动逐帧跟随，保留抓取偏移，松手只选一次', (t) async {
      await open(t);
      final gesture = await t.startGesture(point(t, 109));
      for (final x in [4, 9, 20, 48, 79, 32, -12, 58, 80]) {
        await gesture.moveTo(point(t, 109.0 + x));
        await t.pump(const Duration(milliseconds: 8));
        expect(center(t), closeTo(120.0 + x, .02));
        expect(picks, isEmpty);
      }
      await gesture.up();
      await t.pumpAndSettle();
      expect(center(t), 200);
      expect(picks, [2]);
    });

    testWidgets('取消拖拽返回原位，越界后可立即反向', (t) async {
      await open(t);
      final gesture = await t.startGesture(point(t, 120));
      await gesture.moveTo(point(t, 400));
      await t.pump();
      expect(center(t), 280);
      await gesture.moveTo(point(t, -60));
      await t.pump();
      expect(center(t), 40);
      await gesture.moveTo(point(t, 201));
      await t.pump();
      expect(center(t), closeTo(201, .1));
      await gesture.cancel();
      await t.pumpAndSettle();
      expect(picks, isEmpty);
      expect(center(t), 120);
    });

    testWidgets('跨过多段点击，落点快速收敛且不越过目标', (t) async {
      await open(t, start: 0);
      await t.tapAt(point(t, 261));
      var last = center(t);
      for (int frame = 0; frame < 31; frame++) {
        await t.pump(const Duration(milliseconds: 8));
        final x = center(t);
        expect(x, inInclusiveRange(last, 280.01));
        last = x;
      }
      expect(last, closeTo(280, 1));
      await t.pumpAndSettle();
      expect(picks, [3]);
      expect(center(t), 280);
    });

    testWidgets('只收到一次移动事件也能选择，系统减少动态效果时直接落位', (t) async {
      await open(t, reduced: true, count: 2, start: 0);
      final g = await t.startGesture(point(t, 80));
      await g.moveTo(point(t, 180));
      await g.up();
      await t.pump();
      expect(picks, [1]);
      expect(center(t), 240);
      await t.tapAt(point(t, 40));
      await t.pump();
      expect(center(t), 80);
    });

    testWidgets('由右至左布局的位置和松手目标一致', (t) async {
      await open(t, rtl: true);
      expect(center(t), 200);
      final g = await t.startGesture(point(t, 200));
      await g.moveTo(point(t, 110));
      await t.pump();
      expect(center(t), closeTo(110, .1));
      await g.up();
      await t.pumpAndSettle();
      expect(picks, [2]);
      expect(center(t), 120);
    });

    testWidgets('页面拒绝切换时恢复实际选中项', (t) async {
      await open(t, accept: false);
      await t.dragFrom(point(t, 120), const Offset(84, 0));
      await t.pumpAndSettle();
      expect(picks, [2]);
      expect(center(t), 120);
    });
    testWidgets('第二根手指轻触不会中断正在进行的选择', (t) async {
      await open(t);
      final g = await t.startGesture(point(t, 120), pointer: 1);
      await g.moveTo(point(t, 190));
      await t.pump();
      await t.tapAt(point(t, 40), pointer: 2);
      await t.pump();
      expect(picks, isEmpty);
      await g.moveTo(point(t, 260));
      await g.up();
      await t.pumpAndSettle();
      expect(picks, [3]);
    });
  });

  group('连续数值条', () {
    final finder = find.byType(SelectionSlider);
    late double current;
    late int commits;
    Future<void> open(
      WidgetTester t, {
      bool rtl = false,
      bool reduced = false,
      double start = .5,
    }) async {
      current = start;
      commits = 0;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: MediaQuery(
                data: MediaQueryData(disableAnimations: reduced),
                child: Directionality(
                  textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
                  child: SizedBox(
                    width: 320,
                    child: StatefulBuilder(
                      builder: (_, update) => SelectionSlider(
                        value: current,
                        onChanged: (v) => update(() => current = v),
                        onEnd: () => commits++,
                        format: (v) => '分解距离 ${(v * 100).round()}%',
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    double marker(WidgetTester t) =>
        t.widget<Slider>(find.byType(Slider)).value;
    Offset point(WidgetTester t, double x) =>
        t.getCenter(finder) + Offset(x, 0);

    for (final grab in [-15.0, 0.0, 12.0]) {
      testWidgets('从偏移 $grab 抓取，微调和折返连续，两端可达', (t) async {
        await open(t);
        final g = await t.startGesture(point(t, grab));
        for (final dx in [
          4,
          6,
          10,
          20,
          0,
          -6,
          -36,
          -138,
          -140,
          -160,
          -102,
          0,
          52,
          115,
          139,
          140,
          164,
          0,
        ]) {
          await g.moveTo(point(t, grab + dx));
          await t.pump(const Duration(milliseconds: 8));
          final expected = (.5 + dx / 280).clamp(0.0, 1.0);
          expect(current, closeTo(expected, 1e-6), reason: '位移 $dx');
          expect(marker(t), closeTo(expected, 1e-6), reason: '位移 $dx');
          expect(commits, 0);
        }
        await g.up();
        await t.pumpAndSettle();
        expect(commits, 1);
      });
    }

    testWidgets('点击时平滑到达，松手后可在动画中途继续拖动', (t) async {
      await open(t, start: .1);
      await t.tapAt(point(t, 112));
      await t.pump();
      expect(current, closeTo(.9, .001));
      await t.pump(const Duration(milliseconds: 48));
      final from = marker(t);
      expect(from, inExclusiveRange(.1, .9));
      final g = await t.startGesture(point(t, (from - .5) * 280));
      await g.moveBy(const Offset(-14, 0));
      await t.pump();
      expect(current, closeTo(from - .05, .001));
      await g.up();
      await t.pumpAndSettle();
      expect(commits, 2);
    });

    testWidgets('快速点选又返回原值，不能继续滑向已放弃的目标', (t) async {
      await open(t);
      await t.tapAt(point(t, 112));
      await t.pump();
      await t.tapAt(point(t, 0));
      await t.pumpAndSettle();
      expect(current, .5);
      expect(marker(t), .5);
    });

    testWidgets('按住边沿和第二个触点不会挪动数值，取消拖动恢复初值', (t) async {
      await open(t);
      final g = await t.startGesture(point(t, 14), pointer: 1);
      await t.pump(const Duration(milliseconds: 250));
      expect(current, .5);
      await g.moveBy(const Offset(70, 0));
      await t.pump();
      expect(current, closeTo(.75, .001));
      await t.tapAt(point(t, -80), pointer: 2);
      await t.pump();
      expect(current, closeTo(.75, .001));
      await g.cancel();
      await t.pumpAndSettle();
      expect(current, .5);
      expect(marker(t), .5);
    });

    testWidgets('读屏和键盘可调节，减少动画时点击立即落位', (t) async {
      await open(t, reduced: true);
      await t.tapAt(point(t, 70));
      await t.pump();
      expect(marker(t), closeTo(.75, .001));
      expect(find.semantics.byValue('分解距离 75%'), findsOne);
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      expect(current, greaterThan(.75));
    });

    testWidgets('从右到左布局保留手指偏移，向左拖动增大', (t) async {
      await open(t, rtl: true);
      final g = await t.startGesture(point(t, 10));
      await g.moveBy(const Offset(-56, 0));
      await t.pump();
      expect(current, closeTo(.7, .001));
      await g.up();
      await t.pumpAndSettle();
      expect(commits, 1);
    });
  });
}
