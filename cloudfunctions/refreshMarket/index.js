// DIYAss 定时锚点行情预热与多品类指数云函数（每天 08:17 / 14:17 / 21:17 北京时间运行）
// 写入全局共享 market_quotes（四轨缓存）与 market_indexes（分组对数收益指数），让前台用户 0 Token 命中

const cloudbase = require('@cloudbase/node-sdk');
const crypto = require('crypto');
const https = require('https');
const { URL } = require('url');
const market = require('./market_engine');

const app = cloudbase.init({ env: cloudbase.SYMBOL_CURRENT_ENV });

// 跨品类代表性风向标锚点池（均对应 app/lib/data/hardware_catalog.dart 真实 SKU）
const ANCHOR_GROUPS = {
  ram_ddr5: {
    highVol: true,
    track: 'new',
    items: [
      { id: 'ram_ddr5_6000_fury', category: '内存', brand: '金士顿', model: 'FURY Beast DDR5-6000 32GB（16G×2）' },
      { id: 'ram_ddr5_6400_z5', category: '内存', brand: '芝奇', model: 'Trident Z5 RGB DDR5-6400 32GB（16G×2）' },
      { id: 'ram_ddr5_6800_heijue', category: '内存', brand: '金百达', model: '黑爵 DDR5-6800 32GB（16G×2）' },
    ],
  },
  ram_ddr4: {
    highVol: true,
    track: 'new',
    items: [
      { id: 'ram_ddr4_3200_fury', category: '内存', brand: '金士顿', model: 'FURY DDR4-3200 16GB（8G×2）' },
      { id: 'ram_ddr4_3200_tiance', category: '内存', brand: '光威', model: '天策 DDR4-3200 16GB（8G×2）' },
      { id: 'ram_ddr4_3600_jbd', category: '内存', brand: '金百达', model: '银爵 DDR4-3600 32GB（16G×2）' },
    ],
  },
  gpu_new_main: {
    highVol: false,
    track: 'new',
    items: [
      { id: 'gpu_rtx5060', category: '显卡', brand: 'NVIDIA', model: 'GeForce RTX 5060' },
      { id: 'gpu_rtx5070', category: '显卡', brand: 'NVIDIA', model: 'GeForce RTX 5070' },
      { id: 'gpu_rx9070xt', category: '显卡', brand: 'AMD', model: 'Radeon RX 9070 XT' },
      { id: 'gpu_rtx4060', category: '显卡', brand: 'NVIDIA', model: 'GeForce RTX 4060' },
    ],
  },
  gpu_used_main: {
    highVol: false,
    track: 'used',
    items: [
      { id: 'gpu_rtx3060', category: '显卡', brand: 'NVIDIA', model: 'GeForce RTX 3060' },
      { id: 'gpu_rtx3060ti', category: '显卡', brand: 'NVIDIA', model: 'GeForce RTX 3060 Ti' },
      { id: 'gpu_rtx3070', category: '显卡', brand: 'NVIDIA', model: 'GeForce RTX 3070' },
      { id: 'gpu_rtx4060', category: '显卡', brand: 'NVIDIA', model: 'GeForce RTX 4060' },
    ],
  },
  gpu_salvage: {
    highVol: false,
    track: 'salvage',
    items: [
      { id: 'gpu_gtx1060_6g', category: '显卡', brand: 'NVIDIA', model: 'GeForce GTX 1060 6GB' },
      { id: 'gpu_rx580', category: '显卡', brand: 'AMD', model: 'Radeon RX 580' },
      { id: 'gpu_rx570', category: '显卡', brand: 'AMD', model: 'Radeon RX 570' },
    ],
  },
  cpu_tray_main: {
    highVol: false,
    track: 'tray',
    items: [
      { id: 'cpu_r5_7500f', category: 'CPU', brand: 'AMD', model: '锐龙 5 7500F' },
      { id: 'cpu_i5_12400f', category: 'CPU', brand: 'Intel', model: '酷睿 i5-12400F' },
      { id: 'cpu_i5_14600kf', category: 'CPU', brand: 'Intel', model: '酷睿 i5-14600KF' },
      { id: 'cpu_r7_7800x3d', category: 'CPU', brand: 'AMD', model: '锐龙 7 7800X3D' },
      { id: 'cpu_r7_9700x', category: 'CPU', brand: 'AMD', model: '锐龙 7 9700X' },
    ],
  },
  cpu_salvage: {
    highVol: false,
    track: 'salvage',
    items: [
      { id: 'cpu_e5_2666_v3', category: 'CPU', brand: 'Intel', model: '至强 E5-2666 V3' },
      { id: 'cpu_e5_2680_v4', category: 'CPU', brand: 'Intel', model: '至强 E5-2680 V4' },
      { id: 'cpu_i5_4590', category: 'CPU', brand: 'Intel', model: '酷睿 i5-4590' },
    ],
  },
  ssd_pcie4: {
    highVol: false,
    track: 'new',
    items: [
      { id: 'ssd_tiplus7100_1tb', category: '硬盘', brand: '致态', model: 'TiPlus7100 1TB' },
      { id: 'ssd_990pro_1tb', category: '硬盘', brand: '三星', model: '990 PRO 1TB' },
      { id: 'ssd_sn850x_1tb', category: '硬盘', brand: '西数', model: '黑盘 SN850X 1TB' },
      { id: 'ssd_gm7_1tb', category: '硬盘', brand: '宏碁', model: '掠夺者 GM7 1TB' },
    ],
  },
};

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
        method: options.method || 'GET',
        headers,
        timeout: options.timeout || 12000,
      },
      (res) => {
        if (redirectLeft > 0 && res.statusCode >= 300 && res.statusCode < 400 && res.headers.location) {
          res.resume();
          try {
            const next = new URL(res.headers.location, parsed);
            const nextOpts = Object.assign({}, options);
            if (next.hostname !== parsed.hostname && nextOpts.headers) {
              const cleaned = Object.assign({}, nextOpts.headers);
              delete cleaned.Authorization;
              delete cleaned.authorization;
              nextOpts.headers = cleaned;
            }
            requestText(next.toString(), nextOpts, redirectLeft - 1).then(resolve, reject);
            return;
          } catch (e) {
            reject(new Error('Invalid redirect URL'));
            return;
          }
        }
        const chunks = [];
        let total = 0;
        const maxBytes = options.maxBytes || 350 * 1024;
        res.on('data', (c) => {
          total += c.length;
          if (total <= maxBytes) chunks.push(c);
        });
        res.on('end', () =>
          resolve({ statusCode: res.statusCode || 0, text: Buffer.concat(chunks).toString('utf8') })
        );
      }
    );
    req.on('timeout', () => req.destroy(new Error('timeout')));
    req.on('error', reject);
    if (body !== null) req.write(body);
    req.end();
  });
}

function getCallerUid() {
  try {
    const info = app.auth().getUserInfo();
    const v = info && (info.uid || info.customUserId || info.openId);
    return v ? String(v).trim() : '';
  } catch (e) {
    return '';
  }
}

function timingSafeSecretMatch(provided, expected) {
  if (!provided || !expected) return false;
  const a = Buffer.from(String(provided));
  const b = Buffer.from(String(expected));
  if (a.length !== b.length) return false;
  return crypto.timingSafeEqual(a, b);
}

// 分布式防重租约：运行中 10 分钟互斥，完成后同一时间槽 4 小时内拒绝重放（仅授权管理员显式 force:true 可重跑），DB 异常 fail-closed
async function acquireSlotLease(db, slotId, nowMs, { force = false } = {}) {
  const leaseUntil = nowMs + 10 * 60 * 1000;
  try {
    let row = null;
    try {
      const r = await db.collection('refresh_jobs').doc(slotId).get();
      row = r && r.data && r.data[0];
    } catch (e) {
      const msg = String((e && e.message) || e || '');
      if (!/not exist|document.*not found|DOCUMENT_NOT_FOUND/i.test(msg)) {
        throw e;
      }
    }
    if (row && Number(row.leaseUntil || 0) > nowMs) {
      if (row.state === 'running') return false;
      if (row.state === 'done' && !force) return false;
    }
    await db.collection('refresh_jobs').doc(slotId).set({
      slotId,
      state: 'running',
      leaseUntil,
      startedAt: nowMs,
    });
    return true;
  } catch (e) {
    return false;
  }
}

async function finishSlotLease(db, slotId, summary, nowMs) {
  try {
    await db.collection('refresh_jobs').doc(slotId).set({
      slotId,
      state: 'done',
      leaseUntil: nowMs + 4 * 3600 * 1000,
      finishedAt: nowMs,
      ...summary,
    });
  } catch (e) {}
}

// 按北京时间槽（0=早 / 1=午 / 2=晚）挑选本轮 24 个锚点目标（高频 6 + 轮换 18）
function pickRunTargets(nowMs, overrideGroups = null) {
  const bjHour = new Date(nowMs + 8 * 3600 * 1000).getUTCHours();
  const slot = bjHour < 12 ? 0 : bjHour < 18 ? 1 : 2;
  const targets = [];

  const keys = Array.isArray(overrideGroups) && overrideGroups.length
    ? overrideGroups.filter((k) => ANCHOR_GROUPS[k])
    : Object.keys(ANCHOR_GROUPS);

  // 高波动组（DDR4 / DDR5）每轮全刷
  for (const gKey of keys) {
    const g = ANCHOR_GROUPS[gKey];
    if (!g.highVol) continue;
    for (const item of g.items) {
      targets.push({ ...item, group: gKey, track: g.track });
    }
  }

  // 其余分组按时间槽轮流覆盖，保证 24h 内全组刷新
  const normalKeys = keys.filter((k) => !ANCHOR_GROUPS[k].highVol);
  for (let i = 0; i < normalKeys.length; i++) {
    const gKey = normalKeys[(i + slot * 2) % normalKeys.length];
    const g = ANCHOR_GROUPS[gKey];
    for (const item of g.items) {
      if (targets.length >= 24) break;
      targets.push({ ...item, group: gKey, track: g.track });
    }
    if (targets.length >= 24) break;
  }
  return { slot, targets };
}

exports.main = async (event, context) => {
  // 严格拦截客户端 SDK 直接调用，仅允许定时触发器或携带 REFRESH_ADMIN_SECRET 的管理端调用
  if (getCallerUid()) {
    return { ok: false, error: 'forbidden' };
  }
  const ev = event && typeof event === 'object' ? event : {};
  const isTimer = ev.Type === 'Timer' || ev.type === 'Timer';
  const adminSecret = String(process.env.REFRESH_ADMIN_SECRET || '').trim();
  const isAdmin = Boolean(adminSecret && timingSafeSecretMatch(ev.secret, adminSecret));
  if (!isTimer && !isAdmin) {
    return { ok: false, error: 'unauthorized' };
  }

  const apiKey = process.env.DEEPSEEK_API_KEY;
  if (!apiKey) {
    return { ok: false, error: '未配置 DEEPSEEK_API_KEY' };
  }

  const nowMs = Date.now();
  const deadline = nowMs + 48 * 1000; // 留足 12 秒安全余量，远离 60 秒云函数超时
  const db = app.database();
  const { yyyymmdd } = market.getBeijingParts(nowMs);
  const { slot, targets } = pickRunTargets(nowMs, isAdmin ? ev.groups : null);
  const slotId = `cron_${yyyymmdd}_s${slot}`;

  const locked = await acquireSlotLease(db, slotId, nowMs, {
    force: Boolean(isAdmin && ev.force === true),
  });
  if (!locked) {
    return { ok: true, skipped: true, reason: 'lease_active', slotId };
  }

  const stats = {
    slotId,
    targets: targets.length,
    updatedQuotes: 0,
    updatedIndexes: 0,
    totalTokens: 0,
    batches: 0,
    elapsedMs: 0,
    diag: {
      snippets: 0,
      scannedIds: 0,
      tagged: 0,
      accepted: 0,
      rejectedReasons: {},
      providers: {},
      via: [],
      sampleTags: [],
      sampleAccepted: [],
      sampleRejected: [],
    },
  };

  // 并发池：8 路并行拉取全部 24 个锚点的旧缓存与网页摘要（~4-5s 完成，远离控制台日志超时）
  const searchedAll = new Array(targets.length);
  let cursorIdx = 0;
  async function searchWorker() {
    while (cursorIdx < targets.length) {
      const idx = cursorIdx++;
      if (Date.now() >= deadline - 12000) break;
      const t = targets[idx];
      const docId = market.quoteCacheDocIdV2(t.id, t.category, t.model, 'CN', t.track);
      const prevPromise = db
        .collection('market_quotes')
        .doc(docId)
        .get()
        .then((r) => (r && r.data && r.data[0]) || null)
        .catch(() => null);

      const queries = market.buildTrackQueries(t, [t.track], nowMs).slice(0, 1);
      const snippets = [];
      for (const qSpec of queries) {
        if (Date.now() >= deadline - 10000) break;
        const rows = await market.fetchWebSnippetsV2(qSpec, {
          apiKey,
          timeoutMs: 3600,
          nowMs,
          requestText,
        });
        for (const row of rows) {
          const pKey = row.provider || 'web';
          stats.diag.providers[pKey] = (stats.diag.providers[pKey] || 0) + 1;
        }
        snippets.push(...rows);
      }
      const prev = await prevPromise;
      stats.diag.snippets += snippets.length;
      searchedAll[idx] = { ...t, docId, prev, snippets };
    }
  }
  await Promise.all(Array.from({ length: Math.min(8, targets.length) }, () => searchWorker()));

  // 分 2 批（每批 12 目标、最多 28 个金额 ID）并行执行 DeepSeek 严格枚举标注与并行落库
  const pairedByGroup = new Map();
  const ramPerGb = new Map();
  const batchSlices = [];
  for (let offset = 0; offset < targets.length; offset += 12) {
    const slice = searchedAll.slice(offset, offset + 12).filter(Boolean);
    if (slice.length > 0) batchSlices.push(slice);
  }
  stats.batches = batchSlices.length;

  const batchResults = await Promise.all(
    batchSlices.map(async (searched) => {
      const scanned = market.scanBatchPriceCandidates(searched, nowMs, {
        maxTargets: 12,
        maxIds: 28,
      });
      stats.diag.scannedIds += scanned.idCount;
      if (scanned.idCount === 0) return { searched, accepted: [] };

      let tagged;
      try {
        tagged = await market.runDeepSeekPriceTagger(apiKey, scanned.payload, scanned.idCount, {
          requestText,
          timeoutMs: 14000,
        });
      } catch (e) {
        stats.diag.via.push(`err:${String(e && e.message ? e.message : e).slice(0, 40)}`);
        return { searched, accepted: [] };
      }

      stats.diag.via.push(tagged.via || 'ok');
      const rawTags = Array.isArray(tagged.tags) ? tagged.tags : [];
      stats.diag.tagged += rawTags.length;
      for (const item of rawTags) {
        if (stats.diag.sampleTags.length < 6) {
          stats.diag.sampleTags.push(item);
        }
      }
      if (tagged.usage && Number(tagged.usage.total_tokens) > 0) {
        stats.totalTokens += Number(tagged.usage.total_tokens);
      }

      const validated = market.validateTaggedCandidates(rawTags, scanned.candidateMap, nowMs);
      stats.diag.accepted += validated.accepted.length;
      for (const rej of validated.rejected) {
        const rk = rej.reason || 'unknown';
        stats.diag.rejectedReasons[rk] = (stats.diag.rejectedReasons[rk] || 0) + 1;
        if (stats.diag.sampleRejected.length < 5) {
          stats.diag.sampleRejected.push({
            id: rej.idStr || '',
            reason: rk,
            code: rej.code || (typeof rej.raw === 'string' ? rej.raw : ''),
          });
        }
      }
      return { searched, accepted: validated.accepted };
    })
  );

  // 3) 聚合、并行写 market_quotes（A/B/有效 C 均按各自轨道落盘）、收集分组配对变化
  const bySkuTrack = new Map();
  for (const br of batchResults) {
    for (const obs of br.accepted) {
      const k = `${obs.sku}|${obs.track}`;
      if (!bySkuTrack.has(k)) bySkuTrack.set(k, []);
      bySkuTrack.get(k).push(obs);
    }
  }

  const writtenKeys = new Set();
  const dbWrites = [];
  for (const br of batchResults) {
    for (const t of br.searched) {
      const candidateTracks = [
        ...new Set([
          t.track,
          ...(t.track === 'salvage' ? ['used'] : t.track === 'tray' ? ['new'] : []),
        ]),
      ];
      for (const tr of candidateTracks) {
        const key = `${t.id}|${tr}`;
        if (writtenKeys.has(key)) continue;
        const obs = bySkuTrack.get(key) || [];
        if (obs.length === 0) continue;
        const docId =
          tr === t.track
            ? t.docId
            : market.quoteCacheDocIdV2(t.id, t.category, t.model, 'CN', tr);
        let rawPrev = tr === t.track ? t.prev : null;
        if (tr !== t.track) {
          try {
            const pr = await db.collection('market_quotes').doc(docId).get();
            rawPrev = (pr && pr.data && pr.data[0]) || null;
          } catch (e) {
            rawPrev = null;
          }
        }
        const prevValid =
          rawPrev &&
          rawPrev.midFen > 0 &&
          market.isWithinCapacitySanity(rawPrev.midFen, t.category, t.model, t.brand, tr) &&
          !(Number(rawPrev.engineRev || 0) < market.ENGINE_REV && rawPrev.confidence === 'C')
            ? rawPrev
            : null;
        const agg = market.aggregateObservations(obs, {
          track: tr,
          audience: 'base',
          nowMs,
          prevQuote: prevValid,
        });
        if (!agg || agg.midFen <= 0) continue;
        // 兄弟轨低置信单源不得覆盖目标轨仍新鲜的高置信缓存
        if (
          tr !== t.track &&
          prevValid &&
          (prevValid.confidence === 'A' || prevValid.confidence === 'B') &&
          agg.confidence === 'C' &&
          Number(prevValid.refreshAfter || 0) > nowMs
        ) {
          continue;
        }

        if (!agg.flags.includes('shock_pending')) {
          writtenKeys.add(key);
          dbWrites.push(
            db
              .collection('market_quotes')
              .doc(docId)
              .set({
                sku: t.id,
                category: t.category,
                model: t.model,
                ...agg,
              })
              .then(() => {
                stats.updatedQuotes++;
                if (stats.diag.sampleAccepted.length < 6) {
                  stats.diag.sampleAccepted.push({
                    sku: t.id,
                    track: tr,
                    midYuan: Math.round(agg.midFen / 100),
                    lowYuan: Math.round(agg.lowFen / 100),
                    highYuan: Math.round(agg.highFen / 100),
                    confidence: agg.confidence,
                    samples: agg.samples,
                  });
                }
              })
              .catch(() => {})
          );

          if (tr === t.track && prevValid) {
            if (!pairedByGroup.has(t.group)) pairedByGroup.set(t.group, []);
            pairedByGroup.get(t.group).push({
              sku: t.id,
              prevFen: Number(prevValid.midFen),
              currFen: Number(agg.midFen),
            });
          }

          if (t.category === '内存' && tr === 'new') {
            const rs = market.parseRamSpec(t.model, t.brand);
            if (rs.ddr && !rs.isEcc && rs.totalGb && rs.totalGb >= 8) {
              if (!ramPerGb.has(rs.ddr)) ramPerGb.set(rs.ddr, []);
              ramPerGb.get(rs.ddr).push(Math.round(agg.midFen / rs.totalGb));
            }
          }
        }
      }
    }
  }
  if (dbWrites.length > 0) {
    await Promise.allSettled(dbWrites);
  }

  // 4) 更新分组行情指数（配对对数收益中位数）与兼容版 DDR4/DDR5 内存指数
  const indexWrites = [];
  for (const [group, pairs] of pairedByGroup.entries()) {
    indexWrites.push(
      (async () => {
        let prevIdx = null;
        try {
          const r = await db.collection('market_indexes').doc(group).get();
          prevIdx = r && r.data && r.data[0];
        } catch (e) {}
        const nextIdx = market.computeIndexUpdate(prevIdx, pairs, nowMs);
        if (!nextIdx) return;
        try {
          await db.collection('market_indexes').doc(group).set({
            group,
            ...nextIdx,
            updatedAt: nowMs,
          });
          stats.updatedIndexes++;
        } catch (e) {}
      })()
    );
  }

  for (const [ddr, vals] of ramPerGb.entries()) {
    if (vals.length < 2) continue;
    vals.sort((a, b) => a - b);
    const mid = vals[Math.floor(vals.length / 2)];
    const low = vals[0];
    const high = vals[vals.length - 1];
    indexWrites.push(
      db
        .collection('market_quotes')
        .doc(`q_ramidx_${ddr}_CN_new`)
        .set({
          perGbFen: mid,
          lowPerGbFen: low,
          highPerGbFen: high,
          confPct: vals.length >= 3 ? 85 : 76,
          samples: vals.length,
          source: 'web',
          updatedAt: nowMs,
        })
        .catch(() => {})
    );
  }
  if (indexWrites.length > 0) {
    await Promise.allSettled(indexWrites);
  }

  stats.elapsedMs = Date.now() - nowMs;
  const leaseSummary = {
    slotId: stats.slotId,
    targets: stats.targets,
    updatedQuotes: stats.updatedQuotes,
    updatedIndexes: stats.updatedIndexes,
    totalTokens: stats.totalTokens,
    batches: stats.batches,
    elapsedMs: stats.elapsedMs,
  };
  await finishSlotLease(db, slotId, leaseSummary, Date.now());
  return isAdmin ? { ok: true, ...stats } : { ok: true, ...leaseSummary };
};

exports._test = {
  ANCHOR_GROUPS,
  pickRunTargets,
};
