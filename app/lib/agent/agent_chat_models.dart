import '../models/build_plan.dart';
import '../utils/json_safe.dart';
import 'agent_models.dart';
import 'plan_ranker.dart';
import 'price_engine.dart';

export 'agent_models.dart' show ReasoningStep;
export 'price_engine.dart' show AgentPartPriceMeta, PriceTrack, PriceTrackX, parsePriceTrack;

/// 单条 AI 回复里保存的推荐方案快照（六维雷达图在展示时按本地硬件库实时重算，保持同步载荷轻巧）
class AgentPlanSnapshot {
  const AgentPlanSnapshot({
    required this.label,
    required this.plan,
    required this.midTotalYuan,
    required this.highTotalYuan,
    required this.grade,
    required this.focusHeadline,
    this.warnings = const [],
    this.partMeta = const {},
  });

  final String label;
  final BuildPlan plan;
  final int midTotalYuan;
  final int highTotalYuan;
  final FeasibilityGrade grade;
  final String focusHeadline;
  final List<String> warnings;
  /// 按槽位键（cpu/gpu/motherboard/ram/storage/psu/case）索引的成色与行情元数据
  final Map<String, AgentPartPriceMeta> partMeta;

  AgentPlanSnapshot copyWith({
    BuildPlan? plan,
    int? midTotalYuan,
    int? highTotalYuan,
    FeasibilityGrade? grade,
    String? focusHeadline,
    List<String>? warnings,
    Map<String, AgentPartPriceMeta>? partMeta,
  }) =>
      AgentPlanSnapshot(
        label: label,
        plan: plan ?? this.plan,
        midTotalYuan: midTotalYuan ?? this.midTotalYuan,
        highTotalYuan: highTotalYuan ?? this.highTotalYuan,
        grade: grade ?? this.grade,
        focusHeadline: focusHeadline ?? this.focusHeadline,
        warnings: warnings ?? this.warnings,
        partMeta: partMeta ?? this.partMeta,
      );

  factory AgentPlanSnapshot.fromRanked(RankedPlan ranked) => AgentPlanSnapshot(
        label: ranked.label,
        plan: BuildPlan(
          id: ranked.plan.id,
          name: ranked.plan.name,
          components: Map.of(ranked.plan.components),
          storages: List.of(ranked.plan.storages),
          customPower: ranked.plan.customPower,
        ),
        midTotalYuan: ranked.midTotalYuan.round(),
        highTotalYuan: ranked.highTotalYuan.round(),
        grade: ranked.grade,
        focusHeadline: ranked.focus.headline,
        warnings: List<String>.from(ranked.warnings),
        partMeta: Map<String, AgentPartPriceMeta>.from(ranked.partMeta),
      );

  Map<String, dynamic> toJson() => {
        'label': label,
        'plan': plan.toJson(),
        'midTotalYuan': midTotalYuan,
        'highTotalYuan': highTotalYuan,
        'grade': grade.name,
        'focusHeadline': focusHeadline,
        if (warnings.isNotEmpty) 'warnings': warnings,
        if (partMeta.isNotEmpty)
          'partMeta': {
            for (final e in partMeta.entries) e.key: e.value.toJson(),
          },
      };

  factory AgentPlanSnapshot.fromJson(Map<String, dynamic> json) {
    final plan = BuildPlan.fromJson(asStringMap(json['plan']));
    final mid = asInt(json['midTotalYuan']);
    final high = asInt(json['highTotalYuan']);
    final gradeName = asString(json['grade']);
    final grade = FeasibilityGrade.values.firstWhere(
      (g) => g.name == gradeName,
      orElse: () => FeasibilityGrade.b,
    );
    final rawMeta = asStringMap(json['partMeta']);
    final meta = <String, AgentPartPriceMeta>{};
    for (final e in rawMeta.entries) {
      if (e.value is Map) {
        meta[e.key] =
            AgentPartPriceMeta.fromJson(Map<String, dynamic>.from(e.value as Map));
      }
    }
    return AgentPlanSnapshot(
      label: asString(json['label'], '综合推荐'),
      plan: plan,
      midTotalYuan: mid > 0 ? mid : plan.total.round(),
      highTotalYuan: high > 0 ? high : plan.total.round(),
      grade: grade,
      focusHeadline: asString(json['focusHeadline']),
      warnings: asList(json['warnings'])
          .map((e) => '$e'.trim())
          .where((e) => e.isNotEmpty)
          .toList(),
      partMeta: meta,
    );
  }
}

/// AI 装机对话里的单条消息（用户消息或 AI 回复）
class AgentChatMessage {
  const AgentChatMessage({
    required this.id,
    required this.role,
    required this.text,
    this.tradeNote = '',
    this.plans = const [],
    this.selectedPlanIdx = 0,
    this.steps = const [],
    this.reasoning = const [],
    this.imagePaths = const [],
    this.imageCount = 0,
    required this.createdAt,
  });

  final String id;
  final String role; // 'user' | 'assistant'
  final String text;
  final String tradeNote;
  final List<AgentPlanSnapshot> plans;
  final int selectedPlanIdx;
  final List<String> steps;
  /// 面向用户的选配思维链步骤（需求拆解、预算分配、核心选型、平台配套、供电与取舍）
  final List<ReasoningStep> reasoning;
  /// 本机持久化保存的聊天图片路径（仅存本机，不上传云端数据库）
  final List<String> imagePaths;
  /// 图片张数元数据（随云端同步，跨设备恢复历史时用于占位提示）
  final int imageCount;
  final int createdAt;

  bool get isUser => role == 'user';
  bool get hasPlans => plans.isNotEmpty;
  int get effectiveImageCount =>
      imagePaths.isNotEmpty ? imagePaths.length : imageCount;
  bool get hasImages => effectiveImageCount > 0;

  AgentPlanSnapshot? get activePlan => plans.isEmpty
      ? null
      : plans[selectedPlanIdx.clamp(0, plans.length - 1)];

  AgentChatMessage copyWith({
    int? selectedPlanIdx,
    List<AgentPlanSnapshot>? plans,
    List<ReasoningStep>? reasoning,
    List<String>? imagePaths,
    int? imageCount,
  }) =>
      AgentChatMessage(
        id: id,
        role: role,
        text: text,
        tradeNote: tradeNote,
        plans: plans ?? this.plans,
        selectedPlanIdx: selectedPlanIdx ?? this.selectedPlanIdx,
        steps: steps,
        reasoning: reasoning ?? this.reasoning,
        imagePaths: imagePaths ?? this.imagePaths,
        imageCount: imageCount ?? this.imageCount,
        createdAt: createdAt,
      );

  Map<String, dynamic> toJson({bool includeLocalImages = true}) => {
        'id': id,
        'role': role,
        'text': text,
        if (tradeNote.isNotEmpty) 'tradeNote': tradeNote,
        if (plans.isNotEmpty) ...{
          'plans': [for (final p in plans) p.toJson()],
          'selectedPlanIdx': selectedPlanIdx,
        },
        if (steps.isNotEmpty) 'steps': steps,
        if (reasoning.isNotEmpty)
          'reasoning': [for (final r in reasoning) r.toJson()],
        if (includeLocalImages && imagePaths.isNotEmpty)
          'imagePaths': imagePaths,
        if (effectiveImageCount > 0) 'imageCount': effectiveImageCount,
        'createdAt': createdAt,
      };

  factory AgentChatMessage.fromJson(
    Map<String, dynamic> json, {
    bool allowLocalImages = true,
  }) {
    final role = asString(json['role']) == 'user' ? 'user' : 'assistant';
    final rawPlans = asList(json['plans'])
        .whereType<Map>()
        .map((e) => AgentPlanSnapshot.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final rawReasoning = asList(json['reasoning'])
        .whereType<Map>()
        .map((e) => ReasoningStep.fromJson(Map<String, dynamic>.from(e)))
        .where((r) => r.title.isNotEmpty && r.detail.isNotEmpty)
        .toList();
    final paths = allowLocalImages
        ? asList(json['imagePaths'])
            .map((e) => '$e'.trim())
            .where((e) => e.isNotEmpty)
            .take(3)
            .toList()
        : const <String>[];
    final count = asInt(json['imageCount']);
    return AgentChatMessage(
      id: asString(json['id'], 'm_${DateTime.now().microsecondsSinceEpoch}'),
      role: role,
      text: asString(json['text']),
      tradeNote: asString(json['tradeNote']),
      plans: rawPlans,
      selectedPlanIdx: asInt(json['selectedPlanIdx']),
      steps: asList(json['steps'])
          .map((e) => '$e'.trim())
          .where((e) => e.isNotEmpty)
          .toList(),
      reasoning: rawReasoning,
      imagePaths: paths,
      imageCount: count > 0 ? count : paths.length,
      createdAt: asInt(json['createdAt']),
    );
  }
}

/// 一条完整的 AI 装机历史对话（含多轮消息与可继续追问的结构化上下文）
class AgentChatThread {
  const AgentChatThread({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    required this.messages,
    required this.session,
  });

  final String id;
  final String title;
  final int createdAt;
  final int updatedAt;
  final List<AgentChatMessage> messages;
  final AgentSessionState session;

  /// 取对话中最近一次带方案的回复，用于在历史列表展示配置摘要
  AgentPlanSnapshot? get latestPlan {
    for (var i = messages.length - 1; i >= 0; i--) {
      final p = messages[i].activePlan;
      if (p != null) return p;
    }
    return null;
  }

  AgentChatThread copyWith({
    String? title,
    int? updatedAt,
    List<AgentChatMessage>? messages,
    AgentSessionState? session,
  }) =>
      AgentChatThread(
        id: id,
        title: title ?? this.title,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        messages: messages ?? this.messages,
        session: session ?? this.session,
      );

  Map<String, dynamic> toJson({bool includeLocalImages = true}) => {
        'id': id,
        'title': title,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'messages': [
          for (final m in messages)
            m.toJson(includeLocalImages: includeLocalImages),
        ],
        'session': session.toJson(),
      };

  factory AgentChatThread.fromJson(
    Map<String, dynamic> json, {
    bool allowLocalImages = true,
  }) {
    final id = asString(json['id']).trim();
    final safeId =
        id.isEmpty ? 'ag1_${DateTime.now().millisecondsSinceEpoch}' : id;
    final msgs = asList(json['messages'])
        .whereType<Map>()
        .map(
          (e) => AgentChatMessage.fromJson(
            Map<String, dynamic>.from(e),
            allowLocalImages: allowLocalImages,
          ),
        )
        .toList();
    final created = asInt(json['createdAt']);
    final updated = asInt(json['updatedAt']);
    final safeCreated =
        created > 0 ? created : DateTime.now().millisecondsSinceEpoch;
    return AgentChatThread(
      id: safeId,
      title: asString(json['title'], 'AI 装机对话'),
      createdAt: safeCreated,
      updatedAt: updated > 0 ? updated : safeCreated,
      messages: msgs,
      session: AgentSessionState.fromJson(
        asStringMap(json['session']),
        fallbackSessionId: safeId,
      ),
    );
  }
}
