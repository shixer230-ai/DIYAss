import 'dart:convert';
import 'dart:math' as math;

import '../analysis/compat_check.dart';
import '../analysis/radar_axis.dart';
import '../analysis/value_index.dart';
import '../cloud/cloud_app.dart';
import '../data/reference_prices.dart';
import '../models/build_plan.dart';
import '../models/hardware_spec.dart';
import '../utils/json_safe.dart';
import 'local_catalog_search.dart';

/// 云函数仍是旧版本（尚未支持智能体与联网搜索）时抛出的明确异常
class AgentUpgradeRequiredException implements Exception {
  const AgentUpgradeRequiredException();

  @override
  String toString() => '云端智能体服务需要更新后才能使用';
}

/// 智能体单步类型
enum AgentStepKind {
  webSearch,
  catalogSearch,
  evaluate,
  finalPlan,
}

/// 智能体执行轨迹里的一步（用于界面透明展示检索与六维验证过程）
class AgentStep {
  const AgentStep({
    required this.index,
    required this.kind,
    required this.title,
    required this.detail,
    this.thought = '',
    this.evaluation,
  });

  final int index;
  final AgentStepKind kind;
  final String title;
  final String detail;
  final String thought;
  final AgentPlanEvaluation? evaluation;
}

/// 一次六维雷达与兼容性验证的完整结果
class AgentPlanEvaluation {
  const AgentPlanEvaluation({
    required this.plan,
    required this.radar,
    required this.focus,
    required this.compatIssues,
    required this.unmatchedSlots,
    required this.targetBudget,
    required this.passed,
    required this.fixHints,
    required this.qualityScore,
  });

  final BuildPlan plan;
  final RadarSummary radar;
  final RadarFocus focus;
  final List<CompatIssue> compatIssues;
  final List<String> unmatchedSlots;
  final double? targetBudget;
  final bool passed;
  final List<String> fixHints;
  final double qualityScore;

  double? get budgetDelta =>
      targetBudget == null ? null : plan.total - targetBudget!;

  /// 转成精简 JSON 回传给智能体，作为下一轮优化的依据
  Map<String, dynamic> toToolFeedbackJson() {
    List<Map<String, dynamic>> packAxes(List<RadarAxis> axes) => [
          for (final a in axes)
            {
              'label': a.label,
              'available': a.available,
              'scorePct': a.available ? (a.score * 100).round() : null,
              'refPct': a.refScore == null ? null : (a.refScore! * 100).round(),
              'deltaVsRef': a.deltaVsRef,
              'beatsRef': a.beatsRef,
              'raw': a.rawText,
            },
        ];

    return {
      'passed': passed,
      'totalPrice': plan.total.round(),
      if (targetBudget != null) 'targetBudget': targetBudget!.round(),
      if (budgetDelta != null) 'budgetDelta': budgetDelta!.round(),
      'compatLevel': radar.compat.level,
      'compatNote': radar.compat.note,
      'compatIssues': [for (final i in compatIssues) i.message],
      'unmatchedSlots': unmatchedSlots,
      if (radar.watts != null) 'estWatts': radar.watts!.round(),
      if (radar.psuTarget != null) 'psuTargetWatts': radar.psuTarget!.round(),
      'focusHeadline': focus.headline,
      'perfAxes': packAxes(radar.perfAxes),
      'capAxes': packAxes(radar.capAxes),
      'notes': radar.notes.take(4).toList(),
      'fixHints': fixHints,
    };
  }
}

/// 智能体运行完毕的输出结果
class AgentRunResult {
  const AgentRunResult({
    required this.plan,
    required this.evaluation,
    required this.summary,
    required this.highlights,
    required this.tradeoffs,
    required this.partReasons,
    required this.steps,
    required this.conversation,
    required this.sessionId,
  });

  final BuildPlan plan;
  final AgentPlanEvaluation evaluation;
  final String summary;
  final List<String> highlights;
  final List<String> tradeoffs;
  final Map<String, String> partReasons;
  final List<AgentStep> steps;
  final List<Map<String, String>> conversation;
  final String sessionId;
}

/// 联网搜索返回结构
class AgentSearchResponse {
  const AgentSearchResponse({
    required this.query,
    required this.provider,
    required this.webResults,
    required this.communityPrices,
  });

  final String query;
  final String provider;
  final List<Map<String, dynamic>> webResults;
  final List<Map<String, dynamic>> communityPrices;

  Map<String, dynamic> toToolFeedbackJson() => {
        'query': query,
        'provider': provider,
        'webResults': webResults,
        'communityPrices': communityPrices,
      };
}

/// 智能体后端接口（解耦云函数调用，便于本地单测全流程）
abstract class AgentBackend {
  Future<String> step({
    required List<Map<String, String>> messages,
    required String sessionId,
  });

  Future<AgentSearchResponse> webSearch({
    required String query,
    required String sessionId,
  });
}

/// 生产环境后端：经腾讯云开发 aiChat 云函数转发 DeepSeek 与联网搜索
class CloudAgentBackend implements AgentBackend {
  const CloudAgentBackend();

  @override
  Future<String> step({
    required List<Map<String, String>> messages,
    required String sessionId,
  }) async {
    final res = await CloudApp.app.callFunction(
      name: 'aiChat',
      data: {
        'mode': 'agent',
        'messages': messages,
        'sessionId': sessionId,
      },
    );
    final map = _extractMap(res);
    if ((map['agentVersion'] is num ? (map['agentVersion'] as num).toInt() : 0) <
        2) {
      throw const AgentUpgradeRequiredException();
    }
    final content = asString(map['content']).trim();
    if (content.isEmpty) {
      throw Exception('AI 未返回内容，请重试');
    }
    return content;
  }

  @override
  Future<AgentSearchResponse> webSearch({
    required String query,
    required String sessionId,
  }) async {
    final res = await CloudApp.app.callFunction(
      name: 'aiChat',
      data: {
        'mode': 'search',
        'query': query,
        'sessionId': sessionId,
      },
    );
    final map = _extractMap(res);
    if ((map['agentVersion'] is num ? (map['agentVersion'] as num).toInt() : 0) <
        2) {
      throw const AgentUpgradeRequiredException();
    }
    final web = asList(map['webResults'])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final community = asList(map['communityPrices'])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    return AgentSearchResponse(
      query: asString(map['query']).isEmpty ? query : asString(map['query']),
      provider: asString(map['provider']),
      webResults: web,
      communityPrices: community,
    );
  }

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
    final error = map['error'];
    if (error is String && error.isNotEmpty) {
      throw Exception(error);
    }
    return map;
  }
}

/// 硬件组装智能体编排器：联网检索 → 本地硬件库检索 → 六维雷达循环验证 → 输出可执行方案
class BuildAgent {
  BuildAgent({
    required this.library,
    this.extraPrices = const {},
    AgentBackend? backend,
    this.maxTurns = 8,
  }) : _backend = backend ?? const CloudAgentBackend();

  final List<HardwareSpec> library;
  final Map<String, double> extraPrices;
  final AgentBackend _backend;
  final int maxTurns;

  static String newSessionId() {
    final ts = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
    final rand = math.Random().nextInt(1 << 30).toRadixString(36);
    return 'ag_${ts}_$rand';
  }

  /// 运行一次智能体装机任务（支持传入上轮 conversation 进行追问调整）
  Future<AgentRunResult> run({
    required String userRequest,
    List<Map<String, String>>? previousConversation,
    String? sessionId,
    void Function(AgentStep step)? onStep,
    bool Function()? isCancelled,
  }) async {
    final req = userRequest.trim();
    if (req.isEmpty) {
      throw Exception('请先填写你的装机需求');
    }

    final sid = sessionId ?? newSessionId();
    final targetBudget = extractBudgetFromRequest(req);
    final focusAxes = inferFocusAxes(req);
    final frugal = prefersFrugalBuild(req);

    final messages = <Map<String, String>>[
      ...?previousConversation,
      {
        'role': 'user',
        'content': _buildUserMessage(req, targetBudget, focusAxes),
      },
    ];

    final steps = <AgentStep>[];
    AgentPlanEvaluation? latestEval;
    AgentPlanEvaluation? bestEval;
    var evalCount = 0;

    void emit(AgentStep step) {
      steps.add(step);
      onStep?.call(step);
    }

    for (var turn = 0; turn < maxTurns; turn++) {
      if (isCancelled?.call() == true) {
        throw Exception('已取消本次装机');
      }

      final raw = await _backend.step(messages: messages, sessionId: sid);
      if (isCancelled?.call() == true) {
        throw Exception('已取消本次装机');
      }

      final parsed = parseAgentJson(raw);
      if (parsed == null) {
        // 模型偶发输出非 JSON：提醒一次格式纠偏
        messages.add({'role': 'assistant', 'content': raw});
        messages.add({
          'role': 'user',
          'content': '请严格只输出一个合法 JSON 对象，包含 thought 和 action',
        });
        continue;
      }

      messages.add({'role': 'assistant', 'content': raw});
      final thought = _cleanCopy(asString(parsed['thought']));
      final action = asString(parsed['action']).trim().toLowerCase();

      if (action == 'web_search') {
        final query = asString(parsed['query']).trim();
        if (query.isEmpty) {
          messages.add({
            'role': 'user',
            'content': '工具返回：搜索关键词为空，请提供具体关键词或改用 search_catalog',
          });
          continue;
        }
        AgentSearchResponse searchRes;
        try {
          searchRes = await _backend.webSearch(query: query, sessionId: sid);
        } catch (e) {
          // 联网搜索单次波动不中断整机流程，降级提示继续查本地库
          if (e is AgentUpgradeRequiredException) rethrow;
          searchRes = AgentSearchResponse(
            query: query,
            provider: 'fallback',
            webResults: const [],
            communityPrices: const [],
          );
        }

        final webCount = searchRes.webResults.length;
        final commCount = searchRes.communityPrices.length;
        final detail = webCount > 0
            ? '「$query」获取 $webCount 条网页行情${commCount > 0 ? '，云方案实录 $commCount 条' : ''}'
            : commCount > 0
                ? '「$query」命中 $commCount 条云方案真实行情'
                : '「$query」暂无新增网页报价，结合本地库参考价推算';
        emit(AgentStep(
          index: steps.length + 1,
          kind: AgentStepKind.webSearch,
          title: '网络行情搜索',
          detail: detail,
          thought: thought,
        ));
        messages.add({
          'role': 'user',
          'content':
              '工具 web_search 返回：${jsonEncode(searchRes.toToolFeedbackJson())}',
        });
        continue;
      }

      if (action == 'search_catalog') {
        final rawQueries = asList(parsed['queries']);
        final queries = <CatalogSearchQuery>[];
        if (rawQueries.isNotEmpty) {
          for (final item in rawQueries.take(4)) {
            if (item is Map) {
              queries.add(
                CatalogSearchQuery.fromJson(Map<String, dynamic>.from(item)),
              );
            }
          }
        } else if (parsed['category'] != null) {
          queries.add(CatalogSearchQuery.fromJson(parsed));
        }

        if (queries.isEmpty) {
          messages.add({
            'role': 'user',
            'content': '工具返回：未指定查询品类，请在 queries 中传入 category',
          });
          continue;
        }

        final results = <Map<String, dynamic>>[];
        final catSummary = <String>[];
        for (final q in queries) {
          final hits = searchLocalCatalog(q, library, extraPrices: extraPrices);
          catSummary.add('${q.category} ${hits.length} 款');
          results.add({
            'category': q.category,
            'query': q.query,
            if (q.socket != null) 'socket': q.socket,
            if (q.memType != null) 'memType': q.memType,
            'hits': [for (final h in hits) h.toAgentJson()],
          });
        }
        emit(AgentStep(
          index: steps.length + 1,
          kind: AgentStepKind.catalogSearch,
          title: '检索本地硬件库',
          detail: catSummary.join('  '),
          thought: thought,
        ));
        messages.add({
          'role': 'user',
          'content': '工具 search_catalog 返回：${jsonEncode({'results': results})}',
        });
        continue;
      }

      if (action == 'evaluate_plan') {
        final planJson = asStringMap(parsed['plan']);
        final candidate = buildPlanFromAgentJson(
          planJson,
          library: library,
          extraPrices: extraPrices,
        );
        if (candidate.filledCount == 0) {
          messages.add({
            'role': 'user',
            'content': '工具返回：配置方案为空，请填入完整的 components 与 storages 后再验证',
          });
          continue;
        }

        evalCount++;
        final eval = evaluateCandidatePlan(
          candidate,
          library: library,
          targetBudget: targetBudget,
          focusAxes: focusAxes,
          frugal: frugal,
        );
        latestEval = eval;
        if (bestEval == null || eval.qualityScore > bestEval.qualityScore) {
          bestEval = eval;
        }

        final statusLabel = eval.passed
            ? '验证通过  ¥${eval.plan.total.round()}  ${eval.focus.headline}'
            : '发现 ${eval.fixHints.length} 项待优化  ¥${eval.plan.total.round()}';
        emit(AgentStep(
          index: steps.length + 1,
          kind: AgentStepKind.evaluate,
          title: '六维算法验证（第 $evalCount 轮）',
          detail: statusLabel,
          thought: thought,
          evaluation: eval,
        ));

        messages.add({
          'role': 'user',
          'content':
              '工具 evaluate_plan 返回：${jsonEncode(eval.toToolFeedbackJson())}\n'
              '${eval.passed ? '该配置已通过兼容性与六维校验，如无更好方案可直接输出 final' : '请针对 fixHints 调整配件并再次 evaluate_plan 验证'}',
        });
        continue;
      }

      if (action == 'final') {
        final planJson = asStringMap(parsed['plan']);
        final finalPlan = planJson.isNotEmpty
            ? buildPlanFromAgentJson(
                planJson,
                library: library,
                extraPrices: extraPrices,
              )
            : (bestEval?.plan ?? latestEval?.plan);

        if (finalPlan == null || finalPlan.filledCount == 0) {
          messages.add({
            'role': 'user',
            'content': '最终方案缺少有效配件，请先用 search_catalog 与 evaluate_plan 生成完整配置',
          });
          continue;
        }

        // 强制复核：如果最终稿尚未经过 evaluate_plan 或改过配件，自动跑一次六维与兼容校验
        final eval = evaluateCandidatePlan(
          finalPlan,
          library: library,
          targetBudget: targetBudget,
          focusAxes: focusAxes,
          frugal: frugal,
        );
        if (bestEval == null || eval.qualityScore >= bestEval.qualityScore) {
          bestEval = eval;
        }

        final mustRefine = !eval.passed &&
            turn < maxTurns - 1 &&
            (evalCount == 0 ||
                eval.compatIssues.isNotEmpty ||
                (eval.budgetDelta != null &&
                    targetBudget != null &&
                    eval.budgetDelta! > targetBudget * 0.08));

        if (mustRefine) {
          evalCount++;
          emit(AgentStep(
            index: steps.length + 1,
            kind: AgentStepKind.evaluate,
            title: '六维复核拦截（第 $evalCount 轮）',
            detail: eval.fixHints.isNotEmpty
                ? eval.fixHints.first
                : '存在待修正项，退回智能体继续优化',
            thought: thought,
            evaluation: eval,
          ));
          messages.add({
            'role': 'user',
            'content':
                '系统自动执行六维与兼容性复核未通过：${jsonEncode(eval.toToolFeedbackJson())}\n'
                '请先根据 fixHints 调整配置并重新 evaluate_plan，通过后再输出 final',
          });
          continue;
        }

        emit(AgentStep(
          index: steps.length + 1,
          kind: AgentStepKind.finalPlan,
          title: '配置方案已生成',
          detail: '¥${eval.plan.total.round()}  ${eval.focus.headline}',
          thought: thought,
          evaluation: eval,
        ));

        return _assembleResult(
          parsed: parsed,
          eval: eval,
          steps: steps,
          conversation: messages,
          sessionId: sid,
        );
      }

      // 未知 action 纠偏
      messages.add({
        'role': 'user',
        'content':
            '不支持的 action「$action」，仅支持 web_search、search_catalog、evaluate_plan、final',
      });
    }

    // 达到最大步数但已有验证过的候选配置：输出得分最高的一套兜底
    final fallback = bestEval ?? latestEval;
    if (fallback != null) {
      emit(AgentStep(
        index: steps.length + 1,
        kind: AgentStepKind.finalPlan,
        title: '已选出当前最优验证方案',
        detail: '¥${fallback.plan.total.round()}  ${fallback.focus.headline}',
        evaluation: fallback,
      ));
      return AgentRunResult(
        plan: fallback.plan,
        evaluation: fallback,
        summary: '已完成多轮检索与六维验证，以下为当前得分最优的兼容配置',
        highlights: [
          fallback.focus.headline,
          if (fallback.compatIssues.isEmpty) '全套配件兼容性校验通过',
        ],
        tradeoffs: fallback.fixHints,
        partReasons: const {},
        steps: steps,
        conversation: messages,
        sessionId: sid,
      );
    }

    throw Exception('未能生成完整配置，请换一种描述再试');
  }

  String _buildUserMessage(
    String request,
    double? targetBudget,
    List<String> focusAxes,
  ) {
    final b = StringBuffer()..writeln('用户装机需求：$request');
    if (targetBudget != null) {
      b.writeln('识别目标预算：约 ¥${targetBudget.round()}');
    }
    if (focusAxes.isNotEmpty) {
      b.writeln('重点场景维度：${focusAxes.join('、')}');
    }
    b.writeln('本地硬件库概况：共收录 ${library.length} 款型号（含 CPU、显卡、主板、内存、硬盘、电源、机箱）');
    b.write('请开始执行：先检索行情与本地库，组装后务必调用 evaluate_plan 验证六维数据与兼容性');
    return b.toString();
  }

  AgentRunResult _assembleResult({
    required Map<String, dynamic> parsed,
    required AgentPlanEvaluation eval,
    required List<AgentStep> steps,
    required List<Map<String, String>> conversation,
    required String sessionId,
  }) {
    final summary = _cleanCopy(asString(parsed['summary']));
    final highlights = asList(parsed['highlights'])
        .map((e) => _cleanCopy(asString(e)))
        .where((s) => s.isNotEmpty)
        .toList();
    final tradeoffs = asList(parsed['tradeoffs'])
        .map((e) => _cleanCopy(asString(e)))
        .where((s) => s.isNotEmpty)
        .toList();
    final reasonsRaw = asStringMap(parsed['partReasons']);
    final partReasons = <String, String>{};
    reasonsRaw.forEach((k, v) {
      final cleaned = _cleanCopy(asString(v));
      if (cleaned.isNotEmpty) partReasons[k] = cleaned;
    });

    return AgentRunResult(
      plan: eval.plan,
      evaluation: eval,
      summary: summary.isNotEmpty ? summary : eval.focus.headline,
      highlights: highlights.isNotEmpty ? highlights : [eval.focus.headline],
      tradeoffs: tradeoffs,
      partReasons: partReasons,
      steps: steps,
      conversation: conversation,
      sessionId: sessionId,
    );
  }
}

/// 从智能体输出的 plan JSON 还原 BuildPlan，并自动对齐本地硬件库准确型号与品牌
BuildPlan buildPlanFromAgentJson(
  Map<String, dynamic> raw, {
  required List<HardwareSpec> library,
  Map<String, double> extraPrices = const {},
}) {
  const slotCategory = {
    'cpu': 'CPU',
    'cooler': '散热',
    'gpu': '显卡',
    'motherboard': '主板',
    'ram': '内存',
    'psu': '电源',
    'case': '机箱',
  };

  final rawComps = asStringMap(raw['components']);
  final comps = <String, PlanComponent>{};

  for (final entry in slotCategory.entries) {
    final slotKey = entry.key;
    final category = entry.value;
    final item = rawComps[slotKey];
    if (item is! Map) continue;
    final m = Map<String, dynamic>.from(item);
    final rawModel = asString(m['model']).trim();
    if (rawModel.isEmpty) continue;
    final rawBrand = asString(m['brand']).trim();
    final spec = findSpec(category, rawModel, library);
    final model = spec?.model ?? rawModel;
    final brand = (spec != null && spec.brand.isNotEmpty)
        ? spec.brand
        : rawBrand;

    var price = _parseAgentPrice(m['price']);
    var isRef = true;
    if (price <= 0 && slotKey != 'cooler') {
      final ref = extraPrices['$category|$model'] ??
          lookupReferencePrice(category, model);
      if (ref != null && ref > 0) price = ref;
    }
    if (slotKey == 'cooler' && model == '原装散热') {
      price = 0;
      isRef = false;
    }

    comps[slotKey] = PlanComponent(
      category: category,
      brand: brand,
      model: model,
      price: price,
      platform: '',
      isRefPrice: isRef,
    );
  }

  final storages = <PlanComponent>[];
  final rawStorages = asList(raw['storages']);
  for (final item in rawStorages) {
    if (item is! Map) continue;
    final m = Map<String, dynamic>.from(item);
    final rawModel = asString(m['model']).trim();
    if (rawModel.isEmpty) continue;
    final spec = findSpec('硬盘', rawModel, library);
    final model = spec?.model ?? rawModel;
    final brand = (spec != null && spec.brand.isNotEmpty)
        ? spec.brand
        : asString(m['brand']).trim();
    var price = _parseAgentPrice(m['price']);
    if (price <= 0) {
      final ref = extraPrices['硬盘|$model'] ?? lookupReferencePrice('硬盘', model);
      if (ref != null && ref > 0) price = ref;
    }
    storages.add(PlanComponent(
      category: '硬盘',
      brand: brand,
      model: model,
      price: price,
      platform: '',
      isRefPrice: true,
    ));
  }

  // 兼容模型把硬盘放在 components.storage 的情况
  if (storages.isEmpty && rawComps['storage'] is Map) {
    final m = Map<String, dynamic>.from(rawComps['storage'] as Map);
    final rawModel = asString(m['model']).trim();
    if (rawModel.isNotEmpty) {
      final spec = findSpec('硬盘', rawModel, library);
      final model = spec?.model ?? rawModel;
      final brand = (spec != null && spec.brand.isNotEmpty)
          ? spec.brand
          : asString(m['brand']).trim();
      var price = _parseAgentPrice(m['price']);
      if (price <= 0) {
        final ref = extraPrices['硬盘|$model'] ?? lookupReferencePrice('硬盘', model);
        if (ref != null && ref > 0) price = ref;
      }
      storages.add(PlanComponent(
        category: '硬盘',
        brand: brand,
        model: model,
        price: price,
        platform: '',
        isRefPrice: true,
      ));
    }
  }

  final name = _cleanCopy(asString(raw['name']));
  return BuildPlan(
    name: name.isEmpty ? 'AI 智能配置' : name,
    components: comps,
    storages: storages,
  );
}

/// 对候选方案执行本地 DIYAss-2.0 六维雷达 + 同价均衡参考 + 兼容性完整验证
AgentPlanEvaluation evaluateCandidatePlan(
  BuildPlan plan, {
  required List<HardwareSpec> library,
  double? targetBudget,
  List<String> focusAxes = const [],
  bool frugal = false,
}) {
  final compatIssues = checkCompatibility(plan, library);
  final radar = computeRadarSummary(plan, library);
  final capFocus = analyzeRadarFocus(radar.capAxes);
  final focus = capFocus.highlights.isNotEmpty
      ? capFocus
      : analyzeRadarFocus(radar.perfAxes);

  // 检查核心配件是否都能在本地库匹配到（保证雷达图无待测、兼容校验准确）
  final unmatched = <String>[];
  const checkSlots = ['cpu', 'gpu', 'motherboard', 'ram', 'psu'];
  for (final k in checkSlots) {
    final c = plan[k];
    if (c == null) continue;
    if (findSpec(c.category, c.model, library) == null) {
      unmatched.add('${c.category}「${c.model}」');
    }
  }

  final hints = <String>[];
  if (plan['cpu'] == null) hints.add('缺少 CPU');
  if (plan['motherboard'] == null) hints.add('缺少主板');
  if (plan['ram'] == null) hints.add('缺少内存');
  if (plan['psu'] == null) hints.add('缺少电源');
  if (plan.storages.isEmpty) hints.add('缺少硬盘');

  for (final issue in compatIssues) {
    hints.add('兼容冲突：${issue.message}');
  }
  if (radar.compat.level <= 3 && compatIssues.isEmpty) {
    hints.add('兼容性与供电等级偏低（${radar.compat.level} 级）：${radar.compat.note}');
  }
  if (unmatched.isNotEmpty) {
    hints.add('以下型号未命中本地硬件库：${unmatched.join('、')}，请用 search_catalog 换成本地库准确型号');
  }

  // 检查核心性能轴是否「待测」
  final unavailableAxes = [
    ...radar.perfAxes,
    ...radar.capAxes,
  ].where((a) => !a.available).map((a) => a.label).toList();
  if (unavailableAxes.isNotEmpty) {
    hints.add('雷达图存在待测维度（${unavailableAxes.join('、')}），请补全或更换有完整跑分的硬件库型号');
  }

  // 检查预算贴合度
  if (targetBudget != null && targetBudget > 0 && plan.total > 0) {
    final ratio = plan.total / targetBudget;
    if (ratio > 1.08) {
      final over = (plan.total - targetBudget).round();
      hints.add('总价 ¥${plan.total.round()} 超出预算 ¥${targetBudget.round()} 约 $over 元，需要适当降级非核心件压进预算');
    } else if (!frugal && ratio < 0.78) {
      final left = (targetBudget - plan.total).round();
      hints.add('总价 ¥${plan.total.round()} 低于预算 ¥${targetBudget.round()} 达 $left 元，还有充裕空间升级显卡或 CPU');
    }
  } else if (plan.total <= 0) {
    hints.add('配件价格总和为 0，请为每个配件填入符合当前行情的估算价格');
  }

  // 检查用户最关心的目标维度是否跑输同价均衡参考
  final byKey = <String, RadarAxis>{};
  for (var i = 0; i < 6 && i < radar.perfAxes.length; i++) {
    byKey[kRadarAxisKeys[i]] = radar.perfAxes[i];
  }
  for (var i = 0; i < 6 && i < radar.capAxes.length; i++) {
    byKey[kRadarAxisKeys[6 + i]] = radar.capAxes[i];
  }
  for (final key in focusAxes) {
    final axis = byKey[key];
    if (axis == null || !axis.available) continue;
    final delta = axis.deltaVsRef;
    if (delta != null && delta <= -6) {
      hints.add('核心诉求「${axis.label}」仅 ${(axis.score * 100).round()}%，低于同价均衡参考 ${-delta}%，建议向该方向倾斜预算');
    }
  }

  // 综合质量分：用于多轮中挑最优兜底方案
  var quality = 100.0;
  quality -= compatIssues.length * 35.0;
  if (radar.compat.level < 4) quality -= (4 - radar.compat.level) * 12.0;
  quality -= unmatched.length * 10.0;
  quality -= unavailableAxes.length * 6.0;
  if (targetBudget != null && targetBudget > 0 && plan.total > 0) {
    final overRatio = (plan.total - targetBudget) / targetBudget;
    if (overRatio > 0.05) quality -= overRatio * 120.0;
    if (!frugal && overRatio < -0.22) quality -= (-overRatio - 0.22) * 40.0;
  }
  for (final key in focusAxes) {
    final delta = byKey[key]?.deltaVsRef ?? 0;
    quality += delta.clamp(-20, 20) * 0.8;
  }
  final allDeltas = [
    ...radar.perfAxes,
    ...radar.capAxes,
  ].map((a) => a.deltaVsRef).whereType<int>().toList();
  if (allDeltas.isNotEmpty) {
    final avgDelta = allDeltas.reduce((a, b) => a + b) / allDeltas.length;
    quality += avgDelta * 0.4;
  }

  final passed = hints.isEmpty;
  return AgentPlanEvaluation(
    plan: plan,
    radar: radar,
    focus: focus,
    compatIssues: compatIssues,
    unmatchedSlots: unmatched,
    targetBudget: targetBudget,
    passed: passed,
    fixHints: hints,
    qualityScore: quality,
  );
}

/// 容错解析智能体返回的 JSON（支持剥离 markdown 代码块与首尾杂字）
Map<String, dynamic>? parseAgentJson(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return null;
  final block = RegExp(r'```[a-zA-Z]*\s*([\s\S]*?)```').firstMatch(s);
  if (block != null) s = block.group(1)!.trim();
  try {
    final decoded = jsonDecode(s);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
  } catch (_) {}
  final start = s.indexOf('{');
  final end = s.lastIndexOf('}');
  if (start >= 0 && end > start) {
    try {
      final decoded = jsonDecode(s.substring(start, end + 1));
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
  }
  return null;
}

double _parseAgentPrice(dynamic v) {
  double? n;
  if (v is num) {
    n = v.toDouble();
  } else if (v is String) {
    final m = RegExp(r'\d+(?:\.\d+)?').firstMatch(v.replaceAll(',', ''));
    if (m != null) n = double.tryParse(m.group(0)!);
  }
  if (n == null || !n.isFinite || n < 0 || n > kMaxPrice) return 0;
  return n;
}

/// 清洗界面展示文字：去掉末尾句号和中点，保持界面干净克制
String _cleanCopy(String s) {
  var out = s.trim().replaceAll('\u00B7', ' ').replaceAll('\u2022', ' ');
  while (out.endsWith('\u3002')) {
    out = out.substring(0, out.length - 1).trimRight();
  }
  return out;
}
