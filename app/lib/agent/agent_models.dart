import 'dart:math' as math;

import '../models/build_plan.dart';
import '../utils/json_safe.dart';
import 'price_engine.dart';

/// 固定用途枚举：3A / 电竞 / 视频 / 综合 / AI / 核显办公
const Set<String> kUseCaseKeys = {'aaa', 'es', 'vid', 'gen', 'ai', 'off'};

/// GPU 品牌/路线枚举
const Set<String> kGpuVendors = {'nv', 'amd', 'intel', 'igpu'};

/// CPU 品牌枚举
const Set<String> kCpuVendors = {'amd', 'intel'};

/// 允许锁定的槽位键
const Set<String> kLockableSlots = {
  'cpu',
  'gpu',
  'motherboard',
  'ram',
  'storage',
  'psu',
  'case',
  'cooler',
};

/// 已知偏好枚举（用于字段级容错校验，过滤未知软偏好而不丢弃整包需求）
const Set<String> kKnownPrefTags = {
  'nv',
  'amd_gpu',
  'intel_gpu',
  'amd',
  'intel',
  'igpu',
  'salvage',
  'aggressive',
  'conservative',
  'gpu_focus',
  'cpu_focus',
  'white',
  'panorama',
  'quiet',
  'silent',
  'aio',
  'air',
  'small',
  'itx',
  'matx',
  'atx',
  'rgb',
  'no_rgb',
};

/// 已知硬要求枚举（未知硬要求不静默放宽，需明确向用户澄清）
const Set<String> kKnownMustTags = {
  'nv',
  'amd_gpu',
  'intel_gpu',
  'amd',
  'intel',
  'igpu',
  'dgpu',
  'salvage',
  'aggressive',
  'conservative',
  'gpu_focus',
  'cpu_focus',
  'white',
  'panorama',
  'quiet',
  'aio',
  'air',
  'itx',
  'matx',
  'atx',
  'wifi',
  'ddr5',
  'ddr4',
  'ddr3',
};

/// 对话意图类型（与执行阶段解耦，闲聊/纠错绝不清空已保存的配置状态）
enum DialogueIntent {
  build,
  chat,
  clarify,
  meta,
}

/// 对话执行阶段
enum DialoguePhase {
  idle,
  collecting,
  ready,
  showingPlan,
  negotiating,
  recovering,
}

/// META 元对话子类型
enum MetaKind {
  confused,
  alreadySaid,
  priceConcern,
  forgotContext,
  explainLast,
}

/// 超轻短期记忆单轮摘要（本地保留最近 12 条，发云端最多压缩 4 条）
class MicroTurn {
  const MicroTurn({
    required this.role,
    required this.text,
  });

  final String role; // 'u' | 'a'
  final String text;

  Map<String, dynamic> toJson() => {'r': role, 't': text};

  factory MicroTurn.fromJson(Map<String, dynamic> json) => MicroTurn(
        role: asString(json['r']) == 'a' ? 'a' : 'u',
        text: asString(json['t']),
      );
}

/// 预算不足协商期的待确认方案提议（保持 confirmed.budget 不被擅自篡改）
class PendingOffer {
  const PendingOffer({
    required this.offerType,
    required this.baseBudget,
    required this.proposedBudget,
    required this.delta,
    required this.route,
    required this.sourceRev,
    this.plan,
  });

  final String offerType; // 'raise_budget' | 'upgrade_dgpu'
  final int baseBudget;
  final int proposedBudget;
  final int delta;
  final String route; // 'igpu' | 'dgpu'
  final int sourceRev;
  final BuildPlan? plan;

  Map<String, dynamic> toJson() => {
        'offerType': offerType,
        'baseBudget': baseBudget,
        'proposedBudget': proposedBudget,
        'delta': delta,
        'route': route,
        'sourceRev': sourceRev,
        if (plan != null) 'plan': plan!.toJson(),
      };

  factory PendingOffer.fromJson(Map<String, dynamic> json) {
    final planRaw = asStringMap(json['plan']);
    return PendingOffer(
      offerType: asString(json['offerType'], 'raise_budget'),
      baseBudget: asInt(json['baseBudget']),
      proposedBudget: asInt(json['proposedBudget']),
      delta: asInt(json['delta']),
      route: asString(json['route'], 'igpu'),
      sourceRev: asInt(json['sourceRev']),
      plan: planRaw.isEmpty ? null : BuildPlan.fromJson(planRaw),
    );
  }
}

/// 字段级容错解析报告（取代全有或全无的 nullable 校验）
class PatchParseReport {
  const PatchParseReport({
    required this.intent,
    required this.patch,
    this.issues = const {},
    this.acceptedFields = const {},
    this.unresolvedHardFields = const {},
    this.needFields = const [],
    this.metaKind,
    this.factKey,
    this.malformedJson = false,
  });

  final DialogueIntent intent;
  final AgentPatch patch;
  final Map<String, String> issues;
  final Set<String> acceptedFields;
  final Set<String> unresolvedHardFields;
  final List<String> needFields;
  final MetaKind? metaKind;
  final String? factKey;
  final bool malformedJson;

  bool get hasUsefulData => acceptedFields.isNotEmpty || patch.hasBuildChanges;
  bool get needsHardClarification => unresolvedHardFields.isNotEmpty;
}

/// 真实接口返回的 Token 用量统计
class TokenUsageRecord {
  const TokenUsageRecord({
    this.llmCalls = 0,
    this.promptTokens = 0,
    this.completionTokens = 0,
    this.cacheHitTokens = 0,
    this.cacheMissTokens = 0,
    this.totalTokens = 0,
  });

  final int llmCalls;
  final int promptTokens;
  final int completionTokens;
  final int cacheHitTokens;
  final int cacheMissTokens;
  final int totalTokens;

  TokenUsageRecord operator +(TokenUsageRecord other) => TokenUsageRecord(
        llmCalls: llmCalls + other.llmCalls,
        promptTokens: promptTokens + other.promptTokens,
        completionTokens: completionTokens + other.completionTokens,
        cacheHitTokens: cacheHitTokens + other.cacheHitTokens,
        cacheMissTokens: cacheMissTokens + other.cacheMissTokens,
        totalTokens: totalTokens + other.totalTokens,
      );

  factory TokenUsageRecord.fromApiJson(Map<String, dynamic>? usage) {
    if (usage == null || usage.isEmpty) {
      return const TokenUsageRecord(llmCalls: 1);
    }
    int intOf(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
    final p = intOf(usage['prompt_tokens']);
    final c = intOf(usage['completion_tokens']);
    final t = intOf(usage['total_tokens']);
    return TokenUsageRecord(
      llmCalls: 1,
      promptTokens: p,
      completionTokens: c,
      cacheHitTokens: intOf(usage['prompt_cache_hit_tokens']),
      cacheMissTokens: intOf(usage['prompt_cache_miss_tokens']),
      totalTokens: t > 0 ? t : p + c,
    );
  }
}

/// 结构化装机需求（由 App 本地维护，替代多轮自然语言对话历史）
class AgentRequest {
  const AgentRequest({
    this.budget,
    this.tolerance = 0,
    this.weights = const {'gen': 1.0},
    this.goal = 'general',
    this.res,
    this.hz,
    this.minRamGb,
    this.exactRamGb,
    this.minVramGb,
    this.minSsdGb,
    this.exactSsdGb,
    this.gpuVendor,
    this.cpuVendor,
    this.cpuModel,
    this.gpuModel,
    this.must = const {},
    this.pref = const {},
    this.ban = const {},
    this.lock = const {},
    this.own = const {},
    this.sw = const {},
    this.slotTracks = const {},
    this.scope = 'tower',
    this.question,
  });

  final int? budget;
  final int tolerance;
  final Map<String, double> weights; // 归一化后总和为 1.0
  final String goal; // 'general' | 'boot'（基础亮机）
  final int? res;
  final int? hz;
  final int? minRamGb;
  final int? exactRamGb;
  final int? minVramGb;
  final int? minSsdGb;
  final int? exactSsdGb;
  final String? gpuVendor; // nv / amd / intel / igpu
  final String? cpuVendor; // amd / intel
  final String? cpuModel;
  final String? gpuModel;
  final Set<String> must;
  final Set<String> pref;
  final Set<String> ban;
  final Set<String> lock;
  final Set<String> own;
  final Set<String> sw;
  /// 按槽位指定的成色/渠道允许轨道（如 gpu: {newRetail, used}、cpu: {tray}）
  final Map<String, Set<PriceTrack>> slotTracks;
  final String scope;
  final String? question;

  int get maxBudget => (budget ?? 0) + math.max(0, tolerance);

  bool get isBootGoal => goal == 'boot';

  bool get needsClarification =>
      (question != null && question!.trim().isNotEmpty) ||
      (budget == null || budget! <= 0);

  bool get isOfficeIgpu =>
      gpuVendor == 'igpu' ||
      ban.contains('dgpu') ||
      (weights.length == 1 && (weights['off'] ?? 0) >= 0.99);

  /// 用户是否硬性要求独立显卡（独显品牌/指定型号/显存下限/must.dgpu/禁核显）
  bool get requiresDiscrete =>
      must.contains('dgpu') ||
      ban.contains('igpu') ||
      (gpuVendor != null && gpuVendor != 'igpu') ||
      (gpuModel != null && gpuModel!.trim().isNotEmpty) ||
      (minVramGb ?? 0) > 0;

  bool get bansIntegrated => ban.contains('igpu') || requiresDiscrete;

  bool get bansDiscrete => gpuVendor == 'igpu' || ban.contains('dgpu');

  bool get banAio => ban.contains('aio') || ban.contains('water');

  /// 是否允许启用「垃圾佬 / 二手淘金」路线：
  /// 严守用户 ban.used 约束；未禁二手时，明确提及垃圾佬/二手或预算 ≤ 1800 元启用
  bool get allowSalvage =>
      !ban.contains('used') &&
      (pref.contains('salvage') ||
          must.contains('salvage') ||
          slotTracks.values.any((s) => s.contains(PriceTrack.salvage)) ||
          (budget != null && budget! <= 1800));

  /// 返回指定槽位在当前需求下允许的交易成色轨；返回 null 表示沿用型号默认生命周期
  Set<PriceTrack>? allowedTracksForSlot(String slot) {
    final explicit = slotTracks[slot];
    if (explicit != null && explicit.isNotEmpty) {
      if (ban.contains('used')) {
        final cleaned = explicit
            .where((t) => t != PriceTrack.used && t != PriceTrack.salvage)
            .toSet();
        return cleaned.isEmpty ? const {PriceTrack.newRetail} : cleaned;
      }
      return explicit;
    }
    if (ban.contains('used')) {
      return const {PriceTrack.newRetail};
    }
    if (allowSalvage) {
      return slot == 'cpu'
          ? const {
              PriceTrack.newRetail,
              PriceTrack.tray,
              PriceTrack.used,
              PriceTrack.salvage,
            }
          : const {
              PriceTrack.newRetail,
              PriceTrack.used,
              PriceTrack.salvage,
            };
    }
    return null;
  }

  bool allowsSalvageForSlot(String slot) {
    final allowed = allowedTracksForSlot(slot);
    if (allowed != null) {
      return allowed.contains(PriceTrack.used) ||
          allowed.contains(PriceTrack.salvage);
    }
    return allowSalvage;
  }

  /// 返回移除预算上限但完整保留所有其他硬约束的副本，供 FeasibilityEngine 测算最低可行门槛
  AgentRequest withoutBudgetLimit() => copyWith(
        clearBudget: true,
        tolerance: 0,
        clearQuestion: true,
      );

  bool get preferQuiet =>
      pref.contains('quiet') || pref.contains('silent') || must.contains('quiet');

  /// 激进性能模式：压榨预算上限、弱化保守均衡与溢价阻力，将预算集中到核心算力/显卡
  bool get isAggressive =>
      pref.contains('aggressive') || must.contains('aggressive');

  bool get isConservative =>
      !isAggressive &&
      (pref.contains('conservative') || must.contains('conservative'));

  bool get preferGpuFocus =>
      pref.contains('gpu_focus') || must.contains('gpu_focus');

  bool get preferCpuFocus =>
      pref.contains('cpu_focus') || must.contains('cpu_focus');

  bool get heavyMultiLoad =>
      (weights['vid'] ?? 0) >= 0.40 ||
      (weights['gen'] ?? 0) >= 0.60 ||
      sw.any((s) => RegExp(r'blender|premiere|davinci|ae|c4d', caseSensitive: false).hasMatch(s));

  int? get effectiveMinRamGb => exactRamGb ?? minRamGb;

  int? get effectiveMinSsdGb => exactSsdGb ?? minSsdGb;

  AgentRequest copyWith({
    int? budget,
    bool clearBudget = false,
    int? tolerance,
    Map<String, double>? weights,
    String? goal,
    int? res,
    int? hz,
    int? minRamGb,
    int? exactRamGb,
    bool clearExactRam = false,
    int? minVramGb,
    int? minSsdGb,
    int? exactSsdGb,
    bool clearExactSsd = false,
    String? gpuVendor,
    bool clearGpuVendor = false,
    String? cpuVendor,
    bool clearCpuVendor = false,
    String? cpuModel,
    bool clearCpuModel = false,
    String? gpuModel,
    bool clearGpuModel = false,
    Set<String>? must,
    Set<String>? pref,
    Set<String>? ban,
    Set<String>? lock,
    Set<String>? own,
    Set<String>? sw,
    Map<String, Set<PriceTrack>>? slotTracks,
    String? scope,
    String? question,
    bool clearQuestion = false,
  }) {
    return AgentRequest(
      budget: clearBudget ? null : (budget ?? this.budget),
      tolerance: tolerance ?? this.tolerance,
      weights: weights ?? this.weights,
      goal: goal ?? this.goal,
      res: res ?? this.res,
      hz: hz ?? this.hz,
      minRamGb: minRamGb ?? this.minRamGb,
      exactRamGb: clearExactRam ? null : (exactRamGb ?? this.exactRamGb),
      minVramGb: minVramGb ?? this.minVramGb,
      minSsdGb: minSsdGb ?? this.minSsdGb,
      exactSsdGb: clearExactSsd ? null : (exactSsdGb ?? this.exactSsdGb),
      gpuVendor: clearGpuVendor ? null : (gpuVendor ?? this.gpuVendor),
      cpuVendor: clearCpuVendor ? null : (cpuVendor ?? this.cpuVendor),
      cpuModel: clearCpuModel ? null : (cpuModel ?? this.cpuModel),
      gpuModel: clearGpuModel ? null : (gpuModel ?? this.gpuModel),
      must: must ?? this.must,
      pref: pref ?? this.pref,
      ban: ban ?? this.ban,
      lock: lock ?? this.lock,
      own: own ?? this.own,
      sw: sw ?? this.sw,
      slotTracks: slotTracks ?? this.slotTracks,
      scope: scope ?? this.scope,
      question: clearQuestion ? null : (question ?? this.question),
    );
  }

  /// 生成用于展示与精简解说的一行用途描述
  String describeUseCase() {
    if (isBootGoal) return '基础亮机';
    const names = {
      'aaa': '3A 游戏',
      'es': '电竞网游',
      'vid': '视频创作',
      'gen': '综合生产力',
      'ai': 'AI 创作',
      'off': '核显办公',
    };
    final sorted = weights.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final parts = <String>[];
    for (final e in sorted.take(2)) {
      if (e.value <= 0.05) continue;
      final pct = (e.value * 100).round();
      final label = names[e.key] ?? e.key;
      parts.add(sorted.length == 1 ? label : '$label$pct%');
    }
    if (res != null) {
      final r = res == 2160 ? '4K' : (res == 1440 ? '2K' : '${res}P');
      parts.insert(0, r);
    }
    return parts.isEmpty ? '综合使用' : parts.join(' ');
  }

  Map<String, dynamic> toJson() => {
        if (budget != null) 'budget': budget,
        if (tolerance != 0) 'tolerance': tolerance,
        'weights': weights,
        if (goal != 'general') 'goal': goal,
        if (res != null) 'res': res,
        if (hz != null) 'hz': hz,
        if (minRamGb != null) 'minRamGb': minRamGb,
        if (exactRamGb != null) 'exactRamGb': exactRamGb,
        if (minVramGb != null) 'minVramGb': minVramGb,
        if (minSsdGb != null) 'minSsdGb': minSsdGb,
        if (exactSsdGb != null) 'exactSsdGb': exactSsdGb,
        if (gpuVendor != null) 'gpuVendor': gpuVendor,
        if (cpuVendor != null) 'cpuVendor': cpuVendor,
        if (cpuModel != null) 'cpuModel': cpuModel,
        if (gpuModel != null) 'gpuModel': gpuModel,
        if (must.isNotEmpty) 'must': must.toList(),
        if (pref.isNotEmpty) 'pref': pref.toList(),
        if (ban.isNotEmpty) 'ban': ban.toList(),
        if (lock.isNotEmpty) 'lock': lock.toList(),
        if (own.isNotEmpty) 'own': own.toList(),
        if (sw.isNotEmpty) 'sw': sw.toList(),
        if (slotTracks.isNotEmpty)
          'slotTracks': {
            for (final e in slotTracks.entries)
              e.key: [for (final t in e.value) t.wire],
          },
        'scope': scope,
      };

  factory AgentRequest.fromJson(Map<String, dynamic>? json) {
    if (json == null || json.isEmpty) return const AgentRequest();
    final rawW = asStringMap(json['weights']);
    final weights = <String, double>{};
    for (final e in rawW.entries) {
      final v = asDouble(e.value);
      if (kUseCaseKeys.contains(e.key) && v > 0) weights[e.key] = v;
    }
    Set<String> strSet(String key) => asList(json[key])
        .map((e) => '$e'.trim())
        .where((e) => e.isNotEmpty)
        .toSet();
    String? optStr(String key) {
      final s = asString(json[key]).trim();
      return s.isEmpty ? null : s;
    }
    final rawTracks = asStringMap(json['slotTracks']);
    final slotTracks = <String, Set<PriceTrack>>{};
    for (final e in rawTracks.entries) {
      final set = <PriceTrack>{};
      for (final item in asList(e.value)) {
        final t = parsePriceTrack('$item');
        if (t != null) set.add(t);
      }
      if (set.isNotEmpty) slotTracks[e.key] = set;
    }

    return AgentRequest(
      budget: _optInt(json['budget']),
      tolerance: _optInt(json['tolerance']) ?? 0,
      weights: weights.isEmpty ? const {'gen': 1.0} : weights,
      goal: optStr('goal') == 'boot' ? 'boot' : 'general',
      res: _optInt(json['res']),
      hz: _optInt(json['hz']),
      minRamGb: _optInt(json['minRamGb']),
      exactRamGb: _optInt(json['exactRamGb']),
      minVramGb: _optInt(json['minVramGb']),
      minSsdGb: _optInt(json['minSsdGb']),
      exactSsdGb: _optInt(json['exactSsdGb']),
      gpuVendor: optStr('gpuVendor'),
      cpuVendor: optStr('cpuVendor'),
      cpuModel: optStr('cpuModel'),
      gpuModel: optStr('gpuModel'),
      must: strSet('must'),
      pref: strSet('pref'),
      ban: strSet('ban'),
      lock: strSet('lock'),
      own: strSet('own'),
      sw: strSet('sw'),
      slotTracks: slotTracks,
      scope: optStr('scope') ?? 'tower',
    );
  }
}

/// 单步选配思维链条目（需求拆解、预算分配、核心选型、平台配套、供电与取舍）
class ReasoningStep {
  const ReasoningStep({
    required this.title,
    required this.detail,
  });

  final String title;
  final String detail;

  Map<String, dynamic> toJson() => {'t': title, 'd': detail};

  factory ReasoningStep.fromJson(Map<String, dynamic> json) => ReasoningStep(
        title: asString(json['t'] ?? json['title']).trim(),
        detail: asString(json['d'] ?? json['detail']).trim(),
      );
}

/// 场景或具体游戏负载推理画像（来自云端 think 或本地知识库，跨轮保留以便先聊游戏再报预算）
class WorkloadReasoning {
  const WorkloadReasoning({
    required this.target,
    required this.profile,
    this.steps = const [],
  });

  final String target;
  final String profile;
  final List<String> steps;

  bool get isNotEmpty =>
      target.isNotEmpty || profile.isNotEmpty || steps.isNotEmpty;

  Map<String, dynamic> toJson() => {
        if (target.isNotEmpty) 'target': target,
        if (profile.isNotEmpty) 'profile': profile,
        if (steps.isNotEmpty) 'steps': steps,
      };

  static WorkloadReasoning? tryParse(dynamic raw) {
    if (raw is! Map) return null;
    final m = Map<String, dynamic>.from(raw);
    final target = asString(m['target']).trim();
    final profile = asString(m['profile']).trim();
    final rawSteps = m['steps'] ?? m['priority'];
    final steps = <String>[];
    if (rawSteps is List) {
      for (final item in rawSteps.take(4)) {
        final s = '${item ?? ''}'.trim();
        if (s.isNotEmpty) steps.add(s);
      }
    }
    if (target.isEmpty && profile.isEmpty && steps.isEmpty) return null;
    return WorkloadReasoning(target: target, profile: profile, steps: steps);
  }
}

/// 需求增量补丁（由 0-token 本地白名单或 LLM agent_parse 输出）
class AgentPatch {
  const AgentPatch({
    this.budget,
    this.budgetDelta,
    this.tolerance,
    this.weights,
    this.goal,
    this.setFields = const {},
    this.addSets = const {},
    this.delSets = const {},
    this.clearFields = const {},
    this.trackOverrides = const {},
    this.question,
    this.reply,
    this.metaPrefix,
    this.reasoning,
    this.revertPrevious = false,
  });

  final int? budget;
  final int? budgetDelta;
  final int? tolerance;
  final Map<String, double>? weights;
  final String? goal; // 'boot' | 'general'
  final Map<String, dynamic> setFields;
  final Map<String, List<String>> addSets;
  final Map<String, List<String>> delSets;
  final Set<String> clearFields;
  final Map<String, List<String>> trackOverrides;
  final String? question;
  final String? reply;
  final MetaKind? metaPrefix; // 复合意图如「怎么这么贵，给我降 500」
  final WorkloadReasoning? reasoning;
  final bool revertPrevious;

  bool get hasBuildChanges =>
      budget != null ||
      budgetDelta != null ||
      tolerance != null ||
      weights != null ||
      goal != null ||
      setFields.isNotEmpty ||
      addSets.isNotEmpty ||
      delSets.isNotEmpty ||
      clearFields.isNotEmpty ||
      trackOverrides.isNotEmpty ||
      revertPrevious;

  bool get isEmpty =>
      !hasBuildChanges &&
      (question == null || question!.isEmpty) &&
      (reply == null || reply!.isEmpty);

  /// 规范化 LLM 偶发返回数组形式的 q（避免直接 toString 出现丑陋方括号）
  static String? normalizeQuestion(dynamic value) {
    if (value == null) return null;
    if (value is String) {
      final t = value.trim();
      return t.isEmpty ? null : t;
    }
    if (value is List) {
      for (final item in value) {
        if (item is String && item.trim().isNotEmpty) {
          return item.trim();
        }
      }
      return null;
    }
    return null;
  }

  /// 字段级容错解析：同时兼容 V4（i/p/r/need/m/fact）与 V3 旧协议，绝不因单项偏差整包丢弃合法预算
  static PatchParseReport salvageFromJson(Map<String, dynamic> raw) {
    final issues = <String, String>{};
    final accepted = <String>{};
    final unresolvedHard = <String>{};

    // 1) 拆解 V4 信封与 V3 平铺格式
    final rawIntent = raw['i']?.toString().trim().toUpperCase();
    final Map<String, dynamic> payload =
        raw['p'] is Map ? Map<String, dynamic>.from(raw['p'] as Map) : raw;

    final needFields = <String>[
      for (final n in asList(raw['need']))
        if ('$n'.trim().isNotEmpty) '$n'.trim(),
    ];
    final metaCode = raw['m']?.toString().trim().toLowerCase();
    final metaKind = _parseMetaKind(metaCode);
    final factKey = raw['fact']?.toString().trim();

    // 2) 预算：任何正数预算均合法，由 FeasibilityEngine 动态判定是否可行
    int? b = _optMoneyInt(payload['b']);
    int? db = _optSignedInt(payload['db']);
    if (b != null) {
      if (b <= 0 || b > 500000) {
        issues['b'] = 'out_of_bounds';
        b = null;
      } else {
        accepted.add('b');
      }
    }
    if (db != null) {
      if (db == 0 || db.abs() > 200000) {
        issues['db'] = 'out_of_bounds';
        db = null;
      } else if (b != null) {
        // b 与 db 同现时优先绝对预算 b，记录诊断而不丢弃整包
        issues['db'] = 'ignored_with_b';
        db = null;
      } else {
        accepted.add('db');
      }
    }

    int? tol = _optInt(payload['tol']);
    if (tol != null) {
      if (tol < 0 || tol > 50000) {
        issues['tol'] = 'out_of_bounds';
        tol = null;
      } else {
        accepted.add('tol');
      }
    }

    // 3) 用途权重与 goal
    String? goal;
    final rawGoal = (payload['goal'] ??
            (payload['set'] is Map ? (payload['set'] as Map)['goal'] : null))
        ?.toString()
        .trim()
        .toLowerCase();
    if (rawGoal == 'boot' || rawGoal == 'basicdisplay' || rawGoal == '亮机') {
      goal = 'boot';
      accepted.add('goal');
    } else if (rawGoal == 'general') {
      goal = 'general';
      accepted.add('goal');
    }

    Map<String, double>? weights;
    if (payload['u'] is Map) {
      final uMap = Map<String, dynamic>.from(payload['u'] as Map);
      final parsed = <String, double>{};
      var sum = 0.0;
      for (final e in uMap.entries) {
        if (!kUseCaseKeys.contains(e.key)) {
          issues['u.${e.key}'] = 'unknown_use';
          continue;
        }
        final v = e.value is num
            ? (e.value as num).toDouble()
            : double.tryParse('${e.value}');
        if (v == null || !v.isFinite || v < 0) {
          issues['u.${e.key}'] = 'invalid_weight';
          continue;
        }
        if (v > 0) {
          parsed[e.key] = v;
          sum += v;
        }
      }
      if (sum > 0) {
        weights = {for (final e in parsed.entries) e.key: e.value / sum};
        accepted.add('u');
      }
    }

    // 4) set 字段容错解析
    const allowedSet = {
      'cpu',
      'gpu',
      'ram',
      'vram',
      'ssd',
      'res',
      'hz',
      'scope',
      'cpuModel',
      'gpuModel',
      'ramExact',
      'ssdExact',
    };
    final setFields = <String, dynamic>{};
    final extraMust = <String>[];
    final extraPref = <String>[];

    if (payload['set'] is Map) {
      final sMap = Map<String, dynamic>.from(payload['set'] as Map);
      for (final e in sMap.entries) {
        if (e.key == 'goal') continue;
        if (e.key == 'style' || e.key == 'mode') {
          final norm = _normTag('pref', '${e.value}');
          if (norm.isNotEmpty) extraPref.add(norm);
          continue;
        }
        if (!allowedSet.contains(e.key)) {
          issues['set.${e.key}'] = 'unknown_key';
          continue;
        }
        final v = e.value;
        if (e.key == 'gpu') {
          final s = '$v'.trim().toLowerCase();
          if (s == 'dgpu' || s == '独显' || s == 'discrete') {
            extraMust.add('dgpu');
            accepted.add('must');
          } else {
            final norm = _normGpuVendor(s);
            if (norm != null) {
              setFields['gpu'] = norm;
              accepted.add('set.gpu');
            } else {
              issues['set.gpu'] = s;
            }
          }
        } else if (e.key == 'cpu') {
          final norm = _normCpuVendor('$v');
          if (norm != null) {
            setFields['cpu'] = norm;
            accepted.add('set.cpu');
          } else {
            issues['set.cpu'] = '$v';
          }
        } else if (e.key == 'ram' || e.key == 'ramExact' || e.key == 'vram') {
          final n = _optCapacityGb(v);
          if (n != null && n > 0) {
            setFields[e.key] = n;
            accepted.add('set.${e.key}');
          } else {
            issues['set.${e.key}'] = '$v';
          }
        } else if (e.key == 'ssd' || e.key == 'ssdExact') {
          final n = _optStorageGb(v);
          if (n != null && n > 0) {
            setFields[e.key] = n;
            accepted.add('set.${e.key}');
          } else {
            issues['set.${e.key}'] = '$v';
          }
        } else if (e.key == 'res' || e.key == 'hz') {
          final n = _optInt(v);
          if (n != null && n > 0) {
            setFields[e.key] = n;
            accepted.add('set.${e.key}');
          } else {
            issues['set.${e.key}'] = '$v';
          }
        } else {
          final str = '$v'.trim();
          if (str.isNotEmpty) {
            setFields[e.key] = str;
            accepted.add('set.${e.key}');
          }
        }
      }
    }

    // 5) add / del 集合解析：软偏好过滤未知枚举，硬要求遇未知项记录待澄清而不静默放宽
    const allowedBags = {'must', 'pref', 'ban', 'lock', 'own', 'sw'};
    Map<String, List<String>> parseBag(dynamic obj, {required bool isAdd}) {
      if (obj is! Map) return {};
      final out = <String, List<String>>{};
      final m = Map<String, dynamic>.from(obj);
      for (final e in m.entries) {
        if (!allowedBags.contains(e.key)) {
          issues['${isAdd ? 'add' : 'del'}.${e.key}'] = 'unknown_bag';
          continue;
        }
        final rawItems = e.value is List ? (e.value as List) : [e.value];
        final list = <String>[];
        for (var idx = 0; idx < rawItems.length; idx++) {
          final rawStr = '${rawItems[idx] ?? ''}'.trim();
          if (rawStr.isEmpty) continue;
          final norm = _normTag(e.key, rawStr);
          if (norm.isEmpty) {
            issues['${e.key}.$idx'] = rawStr;
            continue;
          }
          if (e.key == 'pref' && !kKnownPrefTags.contains(norm)) {
            issues['pref.$idx'] = rawStr;
            continue;
          }
          if (e.key == 'must' && isAdd && !kKnownMustTags.contains(norm)) {
            unresolvedHard.add(rawStr);
            issues['must.$idx'] = rawStr;
            continue;
          }
          list.add(norm);
        }
        if (list.isNotEmpty) {
          out[e.key] = list;
          accepted.add('${isAdd ? 'add' : 'del'}.${e.key}');
        }
      }
      return out;
    }

    final addSets = parseBag(payload['add'], isAdd: true);
    final delSets = parseBag(payload['del'], isAdd: false);

    // 兼容顶层漏放的 bag 或 style 字段
    for (final k in allowedBags) {
      if (payload.containsKey(k)) {
        final rawItems = payload[k] is List ? (payload[k] as List) : [payload[k]];
        final list = <String>[];
        for (final it in rawItems) {
          final norm = _normTag(k, '${it ?? ''}');
          if (norm.isEmpty) continue;
          if (k == 'pref' && !kKnownPrefTags.contains(norm)) {
            issues['pref.$norm'] = norm;
            continue;
          }
          if (k == 'must' && !kKnownMustTags.contains(norm)) {
            unresolvedHard.add('$it');
            continue;
          }
          list.add(norm);
        }
        if (list.isNotEmpty) {
          addSets[k] = [...?addSets[k], ...list];
          accepted.add('add.$k');
        }
      }
    }
    if (payload['style'] != null || payload['mode'] != null) {
      final rawStyle = payload['style'] ?? payload['mode'];
      final norm = _normTag('pref', '$rawStyle');
      if (norm.isNotEmpty && kKnownPrefTags.contains(norm)) {
        extraPref.add(norm);
      }
    }
    if (extraMust.isNotEmpty) {
      addSets['must'] = [...?addSets['must'], ...extraMust];
    }
    if (extraPref.isNotEmpty) {
      addSets['pref'] = [...?addSets['pref'], ...extraPref];
      accepted.add('add.pref');
    }

    final clearFields = <String>{};
    if (payload['clear'] != null) {
      for (final x in asList(payload['clear'])) {
        final s = '$x'.trim();
        if (s.isNotEmpty) {
          clearFields.add(s);
          accepted.add('clear');
        }
      }
    }

    final trackOverrides = <String, List<String>>{};
    final rawTrackMap = payload['tracks'] ?? raw['tracks'];
    if (rawTrackMap is Map) {
      for (final e in rawTrackMap.entries) {
        final slot = _normTrackSlot('${e.key}');
        if (slot == null) continue;
        final rawList = e.value is List ? (e.value as List) : [e.value];
        final parsed = <String>[];
        for (final item in rawList) {
          final t = parsePriceTrack('$item');
          if (t != null && (t != PriceTrack.tray || slot == 'cpu')) {
            if (!parsed.contains(t.wire)) parsed.add(t.wire);
          }
        }
        if (parsed.isNotEmpty) {
          trackOverrides[slot] = parsed;
          accepted.add('tracks.$slot');
        }
      }
    }

    final q = normalizeQuestion(raw['q'] ?? payload['q']);
    final rRaw = raw['r'] ??
        raw['reply'] ??
        raw['answer'] ??
        raw['message'] ??
        payload['r'];
    final r = normalizeQuestion(rRaw);
    final reasoning = WorkloadReasoning.tryParse(raw['think'] ?? payload['think']);

    final patch = AgentPatch(
      budget: b,
      budgetDelta: db,
      tolerance: tol,
      weights: weights,
      goal: goal,
      setFields: setFields,
      addSets: addSets,
      delSets: delSets,
      clearFields: clearFields,
      trackOverrides: trackOverrides,
      question: q,
      reply: r,
      metaPrefix: metaKind,
      reasoning: reasoning,
    );

    // 6) 判定最终意图
    DialogueIntent intent;
    if (rawIntent == 'B') {
      intent = DialogueIntent.build;
    } else if (rawIntent == 'H') {
      intent = DialogueIntent.chat;
    } else if (rawIntent == 'M') {
      intent = patch.hasBuildChanges ? DialogueIntent.build : DialogueIntent.meta;
    } else if (rawIntent == 'C') {
      // 缺预算澄清允许携带推断出的游戏/负载增量供下轮复用，只有同时给了新预算才直接转配单
      final hasNewBudget = b != null || db != null;
      intent = (hasNewBudget || (needFields.isEmpty && patch.hasBuildChanges))
          ? DialogueIntent.build
          : DialogueIntent.clarify;
    } else {
      // V3 旧协议兼容推断
      if (patch.hasBuildChanges) {
        intent = DialogueIntent.build;
      } else if (r != null && r.isNotEmpty) {
        intent = DialogueIntent.chat;
      } else if (metaKind != null) {
        intent = DialogueIntent.meta;
      } else {
        intent = DialogueIntent.clarify;
      }
    }

    return PatchParseReport(
      intent: intent,
      patch: patch,
      issues: issues,
      acceptedFields: accepted,
      unresolvedHardFields: unresolvedHard,
      needFields: needFields,
      metaKind: metaKind,
      factKey: (factKey != null && factKey.isNotEmpty) ? factKey : null,
    );
  }

  /// 向后兼容旧测试入口：基于字段级容错校验并保留严格范围保护
  static AgentPatch? fromJsonStrict(Map<String, dynamic> raw) {
    final report = salvageFromJson(raw);
    if (report.unresolvedHardFields.isNotEmpty) return null;
    if (report.patch.isEmpty) return null;
    return report.patch;
  }
}

/// 合并旧需求与增量补丁，并执行约束冲突检测
AgentRequest mergeAndValidatePatch(AgentRequest prev, AgentPatch patch) {
  if (patch.question != null && patch.question!.isNotEmpty) {
    return prev.copyWith(question: patch.question);
  }

  int? nextBudget = prev.budget;
  if (patch.budget != null) {
    nextBudget = patch.budget;
  } else if (patch.budgetDelta != null) {
    if (prev.budget == null) {
      return prev.copyWith(question: '请先告诉我你的目标总预算（元）');
    }
    nextBudget = prev.budget! + patch.budgetDelta!;
    if (nextBudget <= 0) {
      return prev.copyWith(question: '调整后预算不能小于等于 0 元，请重新说个预算');
    }
  }

  final must = Set<String>.from(prev.must);
  final pref = Set<String>.from(prev.pref);
  final ban = Set<String>.from(prev.ban);
  final lock = Set<String>.from(prev.lock);
  final own = Set<String>.from(prev.own);
  final sw = Set<String>.from(prev.sw);
  final slotTracks = <String, Set<PriceTrack>>{
    for (final e in prev.slotTracks.entries)
      e.key: Set<PriceTrack>.from(e.value),
  };

  void applyBag(
    Map<String, List<String>> bag, {
    required bool isAdd,
  }) {
    final targets = {
      'must': must,
      'pref': pref,
      'ban': ban,
      'lock': lock,
      'own': own,
      'sw': sw,
    };
    for (final e in bag.entries) {
      final target = targets[e.key];
      if (target == null) continue;
      if (isAdd) {
        target.addAll(e.value);
      } else {
        target.removeAll(e.value);
      }
    }
  }

  applyBag(patch.delSets, isAdd: false);
  applyBag(patch.addSets, isAdd: true);

  // 激进与保守风格互斥，显卡优先与 CPU 优先互斥
  final addedPref = patch.addSets['pref'] ?? const <String>[];
  if (addedPref.contains('aggressive')) pref.remove('conservative');
  if (addedPref.contains('conservative')) pref.remove('aggressive');
  if (addedPref.contains('gpu_focus')) pref.remove('cpu_focus');
  if (addedPref.contains('cpu_focus')) pref.remove('gpu_focus');

  var nextGpu = prev.gpuVendor;
  var nextCpu = prev.cpuVendor;
  var nextRam = prev.minRamGb;
  var nextExactRam = prev.exactRamGb;
  var nextVram = prev.minVramGb;
  var nextSsd = prev.minSsdGb;
  var nextExactSsd = prev.exactSsdGb;
  var nextRes = prev.res;
  var nextHz = prev.hz;
  var nextCpuModel = prev.cpuModel;
  var nextGpuModel = prev.gpuModel;
  var nextScope = prev.scope;

  // 若 must 中显式带了品牌，同步映射到 vendor 硬约束
  if (must.contains('nv')) nextGpu = 'nv';
  if (must.contains('amd_gpu')) nextGpu = 'amd';
  if (must.contains('intel_gpu')) nextGpu = 'intel';
  if (must.contains('igpu')) nextGpu = 'igpu';

  for (final e in patch.setFields.entries) {
    switch (e.key) {
      case 'gpu':
        nextGpu = e.value as String;
        if (!patch.setFields.containsKey('gpuModel')) nextGpuModel = null;
        // 明确指定新品牌时清掉互斥的旧软偏好与旧品牌硬要求，防止下一轮被旧 must 覆写
        pref.removeWhere((p) => (kGpuVendors.contains(p) || p == 'amd_gpu' || p == 'intel_gpu') && p != nextGpu);
        must.removeWhere((m) {
          if (m == 'nv') return nextGpu != 'nv';
          if (m == 'amd_gpu') return nextGpu != 'amd';
          if (m == 'intel_gpu') return nextGpu != 'intel';
          if (m == 'igpu') return nextGpu != 'igpu';
          return false;
        });
      case 'cpu':
        nextCpu = e.value as String;
        if (!patch.setFields.containsKey('cpuModel')) nextCpuModel = null;
        pref.removeWhere((p) => kCpuVendors.contains(p) && p != nextCpu);
        must.removeWhere((m) => kCpuVendors.contains(m) && m != nextCpu);
      case 'ram':
        nextRam = e.value as int;
        // 设定内存下限时清除旧的精确容量约束，避免两者矛盾导致候选池清空
        nextExactRam = null;
      case 'ramExact':
        nextExactRam = e.value as int;
        nextRam = e.value as int;
      case 'vram':
        nextVram = e.value as int;
      case 'ssd':
        nextSsd = e.value as int;
        nextExactSsd = null;
      case 'ssdExact':
        nextExactSsd = e.value as int;
        nextSsd = e.value as int;
      case 'res':
        nextRes = e.value as int;
      case 'hz':
        nextHz = e.value as int;
      case 'cpuModel':
        nextCpuModel = e.value as String;
      case 'gpuModel':
        nextGpuModel = e.value as String;
      case 'scope':
        nextScope = e.value as String;
    }
  }

  for (final c in patch.clearFields) {
    switch (c) {
      case 'gpu':
        nextGpu = null;
        nextGpuModel = null;
      case 'cpu':
        nextCpu = null;
        nextCpuModel = null;
      case 'ram':
        nextRam = null;
        nextExactRam = null;
      case 'ssd':
        nextSsd = null;
        nextExactSsd = null;
      case 'lock':
        lock.clear();
      case 'ban':
        ban.clear();
      case 'pref':
        pref.clear();
      case 'must':
        must.clear();
    }
  }

  // 合并按槽位指定的成色轨道覆盖（显式开启二手时自动解除全局 ban.used 冲突）
  if (patch.trackOverrides.isNotEmpty) {
    for (final e in patch.trackOverrides.entries) {
      final parsed = <PriceTrack>{
        for (final w in e.value)
          if (parsePriceTrack(w) != null) parsePriceTrack(w)!,
      };
      if (parsed.isEmpty) continue;
      slotTracks[e.key] = parsed;
      if (parsed.contains(PriceTrack.used) || parsed.contains(PriceTrack.salvage)) {
        ban.remove('used');
      }
    }
  }
  if ((patch.addSets['ban'] ?? const <String>[]).contains('used')) {
    slotTracks.removeWhere((_, v) =>
        v.every((t) => t == PriceTrack.used || t == PriceTrack.salvage));
    for (final k in slotTracks.keys.toList()) {
      slotTracks[k] = slotTracks[k]!
          .where((t) => t != PriceTrack.used && t != PriceTrack.salvage)
          .toSet();
      if (slotTracks[k]!.isEmpty) slotTracks.remove(k);
    }
  }

  // 矛盾检测：指定品牌与仍在生效的 ban 冲突时请求用户澄清
  if (nextGpu == 'nv' && (ban.contains('nv') || ban.contains('nvidia'))) {
    return prev.copyWith(question: '你同时要求使用 N 卡又禁止了 N 卡，请确认要保留哪项');
  }
  if (nextGpu == 'amd' && (ban.contains('amd_gpu') || ban.contains('amd'))) {
    return prev.copyWith(question: '你同时要求使用 A 卡又禁止了 A 卡，请确认要保留哪项');
  }
  if (nextGpu == 'igpu' && (nextVram ?? 0) >= 8) {
    return prev.copyWith(question: '纯核显方案无法提供独立大显存，是否改为加配独显');
  }

  final nextWeights = patch.weights ?? prev.weights;
  final nextGoal = patch.goal ??
      (patch.weights != null ? 'general' : prev.goal);
  final clearQ = nextBudget != null && nextBudget > 0;

  return AgentRequest(
    budget: nextBudget,
    tolerance: patch.tolerance ?? prev.tolerance,
    weights: nextWeights,
    goal: nextGoal,
    res: nextRes,
    hz: nextHz,
    minRamGb: nextRam,
    exactRamGb: nextExactRam,
    minVramGb: nextVram,
    minSsdGb: nextSsd,
    exactSsdGb: nextExactSsd,
    gpuVendor: nextGpu,
    cpuVendor: nextCpu,
    cpuModel: nextCpuModel,
    gpuModel: nextGpuModel,
    must: must,
    pref: pref,
    ban: ban,
    lock: lock,
    own: own,
    sw: sw,
    slotTracks: slotTracks,
    scope: nextScope,
    question: clearQ ? null : '请补充你的大致预算（例如 6000 元），我就能立即为你测算方案',
  );
}

String? _normTrackSlot(String raw) {
  switch (raw.trim().toLowerCase()) {
    case 'cpu':
    case '处理器':
      return 'cpu';
    case 'gpu':
    case '显卡':
      return 'gpu';
    case 'mb':
    case 'motherboard':
    case '主板':
      return 'motherboard';
    case 'ram':
    case '内存':
      return 'ram';
    case 'ssd':
    case 'storage':
    case '硬盘':
    case '固态':
      return 'storage';
    case 'psu':
    case '电源':
      return 'psu';
    case 'case':
    case '机箱':
      return 'case';
    default:
      return null;
  }
}

/// App 侧保存的结构化会话状态与超轻短期记忆（支持 0-token 追问、预算协商、META 恢复与一键换回上一套）
class AgentSessionState {
  const AgentSessionState({
    required this.sessionId,
    this.rev = 0,
    this.request = const AgentRequest(),
    this.currentPlan,
    this.previous,
    this.appliedRids = const {},
    this.phase = DialoguePhase.idle,
    this.recentTurns = const [],
    this.pendingOffer,
    this.lastBuildText,
    this.lastFailureReason,
    this.workloadReasoning,
  });

  static const int kMaxLocalRecentTurns = 12;

  final String sessionId;
  final int rev;
  final AgentRequest request;
  final BuildPlan? currentPlan;
  final AgentSessionState? previous;
  final Set<String> appliedRids;
  final DialoguePhase phase;
  final List<MicroTurn> recentTurns;
  final PendingOffer? pendingOffer;
  final String? lastBuildText;
  final String? lastFailureReason;
  final WorkloadReasoning? workloadReasoning;

  /// 只发给 LLM agent_parse 的极简上下文（固定结构，保证 DeepSeek Prefix Cache 命中）
  Map<String, dynamic> minimalContext() {
    final ctx = <String, dynamic>{};
    if (request.budget != null) ctx['b'] = request.budget;
    if (request.isBootGoal) ctx['goal'] = 'boot';
    final cpu = currentPlan?['cpu']?.model;
    final gpu = currentPlan?['gpu']?.model;
    final ram = currentPlan?['ram']?.model;
    final psu = currentPlan?['psu']?.model;
    if (cpu != null && cpu.isNotEmpty) ctx['cpu'] = cpu;
    if (gpu != null && gpu.isNotEmpty) ctx['gpu'] = gpu;
    if (ram != null && ram.isNotEmpty) ctx['ram'] = ram;
    if (psu != null && psu.isNotEmpty) ctx['psu'] = psu;
    if (currentPlan != null && currentPlan!.total > 0) {
      ctx['tot'] = currentPlan!.total.round();
    }
    if (request.must.isNotEmpty) ctx['must'] = request.must.toList();
    if (request.lock.isNotEmpty) ctx['lock'] = request.lock.toList();
    if (request.ban.isNotEmpty) ctx['ban'] = request.ban.toList();
    if (request.pref.isNotEmpty) ctx['pref'] = request.pref.toList();
    if (request.sw.isNotEmpty) ctx['sw'] = request.sw.toList();
    if (workloadReasoning != null && workloadReasoning!.target.isNotEmpty) {
      ctx['target'] = workloadReasoning!.target;
    }
    if (request.slotTracks.isNotEmpty) {
      ctx['tracks'] = {
        for (final e in request.slotTracks.entries)
          e.key: [for (final t in e.value) t.wire],
      };
    }
    if (pendingOffer != null) {
      ctx['offer'] = {
        'base': pendingOffer!.baseBudget,
        'prop': pendingOffer!.proposedBudget,
        'route': pendingOffer!.route,
      };
    }
    return ctx;
  }

  /// 组装带滑动微记忆的云端解析载荷（最多 4 条短历史，额外 ~80~200 tokens）
  Map<String, dynamic> buildCloudContext({bool includeHistory = true}) {
    final ctx = minimalContext();
    if (includeHistory && recentTurns.isNotEmpty) {
      final tail = recentTurns.length > 4
          ? recentTurns.sublist(recentTurns.length - 4)
          : recentTurns;
      ctx['h'] = [
        for (final m in tail)
          [m.role, _trimMicro(m.text, m.role == 'u' ? 80 : 48)],
      ];
    }
    if (lastBuildText != null && lastBuildText!.trim().isNotEmpty) {
      ctx['last'] = _trimMicro(lastBuildText!, 80);
    }
    if (lastFailureReason != null && lastFailureReason!.trim().isNotEmpty) {
      ctx['f'] = lastFailureReason!;
    }
    return ctx;
  }

  static String _trimMicro(String text, int maxLen) {
    final s = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (s.length <= maxLen) return s;
    final head = (maxLen * 0.65).floor();
    final tail = maxLen - head - 1;
    return '${s.substring(0, head)}…${s.substring(s.length - tail)}';
  }

  AgentSessionState withMemory({
    DialoguePhase? phase,
    List<MicroTurn>? recentTurns,
    PendingOffer? pendingOffer,
    bool clearPendingOffer = false,
    String? lastBuildText,
    String? lastFailureReason,
    bool clearFailureReason = false,
    AgentRequest? request,
    BuildPlan? currentPlan,
    Set<String>? appliedRids,
    WorkloadReasoning? workloadReasoning,
    bool clearWorkloadReasoning = false,
  }) {
    final nextTurns = recentTurns ?? this.recentTurns;
    final cappedTurns = nextTurns.length > kMaxLocalRecentTurns
        ? nextTurns.sublist(nextTurns.length - kMaxLocalRecentTurns)
        : nextTurns;
    return AgentSessionState(
      sessionId: sessionId,
      rev: rev,
      request: request ?? this.request,
      currentPlan: currentPlan ?? this.currentPlan,
      previous: previous,
      appliedRids: appliedRids ?? this.appliedRids,
      phase: phase ?? this.phase,
      recentTurns: cappedTurns,
      pendingOffer:
          clearPendingOffer ? null : (pendingOffer ?? this.pendingOffer),
      lastBuildText: lastBuildText ?? this.lastBuildText,
      lastFailureReason: clearFailureReason
          ? null
          : (lastFailureReason ?? this.lastFailureReason),
      workloadReasoning: clearWorkloadReasoning
          ? null
          : (workloadReasoning ?? this.workloadReasoning),
    );
  }

  AgentSessionState appendTurn(String role, String text) {
    final t = text.trim();
    if (t.isEmpty) return this;
    return withMemory(
      recentTurns: [...recentTurns, MicroTurn(role: role, text: t)],
    );
  }

  AgentSessionState advance({
    required String rid,
    required AgentRequest nextRequest,
    required BuildPlan? nextPlan,
    DialoguePhase? nextPhase,
    PendingOffer? nextPendingOffer,
    bool clearPendingOffer = false,
    String? nextLastBuildText,
    String? nextFailureReason,
    bool clearFailureReason = false,
    WorkloadReasoning? nextWorkloadReasoning,
    bool clearWorkloadReasoning = false,
  }) {
    return AgentSessionState(
      sessionId: sessionId,
      rev: rev + 1,
      request: nextRequest,
      currentPlan: nextPlan,
      previous: this,
      appliedRids: {...appliedRids, rid},
      phase: nextPhase ??
          (nextPlan != null ? DialoguePhase.showingPlan : phase),
      recentTurns: recentTurns,
      pendingOffer:
          clearPendingOffer ? null : (nextPendingOffer ?? pendingOffer),
      lastBuildText: nextLastBuildText ?? lastBuildText,
      lastFailureReason: clearFailureReason
          ? null
          : (nextFailureReason ?? lastFailureReason),
      workloadReasoning: clearWorkloadReasoning
          ? null
          : (nextWorkloadReasoning ?? workloadReasoning),
    );
  }

  /// 持久化会话状态（只保留一层 previous，控制体积同时支持恢复后「换回上一套」与预算协商承接）
  Map<String, dynamic> toJson({bool includePrevious = true}) => {
        'sessionId': sessionId,
        'rev': rev,
        'request': request.toJson(),
        if (currentPlan != null) 'currentPlan': currentPlan!.toJson(),
        if (phase != DialoguePhase.idle) 'phase': phase.name,
        if (recentTurns.isNotEmpty)
          'recentTurns': [for (final t in recentTurns) t.toJson()],
        if (pendingOffer != null) 'pendingOffer': pendingOffer!.toJson(),
        if (lastBuildText != null && lastBuildText!.isNotEmpty)
          'lastBuildText': lastBuildText,
        if (lastFailureReason != null && lastFailureReason!.isNotEmpty)
          'lastFailureReason': lastFailureReason,
        if (workloadReasoning != null && workloadReasoning!.isNotEmpty)
          'workloadReasoning': workloadReasoning!.toJson(),
        if (includePrevious && previous != null)
          'previous': previous!.toJson(includePrevious: false),
      };

  factory AgentSessionState.fromJson(
    Map<String, dynamic>? json, {
    required String fallbackSessionId,
  }) {
    if (json == null || json.isEmpty) {
      return AgentSessionState(sessionId: fallbackSessionId);
    }
    final sid = asString(json['sessionId']).trim();
    final curPlanRaw = asStringMap(json['currentPlan']);
    final prevRaw = asStringMap(json['previous']);
    final offerRaw = asStringMap(json['pendingOffer']);
    final phaseName = asString(json['phase']);
    final phase = DialoguePhase.values.firstWhere(
      (p) => p.name == phaseName,
      orElse: () => curPlanRaw.isNotEmpty
          ? DialoguePhase.showingPlan
          : DialoguePhase.idle,
    );
    final recent = asList(json['recentTurns'])
        .whereType<Map>()
        .map((e) => MicroTurn.fromJson(Map<String, dynamic>.from(e)))
        .where((m) => m.text.isNotEmpty)
        .toList();
    final lastText = asString(json['lastBuildText']).trim();
    final lastFail = asString(json['lastFailureReason']).trim();
    return AgentSessionState(
      sessionId: sid.isEmpty ? fallbackSessionId : sid,
      rev: asInt(json['rev']),
      request: AgentRequest.fromJson(asStringMap(json['request'])),
      currentPlan:
          curPlanRaw.isEmpty ? null : BuildPlan.fromJson(curPlanRaw),
      phase: phase,
      recentTurns: recent.length > kMaxLocalRecentTurns
          ? recent.sublist(recent.length - kMaxLocalRecentTurns)
          : recent,
      pendingOffer: offerRaw.isEmpty ? null : PendingOffer.fromJson(offerRaw),
      lastBuildText: lastText.isEmpty ? null : lastText,
      lastFailureReason: lastFail.isEmpty ? null : lastFail,
      workloadReasoning: WorkloadReasoning.tryParse(json['workloadReasoning']),
      previous: prevRaw.isEmpty
          ? null
          : AgentSessionState.fromJson(
              prevRaw,
              fallbackSessionId: sid.isEmpty ? fallbackSessionId : sid,
            ),
    );
  }
}

int? _optInt(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.isFinite ? v.round() : null;
  final d = double.tryParse('$v'.trim());
  return (d == null || !d.isFinite) ? null : d.round();
}

int? _optMoneyInt(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.isFinite ? v.round() : null;
  final s = '$v'.trim().replaceAll(RegExp(r'[,，¥￥元块钱\s]'), '');
  final d = double.tryParse(s);
  return (d == null || !d.isFinite) ? null : d.round();
}

int? _optSignedInt(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.isFinite ? v.round() : null;
  final s = '$v'.trim().replaceAll(RegExp(r'[,，¥￥元块钱\s]'), '');
  final d = double.tryParse(s);
  return (d == null || !d.isFinite) ? null : d.round();
}

int? _optCapacityGb(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.isFinite ? v.round() : null;
  final m = RegExp(r'^(\d+(?:\.\d+)?)\s*(?:gb|g)?$', caseSensitive: false)
      .firstMatch('$v'.trim());
  if (m == null) return null;
  return double.tryParse(m.group(1)!)?.round();
}

int? _optStorageGb(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.isFinite ? v.round() : null;
  final s = '$v'.trim();
  final tb = RegExp(r'^(\d+(?:\.\d+)?)\s*tb?$', caseSensitive: false).firstMatch(s);
  if (tb != null) {
    final n = double.tryParse(tb.group(1)!);
    return n == null ? null : (n * 1000).round();
  }
  final gb = RegExp(r'^(\d+(?:\.\d+)?)\s*(?:gb|g)?$', caseSensitive: false).firstMatch(s);
  if (gb != null) return double.tryParse(gb.group(1)!)?.round();
  return null;
}

MetaKind? _parseMetaKind(String? code) {
  switch (code) {
    case 'confused':
    case 'question':
      return MetaKind.confused;
    case 'already_said':
    case 'repeated':
      return MetaKind.alreadySaid;
    case 'price_concern':
    case 'too_expensive':
      return MetaKind.priceConcern;
    case 'forgot_context':
      return MetaKind.forgotContext;
    case 'explain_last':
      return MetaKind.explainLast;
    default:
      return null;
  }
}

String? _normGpuVendor(String raw) {
  final s = raw.trim().toLowerCase();
  if (const {'nv', 'nvidia', 'n卡', '英伟达'}.contains(s)) return 'nv';
  if (const {'amd', 'amd_gpu', 'a卡', 'radeon'}.contains(s)) return 'amd';
  if (const {'intel', 'arc', 'i卡'}.contains(s)) return 'intel';
  if (const {'igpu', '核显', '集显', 'none'}.contains(s)) return 'igpu';
  return null;
}

String? _normCpuVendor(String raw) {
  final s = raw.trim().toLowerCase();
  if (const {'amd', 'ryzen', '锐龙'}.contains(s)) return 'amd';
  if (const {'intel', 'core', '酷睿'}.contains(s)) return 'intel';
  return null;
}

String _normTag(String bag, String raw) {
  final s = raw.trim().toLowerCase();
  if (s.isEmpty) return '';
  if (bag == 'lock') {
    const map = {
      'cpu': 'cpu',
      'gpu': 'gpu',
      '显卡': 'gpu',
      'mb': 'motherboard',
      'motherboard': 'motherboard',
      '主板': 'motherboard',
      'ram': 'ram',
      '内存': 'ram',
      'ssd': 'storage',
      'storage': 'storage',
      '硬盘': 'storage',
      'psu': 'psu',
      '电源': 'psu',
      'case': 'case',
      '机箱': 'case',
      'cooler': 'cooler',
      '散热': 'cooler',
    };
    return map[s] ?? (kLockableSlots.contains(s) ? s : '');
  }
  if (s == 'nvidia' || s == 'n卡') return 'nv';
  if (s == 'a卡') return 'amd_gpu';
  if (s == '独显' || s == '独立显卡' || s == 'discrete' || s == 'dgpu') return 'dgpu';
  if (s == '核显' || s == '集显' || s == 'igpu') return 'igpu';
  if (s == '水冷' || s == '一体水冷') return 'aio';
  if (s == '二手' || s == '矿卡') {
    return bag == 'ban' ? 'used' : 'salvage';
  }
  if (const {'垃圾佬', '捡垃圾', '洋垃圾', '图拉丁', '淘金', '炸机', '炸我', '寨板', 'salvage'}
      .contains(s)) {
    return 'salvage';
  }
  if (const {
    '激进',
    '更激进',
    '激进一点',
    '极限',
    '极致',
    '拉满',
    'aggressive',
    'extreme',
    'max',
  }.contains(s)) {
    return 'aggressive';
  }
  if (const {'保守', '稳妥', '稳一点', '求稳', '稳健', 'conservative', 'safe'}
      .contains(s)) {
    return 'conservative';
  }
  if (const {'显卡优先', '堆显卡', 'gpu优先', 'gpu_focus'}.contains(s)) {
    return 'gpu_focus';
  }
  if (const {'cpu优先', '堆cpu', '处理器优先', 'cpu_focus'}.contains(s)) {
    return 'cpu_focus';
  }
  if (s == '白色' || s == '全白') return 'white';
  if (s == '海景房') return 'panorama';
  if (s == '静音' || s == '安静') return 'quiet';
  return s;
}
