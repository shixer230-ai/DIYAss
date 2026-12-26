import 'agent_models.dart';
import 'build_optimizer.dart';

/// 待确认预算提议的承接动作
enum PendingOfferAction {
  accept,
  cancel,
  queryDgpu,
}

/// 待确认提议匹配结果
class PendingOfferMatch {
  const PendingOfferMatch({
    required this.action,
    this.explicitBudget,
  });

  final PendingOfferAction action;
  final int? explicitBudget;
}

/// 从任意用户口语里提取的轻量本地草稿证据（不直接提交执行，用于防云端失忆/超时恢复）
class LocalEvidence {
  const LocalEvidence({
    this.budget,
    this.salvage = false,
    this.bootGoal = false,
    this.banUsed = false,
    this.requireDgpu = false,
    this.cpuModel,
  });

  final int? budget;
  final bool salvage;
  final bool bootGoal;
  final bool banUsed;
  final bool requireDgpu;
  final String? cpuModel;

  bool get isNotEmpty =>
      budget != null ||
      salvage ||
      bootGoal ||
      banUsed ||
      requireDgpu ||
      cpuModel != null;
}

/// 严格整句 0-Token 本地规则解析器 + 口语装机语法 + META/待确认承接/本地事实问答路由
/// 遵循白名单原则：一条消息里任一片段不能被完全确定解析，就返回 null 整句交由 LLM agent_parse，绝不半截吞掉条件
class LocalRuleParser {
  const LocalRuleParser._();

  /// 命中歧义/否定/咨询/条件句式时放弃纯规则配单，交由本地问答或 LLM 联合理解
  static final RegExp _ambiguousGuard = RegExp(
    r'[?？]|不要换|别换|也不是不行|如果|要是|够不够|够吗|怎么样|咋样|为什么|这套便宜|除了|别影响|差不多就行|差价不大|推荐|对比',
  );

  /// 全角数字/常见符号转半角，保留标点语义
  static String normalizeInput(String raw) {
    final buf = StringBuffer();
    for (final code in raw.trim().runes) {
      if (code >= 0xFF10 && code <= 0xFF19) {
        buf.writeCharCode(code - 0xFF10 + 0x30); // ０-９ → 0-9
      } else if (code >= 0xFF21 && code <= 0xFF3A) {
        buf.writeCharCode(code - 0xFF21 + 0x41); // Ａ-Ｚ → A-Z
      } else if (code >= 0xFF41 && code <= 0xFF5A) {
        buf.writeCharCode(code - 0xFF41 + 0x61); // ａ-ｚ → a-z
      } else if (code == 0x3000) {
        buf.write(' ');
      } else {
        buf.writeCharCode(code);
      }
    }
    return buf.toString();
  }

  /// 常见中文小额预算词转阿拉伯数字（如「两百块」→「200块」）
  static String _normalizeChineseMoney(String s) {
    const map = {
      '五十': '50',
      '一百': '100',
      '两百': '200',
      '二百': '200',
      '三百': '300',
      '四百': '400',
      '五百': '500',
      '六百': '600',
      '七百': '700',
      '八百': '800',
      '九百': '900',
      '一千': '1000',
      '两千': '2000',
      '三千': '3000',
      '四千': '4000',
      '五千': '5000',
      '六千': '6000',
      '七千': '7000',
      '八千': '8000',
      '九千': '9000',
      '一万': '10000',
    };
    var out = s;
    for (final e in map.entries) {
      out = out.replaceAll(e.key, e.value);
    }
    return out;
  }

  /// 轻量提取高置信本地草稿证据（严禁把 200W / 2K / 32G 误判为预算）
  static LocalEvidence extractEvidence(String rawText) {
    final norm = _normalizeChineseMoney(normalizeInput(rawText));
    final compact = norm.replaceAll(RegExp(r'\s+'), '');

    int? budget;
    // 1) 明确带货币单位或预算词的金额（排除紧跟 W/G/GB/TB/K/P/Hz 的规格数字）
    final mBudget = RegExp(
      r'(?:预算(?:改成|改为|调整到|设为|控制在|其实是|是|为|约|大概)?|装|配|整|来|捡|攒|搞)(?:一)?(?:台|套)?([1-9]\d{1,5})(?:块钱|块|元)?(?![wWgGkKpPtTmM])',
      caseSensitive: false,
    ).firstMatch(compact);
    if (mBudget != null) {
      budget = int.tryParse(mBudget.group(1)!);
    } else {
      final mMoney = RegExp(
        r'(?<![0-9])([1-9]\d{1,5})(?:块钱|块|元)(?![wWgGkKpPtTmM])',
        caseSensitive: false,
      ).firstMatch(compact);
      if (mMoney != null) {
        budget = int.tryParse(mMoney.group(1)!);
      }
    }

    final salvage = RegExp(r'洋垃圾|垃圾佬|捡垃圾|图拉丁|炸机|炸我|二手淘金').hasMatch(compact);
    final banUsed = RegExp(r'(?:不要|别用|拒绝|不用)二手|纯全新|只要全新|要全新').hasMatch(compact);
    final bootGoal = RegExp(r'亮机|能开机|点亮').hasMatch(compact);
    final requireDgpu = RegExp(r'(?:必须|一定|只要|要)(?:带|有|配)?独显|(?:不要|别用|不用)核显').hasMatch(compact);
    final cpuModel = RegExp(r'(?:捡套|来套|整套|配套|用|要)E5|至强E5', caseSensitive: false)
            .hasMatch(compact)
        ? 'E5'
        : null;

    return LocalEvidence(
      budget: (budget != null && budget > 0 && budget <= 500000) ? budget : null,
      salvage: salvage,
      bootGoal: bootGoal,
      banUsed: banUsed,
      requireDgpu: requireDgpu,
      cpuModel: cpuModel,
    );
  }

  /// 从复合句中识别相对降价幅度（如「把预算减少500，尽量保显卡」），供云端把 db 改写为绝对 b 时兜底识别
  static int? extractRelativeBudgetCut(String rawText) {
    final norm = _normalizeChineseMoney(normalizeInput(rawText));
    final compact = norm.replaceAll(RegExp(r'\s+'), '');
    final m = RegExp(
      r'(?:预算(?:再)?(?:降低|降|减少|减|便宜|少花|少|砍|压)|(?:降低|降|减少|减|便宜|少花|少|砍|压))([1-9]\d{0,4})(?:块钱|块|元)?(?![wWgGkKpPtTmM])',
      caseSensitive: false,
    ).firstMatch(compact);
    if (m == null) return null;
    final d = int.tryParse(m.group(1)!);
    return (d != null && d > 0 && d <= 200000) ? d : null;
  }

  /// 优先级 2：待确认预算提议（pendingOffer）与独显门槛追问的 0-Token 承接
  static PendingOfferMatch? tryMatchPendingOffer(
    String rawText,
    AgentSessionState session,
  ) {
    final norm = _normalizeChineseMoney(normalizeInput(rawText));
    final s = norm.replaceAll(RegExp(r'[\s,，、.。!！?？~～]+'), '');
    if (s.isEmpty) return null;

    // 任意状态下只要已有预算或方案，询问「那独显呢 / 带独显呢」即查独显门槛而不改动确认预算
    if ((session.request.budget != null || session.pendingOffer != null) &&
        RegExp(r'^(?:那)?(?:带|加|配|换)?独显呢$|^加独显(?:要|得)?多少钱$').hasMatch(s)) {
      return const PendingOfferMatch(action: PendingOfferAction.queryDgpu);
    }

    final offer = session.pendingOffer;
    if (offer == null) return null;

    if (RegExp(
      r'^(?:行|好|好的|可以|就这套|行就这套|好就这套|就它了|那就这套|那就按这套|接受|可以就这套|按这个来|按这套来)$',
    ).hasMatch(s)) {
      return PendingOfferMatch(
        action: PendingOfferAction.accept,
        explicitBudget: offer.proposedBudget,
      );
    }

    final exactAccept = RegExp(
      r'^(?:那就|行那就|好那就|按)(\d{2,6})(?:元|块)?(?:吧|来|配)?$',
    ).firstMatch(s);
    if (exactAccept != null) {
      final v = int.tryParse(exactAccept.group(1)!);
      if (v != null && v >= offer.proposedBudget) {
        return PendingOfferMatch(
          action: PendingOfferAction.accept,
          explicitBudget: v,
        );
      }
    }

    if (RegExp(r'^(?:算了|不加|不加了|算了不加|不要了|太贵了算了|取消)$').hasMatch(s)) {
      return const PendingOfferMatch(action: PendingOfferAction.cancel);
    }

    return null;
  }

  /// 优先级 4：纯 META 追问/纠错识别（0-Token 记忆恢复，绝不失忆）
  static MetaKind? tryMatchMeta(String rawText) {
    final s = normalizeInput(rawText).trim();
    if (s.isEmpty || s.length > 28) return null;

    if (RegExp(r'^(?:[?？]+|啊[?？]?|啥意思[?？]?|什么意思[?？]?|没看懂[?？]?|看不懂[?？]?|啥[?？]?)$')
        .hasMatch(s)) {
      return MetaKind.confused;
    }

    if (RegExp(
      r'^(?:我)?(?:刚才|刚刚|前面|之前|已经)?(?:都)?(?:说过|说了|发过|告诉过你|跟你说了)(?:呀|啊|吧|了|嘛)*[。！!？?]*$',
    ).hasMatch(s)) {
      return MetaKind.alreadySaid;
    }

    if (RegExp(r'^(?:你怎么又忘了|你忘了|忘了吗|记不住吗|失忆了吗)[。！!？?]*$').hasMatch(s)) {
      return MetaKind.forgotContext;
    }

    if (RegExp(r'^(?:怎么|咋|为啥|为什么)(?:这么|那么|有点|太)贵(?:呀|啊|了)?[。！!？?]*$')
        .hasMatch(s)) {
      return MetaKind.priceConcern;
    }

    return null;
  }

  /// 优先级 5：针对当前已展示配置的确定性本地事实问答（0-Token，不编造型号/价格/规格）
  static String? tryAnswerLocalPlanFact(
    String rawText,
    AgentSessionState session,
    CatalogIndex index,
  ) {
    final plan = session.currentPlan;
    if (plan == null) return null;
    final s = normalizeInput(rawText)
        .replaceAll(RegExp(r'[\s,，.。!！?？~～]+'), '')
        .toLowerCase();
    if (s.isEmpty || s.length > 26) return null;

    // 仅回答针对「当前/这套/这个」的确定性事实，不截胡「换 CPU」「加内存」等改动
    if (RegExp(r'换|改|加|降|升|删|锁|不要|别用').hasMatch(s)) return null;

    if (RegExp(r'^(?:这(?:个|颗|套)?|当前)?(?:cpu|处理器)(?:怎么样|咋样|行不行|好不好|啥水平|几核)$')
        .hasMatch(s)) {
      final comp = plan['cpu'];
      if (comp == null) return null;
      final spec = index.library
          .where((e) => e.category == 'CPU' && e.model == comp.model)
          .firstOrNull;
      final part = spec == null ? null : index.byId[spec.id];
      final details = <String>[
        if (part?.socket != null) '${part!.socket} 平台',
        if (part?.tdpWatts != null) '标称 ${part!.tdpWatts}W',
        if (part?.hasIgpu == true) '带核显可直接亮机',
        if (part?.isSalvage == true) '二手淘金件，性价比高但无官方质保',
      ];
      final detailText = details.isEmpty ? '' : '（${details.join('，')}）';
      return '当前配的是 ${comp.model}（参考价 ¥${comp.price.round()}）$detailText，在当前预算里属于稳妥选择，想升级或换品牌随时说';
    }

    if (RegExp(r'^(?:这(?:个|张|块|套)?|当前)?(?:显卡|gpu)(?:怎么样|咋样|行不行|好不好|啥水平)$')
        .hasMatch(s)) {
      final comp = plan['gpu'];
      if (comp == null) {
        return '当前这套走的是核显直出（无独立显卡），适合日常办公和基础亮机，如果预算加到能塞进独显可以随时说「那独显呢」';
      }
      final spec = index.library
          .where((e) => e.category == '显卡' && e.model == comp.model)
          .firstOrNull;
      final part = spec == null ? null : index.byId[spec.id];
      final vram = part?.vramGb != null ? '${part!.vramGb}GB 显存，' : '';
      return '当前配的是 ${comp.model}（$vram参考价 ¥${comp.price.round()}），是这套配置里的核心图形出力件，想换 N 卡/A 卡或再强化显卡直接告诉我';
    }

    if (RegExp(r'^(?:这(?:个|套)?|当前)?电源(?:够不够|够吗|稳不稳|多大|多少瓦|怎么样|咋样)$')
        .hasMatch(s)) {
      final psu = plan['psu'];
      if (psu == null) return null;
      final spec = index.library
          .where((e) => e.category == '电源' && e.model == psu.model)
          .firstOrNull;
      final watts = spec == null ? null : index.byId[spec.id]?.psuWatts;
      final wText = watts != null ? '额定 ${watts}W，' : '';
      return '当前电源是 ${psu.model}（$wText参考价 ¥${psu.price.round()}），已按整机 CPU 与显卡满载功耗做过余量校验，正常使用够用';
    }

    if (RegExp(r'^(?:这(?:个|套)?|当前)?内存(?:多大|够不够|够吗|怎么样|咋样)$').hasMatch(s)) {
      final ram = plan['ram'];
      if (ram == null) return null;
      return '当前内存是 ${ram.model}（参考价 ¥${ram.price.round()}），如果常用剪辑、多开或大型游戏想升级容量可以直接说「内存升级到 32G」';
    }

    return null;
  }

  /// 优先级 6：常见寒暄、自我介绍、感谢与缺预算开场白走 0-Token 即时自然回复
  static ({String reply, bool enterCollecting})? trySmallTalkReply(
    String rawText,
    AgentSessionState session,
  ) {
    final stripped = normalizeInput(rawText)
        .replaceAll(RegExp(r'[\s!！?？~～,，、.。]+'), '')
        .toLowerCase();
    if (stripped.isEmpty || stripped.length > 24) return null;

    final hasPlan = session.currentPlan != null && session.request.budget != null;

    if (RegExp(
      r'^(?:你好|您好|你好呀|你好啊|哈喽|哈罗|嗨|嘿|在吗|在不在|有人吗|早上好|上午好|中午好|下午好|晚上好|早安|hello|hi|hey|yo|测试|test)$',
    ).hasMatch(stripped)) {
      final reply = hasPlan
          ? "你好呀 (●'◡'●) 当前这套配置预算 ¥${session.request.budget}，想调预算、换显卡、聊配件细节或新配一台都可以直接说"
          : "你好呀 (●'◡'●) 想装台什么样的电脑？几百块捡垃圾、几千块打游戏还是上万的主力机，都可以直接聊";
      return (reply: reply, enterCollecting: false);
    }

    if (RegExp(
      r'^(?:你是谁|你叫什么|你能干什么|你能做什么|你会什么|你可以干嘛|干嘛的|怎么用|怎么使用|使用说明|帮助|帮帮我|help)$',
    ).hasMatch(stripped)) {
      return (
        reply: '我可以按预算和用途帮你搭整机、做兼容与六维验证，也能随时陪你聊硬件选购、对比配置或按要求继续微调',
        enterCollecting: false,
      );
    }

    if (RegExp(
      r'^(?:谢谢|谢谢你|非常感谢|感谢|多谢|辛苦了|太好了|很好|不错|挺好的|可以|真棒|厉害|牛|nb|666|收到|好的|ok|okay|嗯|嗯嗯)$',
    ).hasMatch(stripped)) {
      final reply = hasPlan
          ? '不客气 ٩(◕‿◕｡)۶ 满意的话直接点「采纳方案」存进清单，还要继续调预算或换配件随时说'
          : '不客气 ٩(◕‿◕｡)۶ 随时告诉我预算和想玩的游戏或用途，或者直接问我硬件问题';
      return (reply: reply, enterCollecting: false);
    }

    if (RegExp(r'^(?:再见|拜拜|回见|先这样|晚安|bye|byebye)$').hasMatch(stripped)) {
      return (reply: "好嘞，下次想装机或聊硬件随时找我 (●'◡'●)", enterCollecting: false);
    }

    if (RegExp(
      r'^(?:我想配(?:一台|台|个)?电脑|想配(?:一台|台|个)?电脑|帮我配(?:一台|台|个)?电脑|帮我装(?:一台|台|个)?(?:电脑|机)|装(?:一台|台)电脑|配(?:一台|台)电脑|配电脑|装电脑|装机|配机|推荐(?:一套|个)?配置|给我配一套|来一套配置)$',
    ).hasMatch(stripped)) {
      return (
        reply: '没问题，你大致预算是多少？直接说个数字就行，比如 200 块捡垃圾、4500 打网游或 6000 玩 3A',
        enterCollecting: true,
      );
    }

    return null;
  }

  /// 尝试完整解析用户装机/微调指令；成功返回 AgentPatch（消耗 0 Token），否则返回 null
  static AgentPatch? tryParseFully(String rawText, AgentSessionState session) {
    final norm = _normalizeChineseMoney(normalizeInput(rawText));
    final text = norm.trim();
    if (text.isEmpty || text.length > 90) return null;
    if (_ambiguousGuard.hasMatch(text)) return null;

    // 单独一句「换回上一套」
    if (RegExp(r'^(?:换回上一套|回到上一套|恢复上一套|撤销)$').hasMatch(text)) {
      return const AgentPatch(revertPrevious: true);
    }

    final clauses = text
        .split(RegExp(r'[,，、;；\n]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (clauses.isEmpty) return null;

    int? budget;
    int? budgetDelta;
    int? tolerance;
    String? goal;
    MetaKind? metaPrefix;
    final setFields = <String, dynamic>{};
    final addMust = <String>[];
    final addPref = <String>[];
    final addBan = <String>[];
    final addLock = <String>[];
    final trackOverrides = <String, List<String>>{};
    final useScores = <String, double>{};

    for (var idx = 0; idx < clauses.length; idx++) {
      final clause = clauses[idx];
      // 支持复合指令如「怎么这么贵，给我降 500」
      if (idx == 0 && clauses.length > 1) {
        final m = tryMatchMeta(clause);
        if (m == MetaKind.priceConcern || m == MetaKind.alreadySaid) {
          metaPrefix = m;
          continue;
        }
      }

      final ok = _parseSingleClause(
        clause,
        hasBudget: session.request.budget != null || budget != null,
        isCollecting: session.phase == DialoguePhase.collecting,
        onBudget: (v) {
          if (budget != null || budgetDelta != null) return false;
          budget = v;
          return true;
        },
        onBudgetDelta: (d) {
          if (budget != null || budgetDelta != null) return false;
          budgetDelta = d;
          return true;
        },
        onTolerance: (t) => tolerance = t,
        onGoal: (g) => goal = g,
        setFields: setFields,
        addMust: addMust,
        addPref: addPref,
        addBan: addBan,
        addLock: addLock,
        trackOverrides: trackOverrides,
        useScores: useScores,
      );
      if (!ok) return null; // 任一片段无法严格解析，整句交 LLM
    }

    Map<String, double>? weights;
    if (useScores.isNotEmpty) {
      final sum = useScores.values.fold(0.0, (a, b) => a + b);
      if (sum > 0) {
        weights = {for (final e in useScores.entries) e.key: e.value / sum};
      }
      // 显式指定游戏/创作等用途时覆盖默认亮机 goal
      if (goal == 'boot') goal = 'general';
    } else if (goal == null &&
        addPref.contains('salvage') &&
        budget != null &&
        budget! < 450) {
      goal = 'boot';
    }

    final addSets = <String, List<String>>{
      if (addMust.isNotEmpty) 'must': addMust,
      if (addPref.isNotEmpty) 'pref': addPref,
      if (addBan.isNotEmpty) 'ban': addBan,
      if (addLock.isNotEmpty) 'lock': addLock,
    };

    if (budget == null &&
        budgetDelta == null &&
        tolerance == null &&
        weights == null &&
        goal == null &&
        setFields.isEmpty &&
        addSets.isEmpty &&
        trackOverrides.isEmpty) {
      return null;
    }

    return AgentPatch(
      budget: budget,
      budgetDelta: budgetDelta,
      tolerance: tolerance,
      weights: weights,
      goal: goal,
      setFields: setFields,
      addSets: addSets,
      trackOverrides: trackOverrides,
      metaPrefix: metaPrefix,
    );
  }

  static bool _parseSingleClause(
    String raw, {
    required bool hasBudget,
    required bool isCollecting,
    required bool Function(int) onBudget,
    required bool Function(int) onBudgetDelta,
    required void Function(int) onTolerance,
    required void Function(String) onGoal,
    required Map<String, dynamic> setFields,
    required List<String> addMust,
    required List<String> addPref,
    required List<String> addBan,
    required List<String> addLock,
    required Map<String, List<String>> trackOverrides,
    required Map<String, double> useScores,
  }) {
    final s = raw.replaceAll(RegExp(r'\s+'), '');

    // ===== 0. 口语化整句装机（如「装台200的洋垃圾」「300块捡套E5」「给我整台400能亮机的」）=====
    final actionFirst = RegExp(
      r'^(?:帮我|给我)?(?:装|配|整|来|捡|攒|搞)(?:一)?(?:台|套|个)?([1-9]\d{1,5})(?:块钱|块|元)?(?:左右|以内)?的?(洋垃圾|垃圾佬(?:神机|配置)?|图拉丁(?:神机)?|能亮机的?|亮机(?:用|主机)?|E5(?:洋垃圾|主机)?|整机|电脑|主机)$',
      caseSensitive: false,
    ).firstMatch(s);
    if (actionFirst != null) {
      final v = int.tryParse(actionFirst.group(1)!);
      final kw = actionFirst.group(2)!;
      if (v != null && v > 0 && v <= 300000) {
        _applyColloquialKeyword(kw, onGoal, setFields, addPref);
        return onBudget(v);
      }
    }

    final budgetFirst = RegExp(
      r'^([1-9]\d{1,5})(?:块钱|块|元)(?:左右|以内)?(?:帮我|给我)?(?:装|配|整|来|捡|攒|搞)(?:一)?(?:台|套|个)?(洋垃圾|垃圾佬(?:神机|配置)?|图拉丁(?:神机)?|能亮机的?|亮机(?:用|主机)?|E5(?:洋垃圾|主机)?|整机|电脑|主机)$',
      caseSensitive: false,
    ).firstMatch(s);
    if (budgetFirst != null) {
      final v = int.tryParse(budgetFirst.group(1)!);
      final kw = budgetFirst.group(2)!;
      if (v != null && v > 0 && v <= 300000) {
        _applyColloquialKeyword(kw, onGoal, setFields, addPref);
        return onBudget(v);
      }
    }

    // ===== 1. 预算绝对值（取消 300 硬下限，支持 50/100/200 等任意正数预算）=====
    final absMatch = RegExp(
      r'^(?:(?:预算)?(?:换成|改成|改为|调整到|设为|控制在|为|约|大概)|预算)?([1-9]\d{1,5})(?:块钱|块|元)?(?:左右|以内|预算|整机|电脑|主机)?$',
    ).firstMatch(s);
    if (absMatch != null) {
      final v = int.tryParse(absMatch.group(1)!);
      // 纯数字不带任何修饰时，仅允许 >=50（或处于收集预算阶段）避免误匹配小编号
      final bareNum = RegExp(r'^\d+$').hasMatch(s);
      if (v != null && v <= 300000 && (!bareNum || isCollecting || v >= 50)) {
        return onBudget(v);
      }
    }

    final wanMatch = RegExp(
      r'^(?:(?:预算)?(?:换成|改成|改为)|预算)?(\d+(?:\.\d+)?)[万wW](?:块钱|块|元)?(?:左右|以内|预算)?$',
    ).firstMatch(s);
    if (wanMatch != null) {
      final n = double.tryParse(wanMatch.group(1)!);
      if (n != null && n >= 0.1 && n <= 30) {
        return onBudget((n * 10000).round());
      }
    }

    // ===== 2. 预算增减（追问高频 0-token）=====
    final decMatch = RegExp(
      r'^(?:给我|帮我|再|把)?(?:预算(?:再)?(?:降低|降|减少|减|便宜|少花|少|砍|压)|(?:降低|降|减少|减|便宜|少花|少|砍|压))([1-9]\d{0,4})(?:块钱|块|元)?(?:的)?(?:预算)?$',
    ).firstMatch(s);
    if (decMatch != null && hasBudget) {
      final d = int.tryParse(decMatch.group(1)!);
      if (d != null && d > 0) return onBudgetDelta(-d);
    }

    final incMatch = RegExp(
      r'^(?:给我|帮我|再|把)?(?:预算(?:再)?(?:增加|加|提高|涨|多加|多花)|(?:增加|多加|多花|加|提高))([1-9]\d{0,4})(?:块钱|块|元)?(?:的)?(?:预算)?$',
    ).firstMatch(s);
    if (incMatch != null && hasBudget) {
      final d = int.tryParse(incMatch.group(1)!);
      if (d != null && d > 0) return onBudgetDelta(d);
    }

    final tolMatch = RegExp(r'^最多(?:加|超|浮动)(\d{2,4})(?:块钱|块|元)?$').firstMatch(s);
    if (tolMatch != null) {
      final t = int.tryParse(tolMatch.group(1)!);
      if (t != null && t >= 0 && t <= 20000) {
        onTolerance(t);
        return true;
      }
    }

    // ===== 3. 显卡/CPU 品牌与独显/核显硬约束 =====
    if (RegExp(r'^(?:换成?|必须用?|只要|用)(?:N卡|NVIDIA|英伟达)$', caseSensitive: false)
        .hasMatch(s)) {
      setFields['gpu'] = 'nv';
      return true;
    }
    if (RegExp(r'^(?:换成?|必须用?|只要|用)(?:A卡|AMD显卡)$', caseSensitive: false)
        .hasMatch(s)) {
      setFields['gpu'] = 'amd';
      return true;
    }
    if (RegExp(r'^(?:最好|优先)(?:N卡|NVIDIA)$', caseSensitive: false).hasMatch(s)) {
      addPref.add('nv');
      return true;
    }
    if (RegExp(r'^(?:最好|优先)(?:A卡|AMD显卡)$', caseSensitive: false).hasMatch(s)) {
      addPref.add('amd_gpu');
      return true;
    }
    if (RegExp(r'^(?:也)?(?:不要|别用|拒绝|不用)(?:A卡|AMD显卡)$', caseSensitive: false)
        .hasMatch(s)) {
      addBan.add('amd_gpu');
      return true;
    }
    if (RegExp(r'^(?:也)?(?:不要|别用|拒绝|不用)(?:N卡|NVIDIA)$', caseSensitive: false)
        .hasMatch(s)) {
      addBan.add('nv');
      return true;
    }
    if (RegExp(r'^(?:必须|一定|只要|要)(?:带|有|配)?独显$|^(?:也)?(?:不要|别用|拒绝|不用)核显$')
        .hasMatch(s)) {
      addMust.add('dgpu');
      addBan.add('igpu');
      return true;
    }
    if (RegExp(r'^(?:换(?:成)?核显|纯核显|(?:也)?(?:不要|别用|拒绝|不用)独显)$').hasMatch(s)) {
      setFields['gpu'] = 'igpu';
      useScores['off'] = (useScores['off'] ?? 0) + 1.0;
      return true;
    }
    if (RegExp(r'^(?:换成?|必须用?)(?:Intel|英特尔)(?:CPU|处理器)?$', caseSensitive: false)
        .hasMatch(s)) {
      setFields['cpu'] = 'intel';
      return true;
    }
    if (RegExp(r'^(?:换成?|必须用?)(?:AMD|锐龙)(?:CPU|处理器)?$', caseSensitive: false)
        .hasMatch(s)) {
      setFields['cpu'] = 'amd';
      return true;
    }

    // ===== 4. 内存 / 显存 / 硬盘容量 =====
    final ramExact = RegExp(
      r'^(?:(?:内存(?:换成?|改为?|要|升级到|加到)?|升级到)(\d{1,3})G(?:B)?(?:内存)?|(\d{1,3})G(?:B)?内存)$',
      caseSensitive: false,
    ).firstMatch(s);
    if (ramExact != null) {
      final gb = int.tryParse(ramExact.group(1) ?? ramExact.group(2) ?? '');
      if (gb != null && gb >= 8 && gb <= 256) {
        if (s.contains('升级') || s.contains('加到') || s.endsWith('内存')) {
          setFields['ram'] = gb;
        } else {
          setFields['ramExact'] = gb;
        }
        return true;
      }
    }
    final ramMin = RegExp(
      r'^(?:至少|内存至少|内存>=?)(\d{1,3})G(?:B)?(?:内存)?$',
      caseSensitive: false,
    ).firstMatch(s);
    if (ramMin != null) {
      final gb = int.tryParse(ramMin.group(1)!);
      if (gb != null && gb >= 8 && gb <= 256) {
        setFields['ram'] = gb;
        return true;
      }
    }
    final vramMin = RegExp(
      r'^(?:(?:至少)?(\d{1,2})G(?:B)?显存|显存(?:至少|>=?)(\d{1,2})G(?:B)?)$',
      caseSensitive: false,
    ).firstMatch(s);
    if (vramMin != null) {
      final gb = int.tryParse(vramMin.group(1) ?? vramMin.group(2) ?? '');
      if (gb != null && gb >= 6 && gb <= 48) {
        setFields['vram'] = gb;
        return true;
      }
    }
    final ssdExact = RegExp(
      r'^(?:(?:硬盘|固态|SSD)(?:换成?|改为?|加到|升级到)?(\d{1,2})T(?:B)?|(\d{1,2})T(?:B)?(?:硬盘|固态|SSD))$',
      caseSensitive: false,
    ).firstMatch(s);
    if (ssdExact != null) {
      final tb = int.tryParse(ssdExact.group(1) ?? ssdExact.group(2) ?? '');
      if (tb != null && tb >= 1 && tb <= 8) {
        setFields['ssd'] = tb * 1000;
        return true;
      }
    }

    // ===== 5. 锁定与禁止 =====
    if (RegExp(r'^(?:CPU|处理器)(?:不动|别动|保持不变|锁定)$', caseSensitive: false)
        .hasMatch(s)) {
      addLock.add('cpu');
      return true;
    }
    if (RegExp(r'^(?:显卡|GPU)(?:不动|别动|保持不变|锁定)$', caseSensitive: false)
        .hasMatch(s)) {
      addLock.add('gpu');
      return true;
    }
    if (RegExp(r'^主板(?:不动|别动|保持不变|锁定)$').hasMatch(s)) {
      addLock.add('motherboard');
      return true;
    }
    if (RegExp(r'^(?:也)?(?:不要|别用|拒绝|不用)(?:水冷|一体水冷)$').hasMatch(s)) {
      addBan.add('aio');
      return true;
    }
    if (RegExp(r'^(?:也)?(?:不要|别用|拒绝|不用)二手$|^(?:只要|要|必须|全|全部|纯)全新(?:不要二手)?$').hasMatch(s)) {
      addBan.add('used');
      return true;
    }
    // ===== 5a. 成色/渠道四轨口语直通（0-Token 识别二手显卡、CPU 散片等）=====
    if (RegExp(r'^(?:显卡|GPU)(?:可以|可|允许|接受|能)(?:收|买|用|走)?二手$', caseSensitive: false)
        .hasMatch(s)) {
      trackOverrides['gpu'] = const ['new', 'used'];
      return true;
    }
    if (RegExp(r'^(?:显卡|GPU)(?:只要|只收|走|买|用|收|换)二手$|^(?:收|买)(?:一张|张|块)?二手(?:显卡|GPU)$',
            caseSensitive: false)
        .hasMatch(s)) {
      trackOverrides['gpu'] = const ['used'];
      return true;
    }
    if (RegExp(r'^(?:CPU|处理器)?(?:只要|只买)散片(?:CPU)?$',
            caseSensitive: false)
        .hasMatch(s)) {
      trackOverrides['cpu'] = const ['tray'];
      return true;
    }
    if (RegExp(r'^(?:CPU|处理器)?(?:走|用|买|换|要)散片$|^(?:CPU|处理器)?(?:散片也行|散片也可以|可以散片|接受散片|能用散片)$',
            caseSensitive: false)
        .hasMatch(s)) {
      trackOverrides['cpu'] = const ['tray', 'new'];
      return true;
    }
    if (RegExp(r'^(?:CPU|处理器)(?:只要|要|必须)盒装$', caseSensitive: false).hasMatch(s)) {
      trackOverrides['cpu'] = const ['new'];
      return true;
    }
    if (RegExp(r'^(?:可以|接受|允许|能)(?:收|用)?二手$').hasMatch(s)) {
      trackOverrides['gpu'] = const ['new', 'used'];
      trackOverrides['cpu'] = const ['new', 'tray', 'used'];
      return true;
    }
    if (RegExp(r'^(?:全|全部|整套)?(?:收|走|买)二手$').hasMatch(s)) {
      trackOverrides['gpu'] = const ['used', 'salvage'];
      trackOverrides['cpu'] = const ['used', 'tray', 'salvage'];
      trackOverrides['motherboard'] = const ['used', 'salvage', 'new'];
      trackOverrides['ram'] = const ['used', 'salvage', 'new'];
      return true;
    }
    if (RegExp(r'^(?:静音|静音一点|安静|安静一点|低噪音|静音优先)$').hasMatch(s)) {
      addPref.add('quiet');
      return true;
    }
    if (RegExp(r'^(?:白色|白色优先|白色主题|白色海景房)$').hasMatch(s)) {
      addPref.add('white');
      if (s.contains('海景房')) addPref.add('panorama');
      return true;
    }
    if (RegExp(r'^(?:海景房|海景房机箱)$').hasMatch(s)) {
      addPref.add('panorama');
      return true;
    }

    // ===== 5b. 风格激进度与核心倾斜 =====
    if (RegExp(
      r'^(?:还?不够(?:激进|炸|猛|极限|极致|狠)|太(?:保守|稳|稳妥|温和|素)了?|偏保守|(?:再|更)?(?:激进|炸|猛|极限|极致|狠)(?:一点|点)?|(?:激进|极限|极致|炸机)模式|越炸越好|(?:性能|配置|全)?拉满|把(?:性能|配置)拉满|(?:预算|把预算|把钱)(?:用满|花光|花满|拉满)|往死里压|压榨到极致|极限压榨)$',
    ).hasMatch(s)) {
      addPref.add('aggressive');
      if (s.contains('炸')) addPref.add('salvage');
      return true;
    }
    if (RegExp(
      r'^(?:太(?:激进|极限|炸|猛)了?|(?:别|不要)太(?:激进|极限|炸)|(?:再|更)?(?:稳|稳妥|保守|稳健)(?:一点|点)?|求稳|留点余量|多留点余量)$',
    ).hasMatch(s)) {
      addPref.add('conservative');
      return true;
    }
    if (RegExp(
      r'^(?:显卡优先|优先显卡|重点堆显卡|堆显卡|多花钱在显卡|预算多给显卡|预算倾斜显卡|显卡再?强(?:一点|点)|加强显卡)$',
    ).hasMatch(s)) {
      addPref.add('gpu_focus');
      addPref.add('aggressive');
      return true;
    }
    if (RegExp(
      r'^(?:CPU优先|优先CPU|重点堆CPU|堆CPU|多花钱在CPU|预算多给CPU|预算倾斜CPU|CPU再?强(?:一点|点)|加强CPU)$',
      caseSensitive: false,
    ).hasMatch(s)) {
      addPref.add('cpu_focus');
      addPref.add('aggressive');
      return true;
    }

    // ===== 6. 快捷模板与紧贴预算+单一场景句式 =====
    final trailingBudget = RegExp(
      r'^(.+?)(?:预算)?([1-9]\d{1,5})(?:块钱|块|元)(?:左右|以内|预算)?$',
    ).firstMatch(s);
    if (trailingBudget != null) {
      final prefix = trailingBudget.group(1)!;
      final v = int.tryParse(trailingBudget.group(2)!);
      if (v != null &&
          v > 0 &&
          v <= 300000 &&
          _parseCleanScenarioClause(prefix, onGoal, setFields, addPref, useScores)) {
        return onBudget(v);
      }
    }
    final leadingBudget = RegExp(
      r'^(?:预算)?([1-9]\d{1,5})(?:块钱|块|元)(?:左右|以内|预算)?的?(.+)$',
    ).firstMatch(s);
    if (leadingBudget != null) {
      final v = int.tryParse(leadingBudget.group(1)!);
      final suffix = leadingBudget.group(2)!;
      if (v != null &&
          v > 0 &&
          v <= 300000 &&
          _parseCleanScenarioClause(suffix, onGoal, setFields, addPref, useScores)) {
        return onBudget(v);
      }
    }
    return _parseCleanScenarioClause(s, onGoal, setFields, addPref, useScores);
  }

  static void _applyColloquialKeyword(
    String kw,
    void Function(String) onGoal,
    Map<String, dynamic> setFields,
    List<String> addPref,
  ) {
    final u = kw.toUpperCase();
    if (u.contains('E5')) {
      setFields['cpuModel'] = 'E5';
      addPref.add('salvage');
      return;
    }
    if (kw.contains('洋垃圾') || kw.contains('垃圾佬') || kw.contains('图拉丁')) {
      addPref.add('salvage');
      return;
    }
    if (kw.contains('亮机')) {
      onGoal('boot');
    }
  }

  static bool _parseCleanScenarioClause(
    String s,
    void Function(String) onGoal,
    Map<String, dynamic> setFields,
    List<String> addPref,
    Map<String, double> useScores,
  ) {
    var rest = s;

    var hadRes = false;
    if (rest.toUpperCase().startsWith('4K')) {
      setFields['res'] = 2160;
      rest = rest.substring(2);
      hadRes = true;
    } else if (rest.toUpperCase().startsWith('2K')) {
      setFields['res'] = 1440;
      rest = rest.substring(2);
      hadRes = true;
    } else if (rest.toUpperCase().startsWith('1080P')) {
      setFields['res'] = 1080;
      rest = rest.substring(5);
      hadRes = true;
    }
    if (hadRes && rest.isEmpty) return true;

    // 1) 纯 3A 单机 / 玩游戏
    if (RegExp(r'^(?:想?玩?黑神话(?:和|与)?3A单机|想?玩?3A(?:单机|大作|游戏)?(?:主机)?|单机游戏(?:主机)?|大型3A|想?玩游戏)$',
            caseSensitive: false)
        .hasMatch(rest)) {
      useScores['aaa'] = (useScores['aaa'] ?? 0) + 1.0;
      return true;
    }

    // 2) 电竞网游高刷
    if (RegExp(
      r'^(?:高帧率打CS2和无畏契约|(?:想?打|想?玩)?(?:CS2|CSGO|无畏契约|瓦罗兰特|瓦|LOL|英雄联盟|永劫无间|PUBG|绝地求生|APEX)(?:(?:和|与|\+)?(?:CS2|CSGO|无畏契约|瓦罗兰特|瓦|LOL|英雄联盟|永劫无间|PUBG|绝地求生|APEX))?(?:网游|电竞|高刷)?|电竞网游(?:高帧率)?|(?:想?打|想?玩)网游|网游电竞|FPS电竞|高刷网游|电竞|高刷)$',
      caseSensitive: false,
    ).hasMatch(rest)) {
      useScores['es'] = (useScores['es'] ?? 0) + 1.0;
      return true;
    }

    // 3) 视频剪辑兼顾游戏
    if (RegExp(r'^(?:视频剪辑兼顾游戏|视频剪辑与游戏|剪辑加游戏)$').hasMatch(rest)) {
      useScores['vid'] = (useScores['vid'] ?? 0) + 0.7;
      useScores['aaa'] = (useScores['aaa'] ?? 0) + 0.3;
      return true;
    }

    // 4) 纯视频剪辑/创作
    if (RegExp(r'^(?:视频剪辑(?:与生产力)?|视频创作|剪辑渲染|达芬奇剪辑|剪辑)$').hasMatch(rest)) {
      useScores['vid'] = (useScores['vid'] ?? 0) + 1.0;
      return true;
    }

    // 5) 核显静音办公家用
    if (RegExp(r'^(?:静音)?(?:核显)?(?:办公家用|办公主机|家用办公|轻度办公|纯办公|办公)$')
        .hasMatch(rest)) {
      if (rest.contains('静音')) addPref.add('quiet');
      if (rest.contains('核显') || rest.contains('纯办公')) {
        setFields['gpu'] = 'igpu';
      }
      useScores['off'] = (useScores['off'] ?? 0) + 1.0;
      return true;
    }
    if (rest == '核显') {
      setFields['gpu'] = 'igpu';
      return true;
    }

    // 6) 游戏加本地 AI 绘图
    if (RegExp(r'^(?:游戏加本地AI绘图|游戏兼本地AI(?:绘图)?|3A加AI)$', caseSensitive: false)
        .hasMatch(rest)) {
      useScores['aaa'] = (useScores['aaa'] ?? 0) + 0.5;
      useScores['ai'] = (useScores['ai'] ?? 0) + 0.5;
      return true;
    }

    // 7) 纯本地 AI
    if (RegExp(r'^(?:本地AI(?:绘图|大模型)?|AI创作|AI炼丹|AI)$', caseSensitive: false)
        .hasMatch(rest)) {
      useScores['ai'] = (useScores['ai'] ?? 0) + 1.0;
      return true;
    }

    // 8) 综合生产力 / 全能主力
    if (RegExp(r'^(?:综合生产力|综合办公与游戏|全能主机|主流游戏|综合)$').hasMatch(rest)) {
      useScores['gen'] = (useScores['gen'] ?? 0) + 0.5;
      useScores['aaa'] = (useScores['aaa'] ?? 0) + 0.5;
      return true;
    }

    // 9) 基础亮机
    if (RegExp(r'^(?:能?亮机的?|亮机(?:用|主机|配置)?|能开机就行|能点亮就行)$').hasMatch(rest)) {
      onGoal('boot');
      return true;
    }

    // 10) 垃圾佬 / 图拉丁 / 捡垃圾 / 二手淘金 / 整活炸机
    if (RegExp(
      r'^(?:垃圾佬(?:图拉丁)?(?:神机|装机|主机|配置)?|图拉丁(?:垃圾佬)?(?:神机|装机|主机|配置)?|捡垃圾(?:装机|主机)?|洋垃圾(?:神机|装机|主机|配置)?|二手(?:淘金|捡垃圾|装机|神机|主机)|装机炸我|给我炸一台|炸机(?:装机|配置)?|整活装机|极限低价装机)$',
    ).hasMatch(rest)) {
      addPref.add('salvage');
      return true;
    }

    return false;
  }
}
