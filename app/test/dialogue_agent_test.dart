import 'dart:convert';

import 'package:diy_helper/agent/agent_controller.dart';
import 'package:diy_helper/agent/agent_models.dart';
import 'package:diy_helper/agent/feasibility_engine.dart';
import 'package:diy_helper/agent/rule_parser.dart';
import 'package:diy_helper/data/hardware_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

class _MockDialogueGateway implements AgentCloudGateway {
  _MockDialogueGateway({this.replies = const []});

  final List<String> replies;
  int parseCalls = 0;
  final List<Map<String, dynamic>> capturedContexts = [];

  @override
  Future<({String content, TokenUsageRecord usage})> parseIntent({
    required String text,
    required Map<String, dynamic> context,
    required String sessionId,
  }) async {
    capturedContexts.add(Map<String, dynamic>.from(context));
    final reply = replies.isEmpty
        ? '{}'
        : replies[parseCalls.clamp(0, replies.length - 1)];
    parseCalls++;
    return (
      content: reply,
      usage: const TokenUsageRecord(
        llmCalls: 1,
        promptTokens: 610,
        completionTokens: 70,
        cacheHitTokens: 450,
        cacheMissTokens: 160,
        totalTokens: 680,
      ),
    );
  }

  @override
  Future<({String content, TokenUsageRecord usage})> explainPlan({
    required Map<String, dynamic> facts,
    required String sessionId,
  }) async =>
      (content: '{}', usage: const TokenUsageRecord(llmCalls: 1));

  @override
  Future<CloudQuotesResult> fetchQuotes({
    required List<Map<String, dynamic>> items,
    bool refresh = true,
    bool includeRamIndex = false,
  }) async =>
      const CloudQuotesResult();
}

void main() {
  AgentController makeController({_MockDialogueGateway? gw}) => AgentController(
        library: kHardwareCatalog,
        gateway: gw ?? _MockDialogueGateway(),
        now: DateTime(2026, 12, 24),
        persistMarketCache: false,
      );

  group('DIYAss-Agent-1.1 15 组高难度边界回归用例', () {
    test('01 装台200的洋垃圾：0-Token 直接产出 ≤200 核显兼容整机', () async {
      final gw = _MockDialogueGateway();
      final ctrl = makeController(gw: gw);
      final res = await ctrl.handleMessage(
        text: '装台200的洋垃圾',
        session: const AgentSessionState(sessionId: 'case01'),
        enableCloudQuotes: false,
      );
      expect(gw.parseCalls, 0);
      expect(res.hasPlans, isTrue);
      expect(res.session.request.budget, 200);
      expect(res.plans.first.gpu, isNull);
      expect(res.plans.first.midTotalYuan, lessThanOrEqualTo(200));
      expect(res.plans.first.compat.isHardFail, isFalse);
    });

    test('02 50块捡台洋垃圾：保存50预算，报出最低参考门槛与准确差价，不重复问预算', () async {
      final gw = _MockDialogueGateway();
      final ctrl = makeController(gw: gw);
      final res = await ctrl.handleMessage(
        text: '50块捡台洋垃圾',
        session: const AgentSessionState(sessionId: 'case02'),
        enableCloudQuotes: false,
      );
      expect(gw.parseCalls, 0);
      expect(res.hasPlans, isFalse);
      expect(res.session.request.budget, 50);
      expect(res.session.pendingOffer, isNotNull);
      expect(res.session.pendingOffer!.baseBudget, 50);
      expect(res.session.pendingOffer!.proposedBudget, 200);
      expect(res.session.pendingOffer!.delta, 150);
      expect(res.chatReply, contains('150'));
      expect(res.chatReply, isNot(contains('请告诉我预算')));
    });

    test('03 100块装洋垃圾 -> 加100：基于已确认的100元增量到200（而非195+100）并成功出单', () async {
      final gw = _MockDialogueGateway();
      final ctrl = makeController(gw: gw);
      final r1 = await ctrl.handleMessage(
        text: '100块装洋垃圾',
        session: const AgentSessionState(sessionId: 'case03'),
        enableCloudQuotes: false,
      );
      expect(r1.session.request.budget, 100);
      expect(r1.session.pendingOffer, isNotNull);

      final r2 = await ctrl.handleMessage(
        text: '加100',
        session: r1.session,
        enableCloudQuotes: false,
      );
      expect(gw.parseCalls, 0);
      expect(r2.session.request.budget, 200);
      expect(r2.hasPlans, isTrue);
      expect(r2.plans.first.midTotalYuan, lessThanOrEqualTo(200));
    });

    test('04 100块装洋垃圾 -> 行就这套：承接待确认方案，更新预算并生成完整配置', () async {
      final gw = _MockDialogueGateway();
      final ctrl = makeController(gw: gw);
      final r1 = await ctrl.handleMessage(
        text: '100块装洋垃圾',
        session: const AgentSessionState(sessionId: 'case04'),
        enableCloudQuotes: false,
      );
      final proposed = r1.session.pendingOffer!.proposedBudget;

      final r2 = await ctrl.handleMessage(
        text: '行就这套',
        session: r1.session,
        enableCloudQuotes: false,
      );
      expect(gw.parseCalls, 0);
      expect(r2.hasPlans, isTrue);
      expect(r2.session.request.budget, proposed);
      expect(r2.session.pendingOffer, isNull);
    });

    test('05 300块捡套E5：保留 E5 平台硬要求，按 E5 真实门槛协商绝不偷偷换成 i5', () async {
      final gw = _MockDialogueGateway();
      final ctrl = makeController(gw: gw);
      final res = await ctrl.handleMessage(
        text: '300块捡套E5',
        session: const AgentSessionState(sessionId: 'case05'),
        enableCloudQuotes: false,
      );
      expect(gw.parseCalls, 0);
      expect(res.session.request.cpuModel, 'E5');
      if (res.hasPlans) {
        expect(res.plans.first.cpu.model.toUpperCase(), contains('E5'));
      } else {
        expect(res.session.pendingOffer, isNotNull);
        expect(
          res.session.pendingOffer!.plan?['cpu']?.model.toUpperCase(),
          contains('E5'),
        );
      }
    });

    test('06 给我整台400能亮机的：0-Token 提取400与基础亮机目标，核显允许且不报错', () async {
      final gw = _MockDialogueGateway();
      final ctrl = makeController(gw: gw);
      final res = await ctrl.handleMessage(
        text: '给我整台400能亮机的',
        session: const AgentSessionState(sessionId: 'case06'),
        enableCloudQuotes: false,
      );
      expect(gw.parseCalls, 0);
      expect(res.hasPlans, isTrue);
      expect(res.session.request.budget, 400);
      expect(res.plans.first.midTotalYuan, lessThanOrEqualTo(400));
    });

    test('07 500块洋垃圾，想玩网游：映射电竞用途并配独显，不锁死纯核显亮机', () async {
      final gw = _MockDialogueGateway();
      final ctrl = makeController(gw: gw);
      final res = await ctrl.handleMessage(
        text: '500块洋垃圾，想玩网游',
        session: const AgentSessionState(sessionId: 'case07'),
        enableCloudQuotes: false,
      );
      expect(gw.parseCalls, 0);
      expect(res.hasPlans, isTrue);
      expect(res.session.request.weights['es'], closeTo(1.0, 1e-6));
      expect(res.plans.first.gpu, isNotNull);
      expect(res.plans.first.midTotalYuan, lessThanOrEqualTo(500));
    });

    test('08 原始翻车案例全链路：你好 -> 装台200的洋垃圾 -> ？ -> 我已经说了呀（全程 0-Token、0 失忆、无方括号）', () async {
      final gw = _MockDialogueGateway();
      final ctrl = makeController(gw: gw);
      var s = const AgentSessionState(sessionId: 'case08');

      final r1 = await ctrl.handleMessage(text: '你好', session: s, enableCloudQuotes: false);
      expect(r1.chatReply, contains('你好'));
      s = r1.session;

      final r2 = await ctrl.handleMessage(text: '装台200的洋垃圾', session: s, enableCloudQuotes: false);
      expect(r2.hasPlans, isTrue);
      expect(r2.plans.first.midTotalYuan, lessThanOrEqualTo(200));
      s = r2.session;

      final r3 = await ctrl.handleMessage(text: '？', session: s, enableCloudQuotes: false);
      expect(r3.chatReply, isNotNull);
      expect(r3.chatReply, isNot(contains('[')));
      expect(r3.chatReply, isNot(contains('请说明')));
      s = r3.session;

      final r4 = await ctrl.handleMessage(text: '我已经说了呀', session: s, enableCloudQuotes: false);
      expect(r4.chatReply, isNotNull);
      expect(r4.chatReply, contains('200'));
      expect(r4.chatReply, isNot(contains('[')));
      expect(gw.parseCalls, 0);
    });

    test('09 200元洋垃圾 -> 必须带独显：保留200，报出独显门槛与差价，绝不偷偷切核显', () async {
      final gw = _MockDialogueGateway();
      final ctrl = makeController(gw: gw);
      final r1 = await ctrl.handleMessage(
        text: '200元洋垃圾',
        session: const AgentSessionState(sessionId: 'case09'),
        enableCloudQuotes: false,
      );
      expect(r1.hasPlans, isTrue);

      final r2 = await ctrl.handleMessage(
        text: '必须带独显',
        session: r1.session,
        enableCloudQuotes: false,
      );
      expect(gw.parseCalls, 0);
      expect(r2.hasPlans, isFalse);
      expect(r2.session.request.budget, 200);
      expect(r2.session.pendingOffer, isNotNull);
      expect(r2.session.pendingOffer!.route, 'dgpu');
      expect(r2.session.pendingOffer!.proposedBudget, greaterThan(200));
    });

    test('10 200元洋垃圾 -> 那独显呢 -> 加100：原预算仍200，加100到300且能出独显方案', () async {
      final gw = _MockDialogueGateway();
      final ctrl = makeController(gw: gw);
      final r1 = await ctrl.handleMessage(
        text: '200元洋垃圾',
        session: const AgentSessionState(sessionId: 'case10'),
        enableCloudQuotes: false,
      );
      final r2 = await ctrl.handleMessage(
        text: '那独显呢',
        session: r1.session,
        enableCloudQuotes: false,
      );
      expect(r2.session.request.budget, 200);
      expect(r2.chatReply, contains('独显'));

      final r3 = await ctrl.handleMessage(
        text: '加100',
        session: r2.session,
        enableCloudQuotes: false,
      );
      expect(gw.parseCalls, 0);
      expect(r3.session.request.budget, 300);
      expect(r3.hasPlans, isTrue);
      expect(r3.plans.first.midTotalYuan, lessThanOrEqualTo(300));
    });

    test('11 200元洋垃圾 -> 你好 -> 这个CPU怎么样 -> 换成300预算：闲聊与事实问答不清空方案', () async {
      final gw = _MockDialogueGateway();
      final ctrl = makeController(gw: gw);
      final r1 = await ctrl.handleMessage(
        text: '200元洋垃圾',
        session: const AgentSessionState(sessionId: 'case11'),
        enableCloudQuotes: false,
      );
      final cpuModel = r1.plans.first.cpu.model;

      final r2 = await ctrl.handleMessage(
        text: '你好',
        session: r1.session,
        enableCloudQuotes: false,
      );
      expect(r2.session.currentPlan, isNotNull);

      final r3 = await ctrl.handleMessage(
        text: '这个CPU怎么样',
        session: r2.session,
        enableCloudQuotes: false,
      );
      expect(r3.chatReply, contains(cpuModel));

      final r4 = await ctrl.handleMessage(
        text: '换成300预算',
        session: r3.session,
        enableCloudQuotes: false,
      );
      expect(gw.parseCalls, 0);
      expect(r4.session.request.budget, 300);
      expect(r4.hasPlans, isTrue);
    });

    test('12 200元整机，不要二手，也不要核显：严格遵守全新+独显硬约束，绝不套用二手200门槛', () async {
      final gw = _MockDialogueGateway();
      final ctrl = makeController(gw: gw);
      final res = await ctrl.handleMessage(
        text: '200元整机，不要二手，也不要核显',
        session: const AgentSessionState(sessionId: 'case12'),
        enableCloudQuotes: false,
      );
      expect(gw.parseCalls, 0);
      expect(res.hasPlans, isFalse);
      expect(res.session.request.ban, containsAll(['used', 'igpu']));
      expect(res.session.pendingOffer, isNotNull);
      expect(res.session.pendingOffer!.proposedBudget, greaterThan(1500));
    });

    test('13 云端旧版V3返回 b:200 + 数组q + 未知pref：部分挽救合法字段、忽略重复问预算、绝无方括号', () async {
      final gw = _MockDialogueGateway(
        replies: [
          jsonEncode({
            'b': 200,
            'add': {
              'pref': ['salvage', 'unknown_magic_tag'],
            },
            'q': ['请说明你的装机需求，例如预算。'],
          }),
        ],
      );
      final ctrl = makeController(gw: gw);
      final res = await ctrl.handleMessage(
        text: '我想看看200块能不能勉强攒个老古董',
        session: const AgentSessionState(sessionId: 'case13'),
        enableCloudQuotes: false,
      );
      expect(res.hasPlans, isTrue);
      expect(res.session.request.budget, 200);
      expect(res.plans.first.midTotalYuan, lessThanOrEqualTo(200));
      expect(res.explanation?.why, isNot(contains('[')));
      expect(res.explanation?.why, isNot(contains('。')));
    });

    test('14 200W电源够吗？我预算其实是5000：绝不把200W误判为预算200', () async {
      final ev = LocalRuleParser.extractEvidence('200W电源够吗？我预算其实是5000');
      expect(ev.budget, 5000);

      final gw = _MockDialogueGateway(
        replies: [
          jsonEncode({
            'i': 'B',
            'p': {
              'b': 5000,
              'r': '200W电源对5000元独显主机肯定不够，我先按5000元给你配一套带足够电源余量的方案',
            },
          }),
        ],
      );
      final ctrl = makeController(gw: gw);
      final res = await ctrl.handleMessage(
        text: '200W电源够吗？我预算其实是5000',
        session: const AgentSessionState(sessionId: 'case14'),
        enableCloudQuotes: false,
      );
      expect(res.hasPlans, isTrue);
      expect(res.session.request.budget, 5000);
      expect(res.plans.first.psu.psuWatts ?? 0, greaterThanOrEqualTo(400));
    });

    test('15 100元洋垃圾 -> 加100 -> 重放同turnId -> ？ -> 我已经说了呀：增量只执行一次且无重复加钱', () async {
      final gw = _MockDialogueGateway();
      final ctrl = makeController(gw: gw);
      final r1 = await ctrl.handleMessage(
        text: '100块装洋垃圾',
        session: const AgentSessionState(sessionId: 'case15'),
        turnId: 't1',
        enableCloudQuotes: false,
      );
      final r2 = await ctrl.handleMessage(
        text: '加100',
        session: r1.session,
        turnId: 't2',
        enableCloudQuotes: false,
      );
      expect(r2.session.request.budget, 200);

      // 重放同一 turnId t2：严禁再加一次 100
      final r2Dup = await ctrl.handleMessage(
        text: '加100',
        session: r2.session,
        turnId: 't2',
        enableCloudQuotes: false,
      );
      expect(r2Dup.session.request.budget, 200);

      final r3 = await ctrl.handleMessage(
        text: '？',
        session: r2Dup.session,
        turnId: 't3',
        enableCloudQuotes: false,
      );
      final r4 = await ctrl.handleMessage(
        text: '我已经说了呀',
        session: r3.session,
        turnId: 't4',
        enableCloudQuotes: false,
      );
      expect(r4.session.request.budget, 200);
      expect(gw.parseCalls, 0);
    });

    test('故障注入：未知硬约束不静默放宽、全角数字兼容、FeasibilityEngine-Optimizer 不变量', () async {
      // 1) 全角数字「装一台５０元的洋垃圾」
      final gw = _MockDialogueGateway();
      final ctrl = makeController(gw: gw);
      final fw = await ctrl.handleMessage(
        text: '装一台５０元的洋垃圾',
        session: const AgentSessionState(sessionId: 'fault_fw'),
        enableCloudQuotes: false,
      );
      expect(fw.session.request.budget, 50);
      expect(fw.session.pendingOffer, isNotNull);

      // 2) 未知 must 硬要求：保留合法预算并精准澄清，绝不静默丢弃硬约束直接出单
      final gwBadMust = _MockDialogueGateway(
        replies: [
          jsonEncode({
            'i': 'B',
            'p': {
              'b': 200,
              'add': {
                'must': ['quantum_gpu_xyz'],
              },
            },
          }),
        ],
      );
      final ctrlBad = makeController(gw: gwBadMust);
      final badRes = await ctrlBad.handleMessage(
        text: '预算200必须带量子加速卡',
        session: const AgentSessionState(sessionId: 'fault_must'),
        enableCloudQuotes: false,
      );
      expect(badRes.hasPlans, isFalse);
      expect(badRes.session.request.budget, 200);
      expect(badRes.clarification, contains('quantum_gpu_xyz'));

      // 3) 不变量：FeasibilityEngine 测出的最低核显预算，交给 handleMessage 必有可行方案
      final floors = FeasibilityEngine.computeFloors(
        req: const AgentRequest(budget: 200, pref: {'salvage'}),
        index: ctrl.index,
        prices: ctrl.priceEngine,
      );
      expect(floors.minIgpu, isNotNull);
      expect(floors.minDgpu, isNotNull);
      final exactFloorRes = await ctrl.handleMessage(
        text: '装台${floors.minIgpu!.midYuan}的洋垃圾',
        session: const AgentSessionState(sessionId: 'inv_floor'),
        enableCloudQuotes: false,
      );
      expect(exactFloorRes.hasPlans, isTrue);
      expect(
        exactFloorRes.plans.first.midTotalYuan,
        lessThanOrEqualTo(floors.minIgpu!.midYuan),
      );
    });

    test('高预算减少预算防无感回退：11000/15000 减500必实质降价换配，连续降价单调递减，绝对改预算给出透明说明', () async {
      final gw = _MockDialogueGateway();
      final ctrl = makeController(gw: gw);

      // 1) 多组高预算（实际总价本就低于 10500）说「减少500预算」均不得返回原价原配置
      for (final initPrompt in const [
        '预算11000',
        '预算11000，高帧率打CS2和无畏契约',
        '预算11000，2K玩3A，换N卡',
        '预算15000，4K玩3A',
      ]) {
        final r1 = await ctrl.handleMessage(
          text: initPrompt,
          session: const AgentSessionState(sessionId: 'hi_cut'),
          enableCloudQuotes: false,
        );
        expect(r1.hasPlans, isTrue, reason: initPrompt);
        final p1 = r1.plans.first;

        final r2 = await ctrl.handleMessage(
          text: '减少500预算',
          session: r1.session,
          enableCloudQuotes: false,
        );
        expect(r2.hasPlans, isTrue, reason: initPrompt);
        final p2 = r2.plans.first;
        expect(p2.planKey, isNot(p1.planKey), reason: '不应原配置不变：$initPrompt');
        expect(
          p1.midTotalYuan - p2.midTotalYuan,
          greaterThanOrEqualTo(400),
          reason: '降幅过小：$initPrompt',
        );
        expect(p2.compat.isHardFail, isFalse);
        expect(p2.midTotalYuan, lessThanOrEqualTo(r2.session.request.maxBudget));
      }

      // 2) 连续 3 次「减少500预算」单调递减，之后「换回上一套」可准确回退
      var sess = const AgentSessionState(sessionId: 'hi_chain');
      var turn = await ctrl.handleMessage(
        text: '预算11000',
        session: sess,
        enableCloudQuotes: false,
      );
      sess = turn.session;
      var prevYuan = turn.plans.first.midTotalYuan.round();
      for (var i = 0; i < 3; i++) {
        turn = await ctrl.handleMessage(
          text: '减少500预算',
          session: sess,
          enableCloudQuotes: false,
        );
        sess = turn.session;
        final curYuan = turn.plans.first.midTotalYuan.round();
        expect(curYuan, lessThan(prevYuan));
        prevYuan = curYuan;
      }
      final reverted = await ctrl.handleMessage(
        text: '换回上一套',
        session: sess,
        enableCloudQuotes: false,
      );
      expect(reverted.hasPlans, isTrue);
      expect(reverted.session.request.budget, 10000);

      // 3) 显式绝对改预算「预算改成10500」：若原配置已在新预算内且最优，给出明确说明而不糊弄用户
      final es1 = await ctrl.handleMessage(
        text: '预算11000，高帧率打CS2和无畏契约',
        session: const AgentSessionState(sessionId: 'hi_abs'),
        enableCloudQuotes: false,
      );
      final es2 = await ctrl.handleMessage(
        text: '预算改成10500',
        session: es1.session,
        enableCloudQuotes: false,
      );
      expect(es2.session.request.budget, 10500);
      expect(es2.explanation?.why, contains('10500'));
      expect(gw.parseCalls, 0);

      // 4) 复杂语句走云端且云端把相对降价改写为绝对 b:10500 时，依然识别相对降价并实质降价
      final gwCloudCut = _MockDialogueGateway(
        replies: [
          jsonEncode({
            'i': 'B',
            'p': {'b': 10500},
          }),
        ],
      );
      final ctrlCloud = makeController(gw: gwCloudCut);
      final c1 = await ctrlCloud.handleMessage(
        text: '预算11000，高帧率打CS2和无畏契约',
        session: const AgentSessionState(sessionId: 'hi_cloud_cut'),
        enableCloudQuotes: false,
      );
      final c2 = await ctrlCloud.handleMessage(
        text: '降500，别影响游戏',
        session: c1.session,
        enableCloudQuotes: false,
      );
      expect(gwCloudCut.parseCalls, 1);
      expect(c2.hasPlans, isTrue);
      expect(c2.plans.first.planKey, isNot(c1.plans.first.planKey));
      expect(c2.plans.first.midTotalYuan, lessThan(c1.plans.first.midTotalYuan));

      // 5) 常见口语增减预算 0-Token 解析
      final s11k = const AgentSessionState(
        sessionId: 'p',
        request: AgentRequest(budget: 11000),
      );
      expect(LocalRuleParser.tryParseFully('把预算减少500', s11k)?.budgetDelta, -500);
      expect(LocalRuleParser.tryParseFully('预算再减少500', s11k)?.budgetDelta, -500);
      expect(LocalRuleParser.tryParseFully('减少500的预算', s11k)?.budgetDelta, -500);
      expect(LocalRuleParser.tryParseFully('砍500预算', s11k)?.budgetDelta, -500);
      expect(LocalRuleParser.tryParseFully('把预算提高500', s11k)?.budgetDelta, 500);
    });
  });
}
