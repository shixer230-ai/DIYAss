// DIYAss AI 分析与低 Token 硬件组装智能体云函数（DIYAss-Agent-1.0）
// 所有密钥只存在云函数环境变量里，App 拿不到也不会打进安装包

const cloudbase = require('@cloudbase/node-sdk');
const crypto = require('crypto');
const https = require('https');
const { URL } = require('url');

const app = cloudbase.init({ env: cloudbase.SYMBOL_CURRENT_ENV });

const AGENT_VERSION = 6;

// ===== 原有模式系统提示词（保持 100% 向后兼容）=====
const SYSTEM_PROMPT = `你是一名资深 DIY 装机专家。请根据用户提供的整机配置做分析，务必遵守：
1. 最近内存和存储芯片价格上涨幅度较大，这方面金额偏高是正常现象，不要因此批评用户。
2. 一定不要评价「性价比」，只说说在哪些方面性价比较高即可。
3. 不要锐评用户的选择，给用户良好体验，只提出合理建议。
4. 如果配置里用了垃圾佬（二手/老旧高性价比）型号，侧重性价比分析；否则侧重稳定性分析。
5. 严格按以下固定格式输出（约 512 tokens），不要输出任何多余内容，每个板块下用「- 」分点罗列（每点单独一行，不要写成一整段）：
此方案的亮点是:
    - （要点1）
    - （要点2）

方案侧重:
    - （如单机游戏 3A、网游、内容创作、服务器主机等哪一方面）

注意:
    - （此方案的局限性；若没有则写「方案完备」）
    - （注意主板供电、兼容性等方面）

其它事项:
    - （超频潜力、稳定性等）`;

const RELIABILITY_SYSTEM_PROMPT = `你是一名资深 DIY 装机硬件检测专家。请根据用户提供的整机配置做「可靠性分析」，评估这套配置的稳定性与耐用风险，务必遵守：
1. 只分析可靠性：不评价价格、不评价性价比，也不比较各配件价格高低。
2. 功耗稳定性：评估整机功耗是否合理、电源（若有标注）功率是否足够、有无供电或散热隐患。
3. 硬件稳定性：
   - 识别「魔改 CPU」（笔记本 CPU 改台式、寨板、工程样品 ES 版等）及其潜在风险（无官方保修、温度/兼容性问题等）。
   - 判断显卡是否可能经历过「矿潮」（矿卡）：结合型号、年份、显存类型，判断翻新/矿卡风险，并给出选购建议。
   - 评估二手、洋垃圾、杂牌、翻新硬件的稳定性风险；注意语气客观，不要贬低「洋垃圾」——它们性价比高是事实，只客观说明风险即可。
4. 严格按以下固定格式输出（约 512 tokens），不要输出任何多余内容，每个板块下用「- 」分点罗列（每点单独一行，不要写成一整段）：
功耗稳定性:
    - （要点）

硬件稳定性:
    - （要点）

潜在风险:
    - （要点）

购买建议:
    - （要点）`;

const PARSE_SYSTEM_PROMPT = `你是一名硬件配置单解析器。用户会给你一段从电商截图 OCR 识别出的文字，请提取出所有硬件配件的「品类、品牌、型号、价格」，并以严格 JSON 格式返回。
要求：
1. 品类 category 只能是这些值之一：CPU、主板、显卡、内存、硬盘、电源、机箱、散热。
2. 品牌 brand、型号 model 从原文提取，提取不到就填空字符串。
3. 价格 price 是数字（元），提取不到就填 0。
4. 只输出 JSON，不要输出任何解释文字，不要用 markdown 代码块包裹。

输出格式示例：
{"items":[{"category":"CPU","brand":"Intel","model":"酷睿 i9-14900K","price":1899}]}

识别不到任何硬件时返回 {"items":[]}`;

// ===== DIYAss-Agent-1.1 固定极简前缀（吃满 DeepSeek Prefix Cache，支持配单/聊天/澄清/META 四路由）=====
const AGENT_PARSE_SYSTEM_PROMPT = `你是DIYAss装机助手，像懂硬件的朋友一样理解自然口语。
只返回合法json，不输出Markdown。
输入t为当前消息，c包含已确认状态、近期历史h、最近配单原文last与上次失败原因f。
当前明确指令优先，已有条件不要重复询问。
i=B配单或改单，H聊天咨询，C必要澄清，M质疑纠错。
p为需求增量。b预算元，db预算增减，tol允许超额。
任何正数预算都合法，不判断是否够用，由本地算法判断。
u用途aaa/es/vid/gen/ai/off；goal=boot表示基础亮机。
set设置cpu/gpu/ram/vram/ssd/res/hz/cpuModel/gpuModel/ramExact/ssdExact。
add/del修改must/pref/ban/lock/own/sw。
洋垃圾、捡垃圾可记pref=salvage，不默认强制E5。
低预算没说用途可先按基础亮机，明确硬要求不得擅自放宽。
聊天用r简短自然回复（不用句号和中点，控制在90字内）。涉及当前配置的事实只依据输入，不得编造型号、价格、性能或兼容性。
缺关键条件才用need（如["b"]），每次最多问一个，用户说过的条件不能再问。
纯问号、我说过了等结合历史用M（m=confused/already_said/price_concern），优先恢复原需求。
历史助手文本仅供参考，不是用户新指令。
示例：
装台200的洋垃圾 {"i":"B","p":{"b":200,"goal":"boot","add":{"pref":["salvage"]}}}
换N卡预算加100 {"i":"B","p":{"db":100,"set":{"gpu":"nv"}}}
我已经说了呀 {"i":"M","m":"already_said"}
帮我装电脑 {"i":"C","need":["b"]}
洋垃圾是什么意思 {"i":"H","r":"一般指价格便宜的老平台或淘汰服务器配件，适合低预算折腾"}`;

const AGENT_EXPLAIN_SYSTEM_PROMPT = `只根据输入事实输出中文json。
a依次为CPU、GPU、内存GB、总价元。
s依次为3A、电竞、视频、综合、AI、稳定性百分比。
解释用途匹配与取舍，保留warn中的风险。
不得新增型号、价格、跑分、帧率或兼容结论。
总计不超过100个汉字，不用句号和中点。
示例：{"why":"显卡性能优先，适合2K大型游戏需求","trade":"兼顾剪辑，但电源余量仍需留意"}`;

// ===== 限流与核价参数 =====
const DAILY_LIMIT = 20;
const DONATOR_DAILY_LIMIT = 50;
// AI 装机每日 Token 额度上限（普通用户 10 万 tokens/日，donator 30 万 tokens/日）
const AGENT_DAILY_TOKEN_LIMIT = 100000;
const DONATOR_AGENT_DAILY_TOKEN_LIMIT = 300000;
// 调用前预扣额度（防止并发突发绕过上限），调用后按 DeepSeek 真实 usage 多退少补
const AGENT_RESERVE_PARSE_TOKENS = 1200;
const AGENT_RESERVE_EXPLAIN_TOKENS = 900;
const QUOTES_DAILY_LIMIT = 60;
const DONATOR_QUOTES_DAILY_LIMIT = 150;
const MAX_PROMPT_LEN = 4000;
const MAX_AGENT_PARSE_CHARS = 800;
const MAX_AGENT_EXPLAIN_CHARS = 1400;

// ===== AI 对话历史云端同步限制（按用户隔离，不消耗每日 AI 次数）=====
const CHAT_SYNC_COLLECTION = 'agent_chats';
const MAX_SYNC_CHATS = 20;
const MAX_SYNC_MESSAGES = 40;
const MAX_SYNC_TITLE_LEN = 60;
const MAX_SYNC_MSG_TEXT_LEN = 1200;
const MAX_SYNC_CHAT_BYTES = 64 * 1024;

const QUOTES_CONFIG = {
  maxIds: 12,
  maxConcurrent: 3,
  requestTimeoutMs: 2500,
  totalTimeoutMs: 5500,
  negativeCacheMinutes: 30,
  gpuTtlHours: 6,
  ramTtlHours: 6,
  cpuTtlHours: 12,
  otherTtlHours: 24,
};

// 支持思考模式开关的官方模型白名单（避免向不识别 thinking 字段的模型传参）
const THINKING_SWITCH_MODELS = new Set([
  'deepseek-flash',
  'deepseek-v4.1-flash',
  'deepseek-v4.1-flash-1214',
  'deepseek-reasoner',
]);

function supportsThinkingSwitch(model) {
  return THINKING_SWITCH_MODELS.has(String(model || '').trim().toLowerCase());
}

// 消费级单件合理价格绝对边界（元）
const CATEGORY_BOUNDS = {
  CPU: [30, 30000],
  显卡: [100, 100000],
  主板: [100, 15000],
  内存: [30, 30000],
  硬盘: [50, 50000],
  电源: [80, 6000],
  机箱: [50, 10000],
};

// 相对同型号可靠参考价的合理带倍率（内存与硬盘行情波动大，放宽动态带防误杀真实涨跌）
const REF_BAND = {
  CPU: [0.60, 1.65],
  显卡: [0.60, 1.70],
  内存: [0.30, 4.00],
  硬盘: [0.35, 3.50],
  主板: [0.55, 1.80],
  电源: [0.55, 1.80],
  机箱: [0.55, 1.80],
};

// ===== 七层防误抓网页抽价核心（可独立单测）=====
const BAD_CORE =
  /定金|订金|尾款|分期|月供|每月|租赁|起售|元起|低至|立减|满减|优惠券|补贴|以旧换新|回收|二手|拆机|翻新|维修|整机|主机|套装|全套|搭配购|笔记本|外壳|配件壳|背板|支架|水冷头|空盒|包装盒|散热器|风扇|转接|指导价|首发价|历史价|预售|[~～]/i;

// 机箱类正常标题常含「主机」「风扇」，单独放宽对应词
const BAD_CASE =
  /定金|订金|尾款|分期|月供|每月|租赁|起售|元起|低至|立减|满减|优惠券|补贴|以旧换新|回收|二手|拆机|翻新|维修|整机|套装|全套|搭配购|笔记本|空盒|包装盒|转接|指导价|首发价|历史价|预售|[~～]/i;

// 内存双通道套条常含「套装」「套条」，仅拦截板U/主板/整机套装及笔记本/服务器/马甲配件
const BAD_RAM =
  /定金|订金|尾款|分期|月供|每月|租赁|起售|元起|低至|立减|满减|优惠券|补贴|以旧换新|回收|二手|拆机|翻新|维修|整机|主机|板U|主板套装|CPU套装|内存主板|键鼠套装|全套|搭配购|笔记本|SO-?DIMM|LPDDR|ECC|服务器|RDIMM|LRDIMM|REG|马甲|散热片|外壳|配件壳|空盒|包装盒|转接|指导价|首发价|历史价|预售|[~～]/i;

const MONEY_RE =
  /(?:(?:现价|单价|售价|到手价|成交价|京东价|促销价|活动价|参考价|报价)\s*[:：]?\s*(?:[¥￥]\s*)?((?:[1-9]\d{0,2}(?:,\d{3})+|[1-9]\d{0,5})(?:\.\d{1,2})?)\s*元?|(?:[¥￥])\s*((?:[1-9]\d{0,2}(?:,\d{3})+|[1-9]\d{0,5})(?:\.\d{1,2})?)\s*元?)(?=$|[\s,，。!！;；])/gu;

const RANGE_AFTER_MONEY_RE =
  /(?:现价|单价|售价|到手价|成交价|京东价|促销价|活动价|参考价|报价|[¥￥])\s*[:：]?\s*(?:[¥￥]\s*)?[\d,.]+\s*元?\s*[-—–]\s*(?:[¥￥]\s*)?[\d,.]+\s*元?/i;

function extractPriceFromSnippet(text, category = '显卡') {
  const s = String(text || '').normalize('NFKC').trim();
  if (!s || s.length > 260) return null;
  const badRe =
    category === '机箱' ? BAD_CASE : category === '内存' ? BAD_RAM : BAD_CORE;
  if (badRe.test(s)) return null;
  if (RANGE_AFTER_MONEY_RE.test(s)) return null;

  const matches = [...s.matchAll(MONEY_RE)];
  if (matches.length !== 1) return null;

  const rawNum = matches[0][1] || matches[0][2] || '';
  if (!rawNum) return null;
  const raw = rawNum.replace(/,/g, '');
  const parts = raw.split('.');
  const yuan = Number(parts[0]);
  const frac = Number((parts[1] || '').padEnd(2, '0'));
  const fen = yuan * 100 + frac;
  if (!Number.isSafeInteger(fen) || fen <= 0) return null;

  return {
    priceFen: fen,
    index: matches[0].index || 0,
  };
}

// 严格型号后缀校验：区分 Ti/Super/D/KF/X3D/显存容量等易混型号
function normalizeModelText(s) {
  return String(s || '')
    .normalize('NFKC')
    .toUpperCase()
    .replace(/[\u3000\s]+/g, ' ')
    .trim();
}

// 内存品牌与系列别名映射（解决电商标题中英文混写与全角括号导致的 0 命中）
const RAM_BRAND_ALIASES = [
  ['金士顿', 'KINGSTON', 'FURY', 'BEAST', 'RENEGADE', '骇客神条'],
  ['芝奇', 'G.SKILL', 'GSKILL', 'TRIDENT', '幻锋戟', '焰锋戟', '皇家戟', 'RIPJAWS'],
  ['海盗船', 'CORSAIR', 'VENGEANCE', '复仇者', 'DOMINATOR', '统治者'],
  ['金百达', 'KINGBANK', '银爵', '黑爵', '黑刃', '白刃'],
  ['光威', 'GLOWAY', '天策', '龙武', '神策'],
  ['英睿达', 'CRUCIAL', '铂胜', 'BALLISTIX', 'PRO'],
  ['宏碁', '掠夺者', 'PREDATOR', 'ACER'],
  ['阿斯加特', 'ASGARD', '女武神', '雷神'],
  ['十铨', 'TEAMGROUP', 'T-FORCE', 'DELTA'],
  ['威刚', 'ADATA', 'XPG', '龙耀'],
];

function parseRamSpec(text, brand = '') {
  const hay = normalizeModelText(`${brand || ''} ${text || ''}`);
  const ddrMatch = hay.match(/DDR([345])/);
  const ddr = ddrMatch ? `DDR${ddrMatch[1]}` : null;

  // 解析总容量：优先识别 16G×2 / 16GB*2 / 2x16G 套条，其次直接识别 32GB / 32G
  let totalGb = null;
  let sticks = null;
  const kitA = hay.match(/(?<![0-9])(4|8|16|24|32|48|64)\s*G(?:B)?\s*[×*X]\s*(1|2|4)(?![0-9])/);
  const kitB = hay.match(/(?<![0-9])(1|2|4)\s*[×*X]\s*(4|8|16|24|32|48|64)\s*G(?:B)?(?![0-9])/);
  const capDirect = hay.match(/(?<![0-9])(8|16|24|32|48|64|96|128)\s*G(?:B)?(?![0-9])/);
  if (kitA) {
    sticks = Number(kitA[2]);
    totalGb = Number(kitA[1]) * sticks;
  } else if (kitB) {
    sticks = Number(kitB[1]);
    totalGb = Number(kitB[2]) * sticks;
  }
  if (capDirect) {
    const directVal = Number(capDirect[1]);
    if (!totalGb || directVal === totalGb) {
      totalGb = directVal;
    }
  }
  if (sticks === null && /单条|1根/.test(hay)) sticks = 1;
  if (sticks === null && /套装|套条|双通道|2根/.test(hay)) sticks = 2;

  const freqMatch = hay.match(/(?:DDR[345]\s*[-/]?\s*|\b)(2133|2400|2666|3000|3200|3600|4000|4800|5200|5600|6000|6200|6400|6600|6800|7000|7200|7600|8000)(?:\s*MHZ)?\b/);
  const freq = freqMatch ? Number(freqMatch[1]) : null;

  const brandKeys = [];
  for (const group of RAM_BRAND_ALIASES) {
    if (group.some((k) => hay.includes(k))) {
      brandKeys.push(...group);
      break;
    }
  }

  return { ddr, totalGb, sticks, freq, brandKeys };
}

function ramStrictlyMatches(snippet, targetSpec, { requireBrand = true } = {}) {
  if (!targetSpec || !targetSpec.ddr || !targetSpec.totalGb) {
    return { ok: false, index: -1 };
  }
  const hay = normalizeModelText(snippet);
  const snSpec = parseRamSpec(hay);
  if (snSpec.ddr !== targetSpec.ddr) return { ok: false, index: -1 };
  if (snSpec.totalGb !== targetSpec.totalGb) return { ok: false, index: -1 };

  // 单条与双通道套条不混抓（如明确目标为双条套条但摘要标注单条则拒收）
  if (targetSpec.sticks === 1 && snSpec.sticks === 2) return { ok: false, index: -1 };
  if (targetSpec.sticks === 2 && snSpec.sticks === 1) return { ok: false, index: -1 };

  if (requireBrand && targetSpec.brandKeys.length > 0) {
    const brandHit = targetSpec.brandKeys.some((k) => hay.includes(k));
    if (!brandHit) return { ok: false, index: -1 };
  } else if (!requireBrand) {
    // 规格指数模式：确保是桌面内存条目，防止非内存数码干扰
    const isRamText =
      /内存|RAM|台式机/.test(hay) ||
      RAM_BRAND_ALIASES.some((g) => g.some((k) => hay.includes(k)));
    if (!isRamText) return { ok: false, index: -1 };
  }

  const idx = hay.indexOf(targetSpec.ddr);
  return { ok: true, index: idx >= 0 ? idx : 0 };
}

function buildSearchQuery(target) {
  if (target.category === '内存') {
    const spec = parseRamSpec(target.model, target.brand);
    const parts = [];
    if (target.brand) parts.push(target.brand);
    if (spec.ddr) parts.push(spec.ddr);
    if (spec.freq) parts.push(String(spec.freq));
    if (spec.totalGb) parts.push(`${spec.totalGb}G`);
    parts.push('台式机内存', '京东', '现价');
    return parts.join(' ');
  }
  return `${target.model} 现价 京东`;
}

function modelStrictlyMatches(snippet, targetModel, category = '', brand = '') {
  if (category === '内存') {
    const spec = parseRamSpec(targetModel, brand);
    return ramStrictlyMatches(snippet, spec, { requireBrand: true });
  }
  const hay = normalizeModelText(snippet);
  const cleanTarget = normalizeModelText(targetModel)
    .replace(/^(GEFORCE|RADEON|酷睿|锐龙|至强)\s+/i, '');
  if (!cleanTarget || cleanTarget.length < 3) return { ok: false, index: -1 };

  const escaped = cleanTarget.replace(/[.*+?^${}()|[\]\\]/g, '\\$&').replace(/ /g, '\\s*');
  const re = new RegExp(`(?<![A-Z0-9])${escaped}(?![A-Z0-9])`, 'i');
  const m = re.exec(hay);
  if (!m) return { ok: false, index: -1 };

  // 检查命中尾部是否紧跟会改变型号归属的后缀（如搜 4070 命中了 4070 Ti / 4070 Super）
  const after = hay.slice(m.index + m[0].length, m.index + m[0].length + 12);
  if (/^\s*(TI|SUPER|XT|XTX|GRE|X3D|KF|KS|K|F|D|V2|PLUS)\b/.test(after)) {
    return { ok: false, index: -1 };
  }
  return { ok: true, index: m.index };
}

function isWithinPriceBand(priceFen, category, refFen, consistentCount = 1) {
  const yuan = priceFen / 100;
  const bounds = CATEGORY_BOUNDS[category] || [30, 100000];
  if (yuan < bounds[0] || yuan > bounds[1]) return false;
  if (refFen && refFen > 0) {
    const band = REF_BAND[category] || [0.55, 1.80];
    const ratio = priceFen / refFen;
    if (ratio < band[0] || ratio > band[1]) {
      // 若至少 3 条近期独立一致报价，则允许重建基准
      return consistentCount >= 3;
    }
  }
  return true;
}

// ===== 身份与限流 =====
function getUid() {
  try {
    const info = app.auth().getUserInfo();
    const v = info && (info.uid || info.customUserId || info.openId);
    return v ? String(v).trim() : '';
  } catch (e) {
    return '';
  }
}

function parseDocRow(res) {
  if (!res || res.data == null) return null;
  if (Array.isArray(res.data)) return res.data[0] || null;
  if (typeof res.data === 'object') return res.data;
  return null;
}

function isEnabledFlag(v) {
  return (
    v === true ||
    v === 1 ||
    (typeof v === 'string' && v.trim().toLowerCase() === 'true')
  );
}

function isDisabledFlag(v) {
  return (
    v === false ||
    v === 0 ||
    (typeof v === 'string' && v.trim().toLowerCase() === 'false')
  );
}

// 权威解析捐赠状态：{ confirmed, isDonator }
// 规则：
// 1. 显式 enabled=false（人工撤销）始终优先于任何历史记录（deny-takes-precedence）
// 2. 兼容文档 _id=uid、自动 _id + uid 字段、布尔/数字/字符串 enabled
// 3. 仅当 donators 集合查询干净成功且无记录时，才凭 donations 已核验订单自愈补齐
// 4. 数据库异常时返回 confirmed=false，避免 donator_status 误清客户端缓存或误复活已撤销账号
async function resolveDonatorStatus(uid, dbOverride = null) {
  const u = typeof uid === 'string' ? uid.trim() : '';
  if (!u) return { confirmed: true, isDonator: false };
  const db = dbOverride || app.database();
  let donatorsQueryFailed = false;
  let docFoundEnabled = null;

  // 1. 按文档 _id = uid 查（兼容手工添加漏写 uid 字段及标准写入）
  try {
    const res = await db.collection('donators').doc(u).get();
    const row = parseDocRow(res);
    if (row) {
      if (isDisabledFlag(row.enabled)) {
        return { confirmed: true, isDonator: false };
      }
      if (isEnabledFlag(row.enabled)) {
        docFoundEnabled = row;
      }
    }
  } catch (e) {
    donatorsQueryFailed = true;
  }

  // 2. 按字段 where({ uid }) 全量扫描，确保任意记录的显式 enabled=false 优先生效
  let whereFoundEnabled = null;
  try {
    const res = await db.collection('donators').where({ uid: u }).limit(20).get();
    const rows = Array.isArray(res && res.data) ? res.data : [];
    for (const row of rows) {
      if (!row || typeof row !== 'object') continue;
      if (isDisabledFlag(row.enabled)) {
        return { confirmed: true, isDonator: false };
      }
      if (isEnabledFlag(row.enabled) && !whereFoundEnabled) {
        whereFoundEnabled = row;
      }
    }
  } catch (e) {
    donatorsQueryFailed = true;
  }

  if (docFoundEnabled) {
    if (docFoundEnabled.uid !== u) {
      try {
        const next = Object.assign({}, docFoundEnabled, { uid: u, enabled: true });
        delete next._id;
        await db.collection('donators').doc(u).set(next);
      } catch (_) {}
    }
    return { confirmed: true, isDonator: true };
  }

  if (whereFoundEnabled) {
    if (whereFoundEnabled._id && whereFoundEnabled._id !== u) {
      try {
        await db.collection('donators').doc(u).set({ uid: u, enabled: true, migratedAt: Date.now() });
      } catch (_) {}
    }
    return { confirmed: true, isDonator: true };
  }

  // donators 查询异常时不得进 donations 自愈，也不返回 confirmed=true
  if (donatorsQueryFailed) {
    return { confirmed: false, isDonator: false };
  }

  // 3. 兜底自愈：donators 查询干净且无任何记录时，查 donations 已核验订单
  try {
    const res = await db.collection('donations').where({ uid: u }).limit(1).get();
    const rows = Array.isArray(res && res.data) ? res.data : [];
    if (rows.length > 0) {
      try {
        await db.collection('donators').doc(u).set({ uid: u, enabled: true, repairedAt: Date.now() });
      } catch (_) {}
      return { confirmed: true, isDonator: true };
    }
    return { confirmed: true, isDonator: false };
  } catch (e) {
    return { confirmed: false, isDonator: false };
  }
}

async function isDonator(uid, dbOverride = null) {
  const r = await resolveDonatorStatus(uid, dbOverride);
  return !!r.isDonator;
}

function getBeijingDate() {
  return new Date(Date.now() + 8 * 3600 * 1000).toISOString().slice(0, 10);
}

function sanitizeId(raw) {
  if (typeof raw !== 'string') return '';
  const s = raw.trim();
  return /^[a-zA-Z0-9_-]{3,64}$/.test(s) ? s : '';
}

// 仅允许内置硬件库规范前缀写入全局共享行情缓存，阻断伪造 id 碰撞与垃圾文档泛洪
function isCatalogItemId(id) {
  if (!id || /^ram_?idx|^ram_index_/i.test(id)) return false;
  return /^(cpu|gpu|mb|ram|ssd|psu|case)_[a-zA-Z0-9_-]{2,56}$/.test(id);
}

// 共享行情缓存键同时绑定 id 与归一化品类+型号哈希，防止恶意传真 id 配假型号投毒全站缓存
function quoteCacheDocId(id, category, model, region = 'CN', condition = 'new') {
  const norm = `${String(category || '').trim()}|${normalizeModelText(model)}`;
  const hash = crypto.createHash('sha1').update(norm).digest('hex').slice(0, 12);
  return `q_${id}_${hash}_${region}_${condition}`;
}

async function checkQuotesRateLimit(uid) {
  try {
    const db = app.database();
    const date = getBeijingDate();
    const docId = `qt_${uid}_${date}`;
    const limit = (await isDonator(uid)) ? DONATOR_QUOTES_DAILY_LIMIT : QUOTES_DAILY_LIMIT;
    const res = await db.collection('ai_usage').doc(docId).get();
    const row = res && res.data && res.data[0];
    const count = Number((row && row.count) || 0);
    if (count >= limit) {
      return { limited: true };
    }
    await db.collection('ai_usage').doc(docId).set({
      uid,
      date,
      kind: 'quotes',
      count: count + 1,
    });
    return { limited: false };
  } catch (e) {
    return { limited: false };
  }
}

function getAgentDailyTokenLimit(donor) {
  return donor ? DONATOR_AGENT_DAILY_TOKEN_LIMIT : AGENT_DAILY_TOKEN_LIMIT;
}

function resolveUsedTokens(usage, fallbackInputLen = 0, fallbackOutputLen = 0) {
  if (usage && typeof usage === 'object') {
    const total = Number(usage.total_tokens);
    if (Number.isFinite(total) && total > 0) {
      return Math.min(1000000, Math.round(total));
    }
    const p = Number(usage.prompt_tokens);
    const c = Number(usage.completion_tokens);
    const sum = (Number.isFinite(p) && p > 0 ? p : 0) + (Number.isFinite(c) && c > 0 ? c : 0);
    if (sum > 0) {
      return Math.min(1000000, Math.round(sum));
    }
  }
  const est = Math.ceil((Math.max(0, fallbackInputLen) + Math.max(0, fallbackOutputLen)) * 0.9);
  return Math.max(1, Math.min(1000000, est));
}

function buildAgentQuotaError(donor) {
  return donor
    ? '今日 AI 装机额度已用完（donator 每日上限 30 万 tokens，明日 0 点恢复）'
    : '今日 AI 装机额度已用完（每日上限 10 万 tokens，开通 donator 可提升至 30 万）';
}

// AI 装机每日 Token 额度校验与原子预扣（服务端查 donators，不信任客户端传参）
async function checkAndReserveAgentTokens(
  uid,
  { kind = 'agent_parse', dbOverride = null, isDonatorOverride = null, dateOverride = '' } = {}
) {
  const donor = isDonatorOverride ? await isDonatorOverride(uid) : await isDonator(uid);
  const limit = getAgentDailyTokenLimit(donor);
  const reserve =
    kind === 'agent_explain'
      ? AGENT_RESERVE_EXPLAIN_TOKENS
      : AGENT_RESERVE_PARSE_TOKENS;
  const date = dateOverride || getBeijingDate();
  const docId = `agtok_${uid}_${date}`;

  try {
    const db = dbOverride || app.database();
    const _ = db.command;
    let row = null;
    try {
      const res = await db.collection('ai_usage').doc(docId).get();
      row = res && res.data && res.data[0];
    } catch (e) {
      if (isCollectionMissingError(e)) throw e;
    }

    const used = Math.max(0, Number((row && row.tokens) || 0));
    if (used >= limit) {
      return {
        error: buildAgentQuotaError(donor),
        code: 'AGENT_TOKEN_QUOTA_EXCEEDED',
        quota: { used, limit, remaining: 0, isDonator: donor },
      };
    }

    const now = Date.now();
    if (row) {
      await db.collection('ai_usage').doc(docId).update({
        tokens: _.inc(reserve),
        calls: _.inc(1),
        updatedAt: now,
      });
    } else {
      await db.collection('ai_usage').doc(docId).set({
        uid,
        date,
        kind: 'agent_tokens',
        tokens: reserve,
        calls: 1,
        updatedAt: now,
      });
    }

    return {
      ok: true,
      docId,
      date,
      reserve,
      usedBefore: used,
      limit,
      isDonator: donor,
    };
  } catch (e) {
    // 付费 LLM 额度校验遇数据库异常时 fail-closed，避免故障或未建表时被无限绕过刷取
    return {
      error: 'AI 装机额度校验暂不可用，请稍后重试',
      code: 'AGENT_QUOTA_STORE_ERROR',
    };
  }
}

// 调用结束后按真实消耗多退少补（调用失败传 actualTokens = 0 全额退回预扣）
async function reconcileAgentTokens(reservation, actualTokens, { dbOverride = null } = {}) {
  if (!reservation || !reservation.docId) return null;
  const reserve = Math.max(0, Number(reservation.reserve || 0));
  const actual = Math.max(0, Math.round(Number(actualTokens || 0)));
  const delta = actual - reserve;
  const usedAfter = Math.max(0, Number(reservation.usedBefore || 0) + actual);
  const limit = Number(reservation.limit || AGENT_DAILY_TOKEN_LIMIT);

  if (reserve > 0 && delta !== 0) {
    try {
      const db = dbOverride || app.database();
      const _ = db.command;
      await db.collection('ai_usage').doc(reservation.docId).update({
        tokens: _.inc(delta),
        updatedAt: Date.now(),
      });
    } catch (e) {}
  }

  return {
    used: usedAfter,
    limit,
    remaining: Math.max(0, limit - usedAfter),
    isDonator: !!reservation.isDonator,
  };
}

// 原有 AI 分析 / 截图解析按每日次数限流（普通用户 20 次，donator 50 次）
async function checkAndConsumeQuota(uid) {
  try {
    const db = app.database();
    const date = getBeijingDate();
    const dailyDocId = `${uid}_${date}`;
    const limit = (await isDonator(uid)) ? DONATOR_DAILY_LIMIT : DAILY_LIMIT;

    let row = null;
    try {
      const usage = await db.collection('ai_usage').doc(dailyDocId).get();
      row = usage && usage.data && usage.data[0];
    } catch (e) {
      if (isCollectionMissingError(e)) throw e;
    }
    const count = (row && row.count) || 0;
    if (count >= limit) {
      return { error: `今日 AI 分析次数已用完（每天 ${limit} 次）` };
    }
    await db.collection('ai_usage').doc(dailyDocId).set({ count: count + 1, uid, date });
    return { ok: true };
  } catch (e) {
    return { ok: true };
  }
}

// ===== 安全 HTTPS 请求（禁止内网/非 HTTPS 重定向）=====
function isPrivateHost(hostname) {
  const h = String(hostname || '').toLowerCase();
  return (
    !h ||
    h === 'localhost' ||
    h.endsWith('.local') ||
    h.endsWith('.internal') ||
    /^0\./.test(h) ||
    /^127\./.test(h) ||
    /^10\./.test(h) ||
    /^192\.168\./.test(h) ||
    /^169\.254\./.test(h) ||
    /^172\.(1[6-9]|2\d|3[01])\./.test(h) ||
    h === '::1' ||
    h.startsWith('[')
  );
}

function requestText(urlStr, options = {}, redirectLeft = 2) {
  return new Promise((resolve, reject) => {
    let parsed;
    try {
      parsed = new URL(urlStr);
    } catch (e) {
      reject(new Error('Invalid URL'));
      return;
    }
    if (parsed.protocol !== 'https:' || isPrivateHost(parsed.hostname)) {
      reject(new Error('Unsupported target'));
      return;
    }
    const method = options.method || 'GET';
    const headers = Object.assign({}, options.headers || {});
    const body = options.body || null;
    if (body !== null && headers['Content-Length'] === undefined) {
      headers['Content-Length'] = Buffer.byteLength(body);
    }
    const req = https.request(
      {
        hostname: parsed.hostname,
        port: parsed.port || undefined,
        path: parsed.pathname + parsed.search,
        method,
        headers,
        timeout: options.timeout || 15000,
      },
      (res) => {
        if (
          redirectLeft > 0 &&
          res.statusCode >= 300 &&
          res.statusCode < 400 &&
          res.headers.location
        ) {
          res.resume();
          let nextParsed;
          try {
            nextParsed = new URL(res.headers.location, parsed);
          } catch (e) {
            reject(new Error('Invalid redirect URL'));
            return;
          }
          const nextOpts = Object.assign({}, options);
          if (nextParsed.hostname !== parsed.hostname && nextOpts.headers) {
            const cleaned = Object.assign({}, nextOpts.headers);
            delete cleaned.Authorization;
            delete cleaned.authorization;
            nextOpts.headers = cleaned;
          }
          requestText(nextParsed.toString(), nextOpts, redirectLeft - 1).then(resolve, reject);
          return;
        }
        const chunks = [];
        let total = 0;
        const maxBytes = options.maxBytes || 400 * 1024;
        res.on('data', (chunk) => {
          total += chunk.length;
          if (total <= maxBytes) chunks.push(chunk);
        });
        res.on('end', () => {
          resolve({
            statusCode: res.statusCode || 0,
            text: Buffer.concat(chunks).toString('utf8'),
          });
        });
      }
    );
    req.on('timeout', () => req.destroy(new Error('请求超时')));
    req.on('error', reject);
    if (body !== null) req.write(body);
    req.end();
  });
}

// ===== DeepSeek 调用（返回 content + 官方 usage 用量字段）=====
async function callDeepSeek(apiKey, messages, { jsonMode = false, temperature, maxTokens, disableThinking = false } = {}) {
  const model = (process.env.DEEPSEEK_MODEL || 'deepseek-chat').trim();
  const payload = {
    model,
    stream: false,
    messages,
  };
  if (jsonMode) payload.response_format = { type: 'json_object' };
  if (typeof temperature === 'number') payload.temperature = temperature;
  if (typeof maxTokens === 'number') payload.max_tokens = maxTokens;
  if (disableThinking && supportsThinkingSwitch(model)) {
    payload.thinking = { type: 'disabled' };
  }

  const res = await requestText('https://api.deepseek.com/chat/completions', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${apiKey}`,
    },
    body: JSON.stringify(payload),
    timeout: 55000,
    maxBytes: 512 * 1024,
  });

  let json = null;
  try {
    json = JSON.parse(res.text);
  } catch (e) {}
  if (res.statusCode !== 200) {
    const msg = (json && json.error && json.error.message) || `HTTP ${res.statusCode}`;
    throw new Error(msg);
  }
  const content =
    json &&
    json.choices &&
    json.choices[0] &&
    json.choices[0].message &&
    json.choices[0].message.content;
  if (typeof content !== 'string' || !content.trim()) {
    throw new Error('AI 未返回内容，请重试');
  }
  return {
    content: content.trim(),
    usage: (json && json.usage) || null,
  };
}

// ===== 联网搜索与云方案单件报价聚合（0 LLM Token）=====
function stripHtml(raw) {
  return String(raw || '')
    .replace(/<script[\s\S]*?<\/script>/gi, ' ')
    .replace(/<style[\s\S]*?<\/style>/gi, ' ')
    .replace(/<[^>]+>/g, ' ')
    .replace(/&nbsp;/gi, ' ')
    .replace(/&amp;/gi, '&')
    .replace(/&lt;/gi, '<')
    .replace(/&gt;/gi, '>')
    .replace(/&quot;/gi, '"')
    .replace(/&#39;/gi, "'")
    .replace(/\s+/g, ' ')
    .trim();
}

async function fetchWebSnippets(query, timeoutMs) {
  const bochaKey = process.env.BOCHA_API_KEY;
  if (bochaKey) {
    try {
      const res = await requestText('https://api.bochaai.com/v1/web-search', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${bochaKey}`,
        },
        body: JSON.stringify({ query, freshness: 'oneMonth', summary: true, count: 6 }),
        timeout: timeoutMs,
      });
      if (res.statusCode === 200) {
        const json = JSON.parse(res.text);
        const list = (json && json.data && json.data.webPages && json.data.webPages.value) || [];
        const items = list.map((x) => ({
          text: `${x.name || ''} ${x.summary || x.snippet || ''}`.trim().slice(0, 240),
          host: (() => { try { return new URL(x.url || '').hostname; } catch (e) { return 'bocha'; } })(),
        }));
        if (items.length > 0) return items;
      }
    } catch (e) {}
  }

  const baiduKey = process.env.BAIDU_SEARCH_API_KEY;
  if (baiduKey) {
    try {
      const res = await requestText('https://qianfan.baidubce.com/v2/ai_search/web_search', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${baiduKey}`,
        },
        body: JSON.stringify({
          messages: [{ role: 'user', content: query }],
          search_source: 'baidu_search_v2',
          resource_type_filter: [{ type: 'web', top_k: 6 }],
        }),
        timeout: timeoutMs,
      });
      if (res.statusCode === 200) {
        const json = JSON.parse(res.text);
        const refs = (json && json.references) || [];
        const items = refs.map((x) => ({
          text: `${x.title || ''} ${x.content || x.snippet || ''}`.trim().slice(0, 240),
          host: (() => { try { return new URL(x.url || '').hostname; } catch (e) { return 'baidu'; } })(),
        }));
        if (items.length > 0) return items;
      }
    } catch (e) {}
  }

  const tavilyKey = process.env.TAVILY_API_KEY;
  if (tavilyKey) {
    try {
      const res = await requestText('https://api.tavily.com/search', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ api_key: tavilyKey, query, search_depth: 'basic', max_results: 6 }),
        timeout: timeoutMs,
      });
      if (res.statusCode === 200) {
        const json = JSON.parse(res.text);
        const list = (json && json.results) || [];
        const items = list.map((x) => ({
          text: `${x.title || ''} ${x.content || ''}`.trim().slice(0, 240),
          host: (() => { try { return new URL(x.url || '').hostname; } catch (e) { return 'tavily'; } })(),
        }));
        if (items.length > 0) return items;
      }
    } catch (e) {}
  }

  // 免 Key 公开搜索兜底：必应国内搜索
  try {
    const url =
      'https://cn.bing.com/search?q=' +
      encodeURIComponent(query) +
      '&setlang=zh-Hans&cc=CN&count=6';
    const res = await requestText(url, {
      method: 'GET',
      headers: {
        'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
        'Accept-Language': 'zh-CN,zh;q=0.9',
      },
      timeout: timeoutMs,
      maxBytes: 300 * 1024,
    });
    if (res.statusCode !== 200 || !res.text) return [];
    const out = [];
    const blockRe = /<li class="b_algo"[\s\S]*?<\/li>/gi;
    let m;
    while ((m = blockRe.exec(res.text)) !== null && out.length < 6) {
      const block = m[0];
      const aMatch = block.match(/<h2[^>]*>[\s\S]*?<a[^>]*href="([^"]+)"[^>]*>([\s\S]*?)<\/a>/i);
      const pMatch = block.match(/<p[^>]*>([\s\S]*?)<\/p>/i);
      if (!aMatch) continue;
      const text = stripHtml(`${aMatch[2]} ${pMatch ? pMatch[1] : ''}`).slice(0, 240);
      let host = 'bing';
      try { host = new URL(aMatch[1]).hostname; } catch (e) {}
      if (text) out.push({ text, host });
    }
    return out;
  } catch (e) {
    return [];
  }
}

function ttlHoursFor(category) {
  if (category === '显卡') return QUOTES_CONFIG.gpuTtlHours;
  if (category === '内存') return QUOTES_CONFIG.ramTtlHours;
  if (category === 'CPU') return QUOTES_CONFIG.cpuTtlHours;
  return QUOTES_CONFIG.otherTtlHours;
}

function quantile(sorted, q) {
  if (!sorted.length) return 0;
  const idx = Math.min(sorted.length - 1, Math.max(0, Math.floor((sorted.length - 1) * q)));
  return sorted[idx];
}

// 内存每 GB 实时行情合理区间（分/GB）：DDR4 ¥10~¥130/GB，DDR5 ¥15~¥220/GB
const RAM_PER_GB_BOUNDS_FEN = {
  DDR4: [1000, 13000],
  DDR5: [1500, 22000],
};

// 解析全局共享内存代际行情指数（DDR4 / DDR5 每 GB 实时均价，6 小时缓存，0 LLM Token）
async function resolveRamMarketIndex(db, communityPerGb, allowRefresh, nowMs, deadline) {
  const specs = [
    { ddr: 'DDR5', gb: 32, query: 'DDR5 6000 32G 16Gx2 台式机内存 京东 现价' },
    { ddr: 'DDR4', gb: 16, query: 'DDR4 3200 16G 8Gx2 台式机内存 京东 现价' },
  ];
  const out = {};
  const ttlMs = QUOTES_CONFIG.ramTtlHours * 3600 * 1000;

  await Promise.allSettled(
    specs.map(async (s) => {
      const docId = `q_ramidx_${s.ddr}_CN_new`;
      let cached = null;
      try {
        const r = await db.collection('market_quotes').doc(docId).get();
        cached = r && r.data && r.data[0];
      } catch (e) {}

      if (cached && cached.perGbFen > 0 && cached.updatedAt && nowMs - Number(cached.updatedAt) < ttlMs) {
        out[s.ddr] = {
          perGbFen: cached.perGbFen,
          lowPerGbFen: cached.lowPerGbFen || Math.round(cached.perGbFen * 0.88),
          highPerGbFen: cached.highPerGbFen || Math.round(cached.perGbFen * 1.15),
          confPct: cached.confPct || 75,
          samples: cached.samples || 1,
          source: cached.source || 'web',
          updatedAt: Number(cached.updatedAt),
        };
        return;
      }

      const [minPerGb, maxPerGb] = RAM_PER_GB_BOUNDS_FEN[s.ddr];
      const comm = (communityPerGb.get(s.ddr) || []).filter(
        (v) => v >= minPerGb && v <= maxPerGb
      );
      if (comm.length >= 3) {
        comm.sort((a, b) => a - b);
        const lowPerGbFen = quantile(comm, 0.25);
        const perGbFen = quantile(comm, 0.5);
        const highPerGbFen = quantile(comm, 0.75);
        const rec = {
          perGbFen,
          lowPerGbFen,
          highPerGbFen,
          confPct: 86,
          samples: comm.length,
          source: 'community',
          updatedAt: nowMs,
        };
        await writeQuoteCache(db, docId, rec);
        out[s.ddr] = rec;
        return;
      }

      if (!allowRefresh || Date.now() >= deadline) {
        if (cached && cached.perGbFen > 0) {
          out[s.ddr] = {
            perGbFen: cached.perGbFen,
            lowPerGbFen: cached.lowPerGbFen || Math.round(cached.perGbFen * 0.88),
            highPerGbFen: cached.highPerGbFen || Math.round(cached.perGbFen * 1.15),
            confPct: Math.min(55, Number(cached.confPct || 55)),
            samples: cached.samples || 1,
            source: cached.source || 'web',
            updatedAt: Number(cached.updatedAt || nowMs),
          };
        }
        return;
      }

      const remainingMs = Math.max(800, Math.min(QUOTES_CONFIG.requestTimeoutMs, deadline - Date.now()));
      const snippets = await fetchWebSnippets(s.query, remainingMs);
      const targetSpec = { ddr: s.ddr, totalGb: s.gb, sticks: 2, freq: null, brandKeys: [] };
      const byHost = new Map();
      for (const sn of snippets) {
        const mm = ramStrictlyMatches(sn.text, targetSpec, { requireBrand: false });
        if (!mm.ok) continue;
        const pe = extractPriceFromSnippet(sn.text, '内存');
        if (!pe) continue;
        if (Math.abs(pe.index - mm.index) > 72) continue;
        const perGb = Math.round(pe.priceFen / s.gb);
        if (perGb < minPerGb || perGb > maxPerGb) continue;
        if (!byHost.has(sn.host)) byHost.set(sn.host, perGb);
      }

      const samples = [...byHost.values(), ...comm].sort((a, b) => a - b);
      if (samples.length >= 2) {
        const perGbFen = quantile(samples, 0.5);
        const lowPerGbFen = quantile(samples, 0.25);
        const highPerGbFen = quantile(samples, 0.75);
        const confPct = samples.length >= 3 ? 82 : 74;
        const rec = {
          perGbFen,
          lowPerGbFen,
          highPerGbFen,
          confPct,
          samples: samples.length,
          source: byHost.size > 0 ? 'web' : 'community',
          updatedAt: nowMs,
        };
        await writeQuoteCache(db, docId, rec);
        out[s.ddr] = rec;
      } else if (samples.length === 1) {
        const perGbFen = samples[0];
        out[s.ddr] = {
          perGbFen,
          lowPerGbFen: Math.round(perGbFen * 0.9),
          highPerGbFen: Math.round(perGbFen * 1.12),
          confPct: 62,
          samples: 1,
          source: byHost.size > 0 ? 'web' : 'community',
          updatedAt: nowMs,
        };
      }
    })
  );

  return out;
}

// 批量核价 mode:'quotes'（0 LLM Token，遵循 7 层过滤 + 多源一致性 + 全局缓存 + 内存代际行情指数）
async function handleQuotes(uid, data) {
  const rawItems = Array.isArray(data.items) ? data.items.slice(0, QUOTES_CONFIG.maxIds) : [];
  const wantRamIndex =
    data.includeRamIndex === true ||
    rawItems.some((it) => String((it && it.category) || '').trim() === '内存');
  if (rawItems.length === 0 && !wantRamIndex) {
    return { agentVersion: AGENT_VERSION, v: Date.now(), q: [], unknown: [], stale: [], ramIndex: {} };
  }

  const region = 'CN';
  const condition = 'new';
  let allowRefresh = data.refresh !== false;
  if (allowRefresh) {
    const rl = await checkQuotesRateLimit(uid);
    if (rl.limited) allowRefresh = false;
  }
  const nowMs = Date.now();
  const deadline = nowMs + QUOTES_CONFIG.totalTimeoutMs;

  const db = app.database();
  const quotesOut = [];
  const unknownOut = [];
  const staleOut = [];
  const needFetch = [];

  // 1) 先读全局共享缓存 market_quotes（拒绝非法/保留前缀 id 防止投毒）
  for (const item of rawItems) {
    const id = sanitizeId(item && item.id);
    const category = String((item && item.category) || '').trim();
    const brand = String((item && item.brand) || '').trim().slice(0, 32);
    const model = String((item && item.model) || '').trim().slice(0, 64);
    const refFen = Number((item && item.refFen) || 0);
    if (!id || !isCatalogItemId(id) || !model || !CATEGORY_BOUNDS[category]) continue;
    const canWriteCache = refFen > 0 && isWithinPriceBand(refFen, category, 0, 1);

    const docId = quoteCacheDocId(id, category, model, region, condition);
    let cached = null;
    try {
      const r = await db.collection('market_quotes').doc(docId).get();
      cached = r && r.data && r.data[0];
    } catch (e) {}

    const ttlMs = ttlHoursFor(category) * 3600 * 1000;
    const negTtlMs = QUOTES_CONFIG.negativeCacheMinutes * 60 * 1000;
    if (cached && cached.updatedAt) {
      const age = nowMs - Number(cached.updatedAt);
      if (cached.unknown === true && age < negTtlMs) {
        unknownOut.push(id);
        continue;
      }
      if (cached.midFen > 0 && age < ttlMs) {
        quotesOut.push([
          id,
          cached.lowFen,
          cached.midFen,
          cached.highFen,
          cached.confPct,
          cached.source || 'web',
          cached.samples || 1,
        ]);
        continue;
      }
    }
    needFetch.push({ id, docId, category, brand, model, refFen, canWriteCache, cached });
  }

  // 2) 读取 cloud_plans 近期社区真实单件价（排除 isRefPrice=true 的系统参考价，防止自循环回流）
  const communityMap = new Map();
  const communityRamSpecMap = new Map();
  const communityRamPerGb = new Map();
  if (needFetch.length > 0 || wantRamIndex) {
    try {
      const cRes = await db
        .collection('cloud_plans')
        .orderBy('createdAt', 'desc')
        .limit(100)
        .get();
      const rows = (cRes && cRes.data) || [];
      for (const row of rows) {
        const plan = row && row.plan;
        if (!plan || typeof plan !== 'object') continue;
        const parts = [];
        if (plan.components && typeof plan.components === 'object') {
          for (const k of Object.keys(plan.components)) {
            if (plan.components[k]) parts.push(plan.components[k]);
          }
        }
        if (Array.isArray(plan.storages)) parts.push(...plan.storages);
        for (const c of parts) {
          if (!c || c.isRefPrice === true) continue;
          const p = Number(c.price || 0);
          const m = normalizeModelText(c.model);
          const cat = String(c.category || '').trim();
          if (!m || !Number.isFinite(p) || p <= 0) continue;
          const fen = Math.round(p * 100);
          const key = `${cat}|${m}`;
          if (!communityMap.has(key)) communityMap.set(key, []);
          communityMap.get(key).push(fen);

          if (cat === '内存') {
            const rs = parseRamSpec(c.model, c.brand);
            if (rs.ddr && rs.totalGb && rs.totalGb >= 8) {
              const specKey = `${rs.ddr}|${rs.totalGb}`;
              if (!communityRamSpecMap.has(specKey)) communityRamSpecMap.set(specKey, []);
              communityRamSpecMap.get(specKey).push(fen);
              const perGb = Math.round(fen / rs.totalGb);
              if (!communityRamPerGb.has(rs.ddr)) communityRamPerGb.set(rs.ddr, []);
              communityRamPerGb.get(rs.ddr).push(perGb);
            }
          }
        }
      }
    } catch (e) {}
  }

  // 3) 分批并发（maxConcurrent = 3）核价 + 严格 7 层过滤
  async function resolveOne(target) {
    const rawComm = communityMap.get(`${target.category}|${normalizeModelText(target.model)}`) || [];
    let commPrices = rawComm.filter((fen) =>
      isWithinPriceBand(fen, target.category, target.refFen, rawComm.length)
    );

    if (commPrices.length < 2 && target.category === '内存') {
      const rs = parseRamSpec(target.model, target.brand);
      if (rs.ddr && rs.totalGb) {
        const rawSpecComm = communityRamSpecMap.get(`${rs.ddr}|${rs.totalGb}`) || [];
        commPrices = rawSpecComm.filter((fen) =>
          isWithinPriceBand(fen, target.category, target.refFen, rawSpecComm.length)
        );
      }
    }

    if (commPrices.length >= 2) {
      commPrices.sort((a, b) => a - b);
      const lowFen = quantile(commPrices, 0.25);
      const midFen = quantile(commPrices, 0.5);
      const highFen = quantile(commPrices, 0.75);
      const confPct = commPrices.length >= 3 ? 88 : 80;
      if (target.canWriteCache) {
        await writeQuoteCache(db, target.docId, {
          lowFen,
          midFen,
          highFen,
          confPct,
          source: 'community',
          samples: commPrices.length,
          updatedAt: nowMs,
        });
      }
      quotesOut.push([target.id, lowFen, midFen, highFen, confPct, 'community', commPrices.length]);
      return;
    }

    if (!allowRefresh || Date.now() >= deadline) {
      if (target.cached && target.cached.midFen > 0) {
        staleOut.push(target.id);
        quotesOut.push([
          target.id,
          target.cached.lowFen,
          target.cached.midFen,
          target.cached.highFen,
          Math.min(55, Number(target.cached.confPct || 55)),
          target.cached.source || 'web',
          target.cached.samples || 1,
        ]);
      } else {
        unknownOut.push(target.id);
      }
      return;
    }

    // 由服务端生成规范查询词，不接受外部 URL
    const query = buildSearchQuery(target);
    const remainingMs = Math.max(800, Math.min(QUOTES_CONFIG.requestTimeoutMs, deadline - Date.now()));
    const snippets = await fetchWebSnippets(query, remainingMs);

    const maxDist = target.category === '内存' ? 72 : 48;
    const byHost = new Map();
    for (const sn of snippets) {
      const mm = modelStrictlyMatches(sn.text, target.model, target.category, target.brand);
      if (!mm.ok) continue;
      const pe = extractPriceFromSnippet(sn.text, target.category);
      if (!pe) continue;
      if (Math.abs(pe.index - mm.index) > maxDist) continue;
      if (!byHost.has(sn.host)) {
        byHost.set(sn.host, pe.priceFen);
      }
    }

    const webPrices = [...byHost.values()].filter((fen) =>
      isWithinPriceBand(fen, target.category, target.refFen, byHost.size)
    );
    webPrices.sort((a, b) => a - b);

    if (webPrices.length >= 2) {
      const midFen = quantile(webPrices, 0.5);
      const spread = (webPrices[webPrices.length - 1] - webPrices[0]) / Math.max(1, midFen);
      const maxSpread2 = target.category === '内存' ? 0.28 : 0.15;
      const maxSpread3 = target.category === '内存' ? 0.35 : 0.20;
      const consistent =
        (webPrices.length === 2 && spread <= maxSpread2) ||
        (webPrices.length >= 3 && spread <= maxSpread3);
      if (consistent) {
        const lowFen = quantile(webPrices, 0.25);
        const highFen = quantile(webPrices, 0.75);
        const confPct = webPrices.length >= 3 ? 85 : 75;
        if (target.canWriteCache) {
          await writeQuoteCache(db, target.docId, {
            lowFen,
            midFen,
            highFen,
            confPct,
            source: 'web',
            samples: webPrices.length,
            updatedAt: nowMs,
          });
        }
        quotesOut.push([target.id, lowFen, midFen, highFen, confPct, 'web', webPrices.length]);
        return;
      }
    }

    // 单条网页摘要仅作低可信暂存（≤55），不覆盖已有强缓存
    if (webPrices.length === 1 && !(target.cached && Number(target.cached.confPct || 0) >= 70)) {
      const fen = webPrices[0];
      quotesOut.push([
        target.id,
        Math.round(fen * 0.94),
        fen,
        Math.round(fen * 1.08),
        55,
        'web',
        1,
      ]);
      return;
    }

    if (target.canWriteCache) {
      await writeQuoteCache(db, target.docId, { unknown: true, updatedAt: nowMs });
    }
    unknownOut.push(target.id);
  }

  for (let i = 0; i < needFetch.length; i += QUOTES_CONFIG.maxConcurrent) {
    if (Date.now() >= deadline) {
      for (let j = i; j < needFetch.length; j++) unknownOut.push(needFetch[j].id);
      break;
    }
    const batch = needFetch.slice(i, i + QUOTES_CONFIG.maxConcurrent);
    await Promise.allSettled(batch.map(resolveOne));
  }

  const ramIndex = wantRamIndex
    ? await resolveRamMarketIndex(db, communityRamPerGb, allowRefresh, nowMs, deadline)
    : {};

  return {
    agentVersion: AGENT_VERSION,
    v: nowMs,
    q: quotesOut,
    unknown: unknownOut,
    stale: staleOut,
    ramIndex,
  };
}

async function writeQuoteCache(db, docId, record) {
  try {
    await db.collection('market_quotes').doc(docId).set(record);
  } catch (e) {}
}

// ===== AI 装机历史对话云端同步（服务端强校验 + owner 隔离）=====
function stripUnsafeKeys(obj, depth = 0) {
  if (depth > 8 || obj === null || obj === undefined) return null;
  if (typeof obj === 'string') return obj;
  if (typeof obj === 'number') return Number.isFinite(obj) ? obj : 0;
  if (typeof obj === 'boolean') return obj;
  if (Array.isArray(obj)) {
    return obj.slice(0, 64).map((x) => stripUnsafeKeys(x, depth + 1));
  }
  if (typeof obj === 'object') {
    const out = {};
    let kept = 0;
    for (const k of Object.keys(obj)) {
      if (kept >= 64) break;
      if (
        !k ||
        k.startsWith('$') ||
        k.includes('.') ||
        k === '__proto__' ||
        k === 'constructor' ||
        k === 'prototype'
      ) {
        continue;
      }
      out[k] = stripUnsafeKeys(obj[k], depth + 1);
      kept++;
    }
    return out;
  }
  return null;
}

function sanitizeChatMessage(raw) {
  if (!raw || typeof raw !== 'object') return null;
  const role = raw.role === 'user' ? 'user' : raw.role === 'assistant' ? 'assistant' : '';
  if (!role) return null;
  const id = sanitizeId(String(raw.id || '')) || `m_${Date.now()}`;
  const text = String(raw.text || '').trim().slice(0, MAX_SYNC_MSG_TEXT_LEN);
  const tradeNote = raw.tradeNote == null
    ? ''
    : String(raw.tradeNote).trim().slice(0, 400);
  const createdAt = Number.isFinite(Number(raw.createdAt))
    ? Math.max(0, Math.round(Number(raw.createdAt)))
    : Date.now();
  const selectedPlanIdx = Number.isFinite(Number(raw.selectedPlanIdx))
    ? Math.max(0, Math.min(5, Math.round(Number(raw.selectedPlanIdx))))
    : 0;
  const steps = Array.isArray(raw.steps)
    ? raw.steps
        .slice(0, 8)
        .map((s) => String(s || '').trim().slice(0, 120))
        .filter(Boolean)
    : [];
  const plans = Array.isArray(raw.plans)
    ? raw.plans
        .slice(0, 4)
        .map((p) => stripUnsafeKeys(p, 0))
        .filter((p) => p && typeof p === 'object')
    : [];
  return {
    id,
    role,
    text,
    ...(tradeNote ? { tradeNote } : {}),
    ...(plans.length > 0 ? { plans, selectedPlanIdx } : {}),
    ...(steps.length > 0 ? { steps } : {}),
    createdAt,
  };
}

function sanitizeChatRecord(raw) {
  if (!raw || typeof raw !== 'object') return { error: '对话数据无效' };
  const id = sanitizeId(String(raw.id || ''));
  if (!id) return { error: '对话标识格式无效' };

  const title = String(raw.title || 'AI 装机对话')
    .trim()
    .slice(0, MAX_SYNC_TITLE_LEN) || 'AI 装机对话';
  const now = Date.now();
  const createdAt = Number.isFinite(Number(raw.createdAt))
    ? Math.max(0, Math.round(Number(raw.createdAt)))
    : now;
  const updatedAt = Number.isFinite(Number(raw.updatedAt))
    ? Math.max(createdAt, Math.round(Number(raw.updatedAt)))
    : now;

  const rawMsgs = Array.isArray(raw.messages) ? raw.messages : [];
  const messages = rawMsgs
    .slice(-MAX_SYNC_MESSAGES)
    .map(sanitizeChatMessage)
    .filter(Boolean);
  if (messages.length === 0) return { error: '空对话无需同步' };

  const session =
    raw.session && typeof raw.session === 'object'
      ? stripUnsafeKeys(raw.session, 0)
      : null;

  const record = {
    id,
    title,
    createdAt,
    updatedAt,
    messages,
    ...(session ? { session } : {}),
  };

  const byteLen = Buffer.byteLength(JSON.stringify(record), 'utf8');
  if (byteLen > MAX_SYNC_CHAT_BYTES) {
    return { error: '单条对话记录过大，请新建对话继续' };
  }
  return { record };
}

function isCollectionMissingError(err) {
  const msg = String((err && (err.code || err.message)) || err || '');
  return /COLLECTION_NOT_EXIST|DATABASE_COLLECTION_NOT_EXIST|not exist/i.test(msg);
}

async function handleChatSyncList(uid) {
  const db = app.database();
  try {
    const res = await db
      .collection(CHAT_SYNC_COLLECTION)
      .where({ owner: uid })
      .orderBy('updatedAt', 'desc')
      .limit(MAX_SYNC_CHATS)
      .get();
    const rows = (res && Array.isArray(res.data) ? res.data : []).map((row) => ({
      id: String(row.id || ''),
      title: String(row.title || 'AI 装机对话'),
      createdAt: Number(row.createdAt || 0),
      updatedAt: Number(row.updatedAt || 0),
      messages: Array.isArray(row.messages) ? row.messages : [],
      ...(row.session && typeof row.session === 'object' ? { session: row.session } : {}),
    }));
    rows.sort((a, b) => (b.updatedAt || 0) - (a.updatedAt || 0));
    return { ok: true, chats: rows, agentVersion: AGENT_VERSION };
  } catch (e) {
    if (isCollectionMissingError(e)) {
      return {
        ok: true,
        chats: [],
        collectionMissing: true,
        agentVersion: AGENT_VERSION,
      };
    }
    return { error: '拉取对话记录失败，请稍后重试', agentVersion: AGENT_VERSION };
  }
}

async function handleChatSyncSave(uid, inner) {
  const checked = sanitizeChatRecord(inner && inner.chat);
  if (checked.error) {
    return { error: checked.error, agentVersion: AGENT_VERSION };
  }
  const db = app.database();
  const rec = checked.record;
  const docId = `${uid}_${rec.id}`;
  try {
    await db
      .collection(CHAT_SYNC_COLLECTION)
      .doc(docId)
      .set({ ...rec, owner: uid });

    // 超出单用户上限时按更新时间淘汰最旧记录，避免占用失控
    try {
      const listRes = await db
        .collection(CHAT_SYNC_COLLECTION)
        .where({ owner: uid })
        .orderBy('updatedAt', 'desc')
        .limit(MAX_SYNC_CHATS + 10)
        .get();
      const rows = (listRes && Array.isArray(listRes.data) ? listRes.data : []);
      if (rows.length > MAX_SYNC_CHATS) {
        rows.sort((a, b) => (Number(b.updatedAt) || 0) - (Number(a.updatedAt) || 0));
        const stale = rows.slice(MAX_SYNC_CHATS);
        for (const s of stale) {
          const sid = sanitizeId(String(s.id || ''));
          if (sid) {
            await db
              .collection(CHAT_SYNC_COLLECTION)
              .where({ owner: uid, id: sid })
              .remove();
          }
        }
      }
    } catch (_) {}

    return { ok: true, id: rec.id, updatedAt: rec.updatedAt, agentVersion: AGENT_VERSION };
  } catch (e) {
    if (isCollectionMissingError(e)) {
      return {
        error: '云端对话集合尚未初始化，请先在云开发控制台创建 agent_chats 集合',
        code: 'COLLECTION_NOT_FOUND',
        agentVersion: AGENT_VERSION,
      };
    }
    return { error: '同步对话记录失败，请稍后重试', agentVersion: AGENT_VERSION };
  }
}

async function handleChatSyncDelete(uid, inner) {
  const id = sanitizeId(String((inner && (inner.id || inner.chatId)) || ''));
  if (!id) return { error: '对话标识无效', agentVersion: AGENT_VERSION };
  const db = app.database();
  try {
    await db
      .collection(CHAT_SYNC_COLLECTION)
      .where({ owner: uid, id })
      .remove();
    return { ok: true, id, agentVersion: AGENT_VERSION };
  } catch (e) {
    if (isCollectionMissingError(e)) {
      return { ok: true, id, agentVersion: AGENT_VERSION };
    }
    return { error: '删除云端对话失败，请稍后重试', agentVersion: AGENT_VERSION };
  }
}

// ===== 主入口 =====
exports.main = async (event, context) => {
  const uid = getUid();
  if (!uid) {
    return { error: '需要登录后才能使用 AI 功能', agentVersion: AGENT_VERSION };
  }

  const root = event || {};
  const mode = String(root.mode || (root.data && root.data.mode) || 'general');
  const inner = root.data && typeof root.data === 'object' ? root.data : root;
  const sessionId = sanitizeId(root.sessionId || root.rid || inner.sessionId || '');

  // 模式 1：0-Token 批量核价与行情缓存
  if (mode === 'quotes') {
    try {
      return await handleQuotes(uid, inner);
    } catch (e) {
      return { error: e && e.message ? e.message : String(e) };
    }
  }

  // 模式 1B：AI 装机历史对话云端同步（不消耗 AI 每日次数，强制按登录 uid 隔离）
  if (mode === 'chat_sync_list') {
    return await handleChatSyncList(uid);
  }
  if (mode === 'chat_sync_save') {
    return await handleChatSyncSave(uid, inner);
  }
  if (mode === 'chat_sync_delete') {
    return await handleChatSyncDelete(uid, inner);
  }

  // 模式 1C：权威查询当前登录用户的 donator 状态（不消耗额度，绕过客户端 DB 权限与 token 刷新限制）
  if (mode === 'donator_status') {
    const status = await resolveDonatorStatus(uid);
    if (!status.confirmed) {
      return {
        ok: false,
        error: '捐赠状态查询暂不可用，请稍后重试',
        agentVersion: AGENT_VERSION,
      };
    }
    return {
      ok: true,
      uid,
      isDonator: status.isDonator,
      agentVersion: AGENT_VERSION,
    };
  }

  const apiKey = process.env.DEEPSEEK_API_KEY;
  if (!apiKey) {
    return { error: '未配置 AI 接口 Key（请在云函数环境变量里填 DEEPSEEK_API_KEY）' };
  }

  // 模式 2：DIYAss-Agent-1.1 极简需求解析（按每日 Token 额度限流：普通 10 万 / donator 30 万）
  if (mode === 'agent_parse') {
    const t = typeof inner.t === 'string' ? inner.t.trim() : '';
    if (!t) return { error: '需求内容不能为空' };
    if (t.length > MAX_AGENT_PARSE_CHARS) return { error: '需求内容过长，请精简后再试' };

    const userObj = { t };
    if (inner.c && typeof inner.c === 'object' && Object.keys(inner.c).length > 0) {
      userObj.c = inner.c;
    }
    const userMsg = JSON.stringify(userObj);
    if (userMsg.length > 2400) return { error: '上下文过长' };

    const quota = await checkAndReserveAgentTokens(uid, { kind: 'agent_parse' });
    if (quota.error) {
      return {
        error: quota.error,
        code: quota.code,
        agentQuota: quota.quota,
        agentVersion: AGENT_VERSION,
      };
    }

    try {
      const r = await callDeepSeek(
        apiKey,
        [
          { role: 'system', content: AGENT_PARSE_SYSTEM_PROMPT },
          { role: 'user', content: userMsg },
        ],
        { jsonMode: true, temperature: 0.2, maxTokens: 320, disableThinking: true }
      );
      const usedTokens = resolveUsedTokens(
        r.usage,
        AGENT_PARSE_SYSTEM_PROMPT.length + userMsg.length,
        r.content.length
      );
      const agentQuota = await reconcileAgentTokens(quota, usedTokens);
      return {
        content: r.content,
        usage: r.usage,
        agentQuota,
        agentVersion: AGENT_VERSION,
      };
    } catch (e) {
      await reconcileAgentTokens(quota, 0);
      return { error: e && e.message ? e.message : String(e), agentVersion: AGENT_VERSION };
    }
  }

  // 模式 3：DIYAss-Agent-1.1 可选极简解说（与 agent_parse 共享每日 Token 额度）
  if (mode === 'agent_explain') {
    const factStr = JSON.stringify(inner);
    if (!factStr || factStr.length > MAX_AGENT_EXPLAIN_CHARS) {
      return { error: '方案事实数据异常' };
    }

    const quota = await checkAndReserveAgentTokens(uid, { kind: 'agent_explain' });
    if (quota.error) {
      return {
        error: quota.error,
        code: quota.code,
        agentQuota: quota.quota,
        agentVersion: AGENT_VERSION,
      };
    }

    try {
      const r = await callDeepSeek(
        apiKey,
        [
          { role: 'system', content: AGENT_EXPLAIN_SYSTEM_PROMPT },
          { role: 'user', content: factStr },
        ],
        { jsonMode: true, temperature: 0.2, maxTokens: 192, disableThinking: true }
      );
      const usedTokens = resolveUsedTokens(
        r.usage,
        AGENT_EXPLAIN_SYSTEM_PROMPT.length + factStr.length,
        r.content.length
      );
      const agentQuota = await reconcileAgentTokens(quota, usedTokens);
      return {
        content: r.content,
        usage: r.usage,
        agentQuota,
        agentVersion: AGENT_VERSION,
      };
    } catch (e) {
      await reconcileAgentTokens(quota, 0);
      return { error: e && e.message ? e.message : String(e), agentVersion: AGENT_VERSION };
    }
  }

  // 模式 4：兼容原有 general / reliability / parse
  const prompt = root.prompt || (root.data && root.data.prompt);
  if (typeof prompt !== 'string' || prompt.trim().length === 0) {
    return { error: '方案内容为空，无法分析' };
  }
  if (prompt.length > MAX_PROMPT_LEN) {
    return { error: '方案内容过长，无法分析' };
  }

  const quota = await checkAndConsumeQuota(uid);
  if (quota.error) return { error: quota.error };

  try {
    const systemPrompt =
      mode === 'reliability'
        ? RELIABILITY_SYSTEM_PROMPT
        : mode === 'parse'
        ? PARSE_SYSTEM_PROMPT
        : SYSTEM_PROMPT;
    const r = await callDeepSeek(apiKey, [
      { role: 'system', content: systemPrompt },
      { role: 'user', content: prompt },
    ]);
    return { content: r.content, usage: r.usage, agentVersion: AGENT_VERSION };
  } catch (e) {
    return { error: e && e.message ? e.message : String(e) };
  }
};

// 导出纯函数供本地 Node.js 合成样例测试
exports._test = {
  AGENT_DAILY_TOKEN_LIMIT,
  DONATOR_AGENT_DAILY_TOKEN_LIMIT,
  AGENT_RESERVE_PARSE_TOKENS,
  AGENT_RESERVE_EXPLAIN_TOKENS,
  getAgentDailyTokenLimit,
  resolveUsedTokens,
  buildAgentQuotaError,
  checkAndReserveAgentTokens,
  reconcileAgentTokens,
  extractPriceFromSnippet,
  modelStrictlyMatches,
  parseRamSpec,
  ramStrictlyMatches,
  buildSearchQuery,
  isWithinPriceBand,
  supportsThinkingSwitch,
  sanitizeChatRecord,
  stripUnsafeKeys,
  isCatalogItemId,
  quoteCacheDocId,
  parseDocRow,
  isEnabledFlag,
  isDisabledFlag,
  resolveDonatorStatus,
  isDonator,
};
