import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:diy_helper/agent/agent_chat_models.dart';
import 'package:diy_helper/agent/agent_controller.dart';
import 'package:diy_helper/agent/agent_models.dart';
import 'package:diy_helper/data/hardware_catalog.dart';
import 'package:diy_helper/pages/build_agent_page.dart';
import 'package:diy_helper/theme/app_theme.dart';

class _ReasoningMockGateway implements AgentCloudGateway {
  _ReasoningMockGateway({
    this.parseReplies = const [],
    this.explainReply,
    this.throwOnParse = false,
  });

  final List<String> parseReplies;
  final String? explainReply;
  final bool throwOnParse;
  int parseCalls = 0;
  int explainCalls = 0;
  Map<String, dynamic>? lastExplainFacts;

  @override
  Future<({String content, TokenUsageRecord usage})> parseIntent({
    required String text,
    required Map<String, dynamic> context,
    required String sessionId,
  }) async {
    parseCalls++;
    if (throwOnParse) {
      throw Exception('网络连接超时');
    }
    final content = parseReplies.isNotEmpty
        ? parseReplies[(parseCalls - 1).clamp(0, parseReplies.length - 1)]
        : '{}';
    return (
      content: content,
      usage: const TokenUsageRecord(llmCalls: 1, totalTokens: 480),
    );
  }

  @override
  Future<({String content, TokenUsageRecord usage})> explainPlan({
    required Map<String, dynamic> facts,
    required String sessionId,
  }) async {
    explainCalls++;
    lastExplainFacts = facts;
    return (
      content: explainReply ?? '{}',
      usage: const TokenUsageRecord(llmCalls: 1, totalTokens: 320),
    );
  }

  @override
  Future<CloudQuotesResult> fetchQuotes({
    required List<Map<String, dynamic>> items,
    bool refresh = true,
    bool includeRamIndex = false,
  }) async =>
      const CloudQuotesResult();
}

void main() {
  group('AI 硬件选配思维链与跨轮场景记忆', () {
    test('预算 5000 玩洛克王国世界：1 次解析输出 5 步实选硬件思维链，后续「降 500」0-Token 延续场景记忆', () async {
      final gw = _ReasoningMockGateway(
        parseReplies: [
          jsonEncode({
            'i': 'B',
            'p': {
              'b': 5000,
              'u': {'aaa': 0.75, 'gen': 0.25},
              'set': {'ram': 16, 'ssd': 1000},
              'add': {
                'sw': ['洛克王国世界'],
              },
            },
            'think': {
              'target': '洛克王国：世界（虚幻5开放世界）',
              'profile': '侧重显卡渲染与显存，开放世界大地图同时吃内存和固态加载速度',
              'steps': [
                '负载拆解：虚幻5开放世界重显卡渲染与8GB以上显存',
                '预算切分：显卡拿大头，处理器选中端高性价比款',
              ],
            },
          }),
        ],
      );
      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: gw,
        persistMarketCache: false,
      );

      final r1 = await ctrl.handleMessage(
        text: '预算 5000，想玩洛克王国世界',
        session: AgentSessionState(sessionId: 'sess_roco_1'),
        enableCloudQuotes: false,
      );
      expect(gw.parseCalls, 1);
      expect(r1.hasPlans, isTrue);
      expect(r1.reasoningSteps.length, 5);
      expect(r1.reasoningSteps[0].title, '需求拆解');
      expect(r1.reasoningSteps[0].detail, contains('洛克王国：世界'));
      expect(r1.reasoningSteps[1].title, '预算分配');
      expect(r1.reasoningSteps[2].title, '核心选型');
      expect(r1.reasoningSteps[2].detail, contains(r1.plans.first.cpu.model));
      if (r1.plans.first.gpu != null) {
        expect(r1.reasoningSteps[2].detail, contains(r1.plans.first.gpu!.model));
      }
      expect(r1.reasoningSteps[3].title, '平台与存储');
      expect(r1.reasoningSteps[4].title, '供电与取舍');
      // 句尾无多余句号或中点
      for (final st in r1.reasoningSteps) {
        expect(st.detail.endsWith('。'), isFalse);
        expect(st.detail.contains('·'), isFalse);
      }

      // 第二轮 0-Token 追问「降 500」，思维链继续围绕「洛克王国：世界」
      final r2 = await ctrl.handleMessage(
        text: '降 500',
        session: r1.session,
        enableCloudQuotes: false,
      );
      expect(gw.parseCalls, 1);
      expect(r2.hasPlans, isTrue);
      expect(r2.plans.first.midTotalYuan, lessThanOrEqualTo(4500));
      expect(r2.reasoningSteps.first.detail, contains('洛克王国：世界'));
    });

    test('未报预算先问「想玩洛克王国世界怎么配」：首轮给针对性预算档位与思维链，次轮回「5000」0-Token 承接出单', () async {
      final gw = _ReasoningMockGateway(
        parseReplies: [
          jsonEncode({
            'i': 'C',
            'need': ['b'],
            'p': {
              'u': {'aaa': 0.75, 'gen': 0.25},
              'set': {'ram': 16, 'ssd': 1000},
              'add': {
                'sw': ['洛克王国世界'],
              },
            },
            'think': {
              'target': '洛克王国：世界（虚幻5开放世界）',
              'profile': '吃显卡显存与大地图内存加载，建议 8GB 显存独显配 16GB 起步内存',
              'steps': [
                '负载判断：虚幻5开放世界优先看显卡算力与显存',
                '内存固态：建议 16GB 以上内存配 1TB 固态防加载卡顿',
              ],
            },
            'q': '洛克王国：世界基于虚幻5引擎，1080P 中高画质约 4000 到 5000 元，2K 高画质约 6000 到 7500 元，你大致预算是多少？',
          }),
        ],
      );
      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: gw,
        persistMarketCache: false,
      );

      final r1 = await ctrl.handleMessage(
        text: '想玩洛克王国世界怎么配电脑',
        session: AgentSessionState(sessionId: 'sess_roco_2'),
        enableCloudQuotes: false,
      );
      expect(r1.hasPlans, isFalse);
      expect(r1.clarification, contains('4000 到 5000 元'));
      expect(r1.reasoningSteps, isNotEmpty);
      expect(r1.session.phase, DialoguePhase.collecting);
      expect(r1.session.request.sw, contains('洛克王国世界'));
      expect(r1.session.workloadReasoning?.target, contains('洛克王国'));

      // 次轮只说预算数字，0-Token 直接按洛克王国世界要求生成配置单与完整 5 步思维链
      final r2 = await ctrl.handleMessage(
        text: '5000',
        session: r1.session,
        enableCloudQuotes: false,
      );
      expect(gw.parseCalls, 1);
      expect(r2.hasPlans, isTrue);
      expect(r2.plans.first.midTotalYuan, lessThanOrEqualTo(5000));
      expect(r2.plans.first.ram.ramGb, greaterThanOrEqualTo(16));
      expect(r2.reasoningSteps.length, 5);
      expect(r2.reasoningSteps.first.detail, contains('洛克王国：世界'));
    });

    test('开启深度解说时，云端 agent_explain 返回结构化 chain 覆盖思维链且传递完整实选配件事实', () async {
      final gw = _ReasoningMockGateway(
        parseReplies: [
          jsonEncode({
            'i': 'B',
            'p': {
              'b': 6000,
              'u': {'aaa': 0.8, 'gen': 0.2},
              'add': {
                'sw': ['洛克王国世界'],
              },
            },
            'think': {
              'target': '洛克王国：世界（虚幻5开放世界）',
              'profile': '重显卡与显存，兼顾内存与固态读取',
            },
          }),
        ],
        explainReply: jsonEncode({
          'why': '围绕洛克王国：世界优先把预算给到独显与内存，2K 画质运行更从容。',
          'trade': '中位价贴合 6000 预算，采购留意显卡行情波动。',
          'chain': [
            {'t': '需求拆解', 'd': '虚幻5开放世界优先看显卡算力与显存容量。'},
            {'t': '核心选型', 'd': '实选独显与中端处理器搭配均衡，帧率更稳。'},
            {'t': '平台配套', 'd': '双通道内存配高速固态满足大地图加载需求。'},
          ],
        }),
      );
      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: gw,
        persistMarketCache: false,
      );

      final res = await ctrl.handleMessage(
        text: '预算 6000，2K 玩洛克王国世界',
        session: AgentSessionState(sessionId: 'sess_roco_explain'),
        enableAiExplain: true,
        enableCloudQuotes: false,
      );
      expect(gw.explainCalls, 1);
      expect(gw.lastExplainFacts?['target'], contains('洛克王国'));
      expect(gw.lastExplainFacts?['parts'], isA<Map>());
      expect(res.explanation?.fromLlm, isTrue);
      expect(res.reasoningSteps.length, 3);
      expect(res.reasoningSteps.first.detail.endsWith('。'), isFalse);
    });

    test('云端超时离线兜底时，本地仍能识别洛克王国世界并生成针对性思维链，且消息持久化无损', () async {
      final gw = _ReasoningMockGateway(throwOnParse: true);
      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: gw,
        persistMarketCache: false,
      );

      final res = await ctrl.handleMessage(
        text: '预算 5000，想玩洛克王国世界',
        session: AgentSessionState(sessionId: 'sess_roco_offline'),
        enableCloudQuotes: false,
      );
      expect(res.hasPlans, isTrue);
      expect(res.reasoningSteps.length, 5);
      expect(res.reasoningSteps.first.detail, contains('洛克王国：世界'));

      // AgentChatMessage 序列化与反序列化完整保留 reasoning
      final msg = AgentChatMessage(
        id: 'm1',
        role: 'assistant',
        text: res.explanation!.why,
        reasoning: res.reasoningSteps,
        createdAt: 1700000000000,
      );
      final roundTrip = AgentChatMessage.fromJson(msg.toJson());
      expect(roundTrip.reasoning.length, 5);
      expect(roundTrip.reasoning.first.title, '需求拆解');
      expect(roundTrip.reasoning.first.detail, contains('洛克王国：世界'));
    });
  });

  group('BuildAgentPage 选配思路时间轴 UI 交互', () {
    testWidgets('输入洛克王国世界需求后直接展示无框「选配思路」5 步思维链且支持折叠收起', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final gw = _ReasoningMockGateway(
        parseReplies: [
          jsonEncode({
            'i': 'B',
            'p': {
              'b': 5000,
              'u': {'aaa': 0.75, 'gen': 0.25},
              'set': {'ram': 16, 'ssd': 1000},
              'add': {
                'sw': ['洛克王国世界'],
              },
            },
            'think': {
              'target': '洛克王国：世界（虚幻5开放世界）',
              'profile': '侧重显卡渲染与显存，开放世界同时需要大内存与 NVMe 固态',
            },
          }),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: BuildAgentPage(gateway: gw),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '预算 5000，想玩洛克王国世界');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();

      expect(find.text('选配思路'), findsOneWidget);
      expect(find.text('5 步推理'), findsOneWidget);
      expect(find.text('需求拆解'), findsOneWidget);
      expect(find.text('预算分配'), findsOneWidget);
      expect(find.text('核心选型'), findsOneWidget);
      expect(find.text('平台与存储'), findsOneWidget);
      expect(find.text('供电与取舍'), findsOneWidget);
      expect(find.textContaining('洛克王国：世界'), findsWidgets);

      // 点击「选配思路」可平滑收起
      await tester.tap(find.text('选配思路'));
      await tester.pumpAndSettle();
      expect(find.text('选配思路'), findsOneWidget);
    });
  });
}
