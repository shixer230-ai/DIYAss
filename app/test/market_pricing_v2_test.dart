import 'package:diy_helper/agent/agent_chat_models.dart';
import 'package:diy_helper/agent/agent_controller.dart';
import 'package:diy_helper/agent/agent_models.dart';
import 'package:diy_helper/agent/price_engine.dart';
import 'package:diy_helper/agent/rule_parser.dart';
import 'package:diy_helper/data/hardware_catalog.dart';
import 'package:diy_helper/pages/build_agent_page.dart';
import 'package:diy_helper/storage/market_price_store.dart';
import 'package:diy_helper/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PricingV2Gateway implements AgentCloudGateway, PriceFeedbackGateway {
  _PricingV2Gateway({
    this.quotesV2 = const [],
    this.marketIndexes = const {},
  });

  final List<dynamic> quotesV2;
  final Map<String, dynamic> marketIndexes;

  final List<List<Map<String, dynamic>>> capturedQuoteItems = [];
  final List<Map<String, dynamic>> submittedFeedback = [];

  @override
  Future<({String content, TokenUsageRecord usage})> parseIntent({
    required String text,
    required Map<String, dynamic> context,
    required String sessionId,
  }) async {
    return (
      content: '{"i":"H","r":"ok"}',
      usage: const TokenUsageRecord(llmCalls: 1, totalTokens: 120),
    );
  }

  @override
  Future<({String content, TokenUsageRecord usage})> explainPlan({
    required Map<String, dynamic> facts,
    required String sessionId,
  }) async {
    return (
      content: '{"why":"均衡搭配","trade":"无"}',
      usage: const TokenUsageRecord(llmCalls: 1, totalTokens: 100),
    );
  }

  @override
  Future<CloudQuotesResult> fetchQuotes({
    required List<Map<String, dynamic>> items,
    bool refresh = true,
    bool includeRamIndex = false,
  }) async {
    capturedQuoteItems.add(items);
    return CloudQuotesResult(
      quotesV2: quotesV2,
      marketIndexes: marketIndexes,
    );
  }

  @override
  Future<bool> submitPriceFeedback({
    required String sku,
    required String category,
    required String model,
    required PriceTrack track,
    required double priceYuan,
    String channel = 'other',
    DateTime? orderDate,
  }) async {
    submittedFeedback.add({
      'sku': sku,
      'category': category,
      'model': model,
      'track': track.wire,
      'priceYuan': priceYuan,
      'channel': channel,
    });
    return true;
  }
}

void main() {
  group('PriceEngine 四轨隔离、大盘指数传播与实价锁定', () {
    test('四轨按 (partId, track) 严格隔离，单轨查询绝不暗自跨轨回退', () {
      final engine = PriceEngine(
        library: kHardwareCatalog,
        now: DateTime(2026, 12, 26),
      );
      final nowMs = DateTime(2026, 12, 26).millisecondsSinceEpoch;
      final incoming = engine.parseCloudQuotesV2([
        {
          'id': 'gpu_rtx3070',
          'track': 'used',
          'kind': 'settled',
          'lowFen': 175000,
          'midFen': 185000,
          'highFen': 198000,
          'confPct': 86,
          'samples': 4,
          'source': 'web',
          'asOf': nowMs,
        },
        {
          'id': 'cpu_r5_7500f',
          'track': 'tray',
          'kind': 'ask',
          'lowFen': 79900,
          'midFen': 82900,
          'highFen': 86900,
          'confPct': 84,
          'samples': 3,
          'source': 'web',
          'asOf': nowMs,
        },
      ]);
      engine.mergeQuotes(incoming);

      // 仅查 used 轨：RTX 3070 命中二手实价，未录入二手价的 RTX 5070 严禁回退全新价
      final q3070Used = engine.quoteFor(
        'gpu_rtx3070',
        allowedTracks: const {PriceTrack.used},
      );
      expect(q3070Used.isKnown, isTrue);
      expect(q3070Used.track, PriceTrack.used);
      expect(q3070Used.midYuan, 1850);
      expect(q3070Used.freshnessLabel, '近期成交');

      final q5070Used = engine.quoteFor(
        'gpu_rtx5070',
        allowedTracks: const {PriceTrack.used},
      );
      expect(q5070Used.isKnown, isFalse);

      // 并行允许 new + used 时优先更划算的非估算实价轨
      final q3070Mixed = engine.quoteFor(
        'gpu_rtx3070',
        allowedTracks: const {PriceTrack.newRetail, PriceTrack.used},
      );
      expect(q3070Mixed.track, PriceTrack.used);
      expect(q3070Mixed.midYuan, 1850);

      // 仅允许 newRetail 时，RTX 3070 不混入二手价，且 7500F 保持盒装参考而非散片价
      final q7500fBox = engine.quoteFor(
        'cpu_r5_7500f',
        allowedTracks: const {PriceTrack.newRetail},
      );
      expect(q7500fBox.track, PriceTrack.newRetail);
      final q7500fTray = engine.quoteFor(
        'cpu_r5_7500f',
        allowedTracks: const {PriceTrack.tray},
      );
      expect(q7500fTray.track, PriceTrack.tray);
      expect(q7500fTray.midYuan, 829);
    });

    test('分组大盘指数仅阻尼修正基线型号，绝不覆盖用户锁定价或直接实时价', () {
      final now = DateTime(2026, 12, 26);
      final engine = PriceEngine(library: kHardwareCatalog, now: now);
      final base5070 = engine.quoteOf('gpu_rtx5070').midYuan;
      expect(base5070, greaterThan(0));

      // 锁定 RTX 5060 Ti 实价为 2999
      engine.setUserPriceOverride(
        'gpu_rtx5060ti_16g',
        track: PriceTrack.newRetail,
        priceYuan: 2999,
      );

      final indexes = engine.parseCloudMarketIndexes({
        'gpu_new_main': {
          'group': 'gpu_new_main',
          'level': 120.0,
          'anchors': 4,
          'asOf': now.millisecondsSinceEpoch,
          'expiresAt': now.add(const Duration(hours: 24)).millisecondsSinceEpoch,
        },
      });
      final changed = engine.applyMarketIndexes(indexes);
      expect(changed, isTrue);

      // 未单独核价的 RTX 5070 按 1.2^0.85 ≈ 1.1676 比例联动上涨
      final after5070 = engine.quoteFor(
        'gpu_rtx5070',
        allowedTracks: const {PriceTrack.newRetail},
      );
      expect(after5070.midYuan, greaterThan(base5070 * 1.12));
      expect(after5070.estimated, isTrue);
      expect(after5070.flags, contains('index_propagated'));

      // 用户锁价的 5060 Ti 不受大盘指数或低可信云端刷新覆盖
      engine.mergeQuotes([
        PriceQuote.fromYuan(
          partId: 'gpu_rtx5060ti_16g',
          midYuan: 3600,
          confidence: 0.80,
          sampleCount: 3,
          source: PriceKind.web,
          updatedAt: now,
          estimated: false,
          track: PriceTrack.newRetail,
        ),
      ]);
      final locked = engine.quoteFor(
        'gpu_rtx5060ti_16g',
        allowedTracks: const {PriceTrack.newRetail},
      );
      expect(locked.midYuan, 2999);
      expect(locked.source, PriceKind.verified);
      expect(locked.freshnessLabel, '实价锁定');
    });
  });

  group('LocalRuleParser 与 AgentPatch 四轨 0-Token 语义解析', () {
    final baseSess = AgentSessionState(
      sessionId: 's_track',
      request: const AgentRequest(budget: 5000, weights: {'aaa': 1.0}),
    );

    test('高频成色/渠道表达全部命中 0-Token 本地规则', () {
      expect(
        LocalRuleParser.tryParseFully('显卡可以收二手', baseSess)?.trackOverrides['gpu'],
        ['new', 'used'],
      );
      expect(
        LocalRuleParser.tryParseFully('显卡可二手', baseSess)?.trackOverrides['gpu'],
        ['new', 'used'],
      );
      expect(
        LocalRuleParser.tryParseFully('显卡只要二手', baseSess)?.trackOverrides['gpu'],
        ['used'],
      );
      expect(
        LocalRuleParser.tryParseFully('CPU走散片', baseSess)?.trackOverrides['cpu'],
        ['tray', 'new'],
      );
      expect(
        LocalRuleParser.tryParseFully('CPU只要散片', baseSess)?.trackOverrides['cpu'],
        ['tray'],
      );
      expect(
        LocalRuleParser.tryParseFully('CPU只要盒装', baseSess)?.trackOverrides['cpu'],
        ['new'],
      );
      expect(
        LocalRuleParser.tryParseFully('不要二手', baseSess)?.addSets['ban'],
        contains('used'),
      );
    });

    test('LLM 输出的 tracks 字段能正确合并并解除冲突 ban.used', () {
      final rep = AgentPatch.salvageFromJson({
        'i': 'B',
        'p': {
          'b': 4800,
          'tracks': {
            'gpu': ['new', 'used'],
            'cpu': ['tray'],
          },
        },
      });
      expect(rep.intent, DialogueIntent.build);
      expect(rep.patch.trackOverrides['gpu'], ['new', 'used']);
      expect(rep.patch.trackOverrides['cpu'], ['tray']);

      final prev = const AgentRequest(budget: 5000, ban: {'used'});
      final merged = mergeAndValidatePatch(prev, rep.patch);
      expect(merged.ban.contains('used'), isFalse);
      expect(merged.allowedTracksForSlot('gpu'), {PriceTrack.newRetail, PriceTrack.used});
      expect(merged.allowedTracksForSlot('cpu'), {PriceTrack.tray});
    });
  });

  group('AgentController 多轨端到端寻优、实价校准与 MarketPriceStore 持久化', () {
    test('显卡可二手 + CPU走散片结合云端 q2 产出真实多轨方案并写入 partMeta', () async {
      SharedPreferences.setMockInitialValues({});
      await MarketPriceStore.instance.init(forceReload: true);

      final nowMs = DateTime(2026, 12, 26).millisecondsSinceEpoch;
      final gw = _PricingV2Gateway(
        quotesV2: [
          {
            'id': 'gpu_rtx3070',
            'track': 'used',
            'kind': 'ask',
            'lowFen': 170000,
            'midFen': 180000,
            'highFen': 195000,
            'confPct': 85,
            'samples': 4,
            'source': 'web',
            'asOf': nowMs,
          },
          {
            'id': 'cpu_r5_7500f',
            'track': 'tray',
            'kind': 'ask',
            'lowFen': 78000,
            'midFen': 81000,
            'highFen': 85000,
            'confPct': 86,
            'samples': 5,
            'source': 'web',
            'asOf': nowMs,
          },
        ],
        marketIndexes: {
          'ssd_pcie4': {
            'group': 'ssd_pcie4',
            'level': 108.0,
            'anchors': 4,
            'asOf': nowMs,
            'expiresAt': nowMs + 24 * 3600 * 1000,
          },
        },
      );
      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: gw,
        now: DateTime(2026, 12, 26),
        persistMarketCache: true,
      );

      final res = await ctrl.handleMessage(
        text: '预算 4500，2K 玩 3A，显卡可以收二手，CPU走散片',
        session: AgentSessionState(sessionId: 'sess_v2_mix'),
        enableCloudQuotes: true,
      );
      expect(res.hasPlans, isTrue);
      expect(gw.capturedQuoteItems, isNotEmpty);

      // 请求云端核价时应显式携带 tracks 字段
      final sentItems = gw.capturedQuoteItems.first;
      expect(sentItems.any((e) => e['tracks'] is List && (e['tracks'] as List).isNotEmpty), isTrue);

      final best = res.plans.first;
      expect(best.midTotalYuan, lessThanOrEqualTo(4500));
      expect(best.partMeta, isNotEmpty);
      expect(best.partMeta['cpu'], isNotNull);
      expect(best.partMeta['gpu'], isNotNull);

      // 验证快照序列化/反序列化完整保留 partMeta
      final snap = AgentPlanSnapshot.fromRanked(best);
      final restored = AgentPlanSnapshot.fromJson(snap.toJson());
      expect(restored.partMeta.length, snap.partMeta.length);
      expect(restored.partMeta['gpu']?.track, snap.partMeta['gpu']?.track);

      // 手动校准实价并分享至众包网关
      final ov = await ctrl.overridePartPrice(
        partId: 'gpu_rtx3070',
        track: PriceTrack.used,
        priceYuan: 1680,
        shareToCommunity: true,
      );
      expect(ov.quote.midYuan, 1680);
      expect(ov.quote.freshnessLabel, '实价锁定');
      expect(ov.sharedToCloud, isTrue);
      expect(gw.submittedFeedback, hasLength(1));
      expect(gw.submittedFeedback.first['sku'], 'gpu_rtx3070');
      expect(gw.submittedFeedback.first['track'], 'used');

      // MarketPriceStore 重载后依然保留多轨缓存与用户锁价
      await MarketPriceStore.instance.init(forceReload: true);
      final rtx3070Spec = kHardwareCatalog.firstWhere((e) => e.id == 'gpu_rtx3070');
      final info = MarketPriceStore.instance.effectivePriceFor(rtx3070Spec);
      expect(info, isNotNull);
      expect(info!.price, 1680);
      expect(info.sourceLabel, contains('正常二手'));
      expect(info.sourceLabel, contains('实价锁定'));
    });

    testWidgets('BuildAgentPage 展示成色与行情标签，并支持点价格弹出校准实价立即刷新方案总价',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      await MarketPriceStore.instance.init(forceReload: true);

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final gw = _PricingV2Gateway(
        quotesV2: [
          {
            'id': 'cpu_r5_7500f',
            'track': 'tray',
            'kind': 'ask',
            'lowFen': 78000,
            'midFen': 82000,
            'highFen': 88000,
            'confPct': 86,
            'samples': 4,
            'source': 'web',
            'asOf': nowMs,
          },
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(transparentBackground: false),
          home: BuildAgentPage(gateway: gw),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '预算 6000，2K 玩黑神话和 3A 单机');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();

      // 滚到底部「采纳方案」后点击紧邻其上的配件校准图标（位于视口中段，避开顶部与底部悬浮栏）
      await tester.scrollUntilVisible(
        find.text('采纳方案'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      final editIcons = find.byIcon(Icons.edit_outlined);
      await tester.tap(editIcons.last);
      await tester.pumpAndSettle();

      expect(find.text('校准现价'), findsOneWidget);
      expect(find.text('交易成色'), findsOneWidget);
      expect(find.text('匿名分享至行情参考'), findsOneWidget);

      // 输入新价格、切换「二手」并勾选匿名分享
      final dialogField = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(dialogField, '1234');
      await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('二手'),
      ));
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      await tester.tap(find.text('应用现价'));
      await tester.pumpAndSettle();

      expect(find.text('¥1234'), findsOneWidget);
      expect(find.textContaining('实价锁定'), findsOneWidget);
      expect(gw.submittedFeedback, hasLength(1));
      expect(gw.submittedFeedback.first['priceYuan'], 1234.0);
      expect(gw.submittedFeedback.first['track'], 'used');
    });

    test('回归：全买二手可行、MarketPriceStore 并发 init 不互清、二手内存不污染全新联动', () async {
      SharedPreferences.setMockInitialValues({});
      await Future.wait([
        MarketPriceStore.instance.init(forceReload: true),
        MarketPriceStore.instance.init(),
      ]);

      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: _PricingV2Gateway(),
        now: DateTime(2026, 12, 26),
        persistMarketCache: false,
      );
      final res = await ctrl.handleMessage(
        text: '预算 3500，全买二手',
        session: AgentSessionState(sessionId: 'sess_all_used'),
        enableCloudQuotes: false,
      );
      expect(res.hasPlans, isTrue);
      expect(res.session.request.slotTracks['gpu'], contains(PriceTrack.used));

      // 注入单条二手内存极低价，验证不会把全新 DDR4 联动拉崩
      final engine = PriceEngine(
        library: kHardwareCatalog,
        now: DateTime(2026, 12, 26),
      );
      final beforeNew = engine.quoteFor(
        'ram_ddr4_3200_tiance',
        allowedTracks: const {PriceTrack.newRetail},
      ).midYuan;
      engine.mergeQuotes([
        PriceQuote.fromYuan(
          partId: 'ram_ddr4_3600_jbd',
          midYuan: 120,
          confidence: 0.85,
          sampleCount: 3,
          source: PriceKind.web,
          updatedAt: DateTime(2026, 12, 26),
          estimated: false,
          track: PriceTrack.used,
        ),
      ]);
      final afterNew = engine.quoteFor(
        'ram_ddr4_3200_tiance',
        allowedTracks: const {PriceTrack.newRetail},
      ).midYuan;
      expect(afterNew, closeTo(beforeNew, 1.0));
    });
  });
}
