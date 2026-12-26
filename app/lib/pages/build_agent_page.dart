import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui show ImageFilter;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../agent/agent_chat_models.dart';
import '../agent/agent_controller.dart';
import '../agent/agent_models.dart';
import '../agent/plan_diff.dart';
import '../agent/plan_ranker.dart';
import '../ai/build_agent.dart' show AgentUpgradeRequiredException;
import '../analysis/compat_check.dart';
import '../analysis/hardware_resolver.dart';
import '../analysis/radar_axis.dart';
import '../analysis/value_index.dart' show findSpec;
import '../cloud/auth_service.dart';
import '../cloud/cloud_sync.dart';
import '../data/hardware_library.dart';
import '../models/build_plan.dart';
import '../models/hardware_spec.dart';
import '../storage/agent_chat_store.dart';
import '../storage/build_plan_store.dart';
import '../storage/hardware_store.dart';
import '../storage/market_price_store.dart';
import '../theme/app_theme.dart';
import '../utils/category_icons.dart';
import '../utils/copy_model.dart';
import 'radar_chart_page.dart';

/// AI 装机对话页：多轮对话式选配、本地与云端历史同步、液态玻璃方案对比
class BuildAgentPage extends StatefulWidget {
  const BuildAgentPage({
    super.key,
    this.gateway,
    this.initialPrompt,
    this.imagePicker,
    this.ocrExtractor,
  });

  /// 测试注入模拟网关；默认走云端 aiChat
  final AgentCloudGateway? gateway;

  /// 从首页快捷入口进入时自动提交的初始需求
  final String? initialPrompt;

  /// 测试注入选图器；默认调用系统相册/相机
  final Future<List<String>> Function(ImageSource source, int maxCount)?
      imagePicker;

  /// 测试注入 OCR 提取器；默认调用本机 ML Kit 中文识别
  final Future<String> Function(String path)? ocrExtractor;

  @override
  State<BuildAgentPage> createState() => _BuildAgentPageState();
}

class _BuildAgentPageState extends State<BuildAgentPage>
    with TickerProviderStateMixin {
  static const _quickPrompts = [
    '预算 6000，2K 玩黑神话和 3A 单机',
    '预算 4500，高帧率打 CS2 和无畏契约',
    '预算 9000，4K 视频剪辑兼顾游戏',
    '预算 2500，静音核显办公家用',
    '预算 500，垃圾佬图拉丁神机',
    '预算 12000，4K 游戏加本地 AI 绘图',
  ];

  static const _quickFollowUps = [
    '更激进',
    '换 N 卡',
    '换 A 卡',
    '降 500 预算',
    '内存换 32G',
    '不要水冷',
    '显卡可二手',
    'CPU走散片',
    'CPU 不动',
    '换回上一套',
  ];

  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _chatStore = AgentChatStore();
  final _latestUserKey = GlobalKey();
  late final AnimationController _tweaksCtrl;
  late final AnimationController _moreMenuCtrl;
  late final AnimationController _historyCtrl;
  late final CurvedAnimation _historyMotion;

  List<HardwareSpec> _library = [];
  AgentController? _controller;
  Future<void>? _initFuture;
  String? _activeAuthUid;
  late AgentSessionState _session =
      AgentSessionState(sessionId: AgentController.newSessionId());

  static const int _kMaxChatImages = 3;

  final List<AgentChatMessage> _messages = [];
  final List<String> _pendingImages = [];
  List<AgentChatThread> _history = [];
  Set<String> _pendingDeletes = {};
  int _threadCreatedAt = DateTime.now().millisecondsSinceEpoch;
  String _threadTitle = '';

  bool _loadingLib = true;
  bool _running = false;
  bool _pickingImages = false;
  bool _saving = false;
  bool _syncingHistory = false;
  bool _enableAiExplain = false;
  bool _tweaksExpanded = false;
  bool _moreMenuOpen = false;
  bool _historyOpen = false;
  bool _initialSubmitted = false;
  String? _managedImageDirPath;

  String _thinkingStage = '正在思考回复';
  int _prevPlanIdx = 0;
  String? _streamingMsgId;

  // 本地按方案签名缓存雷达计算，避免滚动对话列表时重复运算
  final Map<String, RadarSummary> _radarCache = {};

  @override
  void initState() {
    super.initState();
    _activeAuthUid = AuthService.instance.uid;
    AuthService.instance.addListener(_onAuthChanged);
    _tweaksCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      reverseDuration: const Duration(milliseconds: 180),
    )..addStatusListener((status) {
        if (status == AnimationStatus.dismissed && mounted) {
          setState(() {});
        }
      });
    _moreMenuCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      reverseDuration: const Duration(milliseconds: 160),
    )..addStatusListener((status) {
        if (status == AnimationStatus.dismissed && mounted) {
          setState(() {});
        }
      });
    _historyCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      reverseDuration: const Duration(milliseconds: 240),
    )..addStatusListener((status) {
        if (status == AnimationStatus.dismissed && mounted) {
          setState(() => _historyOpen = false);
        }
      });
    _historyMotion = CurvedAnimation(
      parent: _historyCtrl,
      curve: kGlassMotionCurve,
      reverseCurve: kGlassReverseCurve,
    );
    _initController();
  }

  @override
  void dispose() {
    _clearPendingImages(deleteFiles: true);
    AuthService.instance.removeListener(_onAuthChanged);
    _historyMotion.dispose();
    _historyCtrl.dispose();
    _moreMenuCtrl.dispose();
    _tweaksCtrl.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _onAuthChanged() async {
    final nextUid = AuthService.instance.uid;
    if (nextUid == _activeAuthUid) return;
    _activeAuthUid = nextUid;
    final localHistory = await _chatStore.loadAll();
    final pendingDeletes = await _chatStore.loadPendingDeleteIds();
    if (!mounted) return;
    setState(() {
      _history = localHistory;
      _pendingDeletes = pendingDeletes;
    });
    if (widget.gateway == null && AuthService.instance.isLoggedIn) {
      _syncHistoryFromCloud(silent: true);
    }
  }

  void _setTweaksExpanded(bool open, {bool instant = false}) {
    if (_tweaksExpanded == open && !instant) return;
    if (open) _setMoreMenuOpen(false, instant: true);
    setState(() => _tweaksExpanded = open);
    if (instant) {
      _tweaksCtrl.value = open ? 1.0 : 0.0;
    } else if (open) {
      _tweaksCtrl.forward();
    } else {
      _tweaksCtrl.reverse();
    }
  }

  void _setMoreMenuOpen(bool open, {bool instant = false}) {
    if (_moreMenuOpen == open && !instant) return;
    if (open) {
      FocusScope.of(context).unfocus();
      _setTweaksExpanded(false, instant: true);
    }
    setState(() => _moreMenuOpen = open);
    if (instant) {
      _moreMenuCtrl.value = open ? 1.0 : 0.0;
    } else if (open) {
      _moreMenuCtrl.forward();
    } else {
      _moreMenuCtrl.reverse();
    }
  }

  void _setHistoryOpen(bool open) {
    if (open) {
      FocusScope.of(context).unfocus();
      _setTweaksExpanded(false, instant: true);
      _setMoreMenuOpen(false, instant: true);
      if (widget.gateway == null &&
          AuthService.instance.isLoggedIn &&
          !_syncingHistory) {
        _syncHistoryFromCloud(silent: true);
      }
      setState(() => _historyOpen = true);
      _historyCtrl.forward();
    } else {
      _historyCtrl.reverse();
    }
  }

  Future<void> _initController() => _initFuture ??= _doInitController();

  Future<void> _doInitController() async {
    await MarketPriceStore.instance.init();
    final lib = await loadHardwareLibrary();
    final items = await HardwareStore().loadAll();
    final localHistory = await _chatStore.loadAll();
    final pendingDeletes = await _chatStore.loadPendingDeleteIds();
    final userPrices = <String, double>{};
    for (final it in items) {
      if (it.price > 0) {
        userPrices['${it.category}|${it.model}'] = it.price;
      }
    }
    if (!mounted) return;
    final ctrl = AgentController(
      library: lib,
      userPrices: userPrices,
      initialQuotes: MarketPriceStore.instance.skuQuotes,
      initialTrackQuotes: MarketPriceStore.instance.trackQuotes,
      initialRamRates: MarketPriceStore.instance.ramRates,
      initialMarketIndexes: MarketPriceStore.instance.marketIndexes,
      gateway: widget.gateway,
      offloadSearch: widget.gateway == null,
    );
    setState(() {
      _library = lib;
      _controller = ctrl;
      _history = localHistory;
      _pendingDeletes = pendingDeletes;
      _loadingLib = false;
    });

    // 后台静默同步近期行情与云端历史对话，不打断界面
    if (MarketPriceStore.instance.isRamIndexStale &&
        (widget.gateway != null || AuthService.instance.isLoggedIn)) {
      _syncRamSilent();
    }
    if (widget.gateway == null && AuthService.instance.isLoggedIn) {
      _syncHistoryFromCloud(silent: true);
    }

    if (!_initialSubmitted &&
        widget.initialPrompt != null &&
        widget.initialPrompt!.trim().isNotEmpty) {
      _initialSubmitted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _submit(widget.initialPrompt);
      });
    }
  }

  Future<void> _syncRamSilent() async {
    final ctrl = _controller;
    if (ctrl == null) return;
    try {
      await ctrl.syncRamMarket(forceRefresh: false);
    } catch (_) {}
  }

  /// 拉取云端 AI 历史对话并与本地双向合并，同时补删离线墓碑
  Future<void> _syncHistoryFromCloud({bool silent = false}) async {
    if (_syncingHistory) return;
    if (!AuthService.instance.isLoggedIn) {
      if (!silent) _snack('登录后即可云端同步 AI 对话记录');
      return;
    }
    setState(() => _syncingHistory = true);
    try {
      for (final delId in _pendingDeletes.toList()) {
        try {
          final ok = await CloudSync.deleteAgentChat(delId);
          if (ok) _pendingDeletes.remove(delId);
        } catch (_) {}
      }
      await _chatStore.savePendingDeleteIds(_pendingDeletes);

      final cloud = await CloudSync.downloadAgentChats();
      if (!mounted) return;
      if (cloud == null) {
        if (!silent) _snack('云端记录已保存在本机，云服务就绪后自动同步');
        return;
      }

      final local = await _chatStore.loadAll();
      final res = AgentChatStore.mergeWithCloud(
        local: local,
        cloud: cloud,
        pendingDeletes: _pendingDeletes,
      );
      await _chatStore.saveAll(res.merged);
      if (!mounted) return;
      setState(() => _history = res.merged);

      for (final up in res.toUpload) {
        try {
          await CloudSync.uploadAgentChat(up);
        } catch (_) {}
      }

      if (!silent) _snack('已同步 ${res.merged.length} 条对话记录');
    } catch (_) {
      if (!silent && mounted) _snack('同步失败，稍后再试');
    } finally {
      if (mounted) setState(() => _syncingHistory = false);
    }
  }

  Future<void> _persistCurrentThread() async {
    if (_messages.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final title = _threadTitle.isNotEmpty
        ? _threadTitle
        : _deriveThreadTitle(_messages);
    _threadTitle = title;
    final thread = AgentChatThread(
      id: _session.sessionId,
      title: title,
      createdAt: _threadCreatedAt,
      updatedAt: now,
      messages: List<AgentChatMessage>.from(_messages),
      session: _session,
    );
    final updated = await _chatStore.upsert(thread);
    if (mounted) setState(() => _history = updated);

    // 云端上传放到后台静默执行，避免弱网阻塞本地自动滚动与下一轮输入
    if (widget.gateway == null && AuthService.instance.isLoggedIn) {
      _uploadThreadInBackground(thread);
    }
  }

  Future<void> _uploadThreadInBackground(AgentChatThread thread) async {
    try {
      await CloudSync.uploadAgentChat(thread);
    } catch (_) {}
  }

  String _deriveThreadTitle(List<AgentChatMessage> msgs) {
    for (final m in msgs) {
      if (m.isUser && m.text.trim().isNotEmpty) {
        final t = m.text.trim().replaceAll('\n', ' ');
        return t.length > 26 ? '${t.substring(0, 26)}…' : t;
      }
      if (m.isUser && m.hasImages) {
        return '图片硬件分析';
      }
    }
    return 'AI 装机对话';
  }

  void _startNewChat() {
    if (_running) return;
    _tweaksCtrl.value = 0;
    _clearPendingImages(deleteFiles: true);
    setState(() {
      _session = AgentSessionState(sessionId: AgentController.newSessionId());
      _messages.clear();
      _threadCreatedAt = DateTime.now().millisecondsSinceEpoch;
      _threadTitle = '';
      _tweaksExpanded = false;
      _prevPlanIdx = 0;
      _streamingMsgId = null;
    });
  }

  void _openHistoryThread(AgentChatThread thread) {
    if (_running) return;
    _tweaksCtrl.value = 0;
    _clearPendingImages(deleteFiles: true);
    setState(() {
      _session = thread.session;
      _messages
        ..clear()
        ..addAll(thread.messages);
      _threadCreatedAt = thread.createdAt;
      _threadTitle = thread.title;
      _tweaksExpanded = false;
      _prevPlanIdx = 0;
      _streamingMsgId = null;
    });
    _scrollToBottom();
  }

  Future<String?> _ensureManagedImageDirPath() async {
    if (_managedImageDirPath != null) return _managedImageDirPath;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/agent_chat_images');
      _managedImageDirPath = _normalizeFsPath(dir.absolute.path);
      return _managedImageDirPath;
    } catch (_) {
      return null;
    }
  }

  static String _normalizeFsPath(String p) =>
      p.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '').toLowerCase();

  bool _isManagedChatImage(String path) {
    if (path.isEmpty || path.contains('..')) return false;
    final managed = _managedImageDirPath;
    if (managed != null) {
      final norm = _normalizeFsPath(File(path).absolute.path);
      return norm.startsWith('$managed/') &&
          !norm.substring(managed.length + 1).contains('/');
    }
    return false;
  }

  void _clearPendingImages({required bool deleteFiles}) {
    if (_pendingImages.isEmpty) return;
    final copy = List<String>.from(_pendingImages);
    _pendingImages.clear();
    if (!deleteFiles) return;
    for (final p in copy) {
      if (!_isManagedChatImage(p)) continue;
      try {
        final f = File(p);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }

  Future<void> _deleteThreadImageFiles(AgentChatThread thread) async {
    await _ensureManagedImageDirPath();
    for (final m in thread.messages) {
      for (final p in m.imagePaths) {
        if (!_isManagedChatImage(p)) continue;
        try {
          final f = File(p);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> _deleteHistoryThread(AgentChatThread thread) async {
    final updated = await _chatStore.remove(thread.id);
    _pendingDeletes.add(thread.id);
    await _chatStore.savePendingDeleteIds(_pendingDeletes);
    await _deleteThreadImageFiles(thread);
    if (!mounted) return;
    final isDeletingCurrent = _session.sessionId == thread.id;
    if (isDeletingCurrent) {
      _tweaksCtrl.value = 0;
      _clearPendingImages(deleteFiles: true);
    }
    setState(() {
      _history = updated;
      if (isDeletingCurrent) {
        _session = AgentSessionState(sessionId: AgentController.newSessionId());
        _messages.clear();
        _threadCreatedAt = DateTime.now().millisecondsSinceEpoch;
        _threadTitle = '';
        _tweaksExpanded = false;
        _streamingMsgId = null;
      }
    });
    if (widget.gateway == null && AuthService.instance.isLoggedIn) {
      try {
        final ok = await CloudSync.deleteAgentChat(thread.id);
        if (ok) {
          _pendingDeletes.remove(thread.id);
          await _chatStore.savePendingDeleteIds(_pendingDeletes);
        }
      } catch (_) {}
    }
  }

  void _openHistorySheet() => _setHistoryOpen(true);

  int get _latestPlanMsgIndex {
    for (var i = _messages.length - 1; i >= 0; i--) {
      if (!_messages[i].isUser && _messages[i].hasPlans) return i;
    }
    return -1;
  }

  AgentChatMessage? get _latestPlanMessage {
    final idx = _latestPlanMsgIndex;
    return idx >= 0 ? _messages[idx] : null;
  }

  Future<String> _persistPickedImage(String srcPath, int seq) async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/agent_chat_images');
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      _managedImageDirPath = _normalizeFsPath(dir.absolute.path);
      final lower = srcPath.toLowerCase();
      final ext = lower.endsWith('.png')
          ? 'png'
          : lower.endsWith('.webp')
              ? 'webp'
              : 'jpg';
      final dst =
          '${dir.path}/img_${DateTime.now().millisecondsSinceEpoch}_$seq.$ext';
      await File(srcPath).copy(dst);
      return dst;
    } catch (_) {
      return srcPath;
    }
  }

  Future<void> _pickChatImages(ImageSource source) async {
    if (_running || _pickingImages) return;
    final remaining = _kMaxChatImages - _pendingImages.length;
    if (remaining <= 0) {
      _snack('单次最多上传 $_kMaxChatImages 张图片');
      return;
    }
    _pickingImages = true;
    final originSessionId = _session.sessionId;
    if (_tweaksExpanded) _setTweaksExpanded(false);
    if (_moreMenuOpen) _setMoreMenuOpen(false, instant: true);

    List<String> pickedPaths = const [];
    try {
      if (widget.imagePicker != null) {
        pickedPaths = await widget.imagePicker!(source, remaining);
      } else {
        final picker = ImagePicker();
        if (source == ImageSource.gallery && remaining > 1) {
          final files = await picker.pickMultiImage(
            maxWidth: 1280,
            maxHeight: 1280,
            imageQuality: 78,
            limit: remaining,
          );
          pickedPaths = [for (final f in files) f.path];
        } else {
          final file = await picker.pickImage(
            source: source,
            maxWidth: 1280,
            maxHeight: 1280,
            imageQuality: 78,
          );
          if (file != null) pickedPaths = [file.path];
        }
      }
      if (!mounted || pickedPaths.isEmpty || _session.sessionId != originSessionId) {
        return;
      }
      final liveRemaining = _kMaxChatImages - _pendingImages.length;
      if (liveRemaining <= 0) return;
      final persisted = <String>[];
      for (var i = 0; i < pickedPaths.length && persisted.length < liveRemaining; i++) {
        final p = pickedPaths[i].trim();
        if (p.isEmpty) continue;
        persisted.add(
          widget.imagePicker != null ? p : await _persistPickedImage(p, i),
        );
      }
      if (!mounted || persisted.isEmpty) return;
      if (_session.sessionId != originSessionId) {
        for (final p in persisted) {
          if (_isManagedChatImage(p)) {
            try {
              final f = File(p);
              if (f.existsSync()) f.deleteSync();
            } catch (_) {}
          }
        }
        return;
      }
      setState(() {
        _pendingImages.addAll(persisted);
      });
    } catch (_) {
      if (mounted) _snack('读取图片失败，请检查相册或相机权限');
    } finally {
      _pickingImages = false;
    }
  }

  void _removePendingImageAt(int idx) {
    if (idx < 0 || idx >= _pendingImages.length) return;
    final removed = _pendingImages.removeAt(idx);
    setState(() {});
    if (_isManagedChatImage(removed)) {
      try {
        final f = File(removed);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }

  Future<void> _submit([String? preset]) async {
    final text = (preset ?? _input.text).trim();
    final attachedImages = preset == null
        ? List<String>.from(_pendingImages)
        : const <String>[];
    if ((text.isEmpty && attachedImages.isEmpty) || _running) return;

    FocusScope.of(context).unfocus();
    _setMoreMenuOpen(false, instant: true);
    _input.clear();

    if (_loadingLib || _controller == null) {
      setState(() => _running = true);
      await _initController();
      if (!mounted || _controller == null) {
        if (mounted) setState(() => _running = false);
        return;
      }
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    if (_messages.isEmpty) {
      _threadCreatedAt = now;
      _threadTitle = '';
    }
    final userMsg = AgentChatMessage(
      id: 'u_$now',
      role: 'user',
      text: text,
      imagePaths: attachedImages,
      imageCount: attachedImages.length,
      createdAt: now,
    );

    _setTweaksExpanded(false);
    setState(() {
      _pendingImages.clear();
      _messages.add(userMsg);
      _running = true;
      _thinkingStage =
          attachedImages.isNotEmpty ? '正在识别与分析图片' : '正在思考回复';
      _streamingMsgId = null;
    });
    _scrollToBottom();

    try {
      final res = attachedImages.isNotEmpty
          ? await _controller!.handleImageMessage(
              imagePaths: attachedImages,
              text: text,
              session: _session,
              turnId: userMsg.id,
              ocrExtractor: widget.ocrExtractor,
              onTrace: (step) {
                if (!mounted) return;
                setState(() => _thinkingStage = _stageCopyFor(step.kind));
              },
            )
          : await _controller!.handleMessage(
              text: text,
              session: _session,
              turnId: userMsg.id,
              enableAiExplain: _enableAiExplain,
              enableCloudQuotes:
                  widget.gateway != null || AuthService.instance.isLoggedIn,
              onTrace: (step) {
                if (!mounted) return;
                setState(() => _thinkingStage = _stageCopyFor(step.kind));
              },
            );
      if (!mounted) return;

      final snapshots = [
        for (final p in res.plans) AgentPlanSnapshot.fromRanked(p),
        ...res.importedSnapshots,
      ];
      final replyText =
          (res.chatReply != null && res.chatReply!.trim().isNotEmpty)
              ? res.chatReply!
              : snapshots.isNotEmpty
                  ? (res.explanation?.why.isNotEmpty == true
                      ? res.explanation!.why
                      : '已按你的要求整理好 ${snapshots.length} 套配置方案')
                  : (res.clarification ??
                      res.shortfallHint ??
                      '想配电脑的话告诉我预算和用途就行，也可以直接问我硬件问题');
      final tradeNote = snapshots.isNotEmpty ? (res.explanation?.trade ?? '') : '';
      final stepLines = [
        for (final t in res.traces) '${t.title}  ${t.detail}',
      ];

      final assistantMsg = AgentChatMessage(
        id: 'a_${DateTime.now().microsecondsSinceEpoch}',
        role: 'assistant',
        text: replyText,
        tradeNote: tradeNote,
        plans: snapshots,
        selectedPlanIdx: 0,
        steps: stepLines,
        reasoning: res.reasoningSteps,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      );

      setState(() {
        _session = res.session;
        _messages.add(assistantMsg);
        _prevPlanIdx = 0;
        _streamingMsgId = assistantMsg.id;
        _running = false;
      });
      await _persistCurrentThread();
      if (!mounted) return;
      if (snapshots.isNotEmpty) {
        _scrollToLatestTurn();
      } else {
        _scrollToBottom();
      }
    } catch (e) {
      if (!mounted) return;
      final errMsg = AgentChatMessage(
        id: 'e_${DateTime.now().microsecondsSinceEpoch}',
        role: 'assistant',
        text: _friendlyError(e),
        createdAt: DateTime.now().millisecondsSinceEpoch,
      );
      setState(() {
        _running = false;
        _messages.add(errMsg);
        _streamingMsgId = errMsg.id;
      });
      await _persistCurrentThread();
      if (!mounted) return;
      _scrollToBottom();
    }
  }

  String _stageCopyFor(TraceStepKind kind) {
    switch (kind) {
      case TraceStepKind.parse:
        return '正在理解你的装机需求';
      case TraceStepKind.vision:
        return '正在识别与分析图片';
      case TraceStepKind.catalog:
        return '正在检索本地硬件库';
      case TraceStepKind.optimize:
        return '正在校验兼容与六维均衡';
      case TraceStepKind.quotes:
        return '正在核对近期参考价';
      case TraceStepKind.explain:
        return '正在整理搭配理由';
      case TraceStepKind.done:
        return '正在生成推荐配置';
    }
  }

  String _friendlyError(Object e) {
    if (e is AgentUpgradeRequiredException) {
      return '云端服务升级中，快捷模板和常见微调仍可直接使用';
    }
    final s = e.toString().replaceFirst('Exception: ', '');
    if (s.contains('登录')) {
      return '自由对话和复杂需求需先在「我的」页登录，未登录时也可以直接说预算和用途（如 6000 元 2K 玩 3A）来配单';
    }
    if (s.contains('次数已用完') ||
        s.contains('额度已用完') ||
        s.contains('额度上限') ||
        s.contains('已达上限')) {
      return s;
    }
    if (s.contains('SocketException') ||
        s.contains('Connection') ||
        s.contains('网络') ||
        s.contains('timeout') ||
        s.contains('超时')) {
      return '网络连接不稳定，请稍后重试';
    }
    if (s.contains('401') ||
        s.contains('402') ||
        s.contains('Key') ||
        s.contains('余额') ||
        s.contains('FUNCTION')) {
      return 'AI 暂时不可用，请稍后再试';
    }
    return s.length > 56 ? '回复暂时遇到点小问题，换句话再试试吧' : s;
  }

  void _selectPlanForMessage(int msgIdx, int planIdx) {
    if (msgIdx < 0 || msgIdx >= _messages.length) return;
    final msg = _messages[msgIdx];
    if (planIdx == msg.selectedPlanIdx) return;
    setState(() {
      if (msgIdx == _latestPlanMsgIndex) {
        _prevPlanIdx = msg.selectedPlanIdx;
        if (planIdx >= 0 && planIdx < msg.plans.length) {
          _session = _session.withMemory(currentPlan: msg.plans[planIdx].plan);
        }
      }
      _messages[msgIdx] = msg.copyWith(selectedPlanIdx: planIdx);
    });
    _persistCurrentThread();
  }

  Future<void> _adoptPlan(AgentPlanSnapshot snap) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final store = BuildPlanStore();
      final plans = await store.loadAll();
      if (plans.length >= CloudSync.kMaxCloudPlans) {
        if (!mounted) return;
        _snack('方案数量已达上限（${CloudSync.kMaxCloudPlans} 个）');
        return;
      }

      final taken = {for (final p in plans) p.name.trim().toLowerCase()};
      final base =
          snap.plan.name.trim().isEmpty ? 'AI 智能配置' : snap.plan.name.trim();
      var name = base;
      var suffix = 2;
      while (taken.contains(name.toLowerCase())) {
        name = '$base $suffix';
        suffix++;
      }

      final saved = BuildPlan(
        name: name,
        components: Map.of(snap.plan.components),
        storages: List.of(snap.plan.storages),
        customPower: snap.plan.customPower,
      );
      plans.add(saved);
      await store.saveAll(plans);
      await store.saveCurrentId(saved.id);
      if (AuthService.instance.isLoggedIn) {
        try {
          await CloudSync.uploadPlan(saved);
        } catch (_) {}
      }
      if (!mounted) return;
      Navigator.pop(context, saved);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _openRadar(
    AgentPlanSnapshot snap, {
    required String heroPrefix,
    BuildContext? originContext,
  }) {
    Navigator.push(
      context,
      GlassPageRoute(
        originRect: rectFromContext(originContext),
        originRadius: kCardRadius,
        builder: (_) => RadarChartPage(
          plan: snap.plan,
          library: _library,
          heroPrefix: heroPrefix,
        ),
      ),
    );
  }

  RadarSummary _radarFor(BuildPlan plan) {
    if (_radarCache.length > 128) _radarCache.clear();
    final key =
        '${plan.id}_${plan.total.round()}_${plan.components.length}_${_library.length}';
    return _radarCache.putIfAbsent(
      key,
      () => computeRadarSummary(plan, _library),
    );
  }

  void _scrollToLatestTurn() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _latestUserKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.16,
          duration: const Duration(milliseconds: 260),
          curve: kGlassMotionCurve,
        );
      } else {
        _scrollToBottom();
      }
    });
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 260),
        curve: kGlassMotionCurve,
      );
    });
  }

  /// 吐词增长行高时仅在用户本来位于底部附近才轻柔跟滚，不打断手动上滑浏览
  void _followStreamBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final pos = _scroll.position;
      if (pos.maxScrollExtent - pos.pixels < 140) {
        _scroll.animateTo(
          pos.maxScrollExtent,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  String _fmt(double p) =>
      p == p.roundToDouble() ? p.toStringAsFixed(0) : p.toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final latestIdx = _latestPlanMsgIndex;
    final latestMsg = _latestPlanMessage;
    final topPlans = latestMsg?.plans ?? const <AgentPlanSnapshot>[];
    final screenW = MediaQuery.sizeOf(context).width;
    final drawerW = math.min(screenW * 0.80, 316.0);

    final hasMultiPlans = topPlans.length > 1 && !_running;
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final topChromeClearance =
        topPad + kToolbarHeight + (hasMultiPlans ? 66.0 : 0.0);
    final bottomChromeClearance =
        bottomPad + 80.0 + (_pendingImages.isNotEmpty ? 68.0 : 0.0);

    final mainScaffold = Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: _messages.isEmpty && !_running
                ? _welcomeView(
                    theme,
                    topClearance: topChromeClearance,
                    bottomClearance: bottomChromeClearance,
                  )
                : ListView.builder(
                    controller: _scroll,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    padding: EdgeInsets.fromLTRB(
                      16,
                      topChromeClearance + 10,
                      16,
                      bottomChromeClearance + 18,
                    ),
                    itemCount: _messages.length + (_running ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (_running && index == _messages.length) {
                        return _AgentThinkingView(
                          stageText: _thinkingStage,
                        );
                      }
                      final msg = _messages[index];
                      if (msg.isUser) {
                        final isLatestUser = index == _messages.length - 1 ||
                            (index == _messages.length - 2 &&
                                !_messages.last.isUser);
                        return KeyedSubtree(
                          key: isLatestUser ? _latestUserKey : null,
                          child: _userBubble(theme, msg),
                        );
                      }
                      return _assistantTurn(
                        theme,
                        msg,
                        msgIndex: index,
                        isLatestPlan: index == latestIdx,
                      );
                    },
                  ),
          ),
          // 顶部半透明渐进模糊标题栏（含多方案分段条），内容顺滑滚过其后方不割裂
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: GlassTopChrome(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: kToolbarHeight,
                    child: AppBar(
                      primary: false,
                      backgroundColor: Colors.transparent,
                      surfaceTintColor: Colors.transparent,
                      elevation: 0,
                      scrolledUnderElevation: 0,
                      title: ElementHero(
                        tag: 'hero_ai_agent_brand',
                        alignment: Alignment.centerLeft,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.auto_awesome,
                              size: 20,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'AI 装机',
                              style: theme.appBarTheme.titleTextStyle,
                            ),
                          ],
                        ),
                      ),
                      actions: [
                        IconButton(
                          onPressed: _running ? null : _openHistorySheet,
                          tooltip: '历史对话',
                          icon: const Icon(Icons.history_rounded),
                        ),
                        if (_messages.isNotEmpty && !_running)
                          IconButton(
                            onPressed: () {
                              _setMoreMenuOpen(false, instant: true);
                              _startNewChat();
                            },
                            tooltip: '新对话',
                            icon: const Icon(Icons.add_comment_outlined),
                          ),
                        IconButton(
                          onPressed: () => _setMoreMenuOpen(!_moreMenuOpen),
                          tooltip: '更多',
                          icon: Icon(
                            Icons.more_vert_rounded,
                            color: _moreMenuOpen
                                ? theme.colorScheme.primary
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (hasMultiPlans)
                    GlassSegmentedBar(
                      labels: [for (final p in topPlans) p.label],
                      subtitles: [for (final p in topPlans) '¥${p.midTotalYuan}'],
                      height: 54,
                      selectedIndex: latestMsg!.selectedPlanIdx
                          .clamp(0, topPlans.length - 1),
                      onSelected: (i) => _selectPlanForMessage(latestIdx, i),
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                    ),
                ],
              ),
            ),
          ),
          if (latestMsg != null &&
              !_running &&
              (_tweaksExpanded || !_tweaksCtrl.isDismissed)) ...[
            if (_tweaksExpanded)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => _setTweaksExpanded(false),
                ),
              ),
            Positioned(
              left: 14,
              bottom: bottomChromeClearance + 4,
              child: IgnorePointer(
                ignoring: !_tweaksExpanded,
                child: _QuickTweaksPopover(
                  animation: _tweaksCtrl,
                  commands: _quickFollowUps,
                  onSelect: (cmd) {
                    _setTweaksExpanded(false);
                    _submit(cmd);
                  },
                ),
              ),
            ),
          ],
          // 底部全透明输入托盘，卡片与消息自然潜入悬浮输入胶囊下方
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: GlassBottomChrome(
              child: _composer(theme, hasPlan: latestMsg != null && !_running),
            ),
          ),
          if (_moreMenuOpen || !_moreMenuCtrl.isDismissed) ...[
            if (_moreMenuOpen)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => _setMoreMenuOpen(false),
                ),
              ),
            Positioned(
              top: topPad + kToolbarHeight - 2,
              right: 14,
              child: IgnorePointer(
                ignoring: !_moreMenuOpen,
                child: _AgentMoreMenuPopover(
                  animation: _moreMenuCtrl,
                  enableAiExplain: _enableAiExplain,
                  isLoggedIn: AuthService.instance.isLoggedIn,
                  syncingHistory: _syncingHistory,
                  onToggleExplain: () {
                    setState(() => _enableAiExplain = !_enableAiExplain);
                  },
                  onSyncHistory: () {
                    _setMoreMenuOpen(false);
                    _syncHistoryFromCloud(silent: false);
                  },
                ),
              ),
            ),
          ],
        ],
      ),
    );

    final showDrawer = _historyOpen || !_historyCtrl.isDismissed;
    final Widget? cachedDrawer = showDrawer
        ? RepaintBoundary(
            child: _AgentHistoryDrawer(
              threads: _history,
              activeThreadId: _messages.isEmpty ? null : _session.sessionId,
              hasActiveMessages: _messages.isNotEmpty,
              isLoggedIn: AuthService.instance.isLoggedIn,
              syncing: _syncingHistory,
              onClose: () => _setHistoryOpen(false),
              onNewChat: () {
                _setHistoryOpen(false);
                _startNewChat();
              },
              onSelect: (thread) {
                _setHistoryOpen(false);
                _openHistoryThread(thread);
              },
              onDelete: (thread) => _deleteHistoryThread(thread),
              onSync: () => _syncHistoryFromCloud(silent: false),
            ),
          )
        : null;

    // 始终保持恒定根子树结构（PopScope → AnimatedBuilder → Stack），避免开关历史抽屉时卸载重建 mainScaffold
    final hasOverlayOpen = _historyOpen || _moreMenuOpen || _tweaksExpanded;
    return PopScope(
      canPop: !hasOverlayOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_moreMenuOpen) {
          _setMoreMenuOpen(false);
        } else if (_tweaksExpanded) {
          _setTweaksExpanded(false);
        } else if (_historyOpen) {
          _setHistoryOpen(false);
        }
      },
      child: AnimatedBuilder(
        animation: _historyCtrl,
        child: mainScaffold,
        builder: (context, content) {
          final t = showDrawer ? _historyMotion.value.clamp(0.0, 1.0) : 0.0;
          final pushX = drawerW * t;
          return GestureDetector(
            onHorizontalDragUpdate: showDrawer
                ? (d) {
                    if (drawerW <= 0) return;
                    _historyCtrl.value = (_historyCtrl.value + d.delta.dx / drawerW)
                        .clamp(0.0, 1.0);
                  }
                : null,
            onHorizontalDragEnd: showDrawer
                ? (d) {
                    final vx = d.velocity.pixelsPerSecond.dx;
                    if (vx < -300 || (vx <= 300 && _historyCtrl.value < 0.45)) {
                      _setHistoryOpen(false);
                    } else {
                      _historyCtrl.forward();
                    }
                  }
                : null,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Transform.translate(
                  offset: Offset(pushX, 0),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      content!,
                      if (t > 0.001)
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _setHistoryOpen(false),
                          child: ColoredBox(
                            color: Colors.black.withValues(
                              alpha: (isDark ? 0.34 : 0.16) * t,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (cachedDrawer != null)
                  Positioned(
                    left: -drawerW * (1.0 - t),
                    top: 0,
                    bottom: 0,
                    width: drawerW,
                    child: cachedDrawer,
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _welcomeView(
    ThemeData theme, {
    required double topClearance,
    required double bottomClearance,
  }) {
    final scheme = theme.colorScheme;
    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.fromLTRB(
        16,
        topClearance + 16,
        16,
        bottomClearance + 20,
      ),
      children: [
        Text(
          '说说你的预算和用途',
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '像聊天一样告诉我预算和需求，配好后还能随时继续微调',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
            height: 1.5,
          ),
        ),
        if (_history.isNotEmpty) ...[
          const SizedBox(height: 14),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _openHistorySheet,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                minimumSize: const Size(0, 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                splashFactory: NoSplash.splashFactory,
              ),
              icon: const Icon(Icons.history_rounded, size: 17),
              label: Text('查看历史对话（${_history.length}）'),
            ),
          ),
        ],
        const SizedBox(height: 20),
        Text(
          '试试这样问',
          style: theme.textTheme.labelMedium?.copyWith(
            color: scheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              for (var i = 0; i < _quickPrompts.length; i++) ...[
                if (i > 0) const Divider(indent: 16, endIndent: 16),
                GlassPressFeedback(
                  clipRadius: kCardRadius,
                  child: InkWell(
                    splashFactory: NoSplash.splashFactory,
                    highlightColor: Colors.transparent,
                    onTap: () => _submit(_quickPrompts[i]),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 13,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              _quickPrompts[i],
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            Icons.north_east_rounded,
                            size: 16,
                            color: scheme.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  void _openImagePreview(String path) {
    final file = File(path);
    if (!file.existsSync()) return;
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.90),
      builder: (ctx) => GestureDetector(
        onTap: () => Navigator.of(ctx).pop(),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: Stack(
            children: [
              Center(
                child: InteractiveViewer(
                  minScale: 0.8,
                  maxScale: 4.0,
                  child: Image.file(file, fit: BoxFit.contain),
                ),
              ),
              Positioned(
                top: MediaQuery.paddingOf(ctx).top + 8,
                right: 12,
                child: IconButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  tooltip: '关闭预览',
                  icon: const Icon(
                    Icons.close_rounded,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 右对齐轻量用户气泡：柔和主题晕色，无沉重阴影，支持附带图片预览
  Widget _userBubble(ThemeData theme, AgentChatMessage msg) {
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final maxW = MediaQuery.sizeOf(context).width * 0.78;
    final existingPaths = [
      for (final p in msg.imagePaths)
        if (File(p).existsSync()) p,
    ];
    final hasLocalImgs = existingPaths.isNotEmpty;
    final hasPlaceholder = !hasLocalImgs && msg.hasImages;

    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 14),
      child: Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxW),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Color.alphaBlend(
                scheme.primary.withValues(alpha: isDark ? 0.24 : 0.13),
                scheme.surface.withValues(alpha: isDark ? 0.56 : 0.76),
              ),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(kInnerRadius),
                topRight: Radius.circular(kInnerRadius),
                bottomLeft: Radius.circular(kInnerRadius),
                bottomRight: Radius.circular(kInnerRadius / 3),
              ),
              border: Border.all(
                color: scheme.primary.withValues(alpha: isDark ? 0.30 : 0.20),
                width: 0.75,
              ),
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                hasLocalImgs ? 10 : 14,
                hasLocalImgs ? 10 : 10,
                hasLocalImgs ? 10 : 14,
                10,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (hasLocalImgs)
                    existingPaths.length == 1
                        ? GestureDetector(
                            onTap: () => _openImagePreview(existingPaths.first),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(kInnerRadius),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 210,
                                  maxHeight: 220,
                                ),
                                child: Image.file(
                                  File(existingPaths.first),
                                  fit: BoxFit.cover,
                                  cacheWidth: 480,
                                ),
                              ),
                            ),
                          )
                        : Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            alignment: WrapAlignment.end,
                            children: [
                              for (final p in existingPaths)
                                GestureDetector(
                                  onTap: () => _openImagePreview(p),
                                  child: ClipRRect(
                                    borderRadius:
                                        BorderRadius.circular(kInnerRadius),
                                    child: SizedBox(
                                      width: 82,
                                      height: 82,
                                      child: Image.file(
                                        File(p),
                                        fit: BoxFit.cover,
                                        cacheWidth: 240,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                  if (hasPlaceholder)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.image_outlined,
                          size: 15,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          '已上传 ${msg.effectiveImageCount} 张图片',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  if (msg.text.isNotEmpty) ...[
                    if (hasLocalImgs || hasPlaceholder)
                      const SizedBox(height: 8),
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: hasLocalImgs ? 4 : 0,
                      ),
                      child: Text(
                        msg.text,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurface,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  AgentPlanSnapshot? _previousPlanBefore(int msgIndex) {
    for (var i = msgIndex - 1; i >= 0; i--) {
      if (!_messages[i].isUser && _messages[i].hasPlans) {
        return _messages[i].activePlan;
      }
    }
    return null;
  }

  /// 左对齐 AI 对话回复：正文直接排版在背景上，方案收进单张干净面板
  Widget _assistantTurn(
    ThemeData theme,
    AgentChatMessage msg, {
    required int msgIndex,
    required bool isLatestPlan,
  }) {
    final scheme = theme.colorScheme;
    final active = msg.activePlan;
    final previousSnap =
        active == null ? null : _previousPlanBefore(msgIndex);
    final planIdx = msg.plans.isEmpty
        ? 0
        : msg.selectedPlanIdx.clamp(0, msg.plans.length - 1);

    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome, size: 15, color: scheme.primary),
              const SizedBox(width: 6),
              Text(
                'AI 装机',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _StreamingReply(
            key: ValueKey('reply-${msg.id}'),
            text: msg.text,
            textStyle: theme.textTheme.bodyMedium?.copyWith(height: 1.55),
            tradeNote: msg.tradeNote,
            tradeStyle: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.45,
            ),
            animate: _streamingMsgId == msg.id,
            compact: active != null,
            onProgress: active == null ? _followStreamBottom : null,
            onCompleted: () {
              if (_streamingMsgId == msg.id) _streamingMsgId = null;
            },
          ),
          if (msg.reasoning.isNotEmpty) ...[
            const SizedBox(height: 8),
            _reasoningChainSection(
              theme,
              msg.reasoning,
              initiallyExpanded: isLatestPlan ||
                  (active == null && msgIndex == _messages.length - 1),
            ),
          ],
          if (active != null) ...[
            const SizedBox(height: 12),
            if (isLatestPlan)
              _CardReveal(
                key: ValueKey('reveal-${msg.id}'),
                animate: _streamingMsgId == msg.id,
                child: SharedAxisSwitcher(
                  index: planIdx,
                  previousIndex: _prevPlanIdx,
                  expand: false,
                  child: KeyedSubtree(
                    key: ValueKey('msg-$msgIndex-plan-$planIdx-${active.plan.id}'),
                    child: _activePlanCard(
                      theme,
                      active,
                      msgIndex: msgIndex,
                      planIdx: planIdx,
                      previousSnap: previousSnap,
                      heroPrefix: 'agent_m${msgIndex}_p$planIdx',
                    ),
                  ),
                ),
              )
            else
              _historyTurnPlanCard(
                theme,
                msg,
                active,
                previousSnap: previousSnap,
                msgIndex: msgIndex,
                heroPrefix: 'agent_m${msgIndex}_p$planIdx',
              ),
          ],
          if (isLatestPlan && msg.steps.isNotEmpty) ...[
            const SizedBox(height: 4),
            _collapsedTrace(theme, msg.steps),
          ],
        ],
      ),
    );
  }

  /// 当前轮方案单卡片：头信息 + 改动记录 + 六维验证 + 配件清单 + 底部操作整合在一层面板内，拒绝卡片套卡片
  Widget _activePlanCard(
    ThemeData theme,
    AgentPlanSnapshot snap, {
    required int msgIndex,
    required int planIdx,
    AgentPlanSnapshot? previousSnap,
    required String heroPrefix,
  }) {
    final scheme = theme.colorScheme;
    final colors = context.appColors;
    final radar = _radarFor(snap.plan);
    final diff = previousSnap == null
        ? null
        : computePlanDiff(
            before: previousSnap.plan,
            after: snap.plan,
            beforeTotalYuan: previousSnap.midTotalYuan,
            afterTotalYuan: snap.midTotalYuan,
            beforeRadar: _radarFor(previousSnap.plan),
            afterRadar: radar,
          );
    final gradeText = _gradeLabel(snap.grade, planLabel: snap.label);
    final gradeColor = _gradeColor(snap.grade, scheme, colors);
    final parts = _orderedParts(snap.plan);

    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Expanded(
                      child: TextHero(
                        tag: '${heroPrefix}_name',
                        text: snap.plan.name,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      gradeText,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: gradeColor,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      '¥${snap.midTotalYuan}',
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: scheme.primary,
                        height: 1.05,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (snap.highTotalYuan > snap.midTotalYuan) ...[
                      const SizedBox(width: 8),
                      Text(
                        '上沿约 ¥${snap.highTotalYuan}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ],
                ),
                if (snap.focusHeadline.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    snap.focusHeadline,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: radar.capAxes.any((a) => a.beatsRef)
                          ? colors.danger
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                for (final w in snap.warnings)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      w,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: w.contains('低于') ||
                                w.contains('核实') ||
                                w.contains('不兼容') ||
                                w.contains('不够') ||
                                w.contains('混插')
                            ? colors.warning
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (diff != null) ...[
            const Divider(indent: 16, endIndent: 16),
            _diffSection(theme, scheme, colors, diff),
          ],
          const Divider(indent: 16, endIndent: 16),
          Builder(
            builder: (radarCtx) => InkWell(
              onTap: () => _openRadar(
                snap,
                heroPrefix: heroPrefix,
                originContext: radarCtx,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.radar, size: 17, color: scheme.primary),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  '六维场景验证',
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (radar.hasEstimated) ...[
                                const SizedBox(width: 6),
                                Text(
                                  '含估算',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Text(
                          '完整雷达图',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Icon(
                          Icons.chevron_right,
                          size: 16,
                          color: scheme.primary,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    for (var i = 0; i < radar.capAxes.length; i++) ...[
                      if (i > 0) const SizedBox(height: 7),
                      _axisRow(theme, scheme, colors, radar.capAxes[i]),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const Divider(indent: 16, endIndent: 16),
          for (var i = 0; i < parts.length; i++) ...[
            if (i > 0) const Divider(indent: 52, endIndent: 16),
            () {
              final resolved = resolveHardware(
                parts[i].$3.category,
                parts[i].$3.model,
                _library,
                brand: parts[i].$3.brand,
              );
              return _partRow(
                theme,
                scheme,
                colors,
                slotKey: parts[i].$1,
                label: parts[i].$2,
                comp: parts[i].$3,
                meta: snap.partMeta[parts[i].$1],
                resolved: resolved,
                onSelectOption: resolved.options.isEmpty
                    ? null
                    : (opt) => _applyDisambiguationOption(
                          msgIndex: msgIndex,
                          planIdx: planIdx,
                          slotKey: parts[i].$1,
                          option: opt,
                        ),
                onCalibrate: parts[i].$1 == 'cooler'
                    ? null
                    : () => _showPriceCalibrationDialog(
                          msgIndex: msgIndex,
                          planIdx: planIdx,
                          slotKey: parts[i].$1,
                          comp: parts[i].$3,
                          meta: snap.partMeta[parts[i].$1],
                        ),
              );
            }(),
          ],
          const Divider(indent: 16, endIndent: 16),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
            child: GlassPressFeedback(
              clipRadius: kPillRadius,
              child: FilledButton.icon(
                onPressed: _saving ? null : () => _adoptPlan(snap),
                icon: const Icon(Icons.check_rounded, size: 19),
                label: Text(_saving ? '保存中…' : '采纳方案'),
                style: capsuleButtonStyle(theme),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 较上一轮方案的清晰变动记录（单层排版，不套内框）
  Widget _diffSection(
    ThemeData theme,
    ColorScheme scheme,
    AppColors colors,
    PlanDiff diff,
  ) {
    final totalDelta = diff.totalDeltaYuan;
    final totalColor = totalDelta < 0
        ? colors.success
        : totalDelta > 0
            ? colors.warning
            : scheme.onSurfaceVariant;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.compare_arrows_rounded, size: 17, color: scheme.primary),
              const SizedBox(width: 6),
              Text(
                '改动记录',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (diff.changes.isNotEmpty) ...[
                const SizedBox(width: 6),
                Text(
                  '共 ${diff.changes.length} 项',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              const Spacer(),
              Text(
                formatSignedYuan(totalDelta),
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: totalColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (!diff.hasChanges)
            Text(
              '与上一套配置一致，配件与价格未变动',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            )
          else ...[
            for (var i = 0; i < diff.changes.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _diffChangeRow(theme, scheme, colors, diff.changes[i]),
            ],
            if (diff.axisDeltas.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '能力变化',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  for (final a in diff.axisDeltas)
                    Text(
                      '${a.label} ${a.deltaPct > 0 ? '+' : ''}${a.deltaPct}%',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: a.deltaPct > 0 ? colors.success : colors.warning,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _diffChangeRow(
    ThemeData theme,
    ColorScheme scheme,
    AppColors colors,
    PlanSlotChange c,
  ) {
    final delta = c.priceDeltaYuan;
    final deltaText = delta < 0
        ? '-¥${-delta}'
        : delta > 0
            ? '+¥$delta'
            : '差价 ¥0';
    final deltaColor = delta < 0
        ? colors.success
        : delta > 0
            ? colors.warning
            : scheme.onSurfaceVariant;

    final mutedStyle = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
      decoration: TextDecoration.lineThrough,
      decorationColor: scheme.onSurfaceVariant.withValues(alpha: 0.65),
    );
    final newStyle = theme.textTheme.bodySmall?.copyWith(
      fontWeight: FontWeight.w600,
      color: scheme.onSurface,
    );

    final Widget detail;
    switch (c.kind) {
      case PlanChangeKind.replaced:
        detail = Text.rich(
          TextSpan(
            children: [
              TextSpan(text: c.beforeModel ?? '', style: mutedStyle),
              TextSpan(
                text: '  →  ',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              TextSpan(text: c.afterModel ?? '', style: newStyle),
            ],
          ),
        );
      case PlanChangeKind.added:
        detail = Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '新增  ',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.success,
                  fontWeight: FontWeight.w700,
                ),
              ),
              TextSpan(text: c.afterModel ?? '', style: newStyle),
            ],
          ),
        );
      case PlanChangeKind.removed:
        detail = Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '移除  ',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.danger,
                  fontWeight: FontWeight.w700,
                ),
              ),
              TextSpan(text: c.beforeModel ?? '', style: mutedStyle),
            ],
          ),
        );
      case PlanChangeKind.priceChanged:
        detail = Text(
          '${c.afterModel ?? ''}  ¥${c.beforePriceYuan} → ¥${c.afterPriceYuan}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              c.slotLabel,
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: scheme.primary,
              ),
            ),
            const Spacer(),
            Text(
              deltaText,
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: deltaColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        detail,
      ],
    );
  }

  /// 对话历史里的较早轮次：收紧为紧凑摘要卡片，避免多轮对话过长堆砌
  Widget _historyTurnPlanCard(
    ThemeData theme,
    AgentChatMessage msg,
    AgentPlanSnapshot snap, {
    AgentPlanSnapshot? previousSnap,
    required int msgIndex,
    required String heroPrefix,
  }) {
    final scheme = theme.colorScheme;
    final colors = context.appColors;
    final parts = _orderedParts(snap.plan);
    final diff = previousSnap == null
        ? null
        : computePlanDiff(
            before: previousSnap.plan,
            after: snap.plan,
            beforeTotalYuan: previousSnap.midTotalYuan,
            afterTotalYuan: snap.midTotalYuan,
          );
    final cpu = snap.plan['cpu']?.model ?? '';
    final gpu = snap.plan['gpu']?.model ?? '核显';
    final summaryLine = cpu.isNotEmpty ? '$cpu  $gpu' : '${parts.length} 件配置';

    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextHero(
                        tag: '${heroPrefix}_name',
                        text: snap.plan.name,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        summaryLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      if (diff != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          diff.compactSummary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: diff.totalDeltaYuan < 0
                                ? colors.success
                                : diff.hasChanges
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '¥${snap.midTotalYuan}',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: scheme.primary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          if (msg.plans.length > 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
              child: Row(
                children: [
                  for (var i = 0; i < msg.plans.length; i++)
                    TextButton(
                      onPressed: () => _selectPlanForMessage(msgIndex, i),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        minimumSize: const Size(0, 32),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        foregroundColor: i == msg.selectedPlanIdx
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                      child: Text(
                        '${msg.plans[i].label} ¥${msg.plans[i].midTotalYuan}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: i == msg.selectedPlanIdx
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: i == msg.selectedPlanIdx
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          const Divider(indent: 14, endIndent: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Row(
              children: [
                Builder(
                  builder: (btnCtx) => TextButton.icon(
                    onPressed: () => _openRadar(
                      snap,
                      heroPrefix: heroPrefix,
                      originContext: btnCtx,
                    ),
                    icon: const Icon(Icons.radar, size: 16),
                    label: const Text(
                      '雷达图',
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: _saving ? null : () => _adoptPlan(snap),
                  child: const Text('采纳此套'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 极简无框选配思维链：以细竖轨清晰展示需求拆解到硬件选型的推理过程，不套卡片框
  Widget _reasoningChainSection(
    ThemeData theme,
    List<ReasoningStep> steps, {
    required bool initiallyExpanded,
  }) {
    final scheme = theme.colorScheme;
    return GlassExpandable(
      framed: false,
      initiallyExpanded: initiallyExpanded,
      header: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.account_tree_outlined,
            size: 15,
            color: scheme.primary,
          ),
          const SizedBox(width: 6),
          Text(
            '选配思路',
            style: theme.textTheme.labelMedium?.copyWith(
              color: scheme.onSurface,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '${steps.length} 步推理',
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.only(left: 6, top: 8, bottom: 4),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.55),
                width: 1.5,
              ),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.only(left: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < steps.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  Text(
                    steps[i].title,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    steps[i].detail,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 极简无框折叠验证记录，不含任何 Token 或底层引擎信息
  Widget _collapsedTrace(ThemeData theme, List<String> steps) {
    final scheme = theme.colorScheme;
    return GlassExpandable(
      framed: false,
      header: Text(
        '寻优与验证记录',
        style: theme.textTheme.labelMedium?.copyWith(
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(2, 8, 2, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < steps.length; i++) ...[
              if (i > 0) const SizedBox(height: 6),
              Text(
                steps[i],
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _axisRow(
    ThemeData theme,
    ColorScheme scheme,
    AppColors colors,
    RadarAxis axis,
  ) {
    final pct = axis.available ? (axis.score * 100).round() : null;
    final delta = axis.deltaVsRef;
    final barColor = axis.beatsRef
        ? colors.danger
        : axis.over
            ? colors.bonus
            : scheme.primary;
    final progress = axis.available ? axis.score.clamp(0.0, 1.0) : 0.0;

    return Row(
      children: [
        SizedBox(
          width: 64,
          child: Text(
            axis.label,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: axis.beatsRef ? FontWeight.w700 : FontWeight.w500,
              color: axis.beatsRef ? colors.danger : scheme.onSurface,
            ),
          ),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(kPillRadius),
            child: SizedBox(
              height: 5,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(
                    color: scheme.outlineVariant.withValues(alpha: 0.24),
                  ),
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: progress,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: barColor,
                        borderRadius: BorderRadius.circular(kPillRadius),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 38,
          child: Text(
            pct == null ? '待测' : '$pct%',
            textAlign: TextAlign.right,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: axis.beatsRef ? colors.danger : scheme.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        SizedBox(
          width: 48,
          child: Text(
            delta == null
                ? ''
                : delta > 0
                    ? '+$delta%'
                    : '$delta%',
            textAlign: TextAlign.right,
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: axis.beatsRef ? FontWeight.w700 : FontWeight.w500,
              color: axis.beatsRef ? colors.danger : scheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }

  List<(String, String, PlanComponent)> _orderedParts(BuildPlan plan) {
    final rows = <(String, String, PlanComponent)>[];
    const order = [
      ('cpu', 'CPU'),
      ('cooler', '散热'),
      ('gpu', '显卡'),
      ('motherboard', '主板'),
      ('ram', '内存'),
      ('psu', '电源'),
      ('case', '机箱'),
    ];
    for (final (k, label) in order) {
      final c = plan[k];
      if (c != null) rows.add((k, label, c));
    }
    for (var i = 0; i < plan.storages.length; i++) {
      rows.add((i == 0 ? 'storage' : 'storage:$i', '硬盘', plan.storages[i]));
    }
    return rows;
  }

  Widget _partRow(
    ThemeData theme,
    ColorScheme scheme,
    AppColors colors, {
    required String slotKey,
    required String label,
    required PlanComponent comp,
    AgentPartPriceMeta? meta,
    ResolvedHardware? resolved,
    ValueChanged<DisambiguationOption>? onSelectOption,
    VoidCallback? onCalibrate,
  }) {
    final title =
        comp.brand.isEmpty ? comp.model : '${comp.brand} ${comp.model}';
    final showTrack = meta != null && meta.track != PriceTrack.newRetail;
    final freshness = meta?.freshnessLabel ?? '';
    final showFreshness = freshness.isNotEmpty && freshness != '参考价';
    final isLocked = freshness == '实价锁定';
    final gpuRisk = comp.category == '显卡'
        ? assessGpuReliabilityRisk(
            comp.model,
            releaseYear: resolved?.releaseYear,
          )
        : null;
    final isHighMiningGpu = gpuRisk?.tier == GpuRiskTier.highMining;
    final isRiskyGpu = gpuRisk != null && gpuRisk.isRisky;
    final isUsedOrWarn = (meta != null &&
            (meta.track == PriceTrack.used ||
                meta.track == PriceTrack.salvage ||
                freshness == '旧行情待核')) ||
        (resolved != null && (resolved.needsConfirm || resolved.isReview)) ||
        isRiskyGpu;
    final rangeValid = meta != null &&
        !isLocked &&
        meta.lowYuan > 0 &&
        meta.highYuan > meta.lowYuan &&
        (showFreshness ||
            (meta.highYuan - meta.lowYuan) >=
                math.max(20, (comp.price * 0.06).round()));

    final badge = resolved?.badgeLabel;
    final gpuRiskBadge = gpuRisk?.badge;
    final subtitleParts = <String>[
      label,
      if (showTrack) meta.track.label,
      if (showFreshness) freshness,
      ?gpuRiskBadge,
      ?badge,
    ];
    final subtitleColor = isHighMiningGpu
        ? colors.danger
        : isLocked
            ? scheme.primary
            : isUsedOrWarn
                ? colors.warning
                : scheme.onSurfaceVariant;

    final priceBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '¥${_fmt(comp.price)}',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: comp.isRefPrice ? scheme.onSurfaceVariant : scheme.primary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (onCalibrate != null) ...[
              const SizedBox(width: 3),
              Icon(
                Icons.edit_outlined,
                size: 13,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.52),
              ),
            ],
          ],
        ),
        if (rangeValid)
          Text(
            '¥${meta.lowYuan}–${meta.highYuan}',
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CategoryBadge(category: comp.category),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      subtitleParts.join('  '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: subtitleParts.length > 1
                            ? subtitleColor
                            : scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (gpuRisk != null &&
                        gpuRisk.warning != null &&
                        !(resolved?.isReview ?? false))
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          gpuRisk.warning!,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: isHighMiningGpu
                                ? colors.danger
                                : colors.warning,
                          ),
                        ),
                      ),
                    if (resolved != null &&
                        resolved.isEstimated &&
                        resolved.anchorNote != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          resolved.anchorNote!,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    else if (resolved != null &&
                        resolved.isReview &&
                        resolved.confirmPrompt != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          resolved.confirmPrompt!,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.warning,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (onCalibrate != null)
                InkWell(
                  onTap: onCalibrate,
                  borderRadius: BorderRadius.circular(kInnerRadius),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    child: priceBlock,
                  ),
                )
              else
                priceBlock,
              const SizedBox(width: 2),
              CopyModelButton(model: comp.model, brand: comp.brand),
            ],
          ),
          if (resolved != null &&
              resolved.needsConfirm &&
              resolved.options.isNotEmpty &&
              onSelectOption != null)
            Padding(
              padding: const EdgeInsets.only(left: 44, top: 6),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '确认规格',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.warning,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  for (final opt in resolved.options)
                    GlassPressFeedback(
                      clipRadius: kPillRadius,
                      child: OutlinedButton(
                        onPressed: () => onSelectOption(opt),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          minimumSize: const Size(0, 30),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(kPillRadius),
                          ),
                          side: BorderSide(
                            color: scheme.outlineVariant,
                          ),
                        ),
                        child: Text(
                          opt.label,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// 一键确认歧义规格（如 5060 Ti 8GB/16GB 或 B760M DDR4/DDR5），原地重算兼容与六维雷达图
  Future<void> _applyDisambiguationOption({
    required int msgIndex,
    required int planIdx,
    required String slotKey,
    required DisambiguationOption option,
  }) async {
    if (_running || msgIndex < 0 || msgIndex >= _messages.length) return;
    final targetMsgId = _messages[msgIndex].id;
    final resolvedIdx = _messages.indexWhere((m) => m.id == targetMsgId);
    if (resolvedIdx < 0) return;
    final msg = _messages[resolvedIdx];
    if (planIdx < 0 || planIdx >= msg.plans.length) return;

    final snap = msg.plans[planIdx];
    final nextComponents = Map<String, PlanComponent>.from(snap.plan.components);
    final nextStorages = List<PlanComponent>.from(snap.plan.storages);
    final nextMeta = Map<String, AgentPartPriceMeta>.from(snap.partMeta);

    PlanComponent? oldComp;
    if (slotKey == 'storage' && nextStorages.isNotEmpty) {
      oldComp = nextStorages[0];
    } else if (slotKey.startsWith('storage:')) {
      final sIdx = int.tryParse(slotKey.substring(8)) ?? 0;
      if (sIdx >= 0 && sIdx < nextStorages.length) oldComp = nextStorages[sIdx];
    } else {
      oldComp = nextComponents[slotKey];
    }
    if (oldComp == null) return;

    final newBrand = option.replacementBrand ?? oldComp.brand;
    final newModel = option.replacementModel;
    var newPrice = oldComp.price;
    var newIsRef = oldComp.isRefPrice;

    final aligned = findSpec(oldComp.category, newModel, _library);
    final ctrl = _controller;
    if (aligned != null && ctrl != null) {
      final q = ctrl.priceEngine.quoteOf(aligned.id);
      if (oldComp.isRefPrice || oldComp.price <= 0) {
        if (q.isKnown) {
          newPrice = q.midYuan.roundToDouble();
          newIsRef = true;
          nextMeta[slotKey] = AgentPartPriceMeta.fromQuote(q);
        }
      } else {
        final existingMeta = nextMeta[slotKey];
        nextMeta[slotKey] = AgentPartPriceMeta(
          partId: aligned.id,
          track: existingMeta?.track ?? q.track,
          freshnessLabel: existingMeta?.freshnessLabel ?? '输入标价',
          lowYuan: q.isKnown ? q.lowYuan.round() : (existingMeta?.lowYuan ?? 0),
          highYuan: q.isKnown ? q.highYuan.round() : (existingMeta?.highYuan ?? 0),
          asOfMs: DateTime.now().millisecondsSinceEpoch,
        );
      }
    }

    final updatedComp = oldComp.copyWith(
      brand: newBrand,
      model: newModel,
      price: newPrice,
      isRefPrice: newIsRef,
    );
    if (slotKey == 'storage' && nextStorages.isNotEmpty) {
      nextStorages[0] = updatedComp;
    } else if (slotKey.startsWith('storage:')) {
      final sIdx = int.tryParse(slotKey.substring(8)) ?? 0;
      if (sIdx >= 0 && sIdx < nextStorages.length) {
        nextStorages[sIdx] = updatedComp;
      }
    } else {
      nextComponents[slotKey] = updatedComp;
    }

    final nextPlan = BuildPlan(
      id: snap.plan.id,
      name: snap.plan.name,
      components: nextComponents,
      storages: nextStorages,
      customPower: snap.plan.customPower,
    );
    final compatIssues = checkCompatibility(nextPlan, _library);
    final nextWarnings = [for (final i in compatIssues.take(4)) i.message];
    final gpuComp = nextComponents['gpu'];
    if (gpuComp != null) {
      final gpuRes = resolveHardware('显卡', gpuComp.model, _library, brand: gpuComp.brand);
      final gpuRisk = assessGpuReliabilityRisk(gpuComp.model, releaseYear: gpuRes.releaseYear);
      if (gpuRisk.tier == GpuRiskTier.highMining || gpuRisk.tier == GpuRiskTier.miningRisk) {
        nextWarnings.add('显卡属${gpuRisk.badge}型号，${gpuRisk.warning}');
      }
    }
    final hasConflict = compatIssues.any(
      (i) => i.message.contains('不兼容') || i.message.contains('不够'),
    );
    final missingCore = !nextComponents.containsKey('cpu') ||
        !nextComponents.containsKey('motherboard') ||
        !nextComponents.containsKey('ram');
    final hasRefPrices = nextComponents.values.any((c) => c.isRefPrice) ||
        nextStorages.any((c) => c.isRefPrice);
    final radar = computeRadarSummary(nextPlan, _library);
    final focus = analyzeRadarFocus(radar.capAxes);
    final nextMid = nextPlan.total.round();
    final nextHigh = math.max(nextMid, snap.highTotalYuan + (newPrice - oldComp.price).round());
    final nextGrade = hasConflict
        ? FeasibilityGrade.f
        : (nextWarnings.isNotEmpty || missingCore)
            ? FeasibilityGrade.b
            : hasRefPrices
                ? FeasibilityGrade.c
                : FeasibilityGrade.a;

    final nextSnap = snap.copyWith(
      plan: nextPlan,
      midTotalYuan: nextMid,
      highTotalYuan: nextHigh,
      grade: nextGrade,
      focusHeadline: focus.headline,
      warnings: nextWarnings,
      partMeta: nextMeta,
    );
    final nextPlans = List<AgentPlanSnapshot>.from(msg.plans);
    nextPlans[planIdx] = nextSnap;

    setState(() {
      _radarCache.clear();
      _messages[resolvedIdx] = msg.copyWith(plans: nextPlans);
      if (resolvedIdx == _latestPlanMsgIndex && planIdx == msg.selectedPlanIdx) {
        _session = _session.withMemory(currentPlan: nextPlan);
      }
    });
    await _persistCurrentThread();
  }

  String? _resolvePartId(PlanComponent comp, AgentPartPriceMeta? meta) {
    if (meta != null && meta.partId.isNotEmpty) return meta.partId;
    for (final s in _library) {
      if (s.category == comp.category && s.model == comp.model) return s.id;
    }
    return null;
  }

  Future<void> _showPriceCalibrationDialog({
    required int msgIndex,
    required int planIdx,
    required String slotKey,
    required PlanComponent comp,
    AgentPartPriceMeta? meta,
  }) async {
    if (_running) return;
    final ctrl = _controller;
    final partId = _resolvePartId(comp, meta);
    if (ctrl == null || partId == null) return;
    final targetMsgId = (msgIndex >= 0 && msgIndex < _messages.length)
        ? _messages[msgIndex].id
        : null;

    final trackOptions = comp.category == 'CPU'
        ? const [
            PriceTrack.newRetail,
            PriceTrack.tray,
            PriceTrack.used,
            PriceTrack.salvage,
          ]
        : const [
            PriceTrack.newRetail,
            PriceTrack.used,
            PriceTrack.salvage,
          ];
    var initialTrack = meta?.track ?? PriceTrack.newRetail;
    if (!trackOptions.contains(initialTrack)) {
      initialTrack = PriceTrack.newRetail;
    }
    final canShareCloud = widget.gateway is PriceFeedbackGateway ||
        (widget.gateway == null && AuthService.instance.isLoggedIn);

    final confirmed = await showDialog<
        ({double priceYuan, PriceTrack track, bool share})>(
      context: context,
      builder: (_) => _PriceCalibrationDialog(
        title: comp.brand.isEmpty ? comp.model : '${comp.brand} ${comp.model}',
        initialPriceYuan: comp.price,
        initialTrack: initialTrack,
        trackOptions: trackOptions,
        canShareCloud: canShareCloud,
      ),
    );
    if (confirmed == null || !mounted) return;

    final result = await ctrl.overridePartPrice(
      partId: partId,
      track: confirmed.track,
      priceYuan: confirmed.priceYuan,
      shareToCommunity: confirmed.share,
    );
    if (!mounted) return;

    // 同步刷新当前消息里该方案的配件单价、总价与行情标签（校验消息 ID 防等待期间切换会话误写）
    final resolvedIdx = targetMsgId == null
        ? -1
        : _messages.indexWhere((m) => m.id == targetMsgId);
    if (resolvedIdx >= 0 && resolvedIdx < _messages.length) {
      final msg = _messages[resolvedIdx];
      if (planIdx >= 0 && planIdx < msg.plans.length) {
        final snap = msg.plans[planIdx];
        final updatedPrice = confirmed.priceYuan.roundToDouble();
        final nextComponents = Map<String, PlanComponent>.from(
          snap.plan.components,
        );
        final nextStorages = List<PlanComponent>.from(snap.plan.storages);
        if (slotKey == 'storage' && nextStorages.isNotEmpty) {
          nextStorages[0] = nextStorages[0].copyWith(
            price: updatedPrice,
            isRefPrice: false,
          );
        } else if (slotKey.startsWith('storage:')) {
          final sIdx = int.tryParse(slotKey.substring(8)) ?? 0;
          if (sIdx >= 0 && sIdx < nextStorages.length) {
            nextStorages[sIdx] = nextStorages[sIdx].copyWith(
              price: updatedPrice,
              isRefPrice: false,
            );
          }
        } else if (nextComponents.containsKey(slotKey)) {
          nextComponents[slotKey] = nextComponents[slotKey]!.copyWith(
            price: updatedPrice,
            isRefPrice: false,
          );
        }
        final nextPlan = BuildPlan(
          id: snap.plan.id,
          name: snap.plan.name,
          components: nextComponents,
          storages: nextStorages,
          customPower: snap.plan.customPower,
        );
        final deltaYuan = (updatedPrice - comp.price).round();
        final nextMid = math.max(0, snap.midTotalYuan + deltaYuan);
        final nextHigh = math.max(nextMid, snap.highTotalYuan + deltaYuan);
        final nextMeta = Map<String, AgentPartPriceMeta>.from(snap.partMeta);
        nextMeta[slotKey] = AgentPartPriceMeta.fromQuote(result.quote);
        final nextSnap = snap.copyWith(
          plan: nextPlan,
          midTotalYuan: nextMid,
          highTotalYuan: nextHigh,
          partMeta: nextMeta,
        );
        final nextPlans = List<AgentPlanSnapshot>.from(msg.plans);
        nextPlans[planIdx] = nextSnap;

        setState(() {
          _radarCache.clear();
          _messages[resolvedIdx] = msg.copyWith(plans: nextPlans);
          if (resolvedIdx == _latestPlanMsgIndex &&
              planIdx == msg.selectedPlanIdx) {
            _session = _session.withMemory(currentPlan: nextPlan);
          }
        });
        await _persistCurrentThread();
      }
    }

    _snack(
      result.sharedToCloud
          ? '已按 ¥${confirmed.priceYuan.round()} 锁定现价并匿名分享至行情参考'
          : '已按 ¥${confirmed.priceYuan.round()} 锁定该配件现价',
    );
  }

  String _gradeLabel(FeasibilityGrade grade, {String planLabel = ''}) {
    final isImported = planLabel == '图内配置单' || planLabel == '识别配置单';
    if (isImported) {
      return switch (grade) {
        FeasibilityGrade.a => '兼容通过',
        FeasibilityGrade.b => '留意兼容项',
        FeasibilityGrade.c => '参考估价',
        FeasibilityGrade.d => '超出预算',
        FeasibilityGrade.f => '存在兼容冲突',
      };
    }
    return switch (grade) {
      FeasibilityGrade.a => '预算稳妥',
      FeasibilityGrade.b => '合预算 留意波动',
      FeasibilityGrade.c => '参考估价 待核实',
      FeasibilityGrade.d => '超出预算',
      FeasibilityGrade.f => '存在兼容冲突',
    };
  }

  Color _gradeColor(
    FeasibilityGrade grade,
    ColorScheme scheme,
    AppColors colors,
  ) =>
      switch (grade) {
        FeasibilityGrade.a => colors.success,
        FeasibilityGrade.b => colors.warning,
        FeasibilityGrade.c => scheme.onSurfaceVariant,
        FeasibilityGrade.d || FeasibilityGrade.f => colors.danger,
      };

  Widget _pendingImageStrip(ThemeData theme) {
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, left: 4, right: 4),
      child: SizedBox(
        height: 58,
        child: Row(
          children: [
            for (var i = 0; i < _pendingImages.length; i++)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    GestureDetector(
                      onTap: () => _openImagePreview(_pendingImages[i]),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(kInnerRadius),
                        child: SizedBox(
                          width: 56,
                          height: 56,
                          child: Image.file(
                            File(_pendingImages[i]),
                            fit: BoxFit.cover,
                            cacheWidth: 168,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: -10,
                      right: -10,
                      child: Tooltip(
                        message: '移除图片',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _removePendingImageAt(i),
                          child: SizedBox(
                            width: 32,
                            height: 32,
                            child: Center(
                              child: Container(
                                width: 20,
                                height: 20,
                                decoration: BoxDecoration(
                                  color: scheme.scrim.withValues(alpha: 0.72),
                                  shape: BoxShape.circle,
                                ),
                                alignment: Alignment.center,
                                child: const Icon(
                                  Icons.close_rounded,
                                  size: 13,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _composer(ThemeData theme, {required bool hasPlan}) {
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_pendingImages.isNotEmpty) _pendingImageStrip(theme),
          GlassFrostedSurface(
            radius: kPillRadius,
            blurSigma: 20.0,
            lightAlphaTop: 0.64,
            lightAlphaBottom: 0.48,
            darkAlphaTop: 0.56,
            darkAlphaBottom: 0.42,
            shadowAlphaLight: 0.07,
            shadowAlphaDark: 0.28,
            child: Row(
              children: [
                if (hasPlan)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: IconButton(
                      onPressed: () => _setTweaksExpanded(!_tweaksExpanded),
                      tooltip: _tweaksExpanded ? '收起快捷微调' : '快捷微调',
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 38,
                        minHeight: 38,
                      ),
                      icon: AnimatedRotation(
                        turns: _tweaksExpanded ? 0.25 : 0.0,
                        duration: const Duration(milliseconds: 220),
                        curve: kGlassMotionCurve,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          child: Icon(
                            _tweaksExpanded
                                ? Icons.close_rounded
                                : Icons.tune_rounded,
                            key: ValueKey(_tweaksExpanded),
                            size: 19,
                            color: _tweaksExpanded
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                Padding(
                  padding: EdgeInsets.only(left: hasPlan ? 0 : 4),
                  child: GlassMoreMenuButton(
                    tooltip: '上传图片',
                    icon: Icons.add_photo_alternate_outlined,
                    iconSize: 19,
                    iconColor: _pendingImages.isNotEmpty
                        ? scheme.primary
                        : scheme.onSurfaceVariant,
                    compact: true,
                    enabled: !_running,
                    width: 156,
                    itemsBuilder: (_) => [
                      GlassMenuAction(
                        icon: Icons.photo_library_outlined,
                        label: '从相册选择',
                        onTap: () => _pickChatImages(ImageSource.gallery),
                      ),
                      GlassMenuAction(
                        icon: Icons.photo_camera_outlined,
                        label: '拍照上传',
                        onTap: () => _pickChatImages(ImageSource.camera),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: TextField(
                    controller: _input,
                    minLines: 1,
                    maxLines: 3,
                    textInputAction: TextInputAction.send,
                    onTap: () {
                      if (_tweaksExpanded) _setTweaksExpanded(false);
                      if (_moreMenuOpen) _setMoreMenuOpen(false);
                    },
                    onSubmitted: (_) => _submit(),
                    decoration: const InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      contentPadding: EdgeInsets.symmetric(vertical: 9),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: IconButton(
                    onPressed: _running ? null : () => _submit(),
                    tooltip: '发送',
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 38,
                      minHeight: 38,
                    ),
                    icon: Icon(
                      Icons.arrow_upward_rounded,
                      size: 20,
                      color: _running
                          ? scheme.onSurfaceVariant.withValues(alpha: 0.4)
                          : scheme.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 5),
          Text(
            'AI 生成内容仅供参考',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant.withValues(alpha: 0.65),
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }
}

/// 独立生命周期的实价校准弹窗，确保 TextEditingController 在退场动画完成后安全释放
class _PriceCalibrationDialog extends StatefulWidget {
  const _PriceCalibrationDialog({
    required this.title,
    required this.initialPriceYuan,
    required this.initialTrack,
    required this.trackOptions,
    required this.canShareCloud,
  });

  final String title;
  final double initialPriceYuan;
  final PriceTrack initialTrack;
  final List<PriceTrack> trackOptions;
  final bool canShareCloud;

  @override
  State<_PriceCalibrationDialog> createState() => _PriceCalibrationDialogState();
}

class _PriceCalibrationDialogState extends State<_PriceCalibrationDialog> {
  late final TextEditingController _priceCtrl;
  late PriceTrack _selectedTrack;
  bool _shareToCommunity = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _priceCtrl = TextEditingController(
      text: widget.initialPriceYuan > 0
          ? widget.initialPriceYuan.round().toString()
          : '',
    );
    _selectedTrack = widget.initialTrack;
  }

  @override
  void dispose() {
    _priceCtrl.dispose();
    super.dispose();
  }

  void _confirm() {
    final parsed = double.tryParse(_priceCtrl.text.trim());
    if (parsed == null || parsed < 10 || parsed > 200000) {
      setState(() => _errorText = '请输入有效金额（10–200000 元）');
      return;
    }
    Navigator.pop(
      context,
      (
        priceYuan: parsed,
        track: _selectedTrack,
        share: _shareToCommunity,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AlertDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kCardRadius),
      ),
      title: const Text('校准现价'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.title,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _priceCtrl,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
              ],
              onSubmitted: (_) => _confirm(),
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              decoration: InputDecoration(
                prefixText: '¥ ',
                hintText: '输入你看到的实价',
                errorText: _errorText,
                filled: false,
                border: UnderlineInputBorder(
                  borderSide: BorderSide(color: scheme.outlineVariant),
                ),
                enabledBorder: UnderlineInputBorder(
                  borderSide: BorderSide(color: scheme.outlineVariant),
                ),
                focusedBorder: UnderlineInputBorder(
                  borderSide: BorderSide(color: scheme.primary, width: 1.5),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '交易成色',
              style: theme.textTheme.labelMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                for (final t in widget.trackOptions)
                  Expanded(
                    child: InkWell(
                      onTap: () => setState(() => _selectedTrack = t),
                      borderRadius: BorderRadius.circular(kInnerRadius),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              color: _selectedTrack == t
                                  ? scheme.primary
                                  : scheme.outlineVariant
                                      .withValues(alpha: 0.35),
                              width: _selectedTrack == t ? 2.0 : 0.8,
                            ),
                          ),
                        ),
                        child: Text(
                          t == PriceTrack.tray
                              ? '散片'
                              : t == PriceTrack.used
                                  ? '二手'
                                  : t == PriceTrack.salvage
                                      ? '拆机'
                                      : '全新',
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: _selectedTrack == t
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: _selectedTrack == t
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            if (widget.canShareCloud) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '匿名分享至行情参考',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '仅记录型号与价格，不含个人隐私',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch.adaptive(
                    value: _shareToCommunity,
                    onChanged: (v) => setState(() => _shareToCommunity = v),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _confirm,
          child: const Text('应用现价'),
        ),
      ],
    );
  }
}

/// 锚定在右上角更多按钮下方的液态玻璃浮层菜单，与全站玻璃质感及展开动效一致
class _AgentMoreMenuPopover extends StatefulWidget {
  const _AgentMoreMenuPopover({
    required this.animation,
    required this.enableAiExplain,
    required this.isLoggedIn,
    required this.syncingHistory,
    required this.onToggleExplain,
    required this.onSyncHistory,
  });

  final Animation<double> animation;
  final bool enableAiExplain;
  final bool isLoggedIn;
  final bool syncingHistory;
  final VoidCallback onToggleExplain;
  final VoidCallback onSyncHistory;

  @override
  State<_AgentMoreMenuPopover> createState() => _AgentMoreMenuPopoverState();
}

class _AgentMoreMenuPopoverState extends State<_AgentMoreMenuPopover> {
  late CurvedAnimation _motion;
  late CurvedAnimation _fade;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  void _bind() {
    _motion = CurvedAnimation(
      parent: widget.animation,
      curve: kGlassMotionCurve,
      reverseCurve: kGlassReverseCurve,
    );
    _fade = CurvedAnimation(
      parent: widget.animation,
      curve: const Interval(0.0, 0.55, curve: Curves.easeOut),
      reverseCurve: const Interval(0.25, 1.0, curve: Curves.easeIn),
    );
  }

  @override
  void didUpdateWidget(covariant _AgentMoreMenuPopover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      _motion.dispose();
      _fade.dispose();
      _bind();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = <GlassMenuAction>[
      GlassMenuAction(
        icon: Icons.auto_awesome_outlined,
        iconColor: widget.enableAiExplain
            ? scheme.primary
            : scheme.onSurfaceVariant,
        label: 'AI 深度解说',
        trailing: _glassTogglePill(
          scheme: scheme,
          value: widget.enableAiExplain,
        ),
        onTap: widget.onToggleExplain,
      ),
      if (widget.isLoggedIn)
        GlassMenuAction(
          icon: Icons.cloud_sync_outlined,
          label: widget.syncingHistory ? '同步中…' : '同步云端对话',
          enabled: !widget.syncingHistory,
          onTap: widget.onSyncHistory,
        ),
    ];

    return AnimatedBuilder(
      animation: widget.animation,
      builder: (context, child) {
        final t = _motion.value.clamp(0.0, 1.0);
        final scale = lerpDouble(0.86, 1.0, t)!;
        final dy = lerpDouble(-8.0, 0.0, t)!;
        return Opacity(
          opacity: _fade.value.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, dy),
            child: Transform.scale(
              alignment: Alignment.topRight,
              scale: scale,
              child: child,
            ),
          ),
        );
      },
      child: GlassMenuPanel(
        width: 224,
        items: items,
      ),
    );
  }

  Widget _glassTogglePill({
    required ColorScheme scheme,
    required bool value,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: kGlassMotionCurve,
      width: 36,
      height: 20,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(kPillRadius),
        color: value
            ? scheme.primary
            : scheme.outlineVariant.withValues(alpha: 0.45),
      ),
      child: AnimatedAlign(
        duration: const Duration(milliseconds: 220),
        curve: kGlassMotionCurve,
        alignment: value ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: value ? scheme.onPrimary : scheme.surface,
          ),
        ),
      ),
    );
  }
}

/// 锚定在输入框左侧微调按钮上方的液态玻璃浮层：从左下原点轻弹展开，不挤压聊天列表
class _QuickTweaksPopover extends StatefulWidget {
  const _QuickTweaksPopover({
    required this.animation,
    required this.commands,
    required this.onSelect,
  });

  final Animation<double> animation;
  final List<String> commands;
  final ValueChanged<String> onSelect;

  @override
  State<_QuickTweaksPopover> createState() => _QuickTweaksPopoverState();
}

class _QuickTweaksPopoverState extends State<_QuickTweaksPopover> {
  late CurvedAnimation _motion;
  late CurvedAnimation _fade;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  void _bind() {
    _motion = CurvedAnimation(
      parent: widget.animation,
      curve: kGlassMotionCurve,
      reverseCurve: kGlassReverseCurve,
    );
    _fade = CurvedAnimation(
      parent: widget.animation,
      curve: const Interval(0.0, 0.55, curve: Curves.easeOut),
      reverseCurve: const Interval(0.25, 1.0, curve: Curves.easeIn),
    );
  }

  @override
  void didUpdateWidget(covariant _QuickTweaksPopover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      _motion.dispose();
      _fade.dispose();
      _bind();
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final rowCount = (widget.commands.length + 1) ~/ 2;

    Widget cell(String cmd) => Expanded(
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: () => widget.onSelect(cmd),
              child: SizedBox(
                height: 42,
                child: Center(
                  child: Text(
                    cmd,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

    final staticRows = <Widget>[
      for (var r = 0; r < rowCount; r++)
        Row(
          children: [
            cell(widget.commands[r * 2]),
            if (r * 2 + 1 < widget.commands.length) ...[
              Container(
                width: 0.5,
                height: 16,
                color: scheme.outlineVariant.withValues(alpha: 0.36),
              ),
              cell(widget.commands[r * 2 + 1]),
            ],
          ],
        ),
    ];

    final panel = SizedBox(
      width: 236,
      child: GlassFrostedSurface(
        radius: kCardRadius,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var r = 0; r < rowCount; r++) ...[
              if (r > 0)
                Divider(
                  height: 0.5,
                  thickness: 0.5,
                  indent: 14,
                  endIndent: 14,
                  color: scheme.outlineVariant.withValues(alpha: 0.36),
                ),
              _animatedRow(
                rowIndex: r,
                totalRows: rowCount,
                child: staticRows[r],
              ),
            ],
          ],
        ),
      ),
    );

    return AnimatedBuilder(
      animation: widget.animation,
      child: panel,
      builder: (context, child) {
        final t = _motion.value.clamp(0.0, 1.0);
        final scale = lerpDouble(0.86, 1.0, t)!;
        final dy = lerpDouble(10.0, 0.0, t)!;
        return Opacity(
          opacity: _fade.value.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, dy),
            child: Transform.scale(
              alignment: Alignment.bottomLeft,
              scale: scale,
              child: child,
            ),
          ),
        );
      },
    );
  }

  Widget _animatedRow({
    required int rowIndex,
    required int totalRows,
    required Widget child,
  }) {
    // 从靠近底部按钮的那一行依次向上漾开，呼应左下角展开方向
    final orderFromBottom = (totalRows - 1 - rowIndex).clamp(0, 6);
    final start = (0.08 + orderFromBottom * 0.06).clamp(0.0, 0.5);
    final end = (start + 0.55).clamp(0.4, 1.0);
    final curve = Interval(start, end, curve: Curves.easeOutCubic);

    return AnimatedBuilder(
      animation: widget.animation,
      child: child,
      builder: (context, staticChild) {
        final rowT = curve.transform(widget.animation.value);
        return Opacity(
          opacity: rowT.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, lerpDouble(5.0, 0.0, rowT)!),
            child: staticChild,
          ),
        );
      },
    );
  }
}

/// 高级 AI 思考加载态：六维脉冲光环 + 阶段文案淡变 + 液态玻璃流光骨架（无原生进度条）
class _AgentThinkingView extends StatefulWidget {
  const _AgentThinkingView({required this.stageText});

  final String stageText;

  @override
  State<_AgentThinkingView> createState() => _AgentThinkingViewState();
}

class _AgentThinkingViewState extends State<_AgentThinkingView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  )..repeat();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SizedBox(
                  width: 28,
                  height: 28,
                  child: CustomPaint(
                    painter: _RadarAuraPainter(
                      animation: _ctrl,
                      primary: scheme.primary,
                      tertiary: scheme.tertiary,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    switchInCurve: kGlassMotionCurve,
                    child: Align(
                      key: ValueKey(widget.stageText),
                      alignment: Alignment.centerLeft,
                      child: Text(
                        widget.stageText,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            AnimatedBuilder(
              animation: _ctrl,
              builder: (context, _) => _LiquidShimmerLines(
                phase: _ctrl.value,
                scheme: scheme,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 六维呼吸脉冲光环画笔：外圈轻转六边形 + 内圈波纹多边形 + 中心柔光（由 repaint 驱动，复用 Paint）
class _RadarAuraPainter extends CustomPainter {
  _RadarAuraPainter({
    required this.animation,
    required this.primary,
    required this.tertiary,
  }) : super(repaint: animation) {
    _outerPaint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = primary.withValues(alpha: 0.30);
    _innerStrokePaint
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeJoin = StrokeJoin.round
      ..color = primary;
    _corePaint.color = primary;
  }

  static const MaskFilter _glowBlur = MaskFilter.blur(BlurStyle.normal, 5);

  final Animation<double> animation;
  final Color primary;
  final Color tertiary;

  final Paint _glowPaint = Paint()..maskFilter = _glowBlur;
  final Paint _outerPaint = Paint();
  final Paint _innerFillPaint = Paint();
  final Paint _innerStrokePaint = Paint();
  final Paint _corePaint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    final phase = animation.value;
    final center = Offset(size.width / 2, size.height / 2);
    final maxR = math.min(size.width, size.height) / 2;
    final angleShift = phase * 2 * math.pi;
    final breathe = 0.5 + 0.5 * math.sin(angleShift);

    // 底层柔光晕
    _glowPaint.color = primary.withValues(alpha: 0.10 + 0.08 * breathe);
    canvas.drawCircle(center, maxR * (0.78 + 0.16 * breathe), _glowPaint);

    // 外圈六边细线随相位缓转
    final outerPath = Path();
    for (var i = 0; i < 6; i++) {
      final a = -math.pi / 2 + i * math.pi / 3 + angleShift * 0.25;
      final r = maxR * 0.84;
      final p = center + Offset(math.cos(a) * r, math.sin(a) * r);
      i == 0 ? outerPath.moveTo(p.dx, p.dy) : outerPath.lineTo(p.dx, p.dy);
    }
    outerPath.close();
    canvas.drawPath(outerPath, _outerPaint);

    // 内圈六维波纹轮廓：六个顶点按相位错峰呼吸，直观呼应六维验算
    final innerPath = Path();
    for (var i = 0; i < 6; i++) {
      final a = -math.pi / 2 + i * math.pi / 3;
      final wave = 0.48 + 0.28 * math.sin(angleShift * 2 - i * 0.85);
      final r = maxR * wave;
      final p = center + Offset(math.cos(a) * r, math.sin(a) * r);
      i == 0 ? innerPath.moveTo(p.dx, p.dy) : innerPath.lineTo(p.dx, p.dy);
    }
    innerPath.close();
    _innerFillPaint.color =
        Color.lerp(primary, tertiary, breathe)!.withValues(alpha: 0.28);
    canvas.drawPath(innerPath, _innerFillPaint);
    canvas.drawPath(innerPath, _innerStrokePaint);

    canvas.drawCircle(center, 2.2, _corePaint);
  }

  @override
  bool shouldRepaint(covariant _RadarAuraPainter old) =>
      old.animation != animation ||
      old.primary != primary ||
      old.tertiary != tertiary;
}

/// 三条柔和流光骨架线：替代原生滑动进度条，预告即将落位的配置正文
class _LiquidShimmerLines extends StatelessWidget {
  const _LiquidShimmerLines({
    required this.phase,
    required this.scheme,
  });

  final double phase;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final sweep = -1.2 + phase * 3.4;
    final base = scheme.onSurface.withValues(alpha: 0.055);
    final highlight = scheme.primary.withValues(alpha: 0.16);

    Widget bar(double widthFactor, double height) {
      return FractionallySizedBox(
        alignment: Alignment.centerLeft,
        widthFactor: widthFactor,
        child: Container(
          height: height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(kPillRadius),
            gradient: LinearGradient(
              begin: Alignment(sweep - 0.8, 0),
              end: Alignment(sweep + 0.8, 0),
              colors: [base, highlight, base],
              stops: const [0.0, 0.5, 1.0],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(left: 38, right: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          bar(0.86, 9),
          const SizedBox(height: 8),
          bar(0.64, 9),
          const SizedBox(height: 8),
          bar(0.42, 9),
        ],
      ),
    );
  }
}

/// AI 历史对话左侧压入抽屉：实时响应云同步与删除，支持左滑关闭
class _AgentHistoryDrawer extends StatelessWidget {
  const _AgentHistoryDrawer({
    required this.threads,
    required this.activeThreadId,
    required this.hasActiveMessages,
    required this.isLoggedIn,
    required this.syncing,
    required this.onClose,
    required this.onNewChat,
    required this.onSelect,
    required this.onDelete,
    required this.onSync,
  });

  final List<AgentChatThread> threads;
  final String? activeThreadId;
  final bool hasActiveMessages;
  final bool isLoggedIn;
  final bool syncing;
  final VoidCallback onClose;
  final VoidCallback onNewChat;
  final ValueChanged<AgentChatThread> onSelect;
  final ValueChanged<AgentChatThread> onDelete;
  final VoidCallback onSync;

  String _formatTime(int ms) {
    if (ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
    if (diff.inDays < 1) return '${diff.inHours} 小时前';
    if (diff.inDays == 1) return '昨天';
    return '${dt.month}-${dt.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return DecoratedBox(
      decoration: BoxDecoration(
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.10),
            blurRadius: 24,
            offset: const Offset(6, 0),
          ),
        ],
      ),
      child: ClipRect(
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surface.withValues(alpha: isDark ? 0.84 : 0.90),
              border: Border(
                right: BorderSide(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.14)
                      : Colors.white.withValues(alpha: 0.82),
                  width: 0.75,
                ),
              ),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: SafeArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 12, 8, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '历史对话',
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  isLoggedIn
                                      ? (syncing ? '正在同步云端记录…' : '已开启云端同步')
                                      : '保存在本机，登录后可云端同步',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (isLoggedIn)
                            IconButton(
                              onPressed: syncing ? null : onSync,
                              tooltip: '同步云端记录',
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(
                                Icons.cloud_sync_outlined,
                                size: 20,
                              ),
                            ),
                          IconButton(
                            onPressed: onClose,
                            tooltip: '收起历史',
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              Icons.chevron_left_rounded,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (hasActiveMessages)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(kInnerRadius),
                          onTap: onNewChat,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.add_comment_outlined,
                                  size: 18,
                                  color: scheme.primary,
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  '开启新对话',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: scheme.primary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    const Divider(indent: 16, endIndent: 16),
                    if (threads.isEmpty)
                      Expanded(
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: Text(
                              '还没有历史对话，先聊聊你的装机想法吧',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      )
                    else
                      Expanded(
                        child: ListView.separated(
                          physics: const BouncingScrollPhysics(
                            parent: AlwaysScrollableScrollPhysics(),
                          ),
                          padding: const EdgeInsets.fromLTRB(8, 6, 8, 16),
                          itemCount: threads.length,
                          separatorBuilder: (_, _) =>
                              const Divider(indent: 14, endIndent: 14),
                          itemBuilder: (context, i) {
                            final t = threads[i];
                            final isCurrent = t.id == activeThreadId;
                            final latest = t.latestPlan;
                            final subParts = <String>[
                              if (latest != null)
                                '${latest.plan.name}  ¥${latest.midTotalYuan}',
                              _formatTime(t.updatedAt),
                            ].where((s) => s.isNotEmpty).join('  ');

                            return ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.only(
                                left: 12,
                                right: 4,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.circular(kInnerRadius),
                              ),
                              selected: isCurrent,
                              selectedTileColor:
                                  scheme.primary.withValues(alpha: 0.08),
                              title: Text(
                                t.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: isCurrent
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  color: isCurrent
                                      ? scheme.primary
                                      : scheme.onSurface,
                                ),
                              ),
                              subtitle: subParts.isEmpty
                                  ? null
                                  : Text(
                                      subParts,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style:
                                          theme.textTheme.bodySmall?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                              trailing: IconButton(
                                tooltip: '删除记录',
                                visualDensity: VisualDensity.compact,
                                onPressed: () => onDelete(t),
                                icon: Icon(
                                  Icons.delete_outline,
                                  size: 19,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              onTap: () => onSelect(t),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// AI 装机逐字柔显吐词动画：前沿 3 字平滑淡入，完成后自动落回普通 Text
class _StreamingReply extends StatefulWidget {
  const _StreamingReply({
    super.key,
    required this.text,
    required this.textStyle,
    this.tradeNote = '',
    this.tradeStyle,
    required this.animate,
    this.compact = false,
    this.onProgress,
    this.onCompleted,
  });

  final String text;
  final TextStyle? textStyle;
  final String tradeNote;
  final TextStyle? tradeStyle;
  final bool animate;
  final bool compact;
  final VoidCallback? onProgress;
  final VoidCallback? onCompleted;

  @override
  State<_StreamingReply> createState() => _StreamingReplyState();
}

class _StreamingReplyState extends State<_StreamingReply>
    with SingleTickerProviderStateMixin {
  static const double _tailChars = 3.0;

  late List<String> _mainUnits;
  late List<int> _mainUnitEnds;
  late List<String> _tradeUnits;
  late List<int> _tradeUnitEnds;
  late final AnimationController _ctrl;
  int _lastProgressMark = 0;
  bool _notifiedDone = false;

  int get _totalUnits => _mainUnits.length + _tradeUnits.length;

  @override
  void initState() {
    super.initState();
    _syncUnits();
    final total = _totalUnits;
    final ms = total == 0
        ? 0
        : (widget.compact
            ? (total * 22).clamp(320, 950)
            : (total * 30).clamp(380, 1750));
    _ctrl = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: ms),
    )
      ..addListener(_onTick)
      ..addStatusListener(_onStatus);

    if (!widget.animate || total == 0) {
      _ctrl.value = 1.0;
      _notifiedDone = true;
    } else {
      _ctrl.forward();
    }
  }

  static List<int> _buildUnitEnds(List<String> units) {
    final ends = List<int>.filled(units.length + 1, 0);
    var acc = 0;
    for (var i = 0; i < units.length; i++) {
      acc += units[i].length;
      ends[i + 1] = acc;
    }
    return ends;
  }

  void _syncUnits() {
    _mainUnits = widget.text.characters.toList(growable: false);
    _mainUnitEnds = _buildUnitEnds(_mainUnits);
    _tradeUnits = widget.tradeNote.isEmpty
        ? const <String>[]
        : widget.tradeNote.characters.toList(growable: false);
    _tradeUnitEnds = _tradeUnits.isEmpty
        ? const <int>[0]
        : _buildUnitEnds(_tradeUnits);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if ((MediaQuery.maybeDisableAnimationsOf(context) ?? false) &&
        !_ctrl.isCompleted) {
      _finishImmediately();
    }
  }

  @override
  void didUpdateWidget(covariant _StreamingReply oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.tradeNote != widget.tradeNote) {
      _syncUnits();
    }
    if (!widget.animate && !_ctrl.isCompleted) {
      _finishImmediately();
    }
  }

  void _finishImmediately() {
    _ctrl.value = 1.0;
    if (!_notifiedDone) {
      _notifiedDone = true;
      widget.onCompleted?.call();
    }
  }

  void _onTick() {
    if (widget.onProgress == null) return;
    final total = _totalUnits;
    if (total == 0) return;
    final shown = (_ctrl.value * total).floor();
    if (shown - _lastProgressMark >= 18) {
      _lastProgressMark = shown;
      widget.onProgress!.call();
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && !_notifiedDone) {
      _notifiedDone = true;
      widget.onProgress?.call();
      widget.onCompleted?.call();
    }
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onTick);
    _ctrl.removeStatusListener(_onStatus);
    _ctrl.dispose();
    super.dispose();
  }

  Widget _buildStreamParagraph({
    required String fullText,
    required List<String> units,
    required List<int> unitEnds,
    required double localCursor,
    required TextStyle resolvedStyle,
  }) {
    if (units.isEmpty) return const SizedBox.shrink();
    final solid = (localCursor - _tailChars).floor().clamp(0, units.length);
    if (solid >= units.length) {
      return Text(fullText, style: resolvedStyle);
    }
    final tipEnd = localCursor.ceil().clamp(solid, units.length);
    final baseColor = resolvedStyle.color!;
    final spans = <InlineSpan>[
      if (solid > 0) TextSpan(text: fullText.substring(0, unitEnds[solid])),
      for (var i = solid; i < tipEnd; i++)
        TextSpan(
          text: units[i],
          style: resolvedStyle.copyWith(
            color: baseColor.withValues(
              alpha: baseColor.a * _smoothTail((localCursor - i) / _tailChars),
            ),
          ),
        ),
    ];
    return Text.rich(TextSpan(style: resolvedStyle, children: spans));
  }

  double _smoothTail(double x) {
    final t = x.clamp(0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
  }

  @override
  Widget build(BuildContext context) {
    final fallbackColor = Theme.of(context).colorScheme.onSurface;
    final mainStyle =
        (widget.textStyle ?? const TextStyle()).copyWith(
      color: widget.textStyle?.color ?? fallbackColor,
    );
    final tradeStyle =
        (widget.tradeStyle ?? const TextStyle()).copyWith(
      color: widget.tradeStyle?.color ?? fallbackColor,
    );

    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        if (_ctrl.isCompleted || _totalUnits == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.text, style: mainStyle),
              if (widget.tradeNote.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(widget.tradeNote, style: tradeStyle),
              ],
            ],
          );
        }

        final cursor = _ctrl.value * (_totalUnits + _tailChars);
        final tradeCursor = cursor - _mainUnits.length;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildStreamParagraph(
              fullText: widget.text,
              units: _mainUnits,
              unitEnds: _mainUnitEnds,
              localCursor: cursor,
              resolvedStyle: mainStyle,
            ),
            if (_tradeUnits.isNotEmpty && tradeCursor > 0) ...[
              const SizedBox(height: 4),
              _buildStreamParagraph(
                fullText: widget.tradeNote,
                units: _tradeUnits,
                unitEnds: _tradeUnitEnds,
                localCursor: tradeCursor,
                resolvedStyle: tradeStyle,
              ),
            ],
          ],
        );
      },
    );
  }
}

/// 推荐方案卡片轻柔浮现：仅在刚生成的那一轮与吐词衔接淡入，不重复触发
class _CardReveal extends StatefulWidget {
  const _CardReveal({
    super.key,
    required this.animate,
    required this.child,
  });

  final bool animate;
  final Widget child;

  @override
  State<_CardReveal> createState() => _CardRevealState();
}

class _CardRevealState extends State<_CardReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );
    if (!widget.animate) {
      _ctrl.value = 1.0;
    } else {
      _ctrl.forward();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if ((MediaQuery.maybeDisableAnimationsOf(context) ?? false) &&
        !_ctrl.isCompleted) {
      _ctrl.value = 1.0;
    }
  }

  @override
  void didUpdateWidget(covariant _CardReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.animate && !_ctrl.isCompleted) {
      _ctrl.value = 1.0;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      child: widget.child,
      builder: (context, child) {
        final done = _ctrl.isCompleted;
        final t = done ? 1.0 : kGlassMotionCurve.transform(_ctrl.value.clamp(0.0, 1.0));
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, 12.0 * (1.0 - t)),
            child: child,
          ),
        );
      },
    );
  }
}
