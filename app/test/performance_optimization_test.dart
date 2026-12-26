import 'package:diy_helper/agent/agent_controller.dart';
import 'package:diy_helper/agent/agent_models.dart';
import 'package:diy_helper/analysis/hardware_matcher.dart';
import 'package:diy_helper/analysis/radar_axis.dart';
import 'package:diy_helper/data/default_plans.dart';
import 'package:diy_helper/data/hardware_catalog.dart';
import 'package:diy_helper/data/hardware_library.dart';
import 'package:diy_helper/models/hardware_spec.dart';
import 'package:diy_helper/pages/analysis_page.dart';
import 'package:diy_helper/pages/catalog_page.dart';
import 'package:diy_helper/pages/home_shell.dart';
import 'package:diy_helper/pages/profile_page.dart';
import 'package:diy_helper/pages/radar_chart_page.dart';
import 'package:diy_helper/storage/hardware_catalog_store.dart';
import 'package:diy_helper/storage/user_spec_store.dart';
import 'package:diy_helper/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopGateway implements AgentCloudGateway {
  @override
  Future<({String content, TokenUsageRecord usage})> parseIntent({
    required String text,
    required Map<String, dynamic> context,
    required String sessionId,
  }) async =>
      (content: '{}', usage: const TokenUsageRecord());

  @override
  Future<({String content, TokenUsageRecord usage})> explainPlan({
    required Map<String, dynamic> facts,
    required String sessionId,
  }) async =>
      (content: '{}', usage: const TokenUsageRecord());

  @override
  Future<CloudQuotesResult> fetchQuotes({
    required List<Map<String, dynamic>> items,
    bool refresh = true,
    bool includeRamIndex = false,
  }) async =>
      const CloudQuotesResult();
}

void main() {
  group('算法零回归差分校验（索引路径 vs 原始路径）', () {
    final mutableLib = List<HardwareSpec>.of(kHardwareCatalog);
    final immutableLib = List<HardwareSpec>.unmodifiable(kHardwareCatalog);
    registerImmutableMatchIndex(immutableLib);

    test('HardwareMatchIndex 与无索引 matchSpecByName 全量等价', () {
      // 1) 全库 434 条精确型号
      for (final spec in kHardwareCatalog) {
        final indexed = matchSpecByName(spec.category, spec.model, immutableLib);
        final legacy = matchSpecByName(spec.category, spec.model, mutableLib);
        expect(indexed?.id, equals(legacy?.id), reason: 'exact: ${spec.model}');
      }

      // 2) 变体、共享显存显卡、电商长名、简写、别名、缺失与空查询
      final trickyQueries = <(String, String)>[
        ('显卡', 'RTX 5070'),
        ('显卡', 'RTX 5070 Ti'),
        ('显卡', 'RTX 5060 Ti 16G'),
        ('显卡', 'RTX 5060 Ti 8G'),
        ('显卡', '七彩虹 iGame RTX 5060 Ti 16G 火神 OC'),
        ('显卡', 'RTX 4070'),
        ('显卡', 'RTX 4070 Ti Super'),
        ('显卡', 'RX 9070 GRE'),
        ('显卡', '完全不存在的显卡 XYZ9999'),
        ('显卡', ''),
        ('CPU', 'R7 7800X3D 盒装'),
        ('CPU', 'AMD 9800X3D'),
        ('CPU', '9950X'),
        ('CPU', '9950X3D'),
        ('CPU', '14700K'),
        ('CPU', '14700KF'),
        ('CPU', 'U7 265K'),
        ('CPU', 'i5-13600KF'),
        ('主板', 'B650M MORTAR WIFI'),
        ('主板', '华硕 TUF B760M-PLUS'),
        ('内存', 'DDR5 6000 32G'),
        ('硬盘', 'SN770 1T'),
        ('电源', '振华 750W 金牌全模组'),
      ];

      for (final (cat, q) in trickyQueries) {
        final indexed = matchSpecByName(cat, q, immutableLib);
        final legacy = matchSpecByName(cat, q, mutableLib);
        expect(indexed?.id, equals(legacy?.id), reason: 'query: $cat / $q');
      }

      // 3) 可变外部列表原地修改后不被缓存污染
      final customMutable = <HardwareSpec>[kHardwareCatalog.first];
      expect(
        matchSpecByName(
          kHardwareCatalog.first.category,
          kHardwareCatalog.first.model,
          customMutable,
        )?.id,
        kHardwareCatalog.first.id,
      );
      customMutable.clear();
      expect(
        matchSpecByName(
          kHardwareCatalog.first.category,
          kHardwareCatalog.first.model,
          customMutable,
        ),
        isNull,
      );
    });

    test('extractSpecsFromText 索引路径与原始路径等价', () {
      const ocrSample = '''
      AMD 锐龙 7 9700X 散片 ¥1699
      七彩虹 iGame RTX 5060 Ti 16G 战斧 ¥3499
      微星 MAG B650M MORTAR WIFI ¥1099
      西数 SN770 1T PCIe4.0 ¥459
      ''';
      final indexed = extractSpecsFromText(ocrSample, immutableLib);
      final legacy = extractSpecsFromText(ocrSample, mutableLib);
      expect(
        indexed.map((e) => e.id).toList(),
        equals(legacy.map((e) => e.id).toList()),
      );
    });

    test('HardwareSearchIndex 与 hardwareMatches 在跨字段/空格/大小写上完全等价', () {
      final index = HardwareSearchIndex(immutableLib);
      const queries = [
        '',
        '   ',
        'rtx 5070',
        'RTX5070',
        '9800x3d',
        'b650m',
        'ddr5 6000',
        '16gb',
        '125w',
        'CPU-Z',
        '金牌',
        '不存在关键词',
      ];
      for (final q in queries) {
        final indexedIds = index.search(q).map((s) => s.id).toList();
        final legacyIds = [
          for (final s in immutableLib)
            if (hardwareMatches(s, q)) s.id,
        ];
        expect(indexedIds, equals(legacyIds), reason: 'search: "$q"');
      }
    });

    test('DIYAss-2.0 computeRadarSummary 在索引库与无索引库上比特级一致', () {
      for (final plan in kDefaultPlans) {
        final a = computeRadarSummary(plan, immutableLib);
        final b = computeRadarSummary(plan, mutableLib);
        expect(a.referencePrice, equals(b.referencePrice));
        for (var i = 0; i < 6; i++) {
          expect(a.perfAxes[i].score, equals(b.perfAxes[i].score));
          expect(a.perfAxes[i].refScore, equals(b.perfAxes[i].refScore));
          expect(a.capAxes[i].score, equals(b.capAxes[i].score));
          expect(a.capAxes[i].refScore, equals(b.capAxes[i].refScore));
        }
      }
    });

    test('AgentController offloadSearch=true 走真实 Isolate.run 与同步结果一致', () async {
      final syncCtrl = AgentController(
        library: immutableLib,
        gateway: _NoopGateway(),
        persistMarketCache: false,
        offloadSearch: false,
      );
      final isoCtrl = AgentController(
        library: immutableLib,
        gateway: _NoopGateway(),
        persistMarketCache: false,
        offloadSearch: true,
      );
      final s0 = AgentSessionState(sessionId: 'bench_iso');
      final rSync = await syncCtrl.handleMessage(
        text: '预算 6000，2K 玩黑神话和 3A 单机',
        session: s0,
        enableCloudQuotes: false,
      );
      final rIso = await isoCtrl.handleMessage(
        text: '预算 6000，2K 玩黑神话和 3A 单机',
        session: s0,
        enableCloudQuotes: false,
      );
      expect(rIso.plans.length, equals(rSync.plans.length));
      expect(rIso.evaluatedCount, equals(rSync.evaluatedCount));
      for (var i = 0; i < rSync.plans.length; i++) {
        expect(rIso.plans[i].planKey, equals(rSync.plans[i].planKey));
        expect(rIso.plans[i].jScore, equals(rSync.plans[i].jScore));
        expect(rIso.plans[i].midTotalFen, equals(rSync.plans[i].midTotalFen));
      }
    });
  });

  group('HardwareLibraryRepository 快照缓存与失效', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      HardwareLibraryRepository.instance.invalidate();
    });

    test('并发读取去重且返回同一不可变快照，写入后版本递增并自动失效', () async {
      final repo = HardwareLibraryRepository.instance;
      final futures = [
        repo.loadSnapshot(),
        repo.loadSnapshot(),
        repo.loadSnapshot(),
        repo.loadSnapshot(),
      ];
      final snaps = await Future.wait(futures);
      for (final s in snaps) {
        expect(identical(s, snaps.first), isTrue);
        expect(identical(s.specs, snaps.first.specs), isTrue);
        expect(matchIndexOf(s.specs), isNotNull);
      }
      expect(
        () => snaps.first.specs.add(kHardwareCatalog.first),
        throwsUnsupportedError,
      );

      final beforeRev = snaps.first.revision;
      await UserSpecStore().add(
        const HardwareSpec(
          id: 'custom_test_cpu',
          category: 'CPU',
          brand: 'AMD',
          model: '自定义测试 CPU 9999X',
          specs: [],
          benchmarks: [],
        ),
      );
      final afterUser = await repo.loadSnapshot();
      expect(afterUser.revision, greaterThan(beforeRev));
      expect(afterUser.specs.any((s) => s.id == 'custom_test_cpu'), isTrue);

      await HardwareCatalogStore().save(const [
        HardwareSpec(
          id: 'cloud_test_gpu',
          category: '显卡',
          brand: 'NVIDIA',
          model: '云端测试 GPU 6090',
          specs: [],
          benchmarks: [],
        ),
      ]);
      final afterCloud = await repo.loadSnapshot();
      expect(afterCloud.revision, greaterThan(afterUser.revision));
      expect(afterCloud.specs.any((s) => s.id == 'cloud_test_gpu'), isTrue);
    });
  });

  group('UI 零重建与懒挂载性能回归校验', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      HardwareLibraryRepository.instance.invalidate();
    });

    testWidgets('GlassPressFeedback 触摸移动零子树重建，松手淡出后卸载高光层', (tester) async {
      var childBuilds = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 220,
                height: 64,
                child: GlassPressFeedback(
                  child: Builder(
                    builder: (_) {
                      childBuilds++;
                      return const ColoredBox(color: Colors.transparent);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(childBuilds, 1);
      expect(find.byType(ClipRRect), findsNothing);

      final center = tester.getCenter(find.byType(GlassPressFeedback));
      final gesture = await tester.startGesture(center);
      await tester.pump();
      // 按下挂载高光层，但拖动移动全程不触发 setState 重建
      expect(find.byType(ClipRRect), findsOneWidget);
      final buildsAfterDown = childBuilds;

      for (var dx = 4.0; dx <= 40.0; dx += 4.0) {
        await gesture.moveBy(const Offset(4, 0));
        await tester.pump(const Duration(milliseconds: 8));
      }
      expect(childBuilds, equals(buildsAfterDown));

      await gesture.up();
      await tester.pumpAndSettle();
      // 淡出完成后高光覆盖层完全卸载，无残留 ClipRRect
      expect(find.byType(ClipRRect), findsNothing);
    });

    testWidgets('HomeShell 启动首帧懒挂载，仅在首次点击时挂载其余 Tab 且保持保活', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: const HomeShell(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      // 首帧仅挂载 Tab 0（清单），分析/硬件库/我的 尚未挂载
      expect(find.byType(AnalysisPage), findsNothing);
      expect(find.byType(CatalogPage), findsNothing);
      expect(find.byType(ProfilePage), findsNothing);

      // 切到「分析」后挂载，且切回「清单」仍保持已挂载保活
      await tester.tap(find.text('分析'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(AnalysisPage), findsOneWidget);
      expect(find.byType(CatalogPage), findsNothing);

      await tester.tap(find.text('清单'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(AnalysisPage, skipOffstage: false), findsOneWidget);
    });

    testWidgets('RadarChartPage 静动态分层渲染与销毁释放 TextPainter 无异常', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: RadarChartPage(
            plan: kDefaultPlans.first,
            library: List<HardwareSpec>.unmodifiable(kHardwareCatalog),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();

      // 切换「场景六维」并播放完整生长动画
      await tester.tap(find.text('场景六维'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      // 销毁页面确认 _RadarLabelCache.dispose 正常释放无报错
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  });
}
