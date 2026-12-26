import 'dart:convert';

import 'package:diy_helper/agent/agent_chat_models.dart';
import 'package:diy_helper/agent/agent_controller.dart';
import 'package:diy_helper/agent/agent_models.dart';
import 'package:diy_helper/agent/plan_diff.dart';
import 'package:diy_helper/agent/compat_filter.dart';
import 'package:diy_helper/agent/cooler_presets.dart';
import 'package:diy_helper/agent/plan_ranker.dart';
import 'package:diy_helper/agent/price_engine.dart';
import 'package:diy_helper/agent/rule_parser.dart';
import 'package:diy_helper/data/hardware_catalog.dart';
import 'package:diy_helper/models/build_plan.dart';
import 'package:diy_helper/pages/build_agent_page.dart';
import 'package:diy_helper/storage/agent_chat_store.dart';
import 'package:diy_helper/storage/market_price_store.dart';
import 'package:diy_helper/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_bottom_navbar_plus/liquid_glass_bottom_navbar_plus.dart';
import 'package:liquid_glass_bottom_navbar_plus/src/accessibility/a11y_resolver.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _QuotaExceededGateway extends _FakeGateway {
  @override
  Future<({String content, TokenUsageRecord usage})> parseIntent({
    required String text,
    required Map<String, dynamic> context,
    required String sessionId,
  }) async {
    throw Exception('今日 AI 装机额度已用完（每日上限 10 万 tokens，开通 donator 可提升至 30 万）');
  }
}

class _FakeGateway implements AgentCloudGateway {
  _FakeGateway({
    this.parseReplies = const [],
    this.quotesRows = const [],
    this.ramIndex = const {},
  });

  final List<String> parseReplies;
  final List<dynamic> quotesRows;
  final Map<String, dynamic> ramIndex;
  int parseCalls = 0;
  int explainCalls = 0;
  int quoteCalls = 0;

  @override
  Future<({String content, TokenUsageRecord usage})> parseIntent({
    required String text,
    required Map<String, dynamic> context,
    required String sessionId,
  }) async {
    final reply = parseReplies[parseCalls.clamp(0, parseReplies.length - 1)];
    parseCalls++;
    return (
      content: reply,
      usage: const TokenUsageRecord(
        llmCalls: 1,
        promptTokens: 580,
        completionTokens: 85,
        cacheHitTokens: 420,
        cacheMissTokens: 160,
        totalTokens: 665,
      ),
    );
  }

  @override
  Future<({String content, TokenUsageRecord usage})> explainPlan({
    required Map<String, dynamic> facts,
    required String sessionId,
  }) async {
    explainCalls++;
    return (
      content: jsonEncode({'why': '围绕 2K 单机优先配强显卡', 'trade': '电源余量充足'}),
      usage: const TokenUsageRecord(
        llmCalls: 1,
        promptTokens: 460,
        completionTokens: 90,
        cacheHitTokens: 120,
        cacheMissTokens: 340,
        totalTokens: 550,
      ),
    );
  }

  @override
  Future<CloudQuotesResult> fetchQuotes({
    required List<Map<String, dynamic>> items,
    bool refresh = true,
    bool includeRamIndex = false,
  }) async {
    quoteCalls++;
    return CloudQuotesResult(quotes: quotesRows, ramIndex: ramIndex);
  }
}

void main() {
  group('LocalRuleParser 严格 0-Token 白名单', () {
    final baseSession = AgentSessionState(
      sessionId: 's1',
      request: const AgentRequest(budget: 8000, weights: {'aaa': 1.0}),
    );

    test('高频追问与快捷需求命中 0-Token 本地解析', () {
      expect(LocalRuleParser.tryParseFully('换 N 卡', baseSession)?.setFields['gpu'], 'nv');
      expect(LocalRuleParser.tryParseFully('换 A 卡', baseSession)?.setFields['gpu'], 'amd');
      expect(LocalRuleParser.tryParseFully('降 500 预算', baseSession)?.budgetDelta, -500);
      expect(LocalRuleParser.tryParseFully('预算改成 9000', baseSession)?.budget, 9000);
      expect(LocalRuleParser.tryParseFully('内存换 64G', baseSession)?.setFields['ramExact'], 64);
      expect(LocalRuleParser.tryParseFully('至少 32G 内存', baseSession)?.setFields['ram'], 32);
      expect(LocalRuleParser.tryParseFully('CPU 不动', baseSession)?.addSets['lock'], ['cpu']);
      expect(LocalRuleParser.tryParseFully('不要水冷', baseSession)?.addSets['ban'], ['aio']);
      expect(LocalRuleParser.tryParseFully('换回上一套', baseSession)?.revertPrevious, isTrue);

      final init = LocalRuleParser.tryParseFully(
        '预算 6000，2K 玩黑神话和 3A 单机',
        AgentSessionState(sessionId: 's0'),
      );
      expect(init, isNotNull);
      expect(init!.budget, 6000);
      expect(init.setFields['res'], 1440);
      expect(init.weights?['aaa'], closeTo(1.0, 1e-6));
    });

    test('否定/歧义/半截不可解析语句一律交由 LLM，绝不吞掉条件', () {
      const mustReject = [
        '不要换 N 卡',
        '换 N 卡也不是不行',
        '这套便宜 500',
        '降 500，别影响游戏',
        '内存 32G 够吗',
        '换 2T',
        '除了 CPU 都别动',
        '如果差价不大就换 N 卡',
        '预算 8500，偶尔直播剪片还要顺便跑本地模型',
      ];
      for (final s in mustReject) {
        expect(
          LocalRuleParser.tryParseFully(s, baseSession),
          isNull,
          reason: '不应走本地白名单：$s',
        );
      }
    });
  });

  group('PriceEngine、虚拟散热与三态物理兼容', () {
    test('高端无锚点 RTX 5090 严禁 kNN 截断估价，必须返回 unknown', () {
      final byId = {for (final s in kHardwareCatalog) s.id: s};
      final anchors = [
        byId['gpu_rx6600']!,
        byId['gpu_rtx4060']!,
        byId['gpu_rtx4070super']!,
      ];
      final engine = PriceEngine(
        library: [byId['gpu_rtx5090']!, ...anchors],
        initialQuotes: {
          for (final a in anchors)
            a.id: PriceQuote.fromYuan(
              partId: a.id,
              midYuan: 3000,
              confidence: 0.9,
              sampleCount: 3,
              source: PriceKind.community,
              updatedAt: DateTime(2026, 12, 1),
              estimated: false,
            ),
        },
      );
      final q = engine.estimateSingleForTest(byId['gpu_rtx5090']!, anchors);
      expect(q.source, PriceKind.unknown);
      expect(q.isKnown, isFalse);
    });

    test('板型集合严格区分 MATX 与 ATX，避免子串误判', () {
      expect(normalizeBoardForm('M-ATX'), 'MATX');
      expect(normalizeBoardForm('Micro-ATX'), 'MATX');
      expect(normalizeBoardForm('ATX'), 'ATX');
      expect(normalizeBoardForm('Mini-ITX'), 'ITX');
      final matxCase = parseCaseForms('M-ATX / ITX');
      expect(matxCase.contains('MATX'), isTrue);
      expect(matxCase.contains('ATX'), isFalse);
    });

    test('虚拟散热分档覆盖高热旗舰且严格遵守禁水冷约束', () {
      final byId = {for (final s in kHardwareCatalog) s.id: s};
      final r14900k = deriveCoolerPreset(
        byId['cpu_i9_14900k']!,
        heavyMultiLoad: true,
        banAio: false,
      );
      expect(r14900k.preset.id, 'C5');

      final noAio = deriveCoolerPreset(
        byId['cpu_i9_14900k']!,
        heavyMultiLoad: true,
        banAio: true,
      );
      expect(noAio.preset.isAio, isFalse);
      expect(noAio.preset.id, 'C4');
      expect(noAio.warnings, isNotEmpty);

      // 5700X 为 65W 但不附送原装散热，不享 C0
      final r5700x = deriveCoolerPreset(byId['cpu_r7_5700x']!);
      expect(r5700x.preset.id, 'C1');
    });

    test('BalancePenalty 与 OfficeFit 精确惩罚偏科且不误伤主流均衡搭配', () {
      // 12100F (M=0.315) + 5070 (G=0.72) 触发 CPU 偏弱满额惩罚 0.050
      final pLowCpu = balancePenalty(
        s: 0.72,
        m: 0.315,
        g: 0.72,
        usage: const {'aaa': 1.0},
        hasGpu: true,
      );
      expect(pLowCpu, closeTo(0.050, 1e-6));

      // 主流均衡 7500F (M=0.52) + 9070XT (G=0.82) 零惩罚
      final pBalanced = balancePenalty(
        s: 0.85,
        m: 0.52,
        g: 0.82,
        usage: const {'aaa': 1.0},
        hasGpu: true,
      );
      expect(pBalanced, 0.0);

      // 核显方案直接返回 0
      expect(
        balancePenalty(
          s: 0.7,
          m: 0.3,
          g: 0.0,
          usage: const {'off': 1.0},
          hasGpu: false,
        ),
        0.0,
      );

      // OfficeFit 16G -> 32G 内存增益降至 0.008
      final f16 = officeFit(s: 0.7, m: 0.4, ramGb: 16, ssdGb: 1000, power: 0.9);
      final f32 = officeFit(s: 0.7, m: 0.4, ramGb: 32, ssdGb: 1000, power: 0.9);
      expect(f32 - f16, closeTo(0.008, 1e-6));
    });
  });

  group('AgentController 极低 Token 端到端闭环', () {
    test('快捷需求 + 简单追问全程 0 Token、0 LLM 调用、且本地执行多轮六维验证', () async {
      final gw = _FakeGateway();
      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: gw,
        now: DateTime(2026, 12, 15),
      );
      final s0 = AgentSessionState(sessionId: 'sess_zero');

      final r1 = await ctrl.handleMessage(
        text: '预算 8000，2K 玩黑神话和 3A 单机',
        session: s0,
        enableAiExplain: false,
        enableCloudQuotes: true,
      );
      expect(r1.hasPlans, isTrue);
      expect(gw.parseCalls, 0);
      expect(gw.explainCalls, 0);
      expect(r1.usage.totalTokens, 0);
      expect(r1.evaluatedCount, greaterThan(20));
      expect(r1.plans.first.midTotalYuan, lessThanOrEqualTo(8000));
      expect(r1.plans.first.compat.isHardFail, isFalse);

      // 追问：换 N 卡 + 降 500 预算（同样 0 Token！）
      final r2 = await ctrl.handleMessage(
        text: '换 N 卡，降 500 预算',
        session: r1.session,
        enableAiExplain: false,
        enableCloudQuotes: false,
      );
      expect(r2.hasPlans, isTrue);
      expect(gw.parseCalls, 0);
      expect(r2.usage.totalTokens, 0);
      expect(r2.plans.first.gpu?.vendorKey, 'nv');
      expect(r2.plans.first.midTotalYuan, lessThanOrEqualTo(7500));

      // 追问：换回上一套（0 Token 快照恢复）
      final r3 = await ctrl.handleMessage(
        text: '换回上一套',
        session: r2.session,
        enableCloudQuotes: false,
      );
      expect(r3.hasPlans, isTrue);
      expect(r3.session.request.budget, 8000);
      expect(r3.usage.totalTokens, 0);
    });

    test('复杂自然语言仅调用 1 次 LLM 解析（开启解说最多 2 次）且总 Token ≤ 1500', () async {
      final gw = _FakeGateway(
        parseReplies: [
          jsonEncode({
            'b': 9000,
            'u': {'aaa': 70, 'vid': 30},
            'set': {'ram': 32, 'gpu': 'nv'},
            'add': {
              'ban': ['aio'],
              'pref': ['white'],
            },
          }),
        ],
      );
      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: gw,
        now: DateTime(2026, 12, 15),
      );
      final res = await ctrl.handleMessage(
        text: '预算 9000 左右主要打 2K 3A 偶尔剪片，必须 N 卡且 32G 起步不要水冷',
        session: AgentSessionState(sessionId: 'sess_llm'),
        enableAiExplain: true,
        enableCloudQuotes: false,
      );
      expect(res.hasPlans, isTrue);
      expect(gw.parseCalls, 1);
      expect(gw.explainCalls, 1);
      expect(res.usage.llmCalls, 2);
      expect(res.usage.totalTokens, lessThanOrEqualTo(1500));
      expect(res.plans.first.gpu?.vendorKey, 'nv');
      expect(res.plans.first.ram.ramGb, greaterThanOrEqualTo(32));
      expect(res.plans.first.cooler.preset.isAio, isFalse);
      expect(res.explanation?.fromLlm, isTrue);
    });

    test('核显办公需求走独立 OfficeFit，不配独显且选带核显 CPU', () async {
      final gw = _FakeGateway(
        quotesRows: [
          ['cpu_r5_8600g', 105000, 109900, 114900, 88, 'community', 4],
        ],
      );
      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: gw,
        now: DateTime(2026, 12, 15),
      );
      final res = await ctrl.handleMessage(
        text: '预算 3000，静音核显办公家用',
        session: AgentSessionState(sessionId: 'sess_igpu'),
        enableCloudQuotes: true,
      );
      expect(res.hasPlans, isTrue);
      expect(gw.quoteCalls, 1);
      expect(res.plans.first.gpu, isNull);
      expect(res.plans.first.cpu.hasIgpu, isTrue);
      expect(res.plans.first.midTotalYuan, lessThanOrEqualTo(3000));
      expect(res.usage.totalTokens, 0);
    });

    test('10 组 × 5 轮连续追问状态一致性回归（50 轮全程 0 Token、0 硬约束错）', () async {
      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: _FakeGateway(),
        now: DateTime(2026, 12, 20),
      );
      const sequences = <List<String>>[
        ['预算 7000，2K 玩黑神话和 3A 单机', '换 N 卡', '降 500 预算', 'CPU 不动', '换回上一套'],
        ['预算 9000，4K 视频剪辑兼顾游戏', '至少 32G 内存', '不要水冷', '加 1000 预算', '换回上一套'],
        ['预算 5000，高帧率打 CS2 和无畏契约', '换 A 卡', '预算改成 6500', '硬盘换成 2T', '不要水冷'],
        ['预算 12000，4K 游戏加本地 AI 绘图', '换 N 卡', '显卡不动', '降 1000 预算', '换回上一套'],
        ['预算 2800，静音核显办公家用', '内存换 32G', '预算改成 3800', '硬盘换成 1T', '换回上一套'],
        ['预算 8000，2K 玩黑神话和 3A 单机', '白色海景房', '换 N 卡', '降 500 预算', '加 500 预算'],
        ['预算 6000，2K 玩黑神话和 3A 单机', '换 A 卡', '换 N 卡', 'CPU 不动', '不要二手'],
        ['预算 10000，高帧率打 CS2 和无畏契约', '不要水冷', '预算改成 8500', '换 N 卡', '换回上一套'],
        ['预算 15000，4K 视频剪辑兼顾游戏', '换 Intel', '不要水冷', '降 2000 预算', '换回上一套'],
        ['预算 6500，2K 玩黑神话和 3A 单机', '内存换 32G', '硬盘换成 2T', '预算改成 8000', '显卡不动'],
      ];

      var totalTurns = 0;
      var totalTokens = 0;
      for (var g = 0; g < sequences.length; g++) {
        var sess = AgentSessionState(sessionId: 'seq_$g');
        for (final cmd in sequences[g]) {
          totalTurns++;
          final prevPlan = sess.currentPlan;
          final res = await ctrl.handleMessage(
            text: cmd,
            session: sess,
            enableCloudQuotes: false,
          );
          totalTokens += res.usage.totalTokens;
          sess = res.session;
          if (res.hasPlans) {
            final p = res.plans.first;
            expect(p.compat.isHardFail, isFalse, reason: 'g=$g cmd=$cmd');
            expect(
              p.midTotalYuan,
              lessThanOrEqualTo(sess.request.maxBudget),
              reason: 'g=$g cmd=$cmd',
            );
            if (sess.request.gpuVendor == 'nv') {
              expect(p.gpu?.vendorKey, 'nv', reason: 'g=$g cmd=$cmd');
            }
            if (sess.request.gpuVendor == 'amd') {
              expect(p.gpu?.vendorKey, 'amd', reason: 'g=$g cmd=$cmd');
            }
            if (sess.request.banAio) {
              expect(p.cooler.preset.isAio, isFalse, reason: 'g=$g cmd=$cmd');
            }
            if (sess.request.lock.contains('cpu') &&
                prevPlan?['cpu'] != null &&
                cmd != '换回上一套') {
              expect(p.cpu.model, prevPlan!['cpu']!.model, reason: 'g=$g cmd=$cmd');
            }
          }
        }
      }
      expect(totalTurns, 50);
      expect(totalTokens, 0);
    });
  });

  group('UI 与键盘性能回归测试', () {
    testWidgets('BuildAgentPage 0-Token 快速出单并支持切换方案与追问微调', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(transparentBackground: false),
          home: BuildAgentPage(gateway: _FakeGateway()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('说说你的预算和用途'), findsOneWidget);
      // 界面不出现内存行情入口与 Token 消耗提示，也不使用原生进度条
      expect(find.text('内存行情'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);

      await tester.enterText(find.byType(TextField), '预算 7000，2K 玩黑神话和 3A 单机');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();

      expect(find.text('六维场景验证'), findsOneWidget);
      expect(find.text('寻优与验证记录'), findsOneWidget);
      expect(find.textContaining('Token'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      if (find.byType(GlassSegmentedBar).evaluate().isNotEmpty) {
        expect(find.byType(LiquidGlassBottomBar), findsOneWidget);
      }

      // 快捷微调默认收起，点输入框左侧微调按钮才展开无框文字项
      expect(find.text('更激进'), findsNothing);
      expect(find.text('换 N 卡'), findsNothing);
      await tester.tap(find.byTooltip('快捷微调'));
      await tester.pumpAndSettle();
      expect(find.text('更激进'), findsOneWidget);
      expect(find.text('换 N 卡'), findsOneWidget);
      await tester.tap(find.text('更激进'));
      await tester.pumpAndSettle();
      expect(find.text('换 N 卡'), findsNothing);
      // 多轮对话中，历史追问与本轮结果均保留且可自动持久化，同时清晰展示「改动记录」
      expect(find.text('更激进'), findsOneWidget);
      expect(find.text('改动记录'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('采纳方案'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('采纳方案'), findsOneWidget);
      // 方案卡底部只保留单颗「采纳方案」，不再重复放会折行的「雷达图」按钮（顶部六维场景验证区已有「完整雷达图」）
      expect(find.text('完整雷达图'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(OutlinedButton),
          matching: find.text('雷达图'),
        ),
        findsNothing,
      );

      // 历史对话持久化且可从历史面板恢复
      final savedThreads = await AgentChatStore().loadAll();
      expect(savedThreads, hasLength(1));
      expect(savedThreads.first.messages.length, greaterThanOrEqualTo(4));
      await tester.tap(find.byTooltip('新对话'));
      await tester.pumpAndSettle();
      expect(find.text('说说你的预算和用途'), findsOneWidget);
      await tester.tap(find.byTooltip('历史对话'));
      await tester.pumpAndSettle();
      expect(find.text('历史对话'), findsOneWidget);
      await tester.tap(find.text(savedThreads.first.title).last);
      await tester.pumpAndSettle();
      expect(find.text('采纳方案'), findsOneWidget);
    });

    testWidgets('AI 装机新回复具备逐字吐词动画，完成后落回完整文案', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(transparentBackground: false),
          home: BuildAgentPage(gateway: _FakeGateway()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '你好');
      await tester.tap(find.byTooltip('发送'));
      // 推过本地 0-Token 处理并进入吐词动画前段，应先出现逐字拼接的 RichText 而非一次性完整显示
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      final partialRich = find
          .byWidgetPredicate(
            (w) =>
                w is Text &&
                w.textSpan != null &&
                w.textSpan!.toPlainText().startsWith('你好呀'),
          )
          .evaluate();
      expect(partialRich, isNotEmpty, reason: '吐词动画中段应逐步输出前沿文字');
      final midPlain =
          (partialRich.first.widget as Text).textSpan!.toPlainText();
      expect(midPlain.length, lessThan(20), reason: '120ms 时不应一次性吐完全部回复');

      // 走完吐词动画后完整落盘为普通 Text
      await tester.pumpAndSettle();
      expect(find.textContaining('想装台什么样的电脑'), findsOneWidget);
    });

    testWidgets('云端 AI 装机日额度用完时完整透传友好额度提示，不被吞为通用错误', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(transparentBackground: false),
          home: BuildAgentPage(gateway: _QuotaExceededGateway()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '显卡显存和位宽哪个对游戏影响更大');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();

      expect(find.textContaining('今日 AI 装机额度已用完'), findsOneWidget);
      expect(find.textContaining('30 万'), findsOneWidget);
    });

    testWidgets('右上角更多菜单采用液态玻璃浮层而非原生 PopupMenu，且展示 AI 生成仅供参考提示', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(transparentBackground: false),
          home: BuildAgentPage(gateway: _FakeGateway()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PopupMenuButton<String>), findsNothing);
      expect(find.text('AI 生成内容仅供参考'), findsOneWidget);

      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      expect(find.text('AI 深度解说'), findsOneWidget);

      await tester.tap(find.text('AI 深度解说'));
      await tester.pumpAndSettle();
      expect(find.text('AI 深度解说'), findsOneWidget);

      // 点击浮层外收起菜单
      await tester.tapAt(const Offset(24, 240));
      await tester.pumpAndSettle();
      expect(find.text('AI 深度解说'), findsNothing);
    });

    testWidgets('AI 聊天输入框具备真实磨砂模糊，且 GlassMoreMenuButton 风格与交互一致',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(transparentBackground: false),
          home: BuildAgentPage(gateway: _FakeGateway()),
        ),
      );
      await tester.pumpAndSettle();

      // 底部聊天输入胶囊包裹在 GlassFrostedSurface + BackdropFilter 内
      final composerGlass = find.ancestor(
        of: find.byType(TextField),
        matching: find.byType(GlassFrostedSurface),
      );
      expect(composerGlass, findsOneWidget);
      final composerBlur = find.descendant(
        of: composerGlass,
        matching: find.byType(BackdropFilter),
      );
      expect(composerBlur, findsOneWidget);
      expect(tester.widget<BackdropFilter>(composerBlur).enabled, isTrue);

      // 共用三点菜单按钮展开统一液态玻璃浮层，触发回调并收起
      var renamed = 0;
      var disabledHit = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(transparentBackground: false),
          home: Scaffold(
            appBar: AppBar(
              actions: [
                GlassMoreMenuButton(
                  itemsBuilder: (_) => [
                    GlassMenuAction(
                      icon: Icons.drive_file_rename_outline_rounded,
                      label: '重命名',
                      onTap: () => renamed++,
                    ),
                    GlassMenuAction(
                      icon: Icons.cloud_upload_outlined,
                      label: '上传中…',
                      enabled: false,
                      onTap: () => disabledHit++,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PopupMenuButton<String>), findsNothing);
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();

      expect(find.byType(GlassMenuPanel), findsOneWidget);
      expect(find.text('重命名'), findsOneWidget);

      // 禁用项点击不触发回调且不关闭菜单
      await tester.tap(find.text('上传中…'));
      await tester.pumpAndSettle();
      expect(disabledHit, 0);
      expect(find.byType(GlassMenuPanel), findsOneWidget);

      // 点击可用项触发回调并自动收起浮层
      await tester.tap(find.text('重命名'));
      await tester.pumpAndSettle();
      expect(renamed, 1);
      expect(find.byType(GlassMenuPanel), findsNothing);
    });

    test('computePlanDiff 准确识别配件替换、新增、移除、改价与总价变动', () {
      final before = BuildPlan(
        id: 'p1',
        name: '初始方案',
        components: {
          'cpu': const PlanComponent(
            category: 'CPU',
            brand: 'AMD',
            model: '锐龙 5 7500F',
            price: 950,
            platform: '',
          ),
          'gpu': const PlanComponent(
            category: '显卡',
            brand: 'NVIDIA',
            model: 'RTX 5070 Ti',
            price: 6299,
            platform: '',
          ),
          'ram': const PlanComponent(
            category: '内存',
            brand: '金百达',
            model: 'DDR5 6000 16G',
            price: 399,
            platform: '',
          ),
          'cooler': const PlanComponent(
            category: '散热',
            brand: '利民',
            model: '360 水冷',
            price: 299,
            platform: '',
          ),
        },
        storages: const [
          PlanComponent(
            category: '硬盘',
            brand: '致态',
            model: 'TiPlus7100 1TB',
            price: 499,
            platform: '',
          ),
        ],
      );
      final after = BuildPlan(
        id: 'p2',
        name: '降预算方案',
        components: {
          'cpu': const PlanComponent(
            category: 'CPU',
            brand: 'AMD',
            model: '锐龙 5 7500F',
            price: 980,
            platform: '',
          ),
          'gpu': const PlanComponent(
            category: '显卡',
            brand: 'NVIDIA',
            model: 'RTX 5070',
            price: 4599,
            platform: '',
          ),
          'ram': const PlanComponent(
            category: '内存',
            brand: '金百达',
            model: 'DDR5 6000 32G',
            price: 699,
            platform: '',
          ),
          'psu': const PlanComponent(
            category: '电源',
            brand: '长城',
            model: 'G7 750W',
            price: 429,
            platform: '',
          ),
        },
        storages: const [
          PlanComponent(
            category: '硬盘',
            brand: '致态',
            model: 'TiPlus7100 1TB',
            price: 499,
            platform: '',
          ),
        ],
      );

      final diff = computePlanDiff(before: before, after: after);
      expect(diff.hasChanges, isTrue);
      expect(diff.changes.map((c) => (c.slotKey, c.kind)).toList(), [
        ('cpu', PlanChangeKind.priceChanged),
        ('gpu', PlanChangeKind.replaced),
        ('ram', PlanChangeKind.replaced),
        ('psu', PlanChangeKind.added),
        ('cooler', PlanChangeKind.removed),
      ]);
      expect(diff.totalDeltaYuan, after.total.round() - before.total.round());
      expect(diff.compactSummary, contains('改动 5 项'));

      final same = computePlanDiff(before: before, after: before);
      expect(same.hasChanges, isFalse);
      expect(same.compactSummary, '配置未变动');
    });

    test('AgentChatStore 双向云端合并与墓碑过滤准确无误', () async {
      SharedPreferences.setMockInitialValues({});
      final store = AgentChatStore();
      final basePlan = BuildPlan(id: 'p1', name: '测试方案');
      final sess = AgentSessionState(
        sessionId: 'ag1_t1',
        rev: 2,
        request: const AgentRequest(budget: 6000, pref: {'aggressive'}),
        currentPlan: basePlan,
      );
      final tLocalNew = AgentChatThread(
        id: 'ag1_t1',
        title: '6000 3A',
        createdAt: 1000,
        updatedAt: 3000,
        messages: const [
          AgentChatMessage(id: 'u1', role: 'user', text: '6000 3A', createdAt: 1000),
          AgentChatMessage(id: 'a1', role: 'assistant', text: '已生成', createdAt: 2000),
        ],
        session: sess,
      );
      final tCloudOld = tLocalNew.copyWith(updatedAt: 2000);
      final tCloudOnly = AgentChatThread(
        id: 'ag1_cloud_only',
        title: '另一台设备',
        createdAt: 1500,
        updatedAt: 2500,
        messages: const [
          AgentChatMessage(id: 'u2', role: 'user', text: '500 垃圾佬', createdAt: 1500),
        ],
        session: const AgentSessionState(sessionId: 'ag1_cloud_only'),
      );
      final tDeleted = tCloudOnly.copyWith(title: '已删除');
      final deletedRec = AgentChatThread(
        id: 'ag1_del',
        title: tDeleted.title,
        createdAt: 1000,
        updatedAt: 4000,
        messages: tDeleted.messages,
        session: const AgentSessionState(sessionId: 'ag1_del'),
      );

      await store.upsert(tLocalNew);
      final loaded = await store.loadAll();
      expect(loaded, hasLength(1));
      expect(loaded.first.session.request.budget, 6000);
      expect(loaded.first.session.request.isAggressive, isTrue);

      final res = AgentChatStore.mergeWithCloud(
        local: loaded,
        cloud: [tCloudOld, tCloudOnly, deletedRec],
        pendingDeletes: const {'ag1_del'},
      );
      expect(res.merged.map((e) => e.id).toList(), ['ag1_t1', 'ag1_cloud_only']);
      expect(res.merged.first.updatedAt, 3000);
      expect(res.toUpload.map((e) => e.id).toList(), ['ag1_t1']);
    });

    testWidgets('键盘 viewInsets 变化时不触发 LiquidGlassBottomBar 无谓重建', (tester) async {
      _GlassAspectSpy.builds = 0;

      Widget wrap(double keyboardInset) {
        return MediaQuery(
          data: MediaQueryData(
            size: const Size(390, 844),
            viewInsets: EdgeInsets.only(bottom: keyboardInset),
          ),
          child: const Directionality(
            textDirection: TextDirection.ltr,
            child: _GlassAspectSpy(),
          ),
        );
      }

      await tester.pumpWidget(wrap(0));
      expect(_GlassAspectSpy.builds, 1);

      await tester.pumpWidget(wrap(120));
      await tester.pumpWidget(wrap(240));
      await tester.pumpWidget(wrap(300));
      expect(_GlassAspectSpy.builds, 1);
    });
  });

  group('动态内存行情联动与持久化测试', () {
    test('云端 DDR5 行情暴涨或回落时，全库未单独核价 DDR5 按比例联动且不误伤 DDR4', () {
      final now = DateTime(2026, 12, 21);
      final engine = PriceEngine(library: kHardwareCatalog, now: now)
        ..estimateMissing();
      final beforeDdr5 = engine.quoteOf('ram_ddr5_6800_heijue').midYuan;
      final beforeDdr4 = engine.quoteOf('ram_ddr4_3200_tiance').midYuan;

      // 模拟 DDR5 行情涨到每 GB 100 元（32GB = 3200 元）
      final rates = engine.parseCloudRamIndex({
        'DDR5': {
          'perGbFen': 10000,
          'lowPerGbFen': 9200,
          'highPerGbFen': 11000,
          'confPct': 84,
          'samples': 4,
          'source': 'web',
          'updatedAt': now.millisecondsSinceEpoch,
        },
      });
      expect(engine.applyRamMarketRates(rates), isTrue);

      final afterDdr5 = engine.quoteOf('ram_ddr5_6800_heijue').midYuan;
      final afterDdr4 = engine.quoteOf('ram_ddr4_3200_tiance').midYuan;
      expect(afterDdr5, greaterThan(beforeDdr5 * 1.25));
      expect(afterDdr4, closeTo(beforeDdr4, 1e-6));
    });

    test('单品实时内存报价会向同代际未核价基线传播行情系数，防止旧基线低价错选', () {
      final now = DateTime(2026, 12, 21);
      final engine = PriceEngine(library: kHardwareCatalog, now: now);
      final baseHeijue = engine.quoteOf('ram_ddr5_6800_heijue').midYuan;
      final baseVeng = engine.quoteOf('ram_ddr5_5600_vengeance').midYuan;

      // 假设海盗船 32GB 实时网价涨至 2 倍（3998 元），未核价的黑爵应同比例上调
      engine.mergeQuotes([
        PriceQuote.fromYuan(
          partId: 'ram_ddr5_5600_vengeance',
          midYuan: baseVeng * 2.0,
          confidence: 0.85,
          sampleCount: 3,
          source: PriceKind.web,
          updatedAt: now,
          estimated: false,
        ),
      ]);

      final updatedHeijue = engine.quoteOf('ram_ddr5_6800_heijue').midYuan;
      expect(updatedHeijue, closeTo(baseHeijue * 2.0, 20));
    });

    test('selectRefreshIds 始终为候选内存预留名额，不被 CPU/GPU 挤出核价列表', () {
      final engine = PriceEngine(
        library: kHardwareCatalog,
        now: DateTime(2026, 12, 21),
      )..estimateMissing();
      final shortlisted = [
        'cpu_r5_7500f',
        'cpu_i5_14600kf',
        'cpu_i7_14700kf',
        'cpu_r7_7800x3d',
        'gpu_rtx5060',
        'gpu_rtx5070',
        'gpu_rx9070xt',
        'gpu_rtx5070ti',
        'gpu_rtx5080',
        'ram_ddr5_6800_heijue',
        'ram_ddr4_3200_tiance',
      ];
      final refresh = engine.selectRefreshIds(
        shortlistedIds: shortlisted,
        explorationIds: const [],
      );
      expect(refresh, contains('ram_ddr5_6800_heijue'));
      expect(refresh, contains('ram_ddr4_3200_tiance'));
    });

    test('MarketPriceStore 手动校准内存行情并立即联动全站参考价与 syncRamMarket', () async {
      SharedPreferences.setMockInitialValues({});
      final store = MarketPriceStore.instance;
      await store.init(forceReload: true);

      final gw = _FakeGateway(
        ramIndex: {
          'DDR5': {
            'perGbFen': 7500, // 32GB = 2400 元
            'confPct': 82,
            'samples': 3,
            'source': 'web',
            'updatedAt': DateTime.now().millisecondsSinceEpoch,
          },
          'DDR4': {
            'perGbFen': 4500, // 16GB = 720 元
            'confPct': 80,
            'samples': 3,
            'source': 'web',
            'updatedAt': DateTime.now().millisecondsSinceEpoch,
          },
        },
      );
      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: gw,
        now: DateTime(2026, 12, 21),
      );
      final syncRes = await ctrl.syncRamMarket();
      expect(syncRes.ramRates.containsKey('DDR5'), isTrue);
      expect(store.currentDdr5_32gYuan, closeTo(2400, 5));

      // 用户手动将 DDR5 32GB 调为 1600 元后，配件选择器参考价同步回落
      await store.setManualRamBenchmark(ddr5_32gYuan: 1600, ddr4_16gYuan: 600);
      final ddr5Spec =
          kHardwareCatalog.firstWhere((e) => e.id == 'ram_ddr5_6800_heijue');
      final info = store.effectivePriceFor(ddr5Spec);
      expect(info, isNotNull);
      expect(info!.isLive, isTrue);
      expect(info.price, lessThan(1650));

      await store.clearRamRates();
    });

    test('500元垃圾佬装机（预算500块，装机炸我）0-Token 产出兼容整机，且常规预算严格隔离二手件', () async {
      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: _FakeGateway(),
        now: DateTime(2026, 12, 21),
        persistMarketCache: false,
      );
      final r500 = await ctrl.handleMessage(
        text: '预算500块，装机炸我',
        session: AgentSessionState(sessionId: 'sal_500'),
        enableCloudQuotes: false,
      );
      expect(r500.usage.llmCalls, 0);
      expect(r500.plans, isNotEmpty);
      expect(r500.plans.first.midTotalYuan, lessThanOrEqualTo(500));
      expect(r500.plans.first.compat.isHardFail, isFalse);

      // 常规 6000 元预算不得混入任何二手/洋垃圾/拆机件
      final r6000 = await ctrl.handleMessage(
        text: '预算 6000，2K 玩黑神话和 3A 单机',
        session: AgentSessionState(sessionId: 'norm_6000'),
        enableCloudQuotes: false,
      );
      expect(r6000.plans, isNotEmpty);
      final p = r6000.plans.first;
      expect(p.cpu.isSalvage, isFalse);
      expect(p.gpu?.isSalvage ?? false, isFalse);
      expect(p.motherboard.isSalvage, isFalse);
      expect(p.ram.isSalvage, isFalse);
      expect(p.storage.isSalvage, isFalse);
      expect(p.psu.isSalvage, isFalse);
      expect(p.pcCase.isSalvage, isFalse);

      // 明确禁止二手时，1500 元不能使用垃圾佬二手件
      final rBanUsed = await ctrl.handleMessage(
        text: '预算 1500，不要二手，3A',
        session: AgentSessionState(sessionId: 'ban_used'),
        enableCloudQuotes: false,
      );
      expect(rBanUsed.plans, isEmpty);
    });

    test('追问「不够激进」「显卡优先」「稳一点」0-Token 响应，且云端非常规 JSON 自动容错不丢会话', () async {
      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: _FakeGateway(),
        now: DateTime(2026, 12, 21),
        persistMarketCache: false,
      );

      // 1) 500元垃圾佬 -> 不够激进 -> 稳一点（全程 0 Token）
      final r1 = await ctrl.handleMessage(
        text: '预算500块，装机炸我',
        session: const AgentSessionState(sessionId: 'agg_500'),
        enableCloudQuotes: false,
      );
      expect(r1.hasPlans, isTrue);
      expect(r1.usage.llmCalls, 0);

      final r2 = await ctrl.handleMessage(
        text: '不够激进',
        session: r1.session,
        enableCloudQuotes: false,
      );
      expect(r2.hasPlans, isTrue);
      expect(r2.usage.llmCalls, 0);
      expect(r2.session.request.isAggressive, isTrue);
      expect(r2.plans.first.midTotalYuan, lessThanOrEqualTo(500));
      expect(r2.plans.first.useScore, greaterThanOrEqualTo(r1.plans.first.useScore));

      final r3 = await ctrl.handleMessage(
        text: '稳一点',
        session: r2.session,
        enableCloudQuotes: false,
      );
      expect(r3.hasPlans, isTrue);
      expect(r3.usage.llmCalls, 0);
      expect(r3.session.request.isAggressive, isFalse);
      expect(r3.plans.first.pcCase.id, isNot('case_salvage_openframe'));

      // 2) 常规 6000 元 3A -> 不够激进：依然 0 二手件且更贴近预算压榨性能
      final n1 = await ctrl.handleMessage(
        text: '预算 6000，2K 玩黑神话和 3A 单机',
        session: const AgentSessionState(sessionId: 'agg_6000'),
        enableCloudQuotes: false,
      );
      final n2 = await ctrl.handleMessage(
        text: '不够激进',
        session: n1.session,
        enableCloudQuotes: false,
      );
      expect(n2.hasPlans, isTrue);
      expect(n2.usage.llmCalls, 0);
      expect(n2.plans.first.midTotalYuan, lessThanOrEqualTo(6000));
      expect(n2.plans.first.useScore, greaterThanOrEqualTo(n1.plans.first.useScore));
      expect(n2.plans.first.cpu.isSalvage, isFalse);
      expect(n2.plans.first.gpu?.isSalvage ?? false, isFalse);
      expect(n2.plans.first.pcCase.isSalvage, isFalse);

      // 3) 云端 LLM 偶发返回 {"style":"aggressive"} 或空 {} 时容错且保留已有预算上下文
      final gwFallback = _FakeGateway(
        parseReplies: [
          jsonEncode({'style': 'aggressive'}),
          '{}',
        ],
      );
      final ctrlLlm = AgentController(
        library: kHardwareCatalog,
        gateway: gwFallback,
        now: DateTime(2026, 12, 21),
        persistMarketCache: false,
      );
      final l1 = await ctrlLlm.handleMessage(
        text: '预算500块，装机炸我',
        session: const AgentSessionState(sessionId: 'llm_rescue'),
        enableCloudQuotes: false,
      );
      final l2 = await ctrlLlm.handleMessage(
        text: '给我整点狠活狂野一点',
        session: l1.session,
        enableCloudQuotes: false,
      );
      expect(l2.hasPlans, isTrue);
      expect(l2.session.request.isAggressive, isTrue);

      final l3 = await ctrlLlm.handleMessage(
        text: '随便聊聊别的',
        session: l2.session,
        enableCloudQuotes: false,
      );
      expect(l3.hasPlans, isFalse);
      expect(l3.chatReply, contains('500'));
    });

    test('日常寒暄与硬件咨询自然对话：你好 0-Token 即时回复，云端聊天保留已有配置上下文', () async {
      final gw = _FakeGateway(
        parseReplies: [
          jsonEncode({'r': '这套 650W 电源带当前显卡余量充足，放心使用'}),
        ],
      );
      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: gw,
        now: DateTime(2026, 12, 24),
        persistMarketCache: false,
      );

      // 1) 打招呼「你好」0-Token 自然回应，不报无法理解
      final hi = await ctrl.handleMessage(
        text: '你好',
        session: const AgentSessionState(sessionId: 'chat_1'),
        enableCloudQuotes: false,
      );
      expect(hi.hasPlans, isFalse);
      expect(hi.usage.llmCalls, 0);
      expect(hi.chatReply, isNotNull);
      expect(hi.chatReply, contains('你好'));
      expect(hi.chatReply, isNot(contains('没太理解')));

      // 2) 配好单后再问「这套电源够不够？」，走本地事实 0-Token 回答且不丢失配置；开放式硬件咨询走云端聊天
      final built = await ctrl.handleMessage(
        text: '预算 6000，2K 玩黑神话和 3A 单机',
        session: hi.session,
        enableCloudQuotes: false,
      );
      expect(built.hasPlans, isTrue);

      final askPsu = await ctrl.handleMessage(
        text: '这套电源够不够？',
        session: built.session,
        enableCloudQuotes: false,
      );
      expect(askPsu.hasPlans, isFalse);
      expect(gw.parseCalls, 0);
      expect(askPsu.chatReply, contains('电源'));
      expect(askPsu.session.request.budget, 6000);
      expect(askPsu.session.currentPlan, isNotNull);

      final askOpen = await ctrl.handleMessage(
        text: 'DDR4 和 DDR5 游戏帧数差距大吗？',
        session: askPsu.session,
        enableCloudQuotes: false,
      );
      expect(askOpen.hasPlans, isFalse);
      expect(gw.parseCalls, 1);
      expect(askOpen.chatReply, isNotEmpty);
      expect(askOpen.session.request.budget, 6000);
      expect(askOpen.session.currentPlan, isNotNull);
    });

    test('多轮先精确指定内存再升级下限不死锁，且账号本地历史严格隔离与同毫秒增量不丢失', () async {
      // 1) 精确内存 32G -> 升级到 64G：自动清空 exactRamGb，不触发矛盾死锁
      final r1 = mergeAndValidatePatch(
        const AgentRequest(budget: 10000, weights: {'vid': 1.0}),
        const AgentPatch(setFields: {'ramExact': 32}),
      );
      expect(r1.exactRamGb, 32);
      final r2 = mergeAndValidatePatch(
        r1,
        const AgentPatch(setFields: {'ram': 64}),
      );
      expect(r2.minRamGb, 64);
      expect(r2.exactRamGb, isNull);

      // 2) 不同 uid 本地对话空间严格隔离
      SharedPreferences.setMockInitialValues({});
      final storeA = AgentChatStore(scopeUid: 'user_a');
      final storeB = AgentChatStore(scopeUid: 'user_b');
      final threadA = AgentChatThread(
        id: 'ag1_iso_a',
        title: '账号 A 隐私对话',
        createdAt: 1000,
        updatedAt: 2000,
        messages: const [
          AgentChatMessage(id: 'u1', role: 'user', text: '6000 3A', createdAt: 1000),
          AgentChatMessage(id: 'a1', role: 'assistant', text: '已生成', createdAt: 2000),
        ],
        session: const AgentSessionState(sessionId: 'ag1_iso_a'),
      );
      await storeA.upsert(threadA);
      expect(await storeA.loadAll(), hasLength(1));
      expect(await storeB.loadAll(), isEmpty);

      // 3) 同毫秒 updatedAt 且本地消息更多时，mergeWithCloud 保留待补传项
      final cloudSameMs = threadA.copyWith(messages: [threadA.messages.first]);
      final merged = AgentChatStore.mergeWithCloud(
        local: [threadA],
        cloud: [cloudSameMs],
        pendingDeletes: const {},
      );
      expect(merged.toUpload.map((e) => e.id), contains('ag1_iso_a'));
    });
  });
}

class _GlassAspectSpy extends StatelessWidget {
  const _GlassAspectSpy();

  static int builds = 0;

  @override
  Widget build(BuildContext context) {
    A11yResolver.resolveOf(context, const LiquidGlassSettings());
    MediaQuery.viewPaddingOf(context);
    builds++;
    return const SizedBox(width: 320, height: 68);
  }
}
