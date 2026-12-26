import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import '../ai/build_agent.dart' show AgentUpgradeRequiredException, parseAgentJson;
import '../analysis/compat_check.dart' show checkCompatibility;
import '../analysis/hardware_matcher.dart'
    show extractSpecsFromText, registerImmutableMatchIndex;
import '../analysis/hardware_resolver.dart';
import '../analysis/radar_axis.dart';
import '../cloud/auth_service.dart';
import '../cloud/cloud_app.dart';
import '../models/build_plan.dart';
import '../models/hardware_spec.dart';
import '../ocr/ocr_text.dart';
import '../storage/market_price_store.dart';
import '../utils/json_safe.dart';
import 'agent_chat_models.dart' show AgentPlanSnapshot;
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
  vision,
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

/// 方案解释文案（本地模板 0-token 生成，或可选由 LLM 润色，含结构化硬件选配思维链）
class PlanExplanation {
  const PlanExplanation({
    required this.why,
    required this.trade,
    required this.highlights,
    required this.fromLlm,
    this.reasoningSteps = const [],
  });

  final String why;
  final String trade;
  final List<String> highlights;
  final bool fromLlm;
  final List<ReasoningStep> reasoningSteps;
}

/// 从用户图片或粘贴文本中识别出的单件硬件配置条目
class VisionConfigItem {
  const VisionConfigItem({
    required this.category,
    this.brand = '',
    required this.model,
    this.price = 0,
    this.track,
  });

  final String category;
  final String brand;
  final String model;
  final double price;
  final PriceTrack? track;

  factory VisionConfigItem.fromJson(Map<String, dynamic> json) =>
      VisionConfigItem(
        category: asString(json['category']).trim(),
        brand: asString(json['brand']).trim(),
        model: asString(json['model']).trim(),
        price: asDouble(json['price']),
        track: parsePriceTrack(asString(json['track'])),
      );
}

/// 单轮智能体执行结果（含 1~3 套差异化方案、识别生成的配置单、自然对话回复、Token 用量与新会话状态）
class AgentTurnResult {
  const AgentTurnResult({
    required this.session,
    required this.plans,
    required this.explanation,
    required this.traces,
    required this.usage,
    required this.evaluatedCount,
    this.importedSnapshots = const [],
    this.reasoningSteps = const [],
    this.chatReply,
    this.clarification,
    this.shortfallHint,
  });

  final AgentSessionState session;
  final List<RankedPlan> plans;
  final List<AgentPlanSnapshot> importedSnapshots;
  final PlanExplanation? explanation;
  final List<AgentTraceStep> traces;
  final List<ReasoningStep> reasoningSteps;
  final TokenUsageRecord usage;
  final int evaluatedCount;
  final String? chatReply;
  final String? clarification;
  final String? shortfallHint;

  bool get hasPlans => plans.isNotEmpty || importedSnapshots.isNotEmpty;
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

/// 可选多模态图片分析通道（独立接口，保持既有 AgentCloudGateway 测试桩兼容）
abstract class VisionAnalysisGateway {
  Future<
      ({
        String content,
        bool isConfig,
        List<VisionConfigItem> items,
        TokenUsageRecord usage,
        bool visionUsed,
      })> analyzeImages({
    required List<String> imageDataUrls,
    required String prompt,
    required Map<String, dynamic> context,
    required String sessionId,
    String ocrText = '',
    List<Map<String, dynamic>> detectedParts = const [],
  });
}

/// 生产环境网关：统一走单云函数 aiChat 的低 Token 多 mode 通道
class CloudAgentGateway
    implements AgentCloudGateway, PriceFeedbackGateway, VisionAnalysisGateway {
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

  @override
  Future<
      ({
        String content,
        bool isConfig,
        List<VisionConfigItem> items,
        TokenUsageRecord usage,
        bool visionUsed,
      })> analyzeImages({
    required List<String> imageDataUrls,
    required String prompt,
    required Map<String, dynamic> context,
    required String sessionId,
    String ocrText = '',
    List<Map<String, dynamic>> detectedParts = const [],
  }) async {
    if (!CloudApp.isReady) {
      throw Exception('云端服务暂时不可用，请稍后重试');
    }
    if (!AuthService.instance.isLoggedIn) {
      throw Exception('需要登录后才能使用图片分析功能');
    }
    final res = await CloudApp.app.callFunction(
      name: 'aiChat',
      data: {
        'v': 1,
        'mode': 'agent_vision',
        'sessionId': sessionId,
        'data': {
          'images': imageDataUrls,
          'prompt': prompt,
          'c': context,
          if (ocrText.isNotEmpty) 'ocrText': ocrText,
          if (detectedParts.isNotEmpty) 'detectedParts': detectedParts,
        },
      },
    );
    final map = _extractMap(res);
    if (_agentVersion(map) < 8) {
      throw Exception('图片分析服务正在升级，稍后再试');
    }
    final content = asString(map['content']).trim();
    final items = <VisionConfigItem>[
      for (final raw in asList(map['items']))
        if (raw is Map)
          VisionConfigItem.fromJson(Map<String, dynamic>.from(raw)),
    ].where((it) => it.category.isNotEmpty && it.model.isNotEmpty).toList();
    final isConfig = (map['isConfig'] == true || items.length >= 2) &&
        items.isNotEmpty;
    if (content.isEmpty && items.isEmpty) {
      throw Exception('AI 暂未返回图片分析结果，请重试');
    }
    final usageMap = map['usage'] is Map
        ? Map<String, dynamic>.from(map['usage'] as Map)
        : null;
    return (
      content: content.isNotEmpty
          ? content
          : '已按图片内容整理出配置单，可查看兼容性与六维评分并继续微调',
      isConfig: isConfig,
      items: items,
      usage: TokenUsageRecord.fromApiJson(usageMap),
      visionUsed: map['visionUsed'] != false,
    );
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
  static const int kExplainPrefixBudget = 320;
  static const int kExplainOutputBudget = 440;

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
      List<ReasoningStep> reasoningSteps = const [],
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
        reasoningSteps: reasoningSteps,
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

    // ===== 6.5 优先级 6.5：用户直接发来一套配置清单文本 → 0-Token 生成交互式配置单与兼容/雷达评估 =====
    final pastedRes = _tryHandlePastedConfigText(
      input: input,
      evidence: evidence,
      session: memSession,
      rid: rid,
      traces: traces,
      usage: usage,
      emit: emit,
    );
    if (pastedRes != null) {
      return pastedRes;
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
      final salvaged = _patchFromLocalEvidence(evidence, rawText: input);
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
        final localPatchFallback = _patchFromLocalEvidence(
          evidence,
          rawText: input,
          extraReasoning: report.patch.reasoning,
        );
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

        // 先把已推断出的游戏/负载条件与思维链写进会话记忆，下轮用户直接报预算数字就能承接
        var clarifySession = memSession.withMemory(phase: DialoguePhase.collecting);
        final workloadOnlyPatch = AgentPatch(
          weights: report.patch.weights,
          goal: report.patch.goal,
          setFields: report.patch.setFields,
          addSets: report.patch.addSets,
          delSets: report.patch.delSets,
          trackOverrides: report.patch.trackOverrides,
          reasoning: report.patch.reasoning,
        );
        if (workloadOnlyPatch.hasBuildChanges) {
          clarifySession = clarifySession.withMemory(
            request: mergeAndValidatePatch(
              clarifySession.request,
              workloadOnlyPatch,
            ).copyWith(clearQuestion: true),
          );
        }
        final clarifyWorkload = report.patch.reasoning ??
            _inferLocalWorkloadReasoning(input, clarifySession.request);
        if (clarifyWorkload != null) {
          clarifySession = clarifySession.withMemory(
            workloadReasoning: clarifyWorkload,
            lastBuildText: input,
          );
        }
        final clarifySteps = _reasoningStepsFromWorkload(clarifyWorkload);

        final q = report.patch.question;
        if (q != null &&
            q.isNotEmpty &&
            !_questionAsksKnownField(q, clarifySession)) {
          return finishReply(
            nextSession: clarifySession,
            reply: q,
            isClarification: true,
            reasoningSteps: clarifySteps,
          );
        }
        if (report.needFields.contains('b') && clarifySession.request.budget == null) {
          final askText = clarifyWorkload != null && clarifyWorkload.target.isNotEmpty
              ? '${clarifyWorkload.target}${clarifyWorkload.profile.isNotEmpty ? '：${clarifyWorkload.profile}' : ''}，你大致预算是多少？直接说个数字就行'
              : '大致预算是多少？直接说个数字就行，比如 200 捡垃圾、4500 打网游或 6000 玩 3A';
          return finishReply(
            nextSession: clarifySession,
            reply: askText,
            isClarification: true,
            reasoningSteps: clarifySteps,
          );
        }
        return _recoverFromFailure(
          session: clarifySession,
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
            reasoning: finalPatch.reasoning,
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
        reasoning: effectivePatch.reasoning,
      );
    }

    final req = mergeAndValidatePatch(session.request, effectivePatch);
    final inferredLocalWorkload =
        _inferLocalWorkloadReasoning(session.lastBuildText ?? '', req);
    final WorkloadReasoning? activeWorkload = effectivePatch.reasoning ??
        (effectivePatch.weights != null || effectivePatch.goal != null
            ? (inferredLocalWorkload ?? session.workloadReasoning)
            : (session.workloadReasoning ?? inferredLocalWorkload));
    if (req.needsClarification) {
      final qText = _cleanCopy(req.question ?? '请补充目标预算（元）');
      return AgentTurnResult(
        session: session
            .advance(
              rid: rid,
              nextRequest: req,
              nextPlan: session.currentPlan,
              nextPhase: DialoguePhase.collecting,
              nextWorkloadReasoning: activeWorkload,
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
            nextWorkloadReasoning: activeWorkload,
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
            nextWorkloadReasoning: activeWorkload,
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
              nextWorkloadReasoning: activeWorkload,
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

    // ===== D. 生成自然说明与硬件选配思维链（0-Token 基于实选方案拼装 + 可选 LLM 深度润色）=====
    final primary = finalOutput.selected.first;
    final localChain = _buildHardwareReasoningChain(
      plans: finalOutput.selected,
      req: searchReq,
      workload: activeWorkload,
      upsellHint: decision.upsellHint,
    );
    var explanation = _localExplanation(
      finalOutput.selected,
      searchReq,
      leadNote: effectiveLeadNote,
      upsellHint: decision.upsellHint,
      workload: activeWorkload,
      reasoningSteps: localChain,
    );

    if (enableAiExplain && usage.llmCalls < kMaxLlmCalls) {
      final facts = _buildExplainFacts(
        finalOutput.selected,
        searchReq,
        workload: activeWorkload,
      );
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
            final parsedChain = _parseExplainChain(j['chain']);
            if (why.isNotEmpty || parsedChain.isNotEmpty) {
              explanation = PlanExplanation(
                why: why.isNotEmpty ? why : explanation.why,
                trade: trade.isNotEmpty ? trade : explanation.trade,
                highlights: explanation.highlights,
                fromLlm: true,
                reasoningSteps:
                    parsedChain.length >= 2 ? parsedChain : localChain,
              );
              emit(
                TraceStepKind.explain,
                '整理选配思维链',
                '已结合具体用途梳理各配件选型理由与取舍',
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
          nextWorkloadReasoning: activeWorkload,
        )
        .appendTurn('a', '已生成 ¥${primary.midTotalYuan.round()} 方案：${primary.cpu.model}');

    return AgentTurnResult(
      session: nextSession,
      plans: finalOutput.selected,
      explanation: explanation,
      traces: traces,
      reasoningSteps: explanation.reasoningSteps,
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

  AgentPatch? _patchFromLocalEvidence(
    LocalEvidence ev, {
    String rawText = '',
    WorkloadReasoning? extraReasoning,
  }) {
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
    final inferred = _inferLocalWorkloadPreset(rawText);
    final addSw = <String>[if (inferred != null) inferred.swName];
    if (inferred != null && ev.budget! >= 2800) {
      if (inferred.minRamGb != null && !setFields.containsKey('ram')) {
        setFields['ram'] = inferred.minRamGb!;
      }
      if (inferred.minSsdGb != null &&
          ev.budget! >= 4000 &&
          !setFields.containsKey('ssd')) {
        setFields['ssd'] = inferred.minSsdGb!;
      }
    }
    return AgentPatch(
      budget: ev.budget,
      weights: inferred?.weights,
      goal: (ev.bootGoal || (ev.salvage && ev.budget! < 450)) ? 'boot' : null,
      setFields: setFields,
      addSets: {
        if (addPref.isNotEmpty) 'pref': addPref,
        if (addBan.isNotEmpty) 'ban': addBan,
        if (addMust.isNotEmpty) 'must': addMust,
        if (addSw.isNotEmpty) 'sw': addSw,
      },
      reasoning: extraReasoning ?? inferred?.reasoning,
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
    final chain = out.selected.isEmpty
        ? const <ReasoningStep>[]
        : _buildHardwareReasoningChain(
            plans: out.selected,
            req: targetSession.request,
            workload: targetSession.workloadReasoning,
          );
    final exp = out.selected.isEmpty
        ? null
        : _localExplanation(
            out.selected,
            targetSession.request,
            workload: targetSession.workloadReasoning,
            reasoningSteps: chain,
          );
    return AgentTurnResult(
      session: targetSession,
      plans: out.selected,
      explanation: exp,
      traces: traces,
      reasoningSteps: chain,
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
    WorkloadReasoning? workload,
    List<ReasoningStep> reasoningSteps = const [],
  }) {
    final primary = plans.first;
    final useDesc = (workload != null && workload.target.isNotEmpty)
        ? workload.target
        : req.describeUseCase();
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
      reasoningSteps: reasoningSteps,
    );
  }

  /// 常见游戏/软件的本地 0-Token 负载画像（作为云端 think 之外的离线与快捷指令兜底）
  ({
    String swName,
    Map<String, double> weights,
    int? minRamGb,
    int? minSsdGb,
    WorkloadReasoning reasoning,
  })? _inferLocalWorkloadPreset(String rawText) {
    final s = rawText.trim();
    if (s.isEmpty) return null;
    if (RegExp(r'洛克王国世界|洛克王国[：:]?世界').hasMatch(s)) {
      return (
        swName: '洛克王国世界',
        weights: const {'aaa': 0.75, 'gen': 0.25},
        minRamGb: 16,
        minSsdGb: 1000,
        reasoning: const WorkloadReasoning(
          target: '洛克王国：世界（虚幻 5 开放世界）',
          profile: '侧重显卡渲染与显存，开放世界大地图同时吃内存容量和固态读写，主流 6 核以上 CPU 即可不拖后腿',
          steps: [
            '负载判断：虚幻 5 开放世界渲染压力集中在显卡，建议 8GB 及以上显存保高画质流畅',
            '内存存储：大地图切换吃内存与固态加载速度，建议 16GB 起步配 NVMe 固态',
            '处理器取舍：选高性价比主流中端 CPU 稳住帧率下限，把预算留给显卡',
          ],
        ),
      );
    }
    if (RegExp(r'黑神话|悟空').hasMatch(s)) {
      return (
        swName: '黑神话悟空',
        weights: const {'aaa': 0.85, 'gen': 0.15},
        minRamGb: 16,
        minSsdGb: 1000,
        reasoning: const WorkloadReasoning(
          target: '黑神话：悟空（虚幻 5 大型 3A）',
          profile: '极度吃显卡算力与显存，光追和高画质下预算应尽量倾斜给独显',
          steps: [
            '负载判断：虚幻 5 重度光照与阴影渲染对显卡算力最敏感',
            '预算倾斜：优先保显卡档位与显存容量，CPU 满足不瓶颈即可',
          ],
        ),
      );
    }
    if (RegExp(r'无限暖暖|燕云十六声|怪物猎人荒野|怪猎荒野|赛博朋克|2077|GTA|鸣潮', caseSensitive: false)
        .hasMatch(s)) {
      final m = RegExp(
        r'无限暖暖|燕云十六声|怪物猎人荒野|怪猎荒野|赛博朋克|2077|GTA\s*\d*|鸣潮',
        caseSensitive: false,
      ).firstMatch(s);
      final name = m?.group(0) ?? '大型开放世界游戏';
      return (
        swName: name,
        weights: const {'aaa': 0.80, 'gen': 0.20},
        minRamGb: 16,
        minSsdGb: 1000,
        reasoning: WorkloadReasoning(
          target: '$name（大型 3D 开放世界）',
          profile: '主要吃显卡算力与显存容量，开放世界大场景对内存容量与 NVMe 固态读取速度要求也较高',
          steps: const [
            '负载判断：大型 3D 场景渲染核心瓶颈在显卡与显存',
            '平台配套：优先保障 16GB 以上内存与 NVMe 固态，减少贴图加载卡顿',
          ],
        ),
      );
    }
    if (RegExp(r'CS2|无畏契约|瓦罗兰特|永劫无间|三角洲|APEX|PUBG|吃鸡|网游|电竞', caseSensitive: false)
        .hasMatch(s)) {
      return (
        swName: '高帧竞技网游',
        weights: const {'es': 0.85, 'gen': 0.15},
        minRamGb: 16,
        minSsdGb: 500,
        reasoning: const WorkloadReasoning(
          target: '高帧率竞技网游',
          profile: '更吃 CPU 单核性能与大三级缓存（如 X3D）来拉高 1% Low 帧，中端独显即可跑出高帧率',
          steps: [
            '负载判断：竞技网游高帧场景瓶颈常在 CPU 单核与缓存延迟',
            '显卡取舍：不必盲目冲旗舰卡，把合适预算给到强单核处理器与双通道内存',
          ],
        ),
      );
    }
    if (RegExp(r'剪辑|达芬奇|PR|Premiere|AE|Blender|C4D|视频创作', caseSensitive: false)
        .hasMatch(s)) {
      return (
        swName: '视频剪辑与三维创作',
        weights: const {'vid': 0.75, 'gen': 0.25},
        minRamGb: 32,
        minSsdGb: 1000,
        reasoning: const WorkloadReasoning(
          target: '视频剪辑与内容创作',
          profile: '多核 CPU 编解码、32GB 以上内存与高速 NVMe 素材盘缺一不可，显卡负责加速特效与导出',
          steps: [
            '内存底线：多轨时间线与高码率素材优先保障 32GB 及以上内存',
            '多核加速：均衡 CPU 多核与独显硬件编解码能力，兼顾预览流畅度',
          ],
        ),
      );
    }
    if (RegExp(r'本地\s*AI|AI\s*绘图|Stable\s*Diffusion|ComfyUI|DeepSeek|炼丹|大模型',
            caseSensitive: false)
        .hasMatch(s)) {
      return (
        swName: '本地 AI 推理与绘图',
        weights: const {'ai': 0.80, 'gen': 0.20},
        minRamGb: 32,
        minSsdGb: 1000,
        reasoning: const WorkloadReasoning(
          target: '本地 AI 推理与生成',
          profile: '核心瓶颈在显卡显存容量与 CUDA 生态支持，显存大小直接决定能跑的模型规模',
          steps: [
            '显存优先：优先选择大显存显卡，NVIDIA 显卡在 CUDA 生态兼容性上更省心',
            '内存存储：系统内存建议 32GB 起步，留足大模型权重文件存储空间',
          ],
        ),
      );
    }
    return null;
  }

  WorkloadReasoning? _inferLocalWorkloadReasoning(
    String rawText,
    AgentRequest req,
  ) {
    final fromText = _inferLocalWorkloadPreset(rawText);
    if (fromText != null) return fromText.reasoning;
    for (final sw in req.sw) {
      final fromSw = _inferLocalWorkloadPreset(sw);
      if (fromSw != null) return fromSw.reasoning;
    }
    if (req.isBootGoal) {
      return const WorkloadReasoning(
        target: '低预算亮机与日常基础使用',
        profile: '以能稳定点亮、通过兼容校验并严格卡在预算线内为第一目标，优先保基础平台可用性',
      );
    }
    if (req.isOfficeIgpu) {
      return const WorkloadReasoning(
        target: '静音核显办公家用',
        profile: '省去独显开销与发热噪音，把预算集中在带核显处理器、多任务内存与高速固态',
      );
    }
    return null;
  }

  List<ReasoningStep> _reasoningStepsFromWorkload(WorkloadReasoning? workload) {
    if (workload == null || !workload.isNotEmpty) return const [];
    final out = <ReasoningStep>[];
    if (workload.target.isNotEmpty || workload.profile.isNotEmpty) {
      final detail = workload.target.isNotEmpty && workload.profile.isNotEmpty
          ? '${workload.target}，${workload.profile}'
          : (workload.profile.isNotEmpty ? workload.profile : workload.target);
      out.add(ReasoningStep(title: '需求拆解', detail: _cleanCopy(detail)));
    }
    for (final raw in workload.steps.take(3)) {
      final idx = raw.indexOf('：');
      if (idx > 0 && idx <= 8) {
        out.add(
          ReasoningStep(
            title: _cleanCopy(raw.substring(0, idx)),
            detail: _cleanCopy(raw.substring(idx + 1)),
          ),
        );
      } else {
        out.add(ReasoningStep(title: '选配思路', detail: _cleanCopy(raw)));
      }
    }
    return out;
  }

  /// 基于真实选定方案与场景需求，生成 0 幻觉的 5 步硬件选配思维链
  List<ReasoningStep> _buildHardwareReasoningChain({
    required List<RankedPlan> plans,
    required AgentRequest req,
    WorkloadReasoning? workload,
    String? upsellHint,
  }) {
    final p = plans.first;
    final steps = <ReasoningStep>[];

    // 1) 需求拆解：优先使用云端 think 或本地游戏/软件画像
    final targetLabel = (workload != null && workload.target.isNotEmpty)
        ? workload.target
        : (req.sw.isNotEmpty ? req.sw.first : req.describeUseCase());
    final resTag = req.res != null ? '${req.res == 2160 ? '4K' : req.res == 1440 ? '2K' : '1080P'} ' : '';
    final profileText = (workload != null && workload.profile.isNotEmpty)
        ? workload.profile
        : _defaultProfileFor(req);
    steps.add(
      ReasoningStep(
        title: '需求拆解',
        detail: _cleanCopy('目标为「$resTag$targetLabel」，$profileText'),
      ),
    );

    // 2) 预算切分：全部基于本次真实价格数字计算
    final midYuan = p.midTotalYuan.round();
    final budgetYuan = req.budget ?? midYuan;
    final cpuYuan = p.plan['cpu']?.price.round() ?? 0;
    final gpuYuan = p.plan['gpu']?.price.round() ?? 0;
    final coreYuan = cpuYuan + gpuYuan;
    final corePct = midYuan > 0 ? ((coreYuan * 100) / midYuan).round().clamp(1, 99) : 0;
    if (p.gpu != null) {
      final remain = budgetYuan - midYuan;
      final remNote = remain >= 150 ? '，预留约 ¥$remain 应对行情波动' : '';
      steps.add(
        ReasoningStep(
          title: '预算分配',
          detail: _cleanCopy(
            '预算 ¥$budgetYuan 实算 ¥$midYuan，核心算力占 $corePct%（显卡 ¥$gpuYuan + 处理器 ¥$cpuYuan），其余分配给平台、内存与供电$remNote',
          ),
        ),
      );
    } else {
      steps.add(
        ReasoningStep(
          title: '预算分配',
          detail: _cleanCopy(
            '预算 ¥$budgetYuan 实算 ¥$midYuan，采用核显方案省下独显开销，重点保证处理器（¥$cpuYuan）、内存与固态体验',
          ),
        ),
      );
    }

    // 3) 显卡与处理器选型理由
    final cpuAxes = {
      for (final a in p.radar.perfAxes) a.label: a,
      for (final a in p.radar.capAxes) a.label: a,
    };
    final aaaPct = cpuAxes['3A 游戏']?.available == true
        ? (cpuAxes['3A 游戏']!.score * 100).round()
        : null;
    final esPct = cpuAxes['网游']?.available == true
        ? (cpuAxes['网游']!.score * 100).round()
        : null;
    final aiPct = cpuAxes['AI 创作']?.available == true
        ? (cpuAxes['AI 创作']!.score * 100).round()
        : null;

    if (p.gpu != null) {
      final vramText = p.gpu!.vramGb != null ? '${p.gpu!.vramGb}GB 显存' : '';
      final gpuMetric = (req.weights['ai'] ?? 0) >= 0.4 && aiPct != null
          ? '，AI 维度达 $aiPct%'
          : (req.weights['es'] ?? 0) >= 0.5 && esPct != null
              ? '，网游维度达 $esPct%'
              : aaaPct != null
                  ? '，3A 维度达 $aaaPct%'
                  : '';
      final cpuTrait = p.cpu.model.toUpperCase().contains('X3D')
          ? '大缓存强化高帧与低延迟'
          : (req.heavyMultiLoad ? '多核能力兼顾创作与多任务' : '单多核均衡不给显卡拖后腿');
      steps.add(
        ReasoningStep(
          title: '核心选型',
          detail: _cleanCopy(
            '显卡选 ${p.gpu!.model}${vramText.isNotEmpty ? '（$vramText）' : ''}$gpuMetric，处理器配 ${p.cpu.model}（$cpuTrait）',
          ),
        ),
      );
    } else {
      steps.add(
        ReasoningStep(
          title: '核心选型',
          detail: _cleanCopy(
            '处理器选带核显的 ${p.cpu.model}，免独显直出降低整机功耗与噪音',
          ),
        ),
      );
    }

    // 4) 平台、内存与存储搭配
    final ramGb = p.ram.ramGb ?? 16;
    final ramDdr = p.ram.ddr ?? '';
    final ssdGb = p.storage.ssdGb ?? 500;
    final ssdLabel = ssdGb >= 1000
        ? '${(ssdGb / 1000).toStringAsFixed(ssdGb % 1000 == 0 ? 0 : 1)}TB'
        : '${ssdGb}GB';
    final coolerName = p.cooler.preset.model;
    final mbSocket = p.motherboard.socket ?? '';
    steps.add(
      ReasoningStep(
        title: '平台与存储',
        detail: _cleanCopy(
          '${p.motherboard.model}${mbSocket.isNotEmpty ? '（$mbSocket）' : ''} 配 ${ramGb}GB $ramDdr 内存与 $ssdLabel 固态，$coolerName 压制散热，插槽与内存代别校验通过',
        ),
      ),
    );

    // 5) 供电余量与方案取舍
    final sysW = p.radar.watts?.round();
    final psuW = p.psu.psuWatts;
    final pwrText = (sysW != null && psuW != null)
        ? '整机估算约 ${sysW}W，配 ${psuW}W 电源留足峰值余量'
        : '已配 ${p.psu.model} 保障供电稳定';
    final tradeBits = <String>[pwrText];
    if (plans.length > 1) {
      final alt = plans[1];
      final diff = ((p.midTotalFen - alt.midTotalFen) / 100).round();
      if (diff > 50) {
        tradeBits.add('想更省钱可切「${alt.label}」省约 ¥$diff');
      } else if (diff < -50) {
        tradeBits.add('追求更强性能可切「${alt.label}」加约 ¥${-diff}');
      } else {
        tradeBits.add('顶部可切换「${alt.label}」对比侧重');
      }
    } else if (upsellHint != null && upsellHint.isNotEmpty) {
      tradeBits.add(upsellHint);
    }
    steps.add(
      ReasoningStep(
        title: '供电与取舍',
        detail: _cleanCopy(tradeBits.join('，')),
      ),
    );

    return steps;
  }

  String _defaultProfileFor(AgentRequest req) {
    if (req.isBootGoal) return '以能稳定亮机并卡紧预算为首要目标';
    if (req.isOfficeIgpu) return '优先静音低功耗与日常多任务流畅，不必把预算花在独显';
    final top = req.weights.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
    switch (top) {
      case 'aaa':
        return '游戏画质渲染最吃显卡算力与显存，先保独显档位再配不瓶颈的处理器';
      case 'es':
        return '竞技网游高帧率更看重 CPU 单核与缓存延迟，配合中端独显更稳帧';
      case 'vid':
        return '视频创作同时看重多核处理器、大容量内存与高速固态';
      case 'ai':
        return '本地 AI 计算优先看显卡显存容量与加速生态支持';
      default:
        return '兼顾单多核、独显与内存存储均衡，避免出现明显短板';
    }
  }

  List<ReasoningStep> _parseExplainChain(dynamic raw) {
    if (raw is! List) return const [];
    final out = <ReasoningStep>[];
    for (final item in raw.take(5)) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final t = _cleanCopy(asString(m['t'] ?? m['title']));
      final d = _cleanCopy(asString(m['d'] ?? m['detail']));
      if (t.isNotEmpty && d.isNotEmpty) {
        out.add(ReasoningStep(title: t, detail: d));
      }
    }
    return out;
  }

  Map<String, dynamic> _buildExplainFacts(
    List<RankedPlan> plans,
    AgentRequest req, {
    WorkloadReasoning? workload,
  }) {
    final p = plans.first;
    final s = [
      for (final a in p.radar.capAxes)
        a.available ? double.parse((a.score * 100).toStringAsFixed(1)) : 0,
    ];
    final facts = <String>[p.focus.headline];
    if (p.radar.watts != null) {
      facts.add('估算整机${p.radar.watts!.round()}W');
    }
    if (plans.length > 1) {
      final diff = ((p.midTotalFen - plans[1].midTotalFen) / 100).round();
      if (diff > 0) facts.add('备选省$diff元');
    }
    return {
      'u': req.describeUseCase(),
      if (workload != null && workload.target.isNotEmpty) 'target': workload.target,
      if (workload != null && workload.profile.isNotEmpty)
        'profile': workload.profile,
      if (req.budget != null) 'budget': req.budget,
      'parts': {
        'cpu': '${p.cpu.model} ¥${p.plan['cpu']?.price.round() ?? 0}',
        'gpu': p.gpu == null
            ? '核显'
            : '${p.gpu!.model} ¥${p.plan['gpu']?.price.round() ?? 0}',
        'mb': p.motherboard.model,
        'ram': '${p.ram.ramGb ?? 16}GB ${p.ram.ddr ?? ''}'.trim(),
        'ssd': p.storage.model,
        'psu': '${p.psu.psuWatts ?? 0}W ${p.psu.model}'.trim(),
      },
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

  /// 聊天图片上传分析：读取并校验图片 → 本地快速 OCR 匹配硬件库实时参考价 → 云端多模态视觉分析 → 写入多轮上下文记忆
  Future<AgentTurnResult> handleImageMessage({
    required List<String> imagePaths,
    required String text,
    required AgentSessionState session,
    String? turnId,
    void Function(AgentTraceStep step)? onTrace,
    Future<String> Function(String path)? ocrExtractor,
  }) async {
    final traces = <AgentTraceStep>[];
    void emit(TraceStepKind kind, String title, String detail) {
      final step = AgentTraceStep(kind: kind, title: title, detail: detail);
      traces.add(step);
      onTrace?.call(step);
    }

    final cleanPaths = imagePaths
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .take(3)
        .toList();
    if (cleanPaths.isEmpty) {
      return handleMessage(
        text: text,
        session: session,
        turnId: turnId,
        onTrace: onTrace,
      );
    }

    final rid = (turnId != null && turnId.trim().isNotEmpty)
        ? turnId.trim()
        : _newRid();
    if (turnId != null && session.appliedRids.contains(rid)) {
      return AgentTurnResult(
        session: session,
        plans: const [],
        explanation: null,
        traces: const [],
        usage: const TokenUsageRecord(),
        evaluatedCount: 0,
        chatReply: '这张图片我已经分析过了',
      );
    }

    if (_gateway is! VisionAnalysisGateway) {
      throw Exception('当前环境暂不支持图片分析');
    }

    emit(
      TraceStepKind.vision,
      '准备图片内容',
      '正在读取 ${cleanPaths.length} 张图片并核对本地硬件库',
    );

    final dataUrls = <String>[];
    final ocrBuffer = StringBuffer();
    final effectiveOcr = ocrExtractor ?? ocrImagePath;
    var totalRawBytes = 0;

    for (var i = 0; i < cleanPaths.length; i++) {
      final path = cleanPaths[i];
      final file = File(path);
      if (!await file.exists()) {
        throw Exception('所选图片已失效，请重新选择');
      }
      final bytes = await file.readAsBytes();
      final mime = _detectImageMime(bytes);
      if (mime == null) {
        throw Exception('仅支持 JPEG、PNG 或 WebP 格式图片');
      }
      if (bytes.length > 700 * 1024) {
        throw Exception('单张图片体积过大，请换一张清晰度适中的图片');
      }
      totalRawBytes += bytes.length;
      if (totalRawBytes > 1750 * 1024) {
        throw Exception('多张图片总大小超出限制，请减少数量或换小一点的图片');
      }
      dataUrls.add('data:image/$mime;base64,${base64Encode(bytes)}');

      // 静默尝试本地中文 OCR 提取型号文字，用于补充本地实时行情与纯文本降级
      try {
        final piece = (await effectiveOcr(path)).trim();
        if (piece.isNotEmpty) {
          if (ocrBuffer.isNotEmpty) ocrBuffer.write('\n---\n');
          ocrBuffer.write(piece);
        }
      } catch (_) {}
    }

    final ocrText = ocrBuffer.toString().trim();
    final detectedParts = <Map<String, dynamic>>[];
    final ocrMatchedSpecs = <HardwareSpec>[];
    if (ocrText.isNotEmpty) {
      try {
        registerImmutableMatchIndex(index.library, index.matchIndex);
        final matched = extractSpecsFromText(ocrText, index.library);
        final seenIds = <String>{};
        for (final spec in matched) {
          if (!seenIds.add(spec.id) || detectedParts.length >= 10) continue;
          ocrMatchedSpecs.add(spec);
          final q = priceEngine.quoteOf(spec.id);
          final briefSpecs = spec.specs
              .take(3)
              .map((s) => '${s.label}:${s.value}')
              .join(' ');
          detectedParts.add({
            'category': spec.category,
            'brand': spec.brand,
            'model': spec.model,
            if (q.isKnown) 'marketYuan': q.midYuan.round(),
            if (q.isKnown) 'track': q.track.label,
            if (q.isKnown) 'freshness': q.freshnessLabel,
            if (briefSpecs.isNotEmpty) 'specBrief': briefSpecs,
          });
        }
      } catch (_) {}
    }

    final prompt = text.trim().isNotEmpty
        ? text.trim()
        : (cleanPaths.length > 1
            ? '帮我分析这 ${cleanPaths.length} 张图里的电脑硬件或配置信息'
            : '帮我分析这张图里的电脑硬件或配置信息');

    emit(
      TraceStepKind.vision,
      '视觉与硬件分析',
      detectedParts.isNotEmpty
          ? '已匹配 ${detectedParts.length} 款库内参考价，正在综合分析图片'
          : '正在结合装机知识分析图片细节',
    );

    final visionGw = _gateway as VisionAnalysisGateway;
    final res = await visionGw.analyzeImages(
      imageDataUrls: dataUrls,
      prompt: prompt,
      context: session.buildCloudContext(includeHistory: true),
      sessionId: session.sessionId,
      ocrText: ocrText.length > 2000 ? ocrText.substring(0, 2000) : ocrText,
      detectedParts: detectedParts,
    );

    final cleaned = _cleanVisionCopy(res.content);

    // 若图片包含电脑配置清单（视觉返回结构化清单，或本地 OCR 命中 ≥2 个不同品类），自动生成交互式配置单卡片
    List<VisionConfigItem> configItems = const [];
    if (res.isConfig && res.items.isNotEmpty) {
      configItems = res.items;
    } else if (ocrText.isNotEmpty) {
      final parsedOcr = parseEcommerceConfigLines(ocrText, index.library);
      final parsedCats = {for (final p in parsedOcr) p.category};
      if (parsedCats.length >= 2 &&
          (parsedCats.contains('CPU') || parsedCats.contains('显卡'))) {
        configItems = [
          for (final p in parsedOcr)
            VisionConfigItem(
              category: p.category,
              brand: p.brand,
              model: p.model,
              price: p.price,
              track: _trackFromHint(p.trackHint),
            ),
        ];
      } else if (ocrMatchedSpecs.isNotEmpty) {
        final ocrCats = {for (final s in ocrMatchedSpecs) s.category};
        if (ocrCats.length >= 2 &&
            (ocrCats.contains('CPU') || ocrCats.contains('显卡'))) {
          configItems = [
            for (final s in ocrMatchedSpecs)
              VisionConfigItem(
                category: s.category,
                brand: s.brand,
                model: s.model,
              ),
          ];
        }
      }
    }

    AgentPlanSnapshot? generatedSnap;
    if (configItems.length >= 2) {
      generatedSnap = _buildConfigSnapshotFromItems(
        configItems,
        planName: '图内配置单',
        label: '图内配置单',
        explicitPriceLabel: '图内标价',
      );
      if (generatedSnap != null) {
        emit(
          TraceStepKind.done,
          '生成图内配置单',
          '已整理 ${configItems.length} 件配件并完成兼容与六维测算',
        );
      }
    }

    final userTurnMemo = '[图片×${cleanPaths.length}] $prompt';
    final assistantMemo =
        cleaned.length > 180 ? '${cleaned.substring(0, 180)}…' : cleaned;
    var nextSession = session
        .appendTurn('u', userTurnMemo)
        .appendTurn('a', assistantMemo);
    if (generatedSnap != null) {
      final seededReq = nextSession.request.budget == null &&
              generatedSnap.midTotalYuan > 0
          ? nextSession.request.copyWith(budget: generatedSnap.midTotalYuan)
          : nextSession.request;
      nextSession = nextSession.advance(
        rid: rid,
        nextRequest: seededReq,
        nextPlan: generatedSnap.plan,
        nextPhase: DialoguePhase.showingPlan,
        clearPendingOffer: true,
        clearFailureReason: true,
      );
    }

    return AgentTurnResult(
      session: nextSession,
      plans: const [],
      importedSnapshots:
          generatedSnap != null ? [generatedSnap] : const [],
      explanation: null,
      traces: traces,
      usage: res.usage,
      evaluatedCount: generatedSnap != null ? 1 : 0,
      chatReply: cleaned,
    );
  }

  static const Map<String, String> _kCategorySlotMap = {
    'CPU': 'cpu',
    '主板': 'motherboard',
    '显卡': 'gpu',
    '内存': 'ram',
    '硬盘': 'storage',
    '电源': 'psu',
    '机箱': 'case',
    '散热': 'cooler',
  };

  /// 把图片或文本识别出的配件条目组装为可交互的 AgentPlanSnapshot（自动对齐库内型号、补行情价、跑兼容检查与六维重点）
  AgentPlanSnapshot? _buildConfigSnapshotFromItems(
    List<VisionConfigItem> rawItems, {
    required String planName,
    required String label,
    required String explicitPriceLabel,
  }) {
    final components = <String, PlanComponent>{};
    final storages = <PlanComponent>[];
    final partMeta = <String, AgentPartPriceMeta>{};
    var highDeltaYuan = 0;
    var hasRefPrice = false;

    for (final raw in rawItems) {
      final slot = _kCategorySlotMap[raw.category];
      if (slot == null || raw.model.trim().isEmpty) continue;
      if (slot != 'storage' && components.containsKey(slot)) continue;

      final resolved = resolveHardware(
        raw.category,
        raw.model,
        index.library,
        brand: raw.brand,
      );
      final aligned = resolved.catalogSpec;
      // 缺显存/缺 DDR 代别或魔改件保留原型号名，避免静默折叠掉一键确认选项
      final keepRawName = resolved.needsConfirm || resolved.isReview;
      final brand = (aligned != null && !keepRawName)
          ? aligned.brand
          : (raw.brand.isNotEmpty ? raw.brand : (resolved.gpuBrand ?? ''));
      final model = (aligned != null && !keepRawName)
          ? aligned.model
          : (resolved.isReview
              ? raw.model.trim()
              : expandEcommerceShorthand(raw.category, raw.model));
      final category = aligned?.category ?? raw.category;

      PriceQuote? quote;
      if (aligned != null && !keepRawName) {
        final allowed = raw.track != null ? {raw.track!} : null;
        final qTrack = priceEngine.quoteFor(aligned.id, allowedTracks: allowed);
        quote = qTrack.isKnown ? qTrack : priceEngine.quoteOf(aligned.id);
      }

      double finalPrice;
      bool isRef;
      AgentPartPriceMeta? meta;

      if (raw.price > 0) {
        finalPrice = raw.price.roundToDouble();
        isRef = false;
        final track = raw.track ?? quote?.track ?? PriceTrack.newRetail;
        meta = AgentPartPriceMeta(
          partId: aligned?.id ?? '',
          track: track,
          freshnessLabel: explicitPriceLabel,
          lowYuan: quote != null && quote.isKnown ? quote.lowYuan.round() : 0,
          highYuan: quote != null && quote.isKnown ? quote.highYuan.round() : 0,
          asOfMs: DateTime.now().millisecondsSinceEpoch,
        );
      } else if (quote != null && quote.isKnown) {
        finalPrice = quote.midYuan.roundToDouble();
        isRef = true;
        hasRefPrice = true;
        meta = AgentPartPriceMeta.fromQuote(quote);
        highDeltaYuan +=
            math.max(0, (quote.highYuan - quote.midYuan).round());
      } else {
        finalPrice = 0;
        isRef = category != '散热';
        if (isRef) hasRefPrice = true;
      }

      final comp = PlanComponent(
        category: category,
        brand: brand,
        model: model,
        price: finalPrice,
        platform: '',
        isRefPrice: isRef,
      );

      if (slot == 'storage') {
        final storageKey =
            storages.isEmpty ? 'storage' : 'storage:${storages.length}';
        storages.add(comp);
        if (meta != null) partMeta[storageKey] = meta;
      } else {
        components[slot] = comp;
        if (meta != null) partMeta[slot] = meta;
      }
    }

    if (components.length + storages.length < 2) return null;

    final plan = BuildPlan(
      name: planName,
      components: components,
      storages: storages,
    );
    final compatIssues = checkCompatibility(plan, index.library);
    final warnings = <String>[
      for (final issue in compatIssues.take(4)) _cleanCopy(issue.message),
    ];
    final gpuComp = components['gpu'];
    if (gpuComp != null) {
      final gpuRes = resolveHardware('显卡', gpuComp.model, index.library, brand: gpuComp.brand);
      final gpuRisk = assessGpuReliabilityRisk(gpuComp.model, releaseYear: gpuRes.releaseYear);
      if (gpuRisk.tier == GpuRiskTier.highMining || gpuRisk.tier == GpuRiskTier.miningRisk) {
        warnings.add('显卡属${gpuRisk.badge}型号，${gpuRisk.warning}');
      }
    }
    final hasHardConflict = compatIssues.any(
      (i) => i.message.contains('不兼容') || i.message.contains('不够'),
    );
    final missingCore = !components.containsKey('cpu') ||
        !components.containsKey('motherboard') ||
        !components.containsKey('ram');

    final radar = computeRadarSummary(plan, index.library);
    final focus = analyzeRadarFocus(radar.capAxes);
    final midTotal = plan.total.round();
    final highTotal = math.max(midTotal, midTotal + highDeltaYuan);

    final grade = hasHardConflict
        ? FeasibilityGrade.f
        : (warnings.isNotEmpty || missingCore)
            ? FeasibilityGrade.b
            : hasRefPrice
                ? FeasibilityGrade.c
                : FeasibilityGrade.a;

    return AgentPlanSnapshot(
      label: label,
      plan: plan,
      midTotalYuan: midTotal,
      highTotalYuan: highTotal,
      grade: grade,
      focusHeadline: _cleanCopy(focus.headline),
      warnings: warnings,
      partMeta: partMeta,
    );
  }

  static PriceTrack? _trackFromHint(String? hint) {
    switch (hint) {
      case 'tray':
        return PriceTrack.tray;
      case 'salvage':
        return PriceTrack.salvage;
      case 'used':
        return PriceTrack.used;
      default:
        return null;
    }
  }

  /// 识别用户直接粘贴/发送的配置单文本，0-Token 生成交互式配置单、兼容评估与六维雷达图
  /// 支持电商缩写（146kf/75f/4070s）、板U套装以及未入库主板/内存/电源/硬盘
  AgentTurnResult? _tryHandlePastedConfigText({
    required String input,
    required LocalEvidence evidence,
    required AgentSessionState session,
    required String rid,
    required List<AgentTraceStep> traces,
    required TokenUsageRecord usage,
    required void Function(TraceStepKind kind, String title, String detail) emit,
  }) {
    if (input.length < 10) return null;
    registerImmutableMatchIndex(index.library, index.matchIndex);

    final parsedParts = parseEcommerceConfigLines(input, index.library);
    final matched = extractSpecsFromText(input, index.library);

    final parsedCats = {for (final p in parsedParts) p.category};
    final matchedCats = {for (final s in matched) s.category};
    final useEcommerceParser = parsedParts.length >= matched.length &&
        parsedCats.length >= matchedCats.length &&
        parsedParts.length >= 2;

    final distinctCats = useEcommerceParser ? parsedCats : matchedCats;
    if (distinctCats.length < 2) return null;

    final looksLikeReview = RegExp(
      r'看看这套|这套配置|帮我看|帮我评|评价|点评|行不行|坑不坑|值不值|兼容|合理|怎么样|配置单|配置清单|\n',
    ).hasMatch(input);
    final explicitBuildAsk = evidence.budget != null &&
        RegExp(r'预算|帮我配|装一?台|配一?台|来一?套').hasMatch(input);

    // 4 件以上不同品类必然是发来了一套配置；3 件不同品类且非预算配单指令、或 2 件核心件配点评提问也生成配置单
    final hasCorePart =
        distinctCats.contains('CPU') || distinctCats.contains('显卡');
    final isPastedConfig = distinctCats.length >= 4 ||
        (distinctCats.length >= 3 && !explicitBuildAsk && hasCorePart) ||
        (distinctCats.length >= 2 &&
            !explicitBuildAsk &&
            looksLikeReview &&
            hasCorePart);
    if (!isPastedConfig) return null;

    final items = useEcommerceParser
        ? [
            for (final p in parsedParts)
              VisionConfigItem(
                category: p.category,
                brand: p.brand,
                model: p.model,
                price: p.price,
                track: _trackFromHint(p.trackHint),
              ),
          ]
        : _extractTextConfigItemsWithPrices(input, matched);
    final snap = _buildConfigSnapshotFromItems(
      items,
      planName: '识别配置单',
      label: '识别配置单',
      explicitPriceLabel: '输入标价',
    );
    if (snap == null) return null;

    final resolution = inspectPlanResolution(snap.plan, index.library);

    emit(
      TraceStepKind.catalog,
      '识别配置清单',
      '已从消息提取 ${items.length} 件硬件并核对规格与平台属性',
    );
    emit(
      TraceStepKind.done,
      '生成配置单与校验',
      snap.warnings.isEmpty
          ? '兼容性检查通过，已生成六维场景评估'
          : '发现 ${snap.warnings.length} 项兼容提醒',
    );

    final buf = StringBuffer('已把你发来的配置整理成配置单');
    if (snap.midTotalYuan > 0) {
      buf.write('，当前合计约 ¥${snap.midTotalYuan}');
    }
    if (snap.warnings.isNotEmpty) {
      buf.write('\n- 兼容提醒：${snap.warnings.join('；')}');
    } else {
      buf.write('\n- 兼容性检查未发现明显冲突');
    }
    if (resolution.hasEstimated) {
      buf.write('\n- 部分未收录型号已按同架构参考估算，已在对应配件旁标注「估」');
    }
    if (resolution.hasNeedsConfirm) {
      buf.write('\n- 有配件未写明具体规格，可在卡片内一键确认');
    }
    if (snap.focusHeadline.isNotEmpty &&
        !snap.focusHeadline.contains('填写配件价格')) {
      buf.write('\n- 性能倾向：${snap.focusHeadline}');
    }
    buf.write('\n可直接点「采纳方案」保存，或继续告诉我「降 500」「换显卡」「帮我优化」来微调');
    final reply = _cleanCopy(buf.toString());

    final seededReq = session.request.budget == null && snap.midTotalYuan > 0
        ? session.request.copyWith(budget: snap.midTotalYuan)
        : session.request;
    final nextSession = session
        .advance(
          rid: rid,
          nextRequest: seededReq,
          nextPlan: snap.plan,
          nextPhase: DialoguePhase.showingPlan,
          clearPendingOffer: true,
          clearFailureReason: true,
        )
        .appendTurn('a', reply);

    return AgentTurnResult(
      session: nextSession,
      plans: const [],
      importedSnapshots: [snap],
      explanation: null,
      traces: traces,
      usage: usage,
      evaluatedCount: 1,
      chatReply: reply,
    );
  }

  /// 为文本中匹配到的硬件提取紧邻行内标价（如「i5-12400F 650元」「RTX 4060 ¥2199」），避免把型号数字当价格
  List<VisionConfigItem> _extractTextConfigItemsWithPrices(
    String rawText,
    List<HardwareSpec> specs,
  ) {
    final lines = rawText.split(RegExp(r'[\r\n,，;；]+'));
    final items = <VisionConfigItem>[];
    for (final spec in specs) {
      double inlinePrice = 0;
      PriceTrack? inlineTrack;
      for (final line in lines) {
        final hit = extractSpecsFromText(line, [spec]);
        if (hit.isEmpty) continue;
        if (line.contains('散片') && spec.category == 'CPU') {
          inlineTrack = PriceTrack.tray;
        } else if (line.contains('拆机') || line.contains('洋垃圾')) {
          inlineTrack = PriceTrack.salvage;
        } else if (line.contains('二手') || line.contains('闲鱼')) {
          inlineTrack = PriceTrack.used;
        }
        // 只匹配明确带货币符号/元块，或行尾独立数字价格（避开 4060 / 32G / 650W 等规格数字）
        final explicitMoney = RegExp(
          r'(?:[¥￥]\s*([1-9]\d{1,5})(?:\.\d{1,2})?|([1-9]\d{1,5})(?:\.\d{1,2})?\s*(?:元|块))',
        ).firstMatch(line);
        final rawNum = explicitMoney?.group(1) ?? explicitMoney?.group(2);
        if (rawNum != null) {
          final v = double.tryParse(rawNum) ?? 0;
          if (v >= 15 && v <= 100000) {
            inlinePrice = v;
            break;
          }
        }
        final tailNum = RegExp(r'[\s:：]+([1-9]\d{1,4})\s*$').firstMatch(line);
        if (tailNum != null) {
          final v = double.tryParse(tailNum.group(1)!) ?? 0;
          // 排除紧贴型号本身的末尾数字（如 12400 / 4060 / 650）
          final numToken = tailNum.group(1)!;
          if (v >= 20 &&
              v <= 50000 &&
              !spec.model.contains(numToken)) {
            inlinePrice = v;
            break;
          }
        }
      }
      items.add(
        VisionConfigItem(
          category: spec.category,
          brand: spec.brand,
          model: spec.model,
          price: inlinePrice,
          track: inlineTrack,
        ),
      );
    }
    return items;
  }

  static String? _detectImageMime(Uint8List bytes) {
    if (bytes.length < 12) return null;
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return 'jpeg';
    }
    if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'webp';
    }
    return null;
  }

  String _cleanVisionCopy(String raw) {
    final lines = raw.replaceAll('\r\n', '\n').split('\n');
    final cleanedLines = <String>[];
    for (final line in lines) {
      var s = line
          .replaceAll('**', '')
          .replaceAll(RegExp(r'^\s*#{1,6}\s*'), '')
          .replaceAll('\u00B7', ' ')
          .replaceAll('\u2022', ' ')
          .trimRight();
      while (s.endsWith('\u3002')) {
        s = s.substring(0, s.length - 1).trimRight();
      }
      cleanedLines.add(s);
    }
    return cleanedLines.join('\n').trim();
  }

  String _cleanCopy(String s) {
    var out = s.trim().replaceAll('\u00B7', ' ').replaceAll('\u2022', ' ');
    while (out.endsWith('\u3002')) {
      out = out.substring(0, out.length - 1).trimRight();
    }
    return out;
  }
}
