import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../agent/agent_chat_models.dart';
import '../cloud/auth_service.dart';
import '../utils/json_safe.dart';

/// 本地持久化 AI 装机历史对话与离线删除墓碑，按账号 uid 隔离防止同设备换号串传
class AgentChatStore {
  AgentChatStore({this.scopeUid});

  static const _legacyThreadsKey = 'agent_chat_threads_v1';
  static const _legacyPendingDeleteKey = 'agent_chat_pending_delete_v1';
  static const int kMaxLocalThreads = 20;

  /// 指定归属 uid；留空时自动跟随当前登录账号，未登录使用独立游客空间
  final String? scopeUid;

  String get _scopeToken {
    final raw = (scopeUid ?? AuthService.instance.uid ?? '').trim();
    if (raw.isEmpty) return 'guest';
    final safe = raw.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return safe.isEmpty ? 'guest' : 'u_$safe';
  }

  String get _threadsKey => '${_legacyThreadsKey}_$_scopeToken';
  String get _pendingDeleteKey => '${_legacyPendingDeleteKey}_$_scopeToken';

  /// 一次性迁移旧版未分账号的本地数据并清理旧键，避免后续其他账号继承
  Future<void> _migrateLegacyIfNeeded(SharedPreferences prefs) async {
    final legacyThreads = prefs.getString(_legacyThreadsKey);
    if (legacyThreads != null && legacyThreads.isNotEmpty) {
      if ((prefs.getString(_threadsKey) ?? '').isEmpty) {
        await prefs.setString(_threadsKey, legacyThreads);
      }
      await prefs.remove(_legacyThreadsKey);
    }
    final legacyDeletes = prefs.getString(_legacyPendingDeleteKey);
    if (legacyDeletes != null && legacyDeletes.isNotEmpty) {
      if ((prefs.getString(_pendingDeleteKey) ?? '').isEmpty) {
        await prefs.setString(_pendingDeleteKey, legacyDeletes);
      }
      await prefs.remove(_legacyPendingDeleteKey);
    }
  }

  Future<List<AgentChatThread>> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    await _migrateLegacyIfNeeded(prefs);
    final raw = prefs.getString(_threadsKey);
    if (raw == null || raw.isEmpty) return [];
    final list = decodeMapList(raw)
        .map((e) => AgentChatThread.fromJson(e))
        .where((t) => t.messages.isNotEmpty)
        .toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  Future<void> saveAll(List<AgentChatThread> threads) async {
    final prefs = await SharedPreferences.getInstance();
    await _migrateLegacyIfNeeded(prefs);
    final trimmed = List<AgentChatThread>.from(threads)
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    if (trimmed.length > kMaxLocalThreads) {
      trimmed.removeRange(kMaxLocalThreads, trimmed.length);
    }
    final raw = jsonEncode([for (final t in trimmed) t.toJson()]);
    await prefs.setString(_threadsKey, raw);
  }

  Future<List<AgentChatThread>> upsert(AgentChatThread thread) async {
    final all = await loadAll();
    final idx = all.indexWhere((t) => t.id == thread.id);
    if (idx >= 0) {
      all[idx] = thread;
    } else {
      all.insert(0, thread);
    }
    all.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    if (all.length > kMaxLocalThreads) {
      all.removeRange(kMaxLocalThreads, all.length);
    }
    await saveAll(all);
    return all;
  }

  Future<List<AgentChatThread>> remove(String threadId) async {
    final all = await loadAll();
    all.removeWhere((t) => t.id == threadId);
    await saveAll(all);
    return all;
  }

  Future<Set<String>> loadPendingDeleteIds() async {
    final prefs = await SharedPreferences.getInstance();
    await _migrateLegacyIfNeeded(prefs);
    final raw = prefs.getString(_pendingDeleteKey);
    if (raw == null || raw.isEmpty) return <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) return decoded.whereType<String>().toSet();
    } catch (_) {}
    return <String>{};
  }

  Future<void> savePendingDeleteIds(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await _migrateLegacyIfNeeded(prefs);
    if (ids.isEmpty) {
      await prefs.remove(_pendingDeleteKey);
    } else {
      await prefs.setString(_pendingDeleteKey, jsonEncode(ids.toList()));
    }
  }

  /// 合并本地与云端历史对话：过滤墓碑，按 updatedAt 取最新，并返回需要补传云端的本地记录
  static ({
    List<AgentChatThread> merged,
    List<AgentChatThread> toUpload,
  }) mergeWithCloud({
    required List<AgentChatThread> local,
    required List<AgentChatThread> cloud,
    required Set<String> pendingDeletes,
  }) {
    final byId = <String, AgentChatThread>{};
    final cloudById = <String, AgentChatThread>{};

    for (final c in cloud) {
      if (pendingDeletes.contains(c.id) || c.messages.isEmpty) continue;
      cloudById[c.id] = c;
      byId[c.id] = c;
    }

    final toUpload = <AgentChatThread>[];
    for (final l in local) {
      if (pendingDeletes.contains(l.id) || l.messages.isEmpty) continue;
      final existing = byId[l.id];
      if (existing == null) {
        byId[l.id] = l;
        toUpload.add(l);
      } else if (l.updatedAt > existing.updatedAt ||
          (l.updatedAt == existing.updatedAt &&
              l.messages.length > existing.messages.length)) {
        byId[l.id] = l;
        toUpload.add(l);
      } else {
        // 云端记录更新时，仍保留同消息 ID 下本机已存的图片缩略图路径
        final localPathsByMsgId = <String, List<String>>{
          for (final m in l.messages)
            if (m.imagePaths.isNotEmpty) m.id: m.imagePaths,
        };
        if (localPathsByMsgId.isNotEmpty) {
          final restored = [
            for (final m in existing.messages)
              if (m.imagePaths.isEmpty && localPathsByMsgId.containsKey(m.id))
                m.copyWith(imagePaths: localPathsByMsgId[m.id])
              else
                m,
          ];
          byId[l.id] = existing.copyWith(messages: restored);
        }
      }
    }

    final merged = byId.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    if (merged.length > kMaxLocalThreads) {
      merged.removeRange(kMaxLocalThreads, merged.length);
    }
    final keepIds = merged.map((e) => e.id).toSet();
    toUpload.removeWhere((t) {
      if (!keepIds.contains(t.id)) return true;
      final c = cloudById[t.id];
      return c != null &&
          c.updatedAt == t.updatedAt &&
          c.messages.length >= t.messages.length;
    });

    return (merged: merged, toUpload: toUpload);
  }
}
