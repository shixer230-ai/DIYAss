import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;

import '../ai/build_agent.dart' show AgentUpgradeRequiredException, parseAgentJson;
import '../analysis/hardware_matcher.dart' show registerImmutableMatchIndex;
import '../analysis/radar_axis.dart';
import '../cloud/auth_service.dart';
import '../cloud/cloud_app.dart';
import '../models/build_plan.dart';
import '../models/hardware_spec.dart';
import '../storage/market_price_store.dart';
import '../utils/json_safe.dart';
import 'agent_models.dart';
import 'build_optimizer.dart';
import 'compat_filter.dart';
import 'feasibility_engine.dart';
import 'plan_ranker.dart';
import 'price_engine.dart';
import 'rule_parser.dart';

/// 单步透明执行轨迹类型
enum TraceStepKind {
  parse,
  catalog,
  optimize,
  quotes,
  explain,
  done,
}

/// 展示给用户的单步执行记录
class AgentTraceStep {
  const AgentTraceStep({
    required this.kind,
    required this.title,
    required this.detail,
  });

  final TraceStepKind kind;
  final String title;
  final String detail;
}

/// 方案解释文案（本地模板 0-token 生成，或可选由 LLM 润色）
class PlanExplanation {
  const PlanExplanation({
    required this.why,
    required this.trade,
    required this.highlights,
    required this.fromLlm,
  });

  final String why;
  final String trade;
  final List<String> highlights;
  final bool fromLlm;
}

/// 单轮智能体执行结果（含 1~3 套差异化方案、自然对话回复、Token 用量与新会话状态）
class AgentTurnResult {
  const AgentTurnResult({
    required this.session,
    required this.plans,
    required this.explanation,
    required this.traces,
    required this.usage,
    required this.evaluatedCount,
    this.chatReply,
    this.clarification,
    this.shortfallHint,
  });

  final AgentSessionState session;
  final List<RankedPlan> plans;
  final PlanExplanation? explanation;
  final List<AgentTraceStep> traces;
  final TokenUsageRecord usage;
  final int evaluatedCount;
  final String? chatReply;
  final String? clarification;
  final String? shortfallHint;

  bool get hasPlans => plans.isNotEmpty;
}

/// 云端 mode:'quotes' 返回的批量多轨报价、内存代际指数与全品类分组大盘指数
class CloudQuotesResult {
  const CloudQuotesResult({
    this.quotes = const [],
    this.quotesV2 = const [],
    this.ramIndex = const {},
    this.marketIndexes = const {},
    this.usage,
  });

  final List<dynamic> quotes;
  final List<dynamic> quotesV2;
  final Map<String, dynamic> ramIndex;
  final Map<String, dynamic> marketIndexes;
  final TokenUsageRecord? usage;
}

/// 可选众包行情反馈接口（与 AgentCloudGateway 解耦，零破坏测试桩）
abstract class PriceFeedbackGateway {
  Future<bool> submitPriceFeedback({
    required String sku,
    required String category,
    required String model,
    required PriceTrack track,
    required double priceYuan,
    String channel = 'other',
    DateTime? orderDate,
  });
}

/// 云端通信抽象层（解耦 CloudBase，便于单测与离线回归）
abstract class AgentCloudGateway {
  Future<({String content, TokenUsageRecord usage})> parseIntent({
    required String text,
    required Map<String, dynamic> context,
    required String sessionId,
  });

  Future<({String content, TokenUsageRecord usage})> explainPlan({
    required Map<String, dynamic> facts,
    required String sessionId,
  });

  Future<CloudQuotesResult> fetchQuotes({
    required List<Map<String, dynamic>> items,
    bool refresh = true,
    bool includeRamIndex = false,
  });
}

/// 生产环境网关：统一走单云函数 aiChat 的低 Token 多 mode 通道
class CloudAgentGateway implements AgentCloudGateway, PriceFeedbackGateway {
  const CloudAgentGateway();

  @override
  Future<({String content, TokenUsageRecord usage})> parseIntent({
    required String text,
    required Map<String, dynamic> context,
    required String sessionId,
  }) async {
    if (!CloudApp.isReady) {
      throw Exception('云端服务暂时不可用，请稍后重试');
    }
    final res = await CloudApp.app.callFunction(
      name: 'aiChat',
      data: {
        'v': 4,
        'mode': 'agent_parse',
        'sessionId': sessionId,
        'data': {
          't': text,
          if (context.isNotEmpty) 'c': context,
        },
      },
    );
    final map = _extractMap(res);
    if (_agentVersion(map) < 3) {
      throw const AgentUpgradeRequiredException();
    }
    final content = asString(map['content']).trim();
    if (content.isEmpty) throw Exception('AI 未返回内容，请重试');
    final usageMap = map['usage'] is Map
        ? Map<String, dynamic>.from(map['usage'] as Map)
        : null;
    return (content: content, usage: TokenUsageRecord.fromApiJson(usageMap));
  }

  @override
  Future<({String content, TokenUsageRecord usage})> explainPlan({
    required Map<String, dynamic> facts,
    required String sessionId,
  }) async {
    if (!CloudApp.isReady) {
      throw Exception('云端服务暂时不可用，请稍后重试');
    }
    final res = await CloudApp.app.callFunction(
      name: 'aiChat',
      data: {
        'v': 4,
        'mode': 'agent_explain',
        'sessionId': sessionId,
        'data': facts,
      },
    );
    final map = _extractMap(res);
    if (_agentVersion(map) < 3) {
      throw const AgentUpgradeRequiredException();
    }
    final content = asString(map['content']).trim();
    if (content.isEmpty) throw Exception('AI 未返回解说');
    final usageMap = map['usage'] is Map
        ? Map<String, dynamic>.from(map['usage'] as Map)
        : null;
    return (content: content, usage: TokenUsageRecord.fromApiJson(usageMap));
  }

  @override
  Future<CloudQuotesResult> fetchQuotes({
    required List<Map<String, dynamic>> items,
    bool refresh = true,
    bool includeRamIndex = false,
  }) async {
    if (!CloudApp.isReady ||
        !AuthService.instance.isLoggedIn ||
        (items.isEmpty && !includeRamIndex)) {
      return const CloudQuotesResult();
    }
    try {
      final res = await CloudApp.app.callFunction(
        name: 'aiChat',
        data: {
          'v': 2,
          'mode': 'quotes',
          'data': {
            'items': items,
            'region': 'CN',
            'condition': 'new',
            'refresh': refresh,
            'includeRamIndex': includeRamIndex,
            'includeMarketIndexes': true,
          },
        },
      );
      final map = _extractMap(res);
      if (_agentVersion(map) < 3) return const CloudQuotesResult();
      final rawRamIdx = map['ramIndex'] is Map
          ? Map<String, dynamic>.from(map['ramIndex'] as Map)
          : const <String, dynamic>{};
      final rawMarketIdx = map['marketIndexes'] is Map
          ? Map<String, dynamic>.from(map['marketIndexes'] as Map)
          : const <String, dynamic>{};
      final usageMap = map['usage'] is Map
          ? Map<String, dynamic>.from(map['usage'] as Map)
          : null;
      return CloudQuotesResult(
        quotes: asList(map['q']),
        quotesV2: asList(map['q2']),
        ramIndex: rawRamIdx,
        marketIndexes: rawMarketIdx,
        usage: usageMap == null ? null : TokenUsageRecord.fromApiJson(usageMap),
      );
    } catch (_) {
      return const CloudQuotesResult();
    }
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
    if (!CloudApp.isReady || !AuthService.instance.isLoggedIn) return false;
    try {
      final res = await CloudApp.app.callFunction(
        name: 'aiChat',
        data: {
          'v': 2,
          'mode': 'price_feedback',
          'data': {
            'sku': sku,
            'category': category,
            'model': model,
            'track': track.wire,
            'priceYuan': priceYuan,
            'channel': channel,
            'sourceKind': 'manual',
            if (orderDate != null)
              'orderDateMs': orderDate.millisecondsSinceEpoch,
          },
        },
      );
      final map = _extractMap(res);
      return map['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  int _agentVersion(Map<String, dynamic> map) =>
      map['agentVersion'] is num ? (map['agentVersion'] as num).toInt() : 0;

  Map<String, dynamic> _extractMap(dynamic res) {
    if (!res.isSuccess) {
      throw Exception(res.message ?? '云端服务暂时不可用');
    }
    Map<String, dynamic>? map;
    final result = res.result;
    if (result is Map) {
      map = Map<String, dynamic>.from(result);
    } else if (result is String) {
      try {
        map = jsonDecode(result) as Map<String, dynamic>;
      } catch (_) {}
    }
    if (map == null) throw Exception('云端返回格式异常，请重试');
    final quotaMap = map['agentQuota'];
    if (quotaMap is Map && quotaMap['isDonator'] is bool) {
      unawaited(
        AuthService.instance.syncDonatorFromServer(quotaMap['isDonator'] as bool),
      );
    }
    final error = map['error'];
    if (error is String && error.isNotEmpty) throw Exception(error);
    return map;
  }
}

/// 纯 Dart 顶层任务载体，供 Isolate.run 隔离执行 BuildOptimizer.search（零闭包捕获）
class _SearchIsolateJob {
  const _SearchIsolateJob({
    required this.index,
    required this.config,
    required this.req,
    required this.prices,
    required this.lockedPartIds,
    required this.previousPartIds,
    required this.evaluationBudget,
    required this.guaranteedSeeds,
    required this.maxMidTotalYuan,
    required this.radarCache,
  });

  final CatalogIndex index;
  final OptimizerConfig config;
  final AgentRequest req;
  final PriceEngine prices;
  final Map<String, String> lockedPartIds;
  final Map<String, String> previousPartIds;
  final int? evaluationBudget;
  final List<FloorCandidate> guaranteedSeeds;
  final int? maxMidTotalYuan;
  final Map<String, RadarSummary> radarCache;
}

({OptimizerOutput output, Map<String, RadarSummary> radarCache})
    _executeSearchInIsolate(_SearchIsolateJob job) {
  // 在子 Isolate 内 O(1) 挂载已预建的不可变硬件匹配索引，避免重复构索引与正则扫描
  registerImmutableMatchIndex(job.index.library, job.index.matchIndex);
  final localCache = Map<String, RadarSummary>.of(job.radarCache);
  final optimizer = BuildOptimizer(index: job.index, config: job.config);
  final out = optimizer.search(
    req: job.req,
    prices: job.prices,
    lockedPartIds: job.lockedPartIds,
    previousPartIds: job.previousPartIds,
    evaluationBudget: job.evaluationBudget,
    sharedRadarCache: localCache,
    guaranteedSeeds: job.guaranteedSeeds,
    maxMidTotalYuan: job.maxMidTotalYuan,
  );
  return (output: out, radarCache: localCache);
}

/// DIYAss-Agent-1.1 主控制器：
/// 先记忆后解析 + 8 级双通道对话路由 + 字段级容错 + 动态最低门槛协商 + 本地 160 次六维寻优
class AgentController {
  AgentController({
    required List<HardwareSpec> library,
    Map<String, double> userPrices = const {},
    Map<String, PriceQuote> initialQuotes = const {},
    Iterable<PriceQuote> initialTrackQuotes = const [],
    Map<String, RamMarketRate> initialRamRates = const {},
    Map<String, MarketIndexRate> initialMarketIndexes = const {},
    AgentCloudGateway? gateway,
    OptimizerConfig optimizerConfig = const OptimizerConfig(),
    DateTime? now,
    this.persistMarketCache = true,
    this.offloadSearch = false,
  })  : index = CatalogIndex(library),
        priceEngine = PriceEngine(
          library: library,
          userPrices: userPrices,
          initialQuotes: initialQuotes,
          initialTrackQuotes: initialTrackQuotes,
          initialRamRates: initialRamRates,
          initialMarketIndexes: initialMarketIndexes,
          now: now,
        ),
        _gateway = gateway ?? const CloudAgentGateway(),
        _config = optimizerConfig {
    priceEngine.estimateMissing();
  }

  static const int kMaxLlmCalls = 2;
  static const int kMaxTotalTokens = 3000;
  static const int kExplainPrefixBudget = 210;
  static const int kExplainOutputBudget = 192;

  static int _estimateTokensUpper(String text) =>
      (text.length * 1.25).ceil() + 16;

  final CatalogIndex index;
  final PriceEngine priceEngine;
  final AgentCloudGateway _gateway;
  final OptimizerConfig _config;
  final bool persistMarketCache;
  /// 是否将 160 组本地寻优卸载到独立 Isolate，保证 120Hz 思考加载动画零掉帧
  final bool offloadSearch;
  final Map<String, RadarSummary> _radarCache = {};

  Future<OptimizerOutput> _runSearch({
    required AgentRequest req,
    Map<String, String> lockedPartIds = const {},
    Map<String, String> previousPartIds = const {},
    int? evaluationBudget,
    List<FloorCandidate> guaranteedSeeds = const [],
    int? maxMidTotalYuan,
  }) async {
    if (!offloadSearch) {
      final optimizer = BuildOptimizer(index: index, config: _config);
      return optimizer.search(
        req: req,
        prices: priceEngine,
        lockedPartIds: lockedPartIds,
        previousPartIds: previousPartIds,
        evaluationBudget: evaluationBudget,
        sharedRadarCache: _radarCache,
        guaranteedSeeds: guaranteedSeeds,
        maxMidTotalYuan: maxMidTotalYuan,
      );
    }
    final job = _SearchIsolateJob(
      index: index,
      config: _config,
      req: req,
      prices: priceEngine,
      lockedPartIds: Map<String, String>.unmodifiable(lockedPartIds),
      previousPartIds: Map<String, String>.unmodifiable(previousPartIds),
      evaluationBudget: evaluationBudget,
      guaranteedSeeds: List<FloorCandidate>.unmodifiable(guaranteedSeeds),
      maxMidTotalYuan: maxMidTotalYuan,
      radarCache: Map<String, RadarSummary>.unmodifiable(_radarCache),
    );
    final result = await _dispatchSearchIsolate(job);
    _radarCache.addAll(result.radarCache);
    return result.output;
  }

  static Future<({OptimizerOutput output, Map<String, RadarSummary> radarCache})>
      _dispatchSearchIsolate(_SearchIsolateJob job) => Isolate.run(
            () => _executeSearchInIsolate(job),
            debugName: 'DIYAss.search',
          );

  static String _slotForCategory(String category) => switch (category) {
        'CPU' => 'cpu',
        '显卡' => 'gpu',
        '主板' => 'motherboard',
        '内存' => 'ram',
        '硬盘' => 'storage',
        '电源' => 'psu',
        '机箱' => 'case',
        _ => '',
      };

  Future<({List<PriceQuote> merged, Map<String, RamMarketRate> ramRates, bool changed})>
      _applyCloudQuotesResult(CloudQuotesResult cloudRes) async {
    final v2 = priceEngine.parseCloudQuotesV2(cloudRes.quotesV2);
    final v2Ids = {for (final q in v2) q.partId};
    final v1Fallback = priceEngine
        .parseCloudQuotes(cloudRes.quotes)
        .where((q) => !v2Ids.contains(q.partId))
        .toList();
    final merged = <PriceQuote>[...v2, ...v1Fallback];
    final ramRates = priceEngine.parseCloudRamIndex(cloudRes.ramIndex);
    final marketIndexes =
        priceEngine.parseCloudMarketIndexes(cloudRes.marketIndexes);

    var changed = false;
    if (merged.isNotEmpty) {
      priceEngine.mergeQuotes(merged);
      changed = true;
    }
    if (ramRates.isNotEmpty && priceEngine.applyRamMarketRates(ramRates)) {
      changed = true;
    }
    if (marketIndexes.isNotEmpty &&
        priceEngine.applyMarketIndexes(marketIndexes)) {
      changed = true;
    }
    if (changed) {
      priceEngine.estimateMissing();
      if (persistMarketCache) {
        await MarketPriceStore.instance.saveCloudUpdate(
          quotes: merged,
          ramRates: ramRates,
          marketIndexes: marketIndexes,
        );
      }
    }
    return (merged: merged, ramRates: ramRates, changed: changed);
  }

  /// 用户手动校准单件硬件实付/所见现价（「我看到现价 ¥XXX」），立刻生效并可选匿名贡献众包行情
  Future<({PriceQuote quote, bool sharedToCloud})> overridePartPrice({
    required String partId,
    required PriceTrack track,
    required double priceYuan,
    String channel = 'other',
    bool shareToCommunity = false,
  }) async {
    final q = priceEngine.setUserPriceOverride(
      partId,
      track: track,
      priceYuan: priceYuan,
    );
    _radarCache.clear();
    if (persistMarketCache) {
      await MarketPriceStore.instance.setUserPriceOverride(
        partId: partId,
        track: track,
        priceYuan: priceYuan,
      );
    }
    var shared = false;
    final spec = index.byId[partId]?.spec;
    if (shareToCommunity && spec != null && _gateway is PriceFeedbackGateway) {
      shared = await (_gateway as PriceFeedbackGateway).submitPriceFeedback(
        sku: partId,
        category: spec.category,
        model: spec.model,
        track: track,
        priceYuan: priceYuan,
        channel: channel,
        orderDate: DateTime.now(),
      );
    }
    return (quote: q, sharedToCloud: shared);
  }

  /// 0-Token 同步云端实时内存行情与全品类大盘指数，自动持久化供全站复用
  Future<({int updatedSkus, Map<String, RamMarketRate> ramRates})>
      syncRamMarket({bool forceRefresh = true}) async {
    const repRamIds = [
      'ram_ddr5_6800_heijue',
      'ram_ddr5_5600_vengeance',
      'ram_ddr5_6000_fury',
      'ram_ddr5_6000_16g_single',
      'ram_ddr4_3600_jbd',
      'ram_ddr4_3200_tiance',
    ];
    final reqItems = <Map<String, dynamic>>[];
    for (final id in repRamIds) {
      final part = index.byId[id];
      if (part == null) continue;
      final q = priceEngine.quoteOf(id);
      reqItems.add({
        'id': part.id,
        'category': part.category,
        'brand': part.brand,
        'model': part.model,
        'tracks': const ['new'],
        if (q.isKnown && !q.estimated) 'refFen': q.midFen,
      });
    }

    final cloudRes = await _gateway.fetchQuotes(
      items: reqItems,
      refresh: forceRefresh,
      includeRamIndex: true,
    );
    final applied = await _applyCloudQuotesResult(cloudRes);
    return (updatedSkus: applied.merged.length, ramRates: applied.ramRates);
  }

  static String newSessionId() {
    final ts = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
    final rand = math.Random().nextInt(1 << 30).toRadixString(36);
    return 'ag1_${ts}_$rand';
  }

  static String _newRid() =>
      'r_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  /// 执行一轮用户对话或装机微调（先记忆后解析，支持自然对话、预算协商、META 恢复与幂等防重放）
  Future<AgentTurnResult> handleMessage({
    required String text,
    required AgentSessionState session,
    String? turnId,
    bool enableAiExplain = false,
    bool enableCloudQuotes = true,
    void Function(AgentTraceStep step)? onTrace,
  }) async {
    final input = text.trim();
    if (input.isEmpty) {
      throw Exception('请先填写你的装机需求');
    }

    final rid = (turnId != null && turnId.trim().isNotEmpty)
        ? turnId.trim()
        : _newRid();

    // 幂等保护：同一 turnId 重放时不重复执行 db 增减
    if (turnId != null && session.appliedRids.contains(rid)) {
      return AgentTurnResult(
        session: session,
        plans: const [],
        explanation: null,
        traces: const [],
        usage: const TokenUsageRecord(),
        evaluatedCount: 0,
        chatReply: session.request.budget != null
            ? '这条调整已经生效了，当前预算 ¥${session.request.budget}'
            : '这条消息我已经处理过了',
      );
    }

    final traces = <AgentTraceStep>[];
    var usage = const TokenUsageRecord();

    void emit(TraceStepKind kind, String title, String detail) {
      final step = AgentTraceStep(kind: kind, title: title, detail: detail);
      traces.add(step);
      onTrace?.call(step);
    }

    // ===== 0. 先记忆，后解析：绝不因解析失败丢失用户输入 =====
    final evidence = LocalRuleParser.extractEvidence(input);
    var memSession = session.appendTurn('u', input);
    if (evidence.isNotEmpty) {
      memSession = memSession.withMemory(lastBuildText: input);
    }

    AgentTurnResult finishReply({
      required AgentSessionState nextSession,
      required String reply,
      bool isClarification = false,
      String? failureReason,
    }) {
      final cleaned = _cleanCopy(reply);
      var s = nextSession.appendTurn('a', cleaned);
      if (failureReason != null) {
        s = s.withMemory(lastFailureReason: failureReason);
      }
      return AgentTurnResult(
        session: s,
        plans: const [],
        explanation: null,
        traces: traces,
        usage: usage,
        evaluatedCount: 0,
        chatReply: isClarification ? null : cleaned,
        clarification: isClarification ? cleaned : null,
      );
    }

    // ===== 1. 优先级 1：撤销 / 换回上一套 =====
    final localPatch = LocalRuleParser.tryParseFully(input, memSession);
    if (localPatch != null && localPatch.revertPrevious) {
      final prev = memSession.previous;
      if (prev == null || prev.currentPlan == null) {
        return finishReply(
          nextSession: memSession,
          reply: '还没有可以回退的上一套方案',
          isClarification: true,
        );
      }
      emit(TraceStepKind.parse, '恢复上一套方案', '已切回上一套配置');
      return _reRunForSession(
        targetSession: prev.withMemory(
          recentTurns: memSession.recentTurns,
          clearPendingOffer: true,
          clearFailureReason: true,
        ),
        traces: traces,
        usage: usage,
        onTrace: onTrace,
      );
    }

    // ===== 2. 优先级 2：待确认预算提议（pendingOffer）承接与独显门槛追问 =====
    final offerMatch = LocalRuleParser.tryMatchPendingOffer(input, memSession);
    if (offerMatch != null) {
      switch (offerMatch.action) {
        case PendingOfferAction.accept:
          final offer = memSession.pendingOffer!;
          final acceptBudget = offerMatch.explicitBudget ?? offer.proposedBudget;
          final patch = AgentPatch(
            budget: acceptBudget,
            addSets: offer.route == 'dgpu'
                ? const {'must': ['dgpu']}
                : const {},
          );
          emit(TraceStepKind.parse, '确认参考预算', '已按 ¥$acceptBudget 继续生成完整方案');
          return _executeBuild(
            patch: patch,
            session: memSession.withMemory(
              clearPendingOffer: true,
              clearFailureReason: true,
            ),
            rid: rid,
            traces: traces,
            usage: usage,
            enableAiExplain: enableAiExplain,
            enableCloudQuotes: enableCloudQuotes,
            onTrace: onTrace,
            leadNote: '好嘞，按 ¥$acceptBudget 给你把这套完整方案整理好了',
          );

        case PendingOfferAction.cancel:
          final keepB = memSession.pendingOffer?.baseBudget ??
              memSession.request.budget;
          return finishReply(
            nextSession: memSession.withMemory(
              clearPendingOffer: true,
              phase: memSession.currentPlan != null
                  ? DialoguePhase.showingPlan
                  : DialoguePhase.collecting,
            ),
            reply: keepB != null
                ? '好的，不加预算，仍然帮你保留 ¥$keepB 的目标，有手里现成的配件也可以告诉我扣除再算'
                : '好的，已取消这份提议，随时告诉我你的新想法',
          );

        case PendingOfferAction.queryDgpu:
          final baseReq = memSession.request.copyWith(
            clearGpuVendor: memSession.request.gpuVendor == 'igpu',
            must: {...memSession.request.must, 'dgpu'},
            ban: {...memSession.request.ban}..remove('dgpu'),
          );
          final floors = FeasibilityEngine.computeFloors(
            req: baseReq,
            index: index,
            prices: priceEngine,
            lockedPartIds: _extractPartIds(memSession.currentPlan),
          );
          final dgpu = floors.minDgpu;
          final curB = memSession.request.budget ??
              memSession.pendingOffer?.baseBudget ??
              0;
          if (dgpu == null) {
            return finishReply(
              nextSession: memSession,
              reply: '当前硬条件下库里暂时凑不出带独显的组合，可以放宽新旧或平台要求再看看',
            );
          }
          if (curB > 0 && dgpu.midYuan > curB) {
            final gap = dgpu.midYuan - curB;
            final nextOffer = PendingOffer(
              offerType: 'upgrade_dgpu',
              baseBudget: curB,
              proposedBudget: dgpu.midYuan,
              delta: gap,
              route: 'dgpu',
              sourceRev: memSession.rev,
              plan: dgpu.plan,
            );
            return finishReply(
              nextSession: memSession.withMemory(
                pendingOffer: nextOffer,
                phase: DialoguePhase.negotiating,
              ),
              reply:
                  '带独显的话，按当前库里参考价最低约 ¥${dgpu.midYuan}（${dgpu.cpu.model} + ${dgpu.gpu!.model}），比你现在的 ¥$curB 还差 ¥$gap，回复「行就这套」或「加 $gap」就能直接切换',
            );
          }
          return finishReply(
            nextSession: memSession,
            reply:
                '你现在的 ¥$curB 预算已经够上独显了（库里最低带 ${dgpu.gpu!.model} 约 ¥${dgpu.midYuan}），直接说「必须带独显」我就给你切过去',
          );
      }
    }

    // ===== 3. 优先级 3：完整 0-Token 本地 BUILD 指令（含口语装机与复合 META+BUILD）=====
    if (localPatch != null) {
      String? metaLead;
      if (localPatch.metaPrefix == MetaKind.priceConcern) {
        metaLead = _priceConcernLead(memSession.currentPlan);
      } else if (localPatch.metaPrefix == MetaKind.alreadySaid) {
        metaLead = '对，刚记着呢，这就按你的要求调整';
      }
      emit(TraceStepKind.parse, '理解装机需求', '已提取预算、用途与偏好条件');
      return _executeBuild(
        patch: localPatch,
        session: memSession.withMemory(
          lastBuildText: input,
          clearFailureReason: true,
        ),
        rid: rid,
        traces: traces,
        usage: usage,
        enableAiExplain: enableAiExplain,
        enableCloudQuotes: enableCloudQuotes,
        onTrace: onTrace,
        leadNote: metaLead,
      );
    }

    // ===== 4. 优先级 4：纯 META 追问/纠错（？/我已经说了呀/怎么这么贵）=====
    final meta = LocalRuleParser.tryMatchMeta(input);
    if (meta != null) {
      return _handleMeta(
        meta: meta,
        session: memSession,
        rid: rid,
        traces: traces,
        usage: usage,
        enableAiExplain: enableAiExplain,
        enableCloudQuotes: enableCloudQuotes,
        onTrace: onTrace,
      );
    }

    // ===== 5. 优先级 5：当前配置确定性本地事实问答（0-Token）=====
    final factAnswer =
        LocalRuleParser.tryAnswerLocalPlanFact(input, memSession, index);
    if (factAnswer != null) {
      return finishReply(nextSession: memSession, reply: factAnswer);
    }

    // ===== 6. 优先级 6：纯寒暄 / 帮助 / 感谢 / 缺预算开场（0-Token）=====
    final smallTalk = LocalRuleParser.trySmallTalkReply(input, memSession);
    if (smallTalk != null) {
      return finishReply(
        nextSession: memSession.withMemory(
          phase: smallTalk.enterCollecting
              ? DialoguePhase.collecting
              : memSession.phase,
        ),
        reply: smallTalk.reply,
      );
    }

    // ===== 7. 优先级 7：单次云端联合意图解析（携带超轻滑动记忆，兼容 V4 与 V3）=====
    final cloudCtx = memSession.buildCloudContext(includeHistory: true);
    ({String content, TokenUsageRecord usage}) parsed;
    try {
      parsed = await _gateway.parseIntent(
        text: input,
        context: cloudCtx,
        sessionId: memSession.sessionId,
      );
    } catch (e) {
      // 若云端暂不可用或额度耗尽但本地已提取到可靠预算证据，直接用本地规则继续配单不中断体验
      final salvaged = _patchFromLocalEvidence(evidence);
      if (salvaged != null) {
        final quotaExhausted = e.toString().contains('额度已用完');
        emit(
          TraceStepKind.parse,
          quotaExhausted ? '本地规则配单' : '离线理解需求',
          quotaExhausted ? '今日云端 AI 装机额度已用完，已转用本地引擎生成配置' : '已从你的描述提取核心预算与偏好',
        );
        return _executeBuild(
          patch: salvaged,
          session: memSession.withMemory(
            lastBuildText: input,
            lastFailureReason: quotaExhausted ? 'quota_fallback' : 'cloud_fallback',
          ),
          rid: rid,
          traces: traces,
          usage: usage,
          enableAiExplain: false,
          enableCloudQuotes: false,
          onTrace: onTrace,
          leadNote: quotaExhausted ? '今日云端 AI 装机额度已用完，已用本地规则为你生成配置，' : null,
        );
      }
      rethrow;
    }

    usage = usage + parsed.usage;
    final json = parseAgentJson(parsed.content);

    // 空白或纯自然语言（非 JSON）安全兜底
    if (json == null) {
      final rawClean = _cleanCopy(parsed.content);
      if (rawClean.isNotEmpty &&
          !rawClean.startsWith('{') &&
          !rawClean.startsWith('[') &&
          rawClean.length <= 260) {
        return finishReply(nextSession: memSession, reply: rawClean);
      }
      return _recoverFromFailure(
        session: memSession,
        evidence: evidence,
        reason: 'malformed_json',
        rid: rid,
        traces: traces,
        usage: usage,
        enableAiExplain: enableAiExplain,
        enableCloudQuotes: enableCloudQuotes,
        onTrace: onTrace,
      );
    }

    final report = AgentPatch.salvageFromJson(json);

    // 若云端有未识别硬要求，保留已提取的合法预算，针对该项精准澄清（绝不静默放宽硬约束）
    if (report.needsHardClarification) {
      var nextSess = memSession;
      if (report.patch.budget != null) {
        nextSess = nextSess.withMemory(
          request: nextSess.request.copyWith(budget: report.patch.budget),
          phase: DialoguePhase.collecting,
        );
      }
      final bad = report.unresolvedHardFields.join('、');
      final prefix = report.patch.budget != null
          ? '¥${report.patch.budget} 预算记下了，'
          : '';
      return finishReply(
        nextSession: nextSess,
        reply: '$prefix你提到的硬要求「$bad」我还不太确定对应哪种规格，可以换个具体型号或标准说法告诉我吗',
        isClarification: true,
        failureReason: 'unresolved_hard',
      );
    }

    switch (report.intent) {
      case DialogueIntent.chat:
        if (report.factKey == 'price_breakdown' && memSession.currentPlan != null) {
          return finishReply(
            nextSession: memSession,
            reply: _priceBreakdownReply(memSession.currentPlan!),
          );
        }
        final r = report.patch.reply;
        if (r != null && r.isNotEmpty) {
          return finishReply(nextSession: memSession, reply: r);
        }
        return _recoverFromFailure(
          session: memSession,
          evidence: evidence,
          reason: 'empty_chat',
          rid: rid,
          traces: traces,
          usage: usage,
          enableAiExplain: enableAiExplain,
          enableCloudQuotes: enableCloudQuotes,
          onTrace: onTrace,
        );

      case DialogueIntent.meta:
        return _handleMeta(
          meta: report.metaKind ?? MetaKind.confused,
          session: memSession,
          rid: rid,
          traces: traces,
          usage: usage,
          enableAiExplain: enableAiExplain,
          enableCloudQuotes: enableCloudQuotes,
          onTrace: onTrace,
        );

      case DialogueIntent.clarify:
        // 防重复提问：如果云端（如旧版 V3）问了预算但本地已有预算证据，直接接管配单
        final localPatchFallback = _patchFromLocalEvidence(evidence);
        if (localPatchFallback != null) {
          emit(TraceStepKind.parse, '理解装机需求', '已从你的描述提取预算与条件');
          return _executeBuild(
            patch: localPatchFallback,
            session: memSession.withMemory(lastBuildText: input),
            rid: rid,
            traces: traces,
            usage: usage,
            enableAiExplain: enableAiExplain,
            enableCloudQuotes: enableCloudQuotes,
            onTrace: onTrace,
          );
        }
        if (report.needFields.contains('b') && memSession.request.budget == null) {
          return finishReply(
            nextSession: memSession.withMemory(phase: DialoguePhase.collecting),
            reply: '大致预算是多少？直接说个数字就行，比如 200 捡垃圾、4500 打网游或 6000 玩 3A',
            isClarification: true,
          );
        }
        final q = report.patch.question;
        if (q != null &&
            q.isNotEmpty &&
            !_questionAsksKnownField(q, memSession)) {
          return finishReply(
            nextSession: memSession.withMemory(phase: DialoguePhase.collecting),
            reply: q,
            isClarification: true,
          );
        }
        return _recoverFromFailure(
          session: memSession,
          evidence: evidence,
          reason: 'empty_clarify',
          rid: rid,
          traces: traces,
          usage: usage,
          enableAiExplain: enableAiExplain,
          enableCloudQuotes: enableCloudQuotes,
          onTrace: onTrace,
        );

      case DialogueIntent.build:
        var finalPatch = report.patch;
        // 若云端遗漏了本地已高置信提取的预算，做安全补全
        if (finalPatch.budget == null &&
            finalPatch.budgetDelta == null &&
            memSession.request.budget == null &&
            evidence.budget != null) {
          finalPatch = AgentPatch(
            budget: evidence.budget,
            tolerance: finalPatch.tolerance,
            weights: finalPatch.weights,
            goal: finalPatch.goal,
            setFields: finalPatch.setFields,
            addSets: finalPatch.addSets,
            delSets: finalPatch.delSets,
            clearFields: finalPatch.clearFields,
            trackOverrides: finalPatch.trackOverrides,
            reply: finalPatch.reply,
            metaPrefix: finalPatch.metaPrefix,
          );
        }
        emit(TraceStepKind.parse, '理解装机需求', '已结合当前上下文整理需求细节');
        final inferredCut = (finalPatch.budgetDelta == null &&
                finalPatch.budget != null &&
                memSession.request.budget != null &&
                finalPatch.budget! < memSession.request.budget!)
            ? LocalRuleParser.extractRelativeBudgetCut(input)
            : null;
        return _executeBuild(
          patch: finalPatch,
          session: memSession.withMemory(
            lastBuildText: input,
            clearFailureReason: true,
          ),
          rid: rid,
          traces: traces,
          usage: usage,
          enableAiExplain: enableAiExplain,
          enableCloudQuotes: enableCloudQuotes,
          onTrace: onTrace,
          inferredRelativeCut: inferredCut,
          leadNote: finalPatch.metaPrefix == MetaKind.priceConcern
              ? _priceConcernLead(memSession.currentPlan)
              : finalPatch.reply,
        );
    }
  }

  /// 执行配单主流程：合并约束 → 动态门槛与预算协商 → 注入保底种子寻优 → 可选核价与解说
  Future<AgentTurnResult> _executeBuild({
    required AgentPatch patch,
    required AgentSessionState session,
    required String rid,
    required List<AgentTraceStep> traces,
    required TokenUsageRecord usage,
    required bool enableAiExplain,
    required bool enableCloudQuotes,
    void Function(AgentTraceStep step)? onTrace,
    String? leadNote,
    int? inferredRelativeCut,
  }) async {
    void emit(TraceStepKind kind, String title, String detail) {
      final step = AgentTraceStep(kind: kind, title: title, detail: detail);
      traces.add(step);
      onTrace?.call(step);
    }

    // 过滤已知字段的重复 q（如云端同时返回 b:200 和 q:["请告诉我预算"]）
    var effectivePatch = patch;
    if (effectivePatch.question != null &&
        (effectivePatch.budget != null ||
            effectivePatch.budgetDelta != null ||
            session.request.budget != null) &&
        effectivePatch.question!.contains('预算')) {
      effectivePatch = AgentPatch(
        budget: effectivePatch.budget,
        budgetDelta: effectivePatch.budgetDelta,
        tolerance: effectivePatch.tolerance,
        weights: effectivePatch.weights,
        goal: effectivePatch.goal,
        setFields: effectivePatch.setFields,
        addSets: effectivePatch.addSets,
        delSets: effectivePatch.delSets,
        clearFields: effectivePatch.clearFields,
        trackOverrides: effectivePatch.trackOverrides,
        reply: effectivePatch.reply,
        metaPrefix: effectivePatch.metaPrefix,
      );
    }

    final req = mergeAndValidatePatch(session.request, effectivePatch);
    if (req.needsClarification) {
      final qText = _cleanCopy(req.question ?? '请补充目标预算（元）');
      return AgentTurnResult(
        session: session
            .advance(
              rid: rid,
              nextRequest: req,
              nextPlan: session.currentPlan,
              nextPhase: DialoguePhase.collecting,
            )
            .appendTurn('a', qText),
        plans: const [],
        explanation: null,
        traces: traces,
        usage: usage,
        evaluatedCount: 0,
        clarification: qText,
      );
    }

    final prevIds = _extractPartIds(session.currentPlan);
    final lockedIds = {
      for (final slot in req.lock)
        if (prevIds[slot] != null) slot: prevIds[slot]!,
    };

    // ===== A. 动态最低可行门槛与预算协商（先提交确认需求，再判断预算是否够用）=====
    var floors = FeasibilityEngine.computeFloors(
      req: req,
      index: index,
      prices: priceEngine,
      lockedPartIds: lockedIds,
    );
    var decision = BudgetNegotiator.decide(
      req: req,
      floors: floors,
      sessionRev: session.rev + 1,
    );

    // 若用户指定严格单轨（如「CPU 只要散片」或「显卡只要二手」）导致冷启动本地无报价，先拉一轮云端该轨行情再重测门槛
    if (decision.status == NegotiationStatus.impossible &&
        enableCloudQuotes &&
        req.slotTracks.isNotEmpty) {
      final prefetchItems = _buildTrackPrefetchItems(req);
      if (prefetchItems.isNotEmpty) {
        emit(TraceStepKind.quotes, '检索指定成色行情', '正在拉取所选成色轨近期参考价');
        final preRes = await _gateway.fetchQuotes(
          items: prefetchItems,
          includeRamIndex: true,
        );
        if (preRes.usage != null) usage = usage + preRes.usage!;
        final applied = await _applyCloudQuotesResult(preRes);
        if (applied.changed) {
          floors = FeasibilityEngine.computeFloors(
            req: req,
            index: index,
            prices: priceEngine,
            lockedPartIds: lockedIds,
          );
          decision = BudgetNegotiator.decide(
            req: req,
            floors: floors,
            sessionRev: session.rev + 1,
          );
        }
      }
    }

    if (decision.status == NegotiationStatus.needsBudgetIncrease) {
      final msg = _cleanCopy(decision.shortfallMessage ?? '当前预算低于最低整机门槛');
      final nextSess = session
          .advance(
            rid: rid,
            nextRequest: req,
            nextPlan: session.currentPlan,
            nextPhase: DialoguePhase.negotiating,
            nextPendingOffer: decision.pendingOffer,
            nextFailureReason: 'budget_below_floor',
          )
          .appendTurn('a', msg);
      return AgentTurnResult(
        session: nextSess,
        plans: const [],
        explanation: null,
        traces: traces,
        usage: usage,
        evaluatedCount: 0,
        chatReply: msg,
        shortfallHint: msg,
      );
    }

    if (decision.status == NegotiationStatus.impossible) {
      final msg = _cleanCopy(decision.shortfallMessage ?? '当前硬条件下暂无可行搭配');
      final nextSess = session
          .advance(
            rid: rid,
            nextRequest: req,
            nextPlan: session.currentPlan,
            nextPhase: DialoguePhase.collecting,
            clearPendingOffer: true,
            nextFailureReason: 'hard_impossible',
          )
          .appendTurn('a', msg);
      return AgentTurnResult(
        session: nextSess,
        plans: const [],
        explanation: null,
        traces: traces,
        usage: usage,
        evaluatedCount: 0,
        chatReply: msg,
        shortfallHint: msg,
      );
    }

    // 根据协商结果决定搜索用有效请求（如 200 元洋垃圾自动切核显亮机路线）
    final searchReq = decision.useIgpuRoute
        ? req.copyWith(
            gpuVendor: 'igpu',
            goal: req.isOfficeIgpu ? req.goal : 'boot',
          )
        : req;

    // ===== B. 阶段 A：本地粗搜（注入保底门槛种子，确保可行需求绝不返回空）=====
    if (_radarCache.length > 256) _radarCache.clear();
    var stageA = await _runSearch(
      req: searchReq,
      lockedPartIds: lockedIds,
      previousPartIds: prevIds,
      evaluationBudget: math.min(120, _config.maxEvaluations),
      guaranteedSeeds: decision.guaranteedSeeds,
    );
    var totalEvaluated = stageA.evaluatedCount;

    // 高预算降价防无感回退：上套实价本就低于新预算时，相对降预算若返回原配置或降幅极小，则按上套实价再压目标幅度重算（不双重扣除 priceRisk）
    int? activeMidCapYuan;
    var effectiveLeadNote = leadNote;
    final prevBudget = session.request.budget;
    final prevPlan = session.currentPlan;
    final prevPlanYuan =
        (prevPlan != null && prevPlan.total > 0) ? prevPlan.total.round() : null;
    final isBudgetLowered = prevBudget != null &&
        req.budget != null &&
        req.budget! < prevBudget;
    final isRelativeBudgetCut =
        (effectivePatch.budgetDelta != null && effectivePatch.budgetDelta! < 0) ||
            (inferredRelativeCut != null && inferredRelativeCut > 0);
    final hasNonLockHardwareChange = effectivePatch.setFields.isNotEmpty ||
        effectivePatch.weights != null ||
        effectivePatch.goal != null ||
        effectivePatch.clearFields.isNotEmpty ||
        effectivePatch.delSets.isNotEmpty ||
        effectivePatch.addSets.keys.any((k) => k != 'lock');

    if (isBudgetLowered &&
        !hasNonLockHardwareChange &&
        prevPlan != null &&
        prevPlanYuan != null &&
        stageA.selected.isNotEmpty) {
      final p2 = stageA.selected.first;
      final p2Yuan = p2.midTotalYuan.round();
      final unchanged = _isSamePlan(p2.plan, prevPlan) || p2Yuan >= prevPlanYuan;
      final cutAmount = prevBudget - req.budget!;
      final minEffectiveDrop = math.min(250, (cutAmount * 0.5).round());
      final trivialDropUnderSlack =
          prevPlanYuan <= req.budget! && (prevPlanYuan - p2Yuan) < minEffectiveDrop;

      if (isRelativeBudgetCut && (unchanged || trivialDropUnderSlack)) {
        final desiredCap = prevPlanYuan - cutAmount;
        final relevantFloor = decision.useIgpuRoute
            ? floors.minIgpu
            : (floors.minDgpu ?? floors.minIgpu);
        int? candidateCap;
        var clampedToFloor = false;
        if (relevantFloor != null && desiredCap < relevantFloor.midYuan) {
          if (relevantFloor.midYuan < prevPlanYuan) {
            candidateCap = relevantFloor.midYuan;
            clampedToFloor = true;
          } else {
            effectiveLeadNote ??=
                '预算已调至 ¥${req.budget}，上套 ¥$prevPlanYuan 已接近当前硬条件底线，再降需放宽品牌或核心限制';
          }
        } else if (desiredCap > 0) {
          candidateCap = desiredCap;
        }

        if (candidateCap != null && candidateCap < prevPlanYuan) {
          final tightened = await _runSearch(
            req: searchReq,
            lockedPartIds: lockedIds,
            previousPartIds: prevIds,
            evaluationBudget: math.min(120, _config.maxEvaluations),
            guaranteedSeeds: decision.guaranteedSeeds,
            maxMidTotalYuan: candidateCap,
          );
          totalEvaluated += tightened.evaluatedCount;
          if (tightened.selected.isNotEmpty &&
              tightened.selected.first.midTotalYuan.round() < prevPlanYuan) {
            stageA = tightened;
            activeMidCapYuan = candidateCap;
            effectiveLeadNote ??= clampedToFloor
                ? '预算已调至 ¥${req.budget}，受当前硬条件底线（约 ¥${relevantFloor!.midYuan}）限制，已尽量压低总价'
                : '预算已调至 ¥${req.budget}，因上套实价 ¥$prevPlanYuan 本就在新预算内，已直接按上套再压 ¥$cutAmount（目标 ¥$candidateCap 以内）重选';
          } else if (unchanged) {
            effectiveLeadNote ??=
                '预算已调至 ¥${req.budget}，当前硬条件下暂未找到比 ¥$prevPlanYuan 更低的兼容组合，可放宽锁定或品牌限制再试';
          }
        }
      } else if (!isRelativeBudgetCut && unchanged) {
        effectiveLeadNote ??=
            '预算上限已调整为 ¥${req.budget}，上套 ¥$prevPlanYuan 本就在新预算内且仍是当前最优搭配，想再省可直接说「再降 500」';
      }
    }

    emit(
      TraceStepKind.optimize,
      '筛选兼容配件',
      '已完成 ${stageA.evaluatedCount} 组搭配与兼容性校验',
    );

    // ===== C. 阶段 B：云端多轨定向核价（缓存命中 0 Token，未命中单次批量标注）=====
    var finalOutput = stageA;
    if (enableCloudQuotes) {
      final refreshIds = priceEngine.selectRefreshIds(
        shortlistedIds: [
          for (final p in stageA.selected) ...[
            p.cpu.id,
            if (p.gpu != null) p.gpu!.id,
            p.motherboard.id,
            p.ram.id,
          ],
          ...stageA.pool.allShortlistedIds,
        ],
        explorationIds: stageA.pool.explorationIds,
        tracksFor: (spec) =>
            searchReq.allowedTracksForSlot(_slotForCategory(spec.category)),
      );

      if (refreshIds.isNotEmpty) {
        final reqItems = <Map<String, dynamic>>[];
        for (final id in refreshIds) {
          final part = index.byId[id];
          if (part == null) continue;
          final slot = _slotForCategory(part.category);
          final allowed = slot.isEmpty ? null : searchReq.allowedTracksForSlot(slot);
          final tracks = PriceEngine.defaultSearchTracksFor(
            part.spec,
            allowedTracks: allowed,
          );
          final q = priceEngine.quoteFor(id, allowedTracks: allowed);
          final fallbackBase = q.isKnown ? q : priceEngine.quoteOf(id);
          reqItems.add({
            'id': part.id,
            'category': part.category,
            'brand': part.brand,
            'model': part.model,
            'tracks': [for (final t in tracks) t.wire],
            if (fallbackBase.isKnown && !fallbackBase.estimated)
              'refFen': fallbackBase.midFen,
          });
        }
        final cloudRes = await _gateway.fetchQuotes(
          items: reqItems,
          includeRamIndex: true,
        );
        if (cloudRes.usage != null) usage = usage + cloudRes.usage!;
        final applied = await _applyCloudQuotesResult(cloudRes);
        if (applied.changed) {
          emit(
            TraceStepKind.quotes,
            '核对近期参考价',
            '已核对 ${reqItems.length} 款候选配件行情',
          );

          var stageB = await _runSearch(
            req: searchReq,
            lockedPartIds: lockedIds,
            previousPartIds: prevIds,
            evaluationBudget: 40,
            guaranteedSeeds: decision.guaranteedSeeds,
            maxMidTotalYuan: activeMidCapYuan,
          );
          totalEvaluated += stageB.evaluatedCount;
          if (stageB.selected.isEmpty && activeMidCapYuan != null) {
            stageB = await _runSearch(
              req: searchReq,
              lockedPartIds: lockedIds,
              previousPartIds: prevIds,
              evaluationBudget: 40,
              guaranteedSeeds: decision.guaranteedSeeds,
            );
            totalEvaluated += stageB.evaluatedCount;
          }
          if (stageB.selected.isNotEmpty) {
            finalOutput = stageB;
          }
          emit(
            TraceStepKind.optimize,
            '复算并优选方案',
            '已完成 ${stageB.evaluatedCount} 组多维度平衡复算',
          );
        }
      }
    }

    if (finalOutput.selected.isEmpty) {
      final msg = _cleanCopy(
        finalOutput.shortfallHint ?? '当前预算与限制下未找到可行配置，可以适当放宽预算或条件',
      );
      return AgentTurnResult(
        session: session
            .advance(
              rid: rid,
              nextRequest: req,
              nextPlan: session.currentPlan,
              nextPhase: DialoguePhase.collecting,
              nextFailureReason: 'optimizer_empty',
            )
            .appendTurn('a', msg),
        plans: const [],
        explanation: null,
        traces: traces,
        usage: usage,
        evaluatedCount: totalEvaluated,
        shortfallHint: msg,
      );
    }

    // ===== D. 生成自然说明（0-Token 模板 + 可选 LLM 解说）=====
    final primary = finalOutput.selected.first;
    var explanation = _localExplanation(
      finalOutput.selected,
      searchReq,
      leadNote: effectiveLeadNote,
      upsellHint: decision.upsellHint,
    );

    if (enableAiExplain && usage.llmCalls < kMaxLlmCalls) {
      final facts = _buildExplainFacts(finalOutput.selected, searchReq);
      final estExplainInput =
          kExplainPrefixBudget + _estimateTokensUpper(facts.toString());
      final withinTokenBudget =
          usage.totalTokens + estExplainInput + kExplainOutputBudget <=
              kMaxTotalTokens;
      if (withinTokenBudget) {
        try {
          final res = await _gateway.explainPlan(
            facts: facts,
            sessionId: session.sessionId,
          );
          usage = usage + res.usage;
          final j = parseAgentJson(res.content);
          if (j != null) {
            final why = _cleanCopy(asString(j['why']));
            final trade = _cleanCopy(asString(j['trade']));
            if (why.isNotEmpty) {
              explanation = PlanExplanation(
                why: why,
                trade: trade.isNotEmpty ? trade : explanation.trade,
                highlights: explanation.highlights,
                fromLlm: true,
              );
              emit(
                TraceStepKind.explain,
                '整理方案说明',
                '已生成搭配理由与取舍建议',
              );
            }
          }
        } catch (_) {}
      }
    }

    emit(
      TraceStepKind.done,
      '方案已就绪',
      '已为你整理 ${finalOutput.selected.length} 套候选方案，完成 $totalEvaluated 组六维校验',
    );

    final nextSession = session
        .advance(
          rid: rid,
          nextRequest: req,
          nextPlan: primary.plan,
          nextPhase: DialoguePhase.showingPlan,
          clearPendingOffer: true,
          clearFailureReason: true,
        )
        .appendTurn('a', '已生成 ¥${primary.midTotalYuan.round()} 方案：${primary.cpu.model}');

    return AgentTurnResult(
      session: nextSession,
      plans: finalOutput.selected,
      explanation: explanation,
      traces: traces,
      usage: usage,
      evaluatedCount: totalEvaluated,
    );
  }

  /// 优先级 4：纯 META 恢复算法（回查未完成需求 → 待确认提议 → 现有配置 → 最近配单原文）
  Future<AgentTurnResult> _handleMeta({
    required MetaKind meta,
    required AgentSessionState session,
    required String rid,
    required List<AgentTraceStep> traces,
    required TokenUsageRecord usage,
    required bool enableAiExplain,
    required bool enableCloudQuotes,
    void Function(AgentTraceStep step)? onTrace,
  }) async {
    AgentTurnResult replyOnly(String msg) {
      final cleaned = _cleanCopy(msg);
      return AgentTurnResult(
        session: session.appendTurn('a', cleaned),
        plans: const [],
        explanation: null,
        traces: const [],
        usage: usage,
        evaluatedCount: 0,
        chatReply: cleaned,
      );
    }

    // 1) 「怎么这么贵」：拆解当前方案最大花销项
    if (meta == MetaKind.priceConcern) {
      if (session.currentPlan != null) {
        return replyOnly(_priceBreakdownReply(session.currentPlan!));
      }
      if (session.pendingOffer != null) {
        final o = session.pendingOffer!;
        return replyOnly(
          '目前库里最低完整参考方案约 ¥${o.proposedBudget}（比你的 ¥${o.baseBudget} 差 ¥${o.delta}），主要成本花在主板、电源和固态这些基础件上，如果手里有现成配件可以告诉我扣掉再重算',
        );
      }
    }

    // 2) 若上一轮有未完成配单或解析失败，且我们保存了 lastBuildText → 主动恢复执行！
    if (session.lastFailureReason != null &&
        session.lastFailureReason != 'budget_below_floor' &&
        session.lastBuildText != null) {
      final recovered =
          LocalRuleParser.tryParseFully(session.lastBuildText!, session) ??
              _patchFromLocalEvidence(
                LocalRuleParser.extractEvidence(session.lastBuildText!),
              );
      if (recovered != null) {
        return _executeBuild(
          patch: recovered,
          session: session.withMemory(clearFailureReason: true),
          rid: rid,
          traces: traces,
          usage: usage,
          enableAiExplain: enableAiExplain,
          enableCloudQuotes: enableCloudQuotes,
          onTrace: onTrace,
          leadNote: '对，你刚才说的是「${session.lastBuildText}」，我这就按这个要求重新给你配',
        );
      }
    }

    // 3) 正在预算协商期
    if (session.pendingOffer != null) {
      final o = session.pendingOffer!;
      final prefix = meta == MetaKind.alreadySaid
          ? '记得呢，你刚才报的预算是 ¥${o.baseBudget}'
          : '刚才说的是你的 ¥${o.baseBudget} 预算差一点凑齐整机';
      return replyOnly(
        '$prefix，目前库里最低可行方案参考价 ¥${o.proposedBudget}（差 ¥${o.delta}），回复「行就这套」可直接按 ¥${o.proposedBudget} 看完整配置，或说「加 ${o.delta}」',
      );
    }

    // 4) 已经展示过方案 → 结合当前方案自然解释，绝不重复要预算
    if (session.currentPlan != null) {
      final p = session.currentPlan!;
      final total = p.total.round();
      final budget = session.request.budget ?? total;
      final gpu = p['gpu']?.model;
      final routeText = gpu == null
          ? '这套走的是核显亮机（${p['cpu']?.model ?? '核显 CPU'}），没塞独显'
          : '这套核心是 ${p['cpu']?.model ?? 'CPU'} + $gpu';
      if (meta == MetaKind.alreadySaid || meta == MetaKind.forgotContext) {
        return replyOnly(
          '记得呢，¥$budget 预算我都留着，上面那套 ¥$total 配置可以直接参考（$routeText），不需要重复发需求，想改预算或换配件直接说',
        );
      }
      return replyOnly(
        '没看错，上面这套按库里参考价合计 ¥$total（$routeText），没算额外运费，想调整预算、换显卡或了解哪个配件随时问我',
      );
    }

    // 5) 虽未出单，但保留了最近配单原文 → 尝试挽救恢复
    if (session.lastBuildText != null) {
      final ev = LocalRuleParser.extractEvidence(session.lastBuildText!);
      final recovered = _patchFromLocalEvidence(ev);
      if (recovered != null) {
        return _executeBuild(
          patch: recovered,
          session: session.withMemory(clearFailureReason: true),
          rid: rid,
          traces: traces,
          usage: usage,
          enableAiExplain: enableAiExplain,
          enableCloudQuotes: enableCloudQuotes,
          onTrace: onTrace,
          leadNote: '记得，你刚才说的是「${session.lastBuildText}」，我按这个给你整理方案',
        );
      }
      return replyOnly(
        '记得你刚才提过「${session.lastBuildText}」，告诉我一个大致预算数字就能立刻帮你算方案',
      );
    }

    return replyOnly(
      '刚才这轮还没收到你的预算和用途，直接告诉我大概花多少钱、主要干嘛用，我立刻帮你配单',
    );
  }

  Future<AgentTurnResult> _recoverFromFailure({
    required AgentSessionState session,
    required LocalEvidence evidence,
    required String reason,
    required String rid,
    required List<AgentTraceStep> traces,
    required TokenUsageRecord usage,
    required bool enableAiExplain,
    required bool enableCloudQuotes,
    void Function(AgentTraceStep step)? onTrace,
  }) async {
    final salvaged = _patchFromLocalEvidence(evidence);
    if (salvaged != null) {
      return _executeBuild(
        patch: salvaged,
        session: session.withMemory(lastFailureReason: reason),
        rid: rid,
        traces: traces,
        usage: usage,
        enableAiExplain: enableAiExplain,
        enableCloudQuotes: enableCloudQuotes,
        onTrace: onTrace,
      );
    }

    final activeHint = session.request.budget != null
        ? '当前预算还是 ¥${session.request.budget}，想调配置可以直接说「更激进」「显卡优先」「降 200」「换 N 卡」，或者直接问我配件细节'
        : '可以随时和我聊硬件选购，想配单的话告诉我大致预算和主要用途就行，比如 200 元洋垃圾或 6000 元 2K 玩 3A';
    final cleaned = _cleanCopy(activeHint);
    return AgentTurnResult(
      session: session
          .withMemory(lastFailureReason: reason)
          .appendTurn('a', cleaned),
      plans: const [],
      explanation: null,
      traces: const [],
      usage: usage,
      evaluatedCount: 0,
      chatReply: cleaned,
    );
  }

  AgentPatch? _patchFromLocalEvidence(LocalEvidence ev) {
    if (ev.budget == null) return null;
    final addPref = <String>[if (ev.salvage) 'salvage'];
    final addBan = <String>[
      if (ev.banUsed) 'used',
      if (ev.requireDgpu) 'igpu',
    ];
    final addMust = <String>[if (ev.requireDgpu) 'dgpu'];
    final setFields = <String, dynamic>{
      if (ev.cpuModel != null) 'cpuModel': ev.cpuModel!,
    };
    return AgentPatch(
      budget: ev.budget,
      goal: (ev.bootGoal || (ev.salvage && ev.budget! < 450)) ? 'boot' : null,
      setFields: setFields,
      addSets: {
        if (addPref.isNotEmpty) 'pref': addPref,
        if (addBan.isNotEmpty) 'ban': addBan,
        if (addMust.isNotEmpty) 'must': addMust,
      },
    );
  }

  bool _questionAsksKnownField(String q, AgentSessionState session) {
    if (session.request.budget != null && q.contains('预算') && !q.contains('超')) {
      return true;
    }
    return false;
  }

  String _priceConcernLead(BuildPlan? plan) {
    if (plan == null) return '收到，先把预算压下来重新算一版';
    final top = _topCostPart(plan);
    if (top == null) return '收到，先把预算压下来重新算一版';
    return '上套主要是 ${top.$1} 占了预算的 ${top.$2}%，我先把预算压下来看看怎么省';
  }

  String _priceBreakdownReply(BuildPlan plan) {
    final top = _topCostPart(plan);
    final total = plan.total.round();
    if (top == null) {
      return '当前这套合计 ¥$total，想压低总价可以直接说「降 500」或「预算改成 XXX」';
    }
    return '当前这套总价 ¥$total，花销最大的是 ${top.$1}（约 ¥${top.$3}，占总价 ${top.$2}%），想省钱可以直接说「降 500」或告诉我目标预算';
  }

  (String, int, int)? _topCostPart(BuildPlan plan) {
    final total = plan.total;
    if (total <= 0) return null;
    String? name;
    double maxP = 0;
    for (final e in plan.components.entries) {
      if (e.value.price > maxP) {
        maxP = e.value.price;
        name = '${e.value.category}（${e.value.model}）';
      }
    }
    for (final s in plan.storages) {
      if (s.price > maxP) {
        maxP = s.price;
        name = '硬盘（${s.model}）';
      }
    }
    if (name == null || maxP <= 0) return null;
    final pct = ((maxP / total) * 100).round().clamp(1, 99);
    return (name, pct, maxP.round());
  }

  Future<AgentTurnResult> _reRunForSession({
    required AgentSessionState targetSession,
    required List<AgentTraceStep> traces,
    required TokenUsageRecord usage,
    void Function(AgentTraceStep step)? onTrace,
  }) async {
    final prevIds = _extractPartIds(targetSession.currentPlan);
    final out = await _runSearch(
      req: targetSession.request,
      previousPartIds: prevIds,
      evaluationBudget: 80,
    );
    final exp = out.selected.isEmpty
        ? null
        : _localExplanation(out.selected, targetSession.request);
    return AgentTurnResult(
      session: targetSession,
      plans: out.selected,
      explanation: exp,
      traces: traces,
      usage: usage,
      evaluatedCount: out.evaluatedCount,
      shortfallHint: out.shortfallHint,
    );
  }

  bool _isSamePlan(BuildPlan a, BuildPlan b) {
    if (a.total.round() != b.total.round()) return false;
    const slots = ['cpu', 'gpu', 'motherboard', 'ram', 'psu', 'case', 'cooler'];
    for (final s in slots) {
      if (a[s]?.model != b[s]?.model) return false;
    }
    final sa = a.storages.isEmpty ? null : a.storages.first.model;
    final sb = b.storages.isEmpty ? null : b.storages.first.model;
    return sa == sb;
  }

  Map<String, String> _extractPartIds(BuildPlan? plan) {
    if (plan == null) return const {};
    final map = <String, String>{};
    for (final e in plan.components.entries) {
      final hit = index.library
          .where((s) => s.category == e.value.category && s.model == e.value.model)
          .firstOrNull;
      if (hit != null) map[e.key] = hit.id;
    }
    if (plan.storages.isNotEmpty) {
      final s0 = plan.storages.first;
      final hit = index.library
          .where((s) => s.category == '硬盘' && s.model == s0.model)
          .firstOrNull;
      if (hit != null) map['storage'] = hit.id;
    }
    return map;
  }

  PlanExplanation _localExplanation(
    List<RankedPlan> plans,
    AgentRequest req, {
    String? leadNote,
    String? upsellHint,
  }) {
    final primary = plans.first;
    final useDesc = req.describeUseCase();
    final gpuText = primary.gpu == null ? '核显直出' : primary.gpu!.model;
    final midYuan = primary.midTotalYuan.round();
    final budgetYuan = req.budget ?? midYuan;
    final remYuan = budgetYuan - midYuan;

    String why;
    if (leadNote != null && leadNote.trim().isNotEmpty) {
      why = '${_cleanCopy(leadNote)}，当前核心为 ${primary.cpu.model} 与 $gpuText';
    } else if (req.isBootGoal && primary.gpu == null && budgetYuan <= 450) {
      final remText = remYuan > 0 ? '，还能剩约 ¥$remYuan' : '';
      why =
          '¥$budgetYuan 预算还真能凑出一台！按二手核显亮机路线配了 ${primary.cpu.model} + ${primary.motherboard.model}（合计约 ¥$midYuan$remText），适合点亮和轻度日常使用';
    } else {
      final styleLead = req.isAggressive
          ? (primary.pcCase.id == 'case_salvage_openframe'
              ? '已切换极限激进路线，用开放式裸机架压榨外围预算，'
              : '已切换激进性能路线，贴近预算上限压榨核心算力，')
          : '';
      why =
          '$styleLead围绕「$useDesc」优先配置 ${primary.cpu.model} 与 $gpuText，${primary.focus.headline}';
    }

    final tradeParts = <String>[];
    if (upsellHint != null && upsellHint.trim().isNotEmpty) {
      tradeParts.add(upsellHint);
    }
    if (plans.length > 1) {
      final alt = plans[1];
      final diff = ((primary.midTotalFen - alt.midTotalFen) / 100).round();
      if (diff > 0) {
        tradeParts.add('备选「${alt.label}」可省约 ¥$diff');
      } else {
        tradeParts.add('另提供「${alt.label}」路线可切换对比');
      }
    }
    if (req.isBootGoal && req.allowSalvage && primary.gpu == null) {
      tradeParts.add('参考价未含运费，淘二手件前记得确认主板 BIOS 与成色');
    } else if (primary.grade == FeasibilityGrade.a) {
      tradeParts.add('按近期上沿报价仍稳妥落在预算内');
    } else if (primary.grade == FeasibilityGrade.b) {
      tradeParts.add('中位价合预算，采购时留意显卡与内存行情波动');
    } else if (primary.grade == FeasibilityGrade.c) {
      tradeParts.add('部分配件采用内置参考价，下单前建议核对实价');
    }

    final highlights = <String>[
      primary.focus.headline,
      '${primary.ram.ramGb ?? 8}GB ${primary.ram.ddr ?? ''} 内存搭配 ${primary.psu.psuWatts ?? 400}W 电源',
      '已通过插槽、内存代别与机箱板型兼容校验',
    ];

    return PlanExplanation(
      why: _cleanCopy(why),
      trade: _cleanCopy(tradeParts.join('，')),
      highlights: highlights,
      fromLlm: false,
    );
  }

  Map<String, dynamic> _buildExplainFacts(
    List<RankedPlan> plans,
    AgentRequest req,
  ) {
    final p = plans.first;
    final s = [
      for (final a in p.radar.capAxes)
        a.available ? double.parse((a.score * 100).toStringAsFixed(1)) : 0,
    ];
    final facts = <String>[p.focus.headline];
    if (plans.length > 1) {
      final diff = ((p.midTotalFen - plans[1].midTotalFen) / 100).round();
      if (diff > 0) facts.add('备选省$diff元');
    }
    return {
      'u': req.describeUseCase(),
      'a': [
        p.cpu.model,
        p.gpu?.model ?? '核显',
        p.ram.ramGb ?? 16,
        (p.midTotalFen / 100).round(),
      ],
      's': s,
      'facts': facts,
      'warn': p.warnings.take(2).toList(),
    };
  }

  List<Map<String, dynamic>> _buildTrackPrefetchItems(AgentRequest req) {
    final out = <Map<String, dynamic>>[];
    final seen = <String>{};
    final budget = (req.budget ?? 6000).toDouble();

    void addSlot(String slot, List<IndexedPart> pool, double budgetFactor, int limit) {
      final tracks = req.slotTracks[slot];
      if (tracks == null || tracks.isEmpty) return;
      final candidates = pool.where((p) {
        final baseQ = priceEngine.quoteOf(p.id);
        final scaled = baseQ.isKnown ? baseQ.midYuan * budgetFactor : 0.0;
        return !baseQ.isKnown || scaled <= budget * 0.85;
      }).toList()
        ..sort((a, b) => ((b.releaseYear ?? 2020)).compareTo(a.releaseYear ?? 2020));
      var added = 0;
      for (final p in candidates) {
        if (added >= limit || out.length >= 12) break;
        if (!seen.add(p.id)) continue;
        final baseQ = priceEngine.quoteOf(p.id);
        out.add({
          'id': p.id,
          'category': p.category,
          'brand': p.brand,
          'model': p.model,
          'tracks': [for (final t in tracks.take(2)) t.wire],
          if (baseQ.isKnown && !baseQ.estimated) 'refFen': baseQ.midFen,
        });
        added++;
      }
    }

    addSlot('cpu', index.cpus, 0.85, 3);
    addSlot('gpu', index.gpus, 0.72, 3);
    addSlot('motherboard', index.motherboards, 0.75, 3);
    addSlot('ram', index.rams, 0.75, 3);
    return out;
  }

  String _cleanCopy(String s) {
    var out = s.trim().replaceAll('\u00B7', ' ').replaceAll('\u2022', ' ');
    while (out.endsWith('\u3002')) {
      out = out.substring(0, out.length - 1).trimRight();
    }
    return out;
  }
}
