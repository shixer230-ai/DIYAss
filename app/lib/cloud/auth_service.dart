import 'dart:async';
import 'dart:io';

import 'package:cloudbase_flutter/cloudbase_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../storage/avatar_image_store.dart';
import '../theme/theme_controller.dart';
import '../utils/notification_service.dart';
import 'cloud_app.dart';
import 'cloud_sync.dart';

/// 单次 donator 查询结果
class DonatorResolution {
  const DonatorResolution({
    required this.confirmed,
    required this.isDonator,
    this.authError = false,
  });

  /// true 表示云端明确给出结论（true 或 false）；false 表示异常/未确认，应保留本地缓存
  final bool confirmed;
  final bool isDonator;
  final bool authError;
}

/// 单次数据库查询的归一化快照（供单元测与运行时共用）
class DonatorDbQueryResult {
  const DonatorDbQueryResult({
    required this.isSuccess,
    this.rows = const [],
    this.code,
    this.message,
  });

  final bool isSuccess;
  final List<Map<String, dynamic>> rows;
  final String? code;
  final String? message;
}

/// 云端账号状态：登录/注册/登出，以及当前用户信息（单例，变更后通知监听者）
class AuthService extends ChangeNotifier {
  AuthService._();

  static final AuthService instance = AuthService._();

  static const String _kDonatorCachePrefix = 'donator_status_';

  User? _user;
  bool _isDonator = false;
  int _authEpoch = 0;
  String? _cachedDonatorUid;
  bool _lastDonatorCheckConfirmed = false;
  DateTime? _lastDonatorCheckAt;
  Future<void>? _donatorRefreshFuture;

  /// 注册第二步的验证回调（第一步发验证码时暂存）
  Future<SignInRes> Function(VerifyOtpParams)? _pendingVerify;

  /// 验证码登录第二步的回调（第一步发验证码时暂存）
  Future<SignInRes> Function(VerifyOtpParams)? _pendingCodeLogin;

  User? get user => _user;

  bool get isLoggedIn => _user != null;

  /// 是否捐赠用户（拥有 donator 专属标识与权益）
  bool get isDonator => _isDonator;

  /// 用户名（登录标识）
  String? get username => _user?.userMetadata?.username;

  /// 昵称（展示用，注册时先取用户名）
  String? get nickname => _user?.userMetadata?.nickName ?? _user?.userMetadata?.username;

  /// 云端头像（可能是 fileId 或临时链接）
  String? get avatarUrl => _user?.userMetadata?.avatarUrl;

  /// 当前登录用户 uid（云端方案归属 owner 用）
  String? get uid {
    final id = _user?.id?.trim();
    if (id != null && id.isNotEmpty) return id;
    final metaUid = _user?.userMetadata?.uid?.trim();
    if (metaUid != null && metaUid.isNotEmpty) return metaUid;
    return null;
  }

  /// 当前账号所有候选 uid（兼容 sub 与 userMetadata.uid 可能不一致的情况）
  List<String> _candidateUids() {
    final out = <String>[];
    void add(String? raw) {
      final s = raw?.trim() ?? '';
      if (s.isNotEmpty && !out.contains(s)) out.add(s);
    }

    add(_user?.id);
    add(_user?.userMetadata?.uid);
    return out;
  }

  /// 登录/注册/恢复后，本地昵称仍是默认值则同步为云端用户名
  void _adoptNickname() {
    final name = nickname;
    if (name == null || name.isEmpty) return;
    ThemeController.instance.adoptNicknameIfDefault(name);
  }

  /// 登录/注册/恢复后，把云端头像下载到本地（若账号里有头像）
  void _syncAvatar() {
    final fileId = avatarUrl;
    if (fileId == null || !fileId.startsWith('cloud://')) return;
    _doSyncAvatar(fileId);
  }

  Future<void> _doSyncAvatar(String fileId) async {
    try {
      final storage = CloudApp.app.storage.from();
      final res = await storage.getDownloadUrls([fileId], expiresIn: 3600);
      final url = res.data?.first.downloadUrl;
      if (url == null || url.isEmpty) return;
      final bytes = await _downloadBytes(url);
      final path = await AvatarImageStore.saveBytes(bytes, _extOf(fileId));
      await ThemeController.instance.setAvatar(path);
    } catch (_) {
      // 头像同步失败不阻塞登录
    }
  }

  /// 用 dart:io 拉取图片字节（云存储签名链接）
  static Future<List<int>> _downloadBytes(String url) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse(url));
      final res = await req.close();
      if (res.statusCode != 200) {
        throw Exception('头像下载失败 HTTP ${res.statusCode}');
      }
      final bytes = <int>[];
      await for (final chunk in res) {
        bytes.addAll(chunk);
      }
      return bytes;
    } finally {
      client.close();
    }
  }

  /// 从 fileId 取扩展名，取不到默认 jpg
  static String _extOf(String fileId) {
    final name = fileId.split('/').last;
    final dot = name.lastIndexOf('.');
    if (dot > 0 && dot < name.length - 1) {
      return name.substring(dot + 1).toLowerCase();
    }
    return 'jpg';
  }

  void _bumpAuthEpoch() {
    _authEpoch++;
    _donatorRefreshFuture = null;
    _lastDonatorCheckConfirmed = false;
    _lastDonatorCheckAt = null;
  }

  /// 启动时恢复已有会话（token 未过期则自动登录）
  Future<void> restore() async {
    if (!CloudApp.isReady) return;
    try {
      final res = await CloudApp.app.auth.getSession();
      _bumpAuthEpoch();
      _user = res.data?.user ?? res.data?.session?.user;
      await _hydrateCachedDonator();
      notifyListeners();
      _adoptNickname();
      _syncAvatar();
      unawaited(refreshDonator());
    } catch (_) {
      // 未登录/无网络，保持未登录
    }
  }

  /// 登录：自动识别邮箱还是用户名
  Future<void> signIn({required String account, required String password}) async {
    final req = account.contains('@')
        ? SignInWithPasswordReq(email: account, password: password)
        : SignInWithPasswordReq(username: account, password: password);
    final res = await CloudApp.app.auth.signInWithPassword(req);
    if (res.error != null) throw Exception(res.error!.message);
    _bumpAuthEpoch();
    _user = res.data?.user ?? res.data?.session?.user;
    await _hydrateCachedDonator();
    notifyListeners();
    _adoptNickname();
    _syncAvatar();
    await refreshDonator();
  }

  /// 注册第一步：发验证码到邮箱，验证回调暂存
  Future<void> sendSignUpCode({
    required String email,
    required String password,
    required String username,
  }) async {
    final res = await CloudApp.app.auth.signUp(
      SignUpReq(
        email: email,
        password: password,
        username: username,
        nickname: username,
      ),
    );
    if (res.error != null) throw Exception(res.error!.message);
    _pendingVerify = res.data?.verifyOtp;
    if (_pendingVerify == null) {
      throw Exception('发送验证码失败，请检查邮箱是否正确');
    }
  }

  /// 注册第二步：用验证码完成注册并登录
  Future<void> confirmSignUp(String code) async {
    final verify = _pendingVerify;
    if (verify == null) throw StateError('请先点击「发送验证码」');
    final res = await verify(VerifyOtpParams(token: code));
    if (res.error != null) throw Exception(res.error!.message);
    _pendingVerify = null;
    _bumpAuthEpoch();
    _user = res.data?.user ?? res.data?.session?.user;
    await _hydrateCachedDonator();
    notifyListeners();
    _adoptNickname();
    _syncAvatar();
    await refreshDonator();
  }

  /// 验证码登录第一步：发验证码到邮箱（该邮箱没注册会自动注册并登录）
  Future<void> sendLoginCode(String email) async {
    final res = await CloudApp.app.auth.signInWithOtp(
      SignInWithOtpReq(email: email),
    );
    if (res.error != null) throw Exception(res.error!.message);
    _pendingCodeLogin = res.data?.verifyOtp;
    if (_pendingCodeLogin == null) {
      throw Exception('发送验证码失败，请检查邮箱是否正确');
    }
  }

  /// 验证码登录第二步：用验证码登录（没注册会自动注册）
  Future<void> confirmLoginCode(String code) async {
    final verify = _pendingCodeLogin;
    if (verify == null) throw StateError('请先点击「发送验证码」');
    final res = await verify(VerifyOtpParams(token: code));
    if (res.error != null) throw Exception(res.error!.message);
    _pendingCodeLogin = null;
    _bumpAuthEpoch();
    _user = res.data?.user ?? res.data?.session?.user;
    await _hydrateCachedDonator();
    notifyListeners();
    _adoptNickname();
    _syncAvatar();
    await refreshDonator();
  }

  Future<void> signOut() async {
    await CloudApp.app.auth.signOut();
    _bumpAuthEpoch();
    _user = null;
    _pendingVerify = null;
    _pendingCodeLogin = null;
    _isDonator = false;
    _cachedDonatorUid = null;
    notifyListeners();
  }

  /// 重新拉取用户资料（头像上传后刷新）
  Future<void> refreshUser() async {
    if (_user == null) return;
    try {
      final res = await CloudApp.app.auth.getUser();
      _user = res.data?.user ?? _user;
      notifyListeners();
    } catch (_) {
      // 拉取失败保持现状
    }
  }

  /// 判断文本/错误码是否属于登录态过期或权限拒绝
  static bool looksLikeAuthError(String raw) {
    final s = raw.toLowerCase();
    return s.contains('401') ||
        s.contains('expired') ||
        s.contains('unauthenticated') ||
        s.contains('invalid_credential') ||
        s.contains('invalid_token') ||
        s.contains('invalid_session') ||
        s.contains('not_login') ||
        s.contains('unauthorized') ||
        s.contains('check_login_failed') ||
        s.contains('permission_denied') ||
        s.contains('access_token') ||
        s.contains('需要登录');
  }

  /// 解包云数据库单文档嵌套结构（兼容 doc().get() 返回 data/document 包裹层）
  static Map<String, dynamic> unwrapDocRow(Map<String, dynamic> row) {
    final nestedData = row['data'];
    if (nestedData is Map) {
      return Map<String, dynamic>.from(nestedData);
    }
    final nestedDoc = row['document'];
    if (nestedDoc is Map) {
      return Map<String, dynamic>.from(nestedDoc);
    }
    return row;
  }

  /// 判断单文档接口是否把 HTTP 200 错误体包进了 data[0]
  static bool isErrorWrappedDoc(Map<String, dynamic> row) {
    return row['code'] != null &&
        row['enabled'] == null &&
        row['_id'] == null &&
        row['uid'] == null &&
        row['data'] == null &&
        row['document'] == null;
  }

  /// 判断一条 donators 文档是否处于开通状态（兼容布尔 true、数字 1、字符串 'true'）
  static bool parseDonatorDocEnabled(Map<String, dynamic> row) {
    final doc = unwrapDocRow(row);
    final raw = doc['enabled'];
    if (raw == true || raw == 1) return true;
    if (raw is String && raw.trim().toLowerCase() == 'true') return true;
    return false;
  }

  /// 判断一条 donators 文档是否被显式停用（deny-takes-precedence）
  static bool parseDonatorDocDisabled(Map<String, dynamic> row) {
    final doc = unwrapDocRow(row);
    final raw = doc['enabled'];
    if (raw == false || raw == 0) return true;
    if (raw is String && raw.trim().toLowerCase() == 'false') return true;
    return false;
  }

  /// 核心 donator 判定算法（纯函数编排，供运行时与单元测试共用）：
  /// 1. 优先走云函数权威查询（Admin SDK + 自动刷新 token）
  /// 2. 旧版云函数未升级或暂不可用时，回退直查 donators（同时查 doc(uid) 与 where({uid})）
  /// 3. 遇到 token 过期 / 权限错误时强制 refreshSession 后重试一次
  /// 4. 网络/鉴权未确认时返回 confirmed=false，绝不把老用户的已缓存标识冲成 false
  static Future<DonatorResolution> resolveDonatorStatus({
    required List<String> Function() getCandidateUids,
    required Future<({bool? isDonator, bool authError})> Function()
        fetchViaCloudFunction,
    required Future<DonatorDbQueryResult> Function(String uid) fetchDocById,
    required Future<DonatorDbQueryResult> Function(String uid) fetchByUidField,
    required Future<bool> Function() tryRefreshSession,
  }) async {
    Future<DonatorResolution> checkOnce() async {
      final uids = getCandidateUids();
      if (uids.isEmpty) {
        return const DonatorResolution(confirmed: true, isDonator: false);
      }

      // 1. 权威云函数查询（aiChat mode=donator_status）
      final cf = await fetchViaCloudFunction();
      if (cf.isDonator != null) {
        return DonatorResolution(confirmed: true, isDonator: cf.isDonator!);
      }

      // 2. 回退直查数据库：同时覆盖 _id=uid（手工无 uid 字段）与 where({uid})（随机 _id），
      // 任意记录显式 enabled=false 时立即拒绝（deny-takes-precedence）
      var anyCleanSuccess = false;
      var sawAuthError = cf.authError;
      var sawOtherError = false;
      var foundEnabled = false;
      var foundExplicitDisable = false;

      void inspectResult(DonatorDbQueryResult res) {
        if (!res.isSuccess) {
          final detail = '${res.code ?? ''} ${res.message ?? ''}';
          if (looksLikeAuthError(detail)) {
            sawAuthError = true;
          } else {
            sawOtherError = true;
          }
          return;
        }
        var wrappedErr = false;
        for (final row in res.rows) {
          if (isErrorWrappedDoc(row)) {
            wrappedErr = true;
            final detail = '${row['code'] ?? ''} ${row['message'] ?? ''}';
            if (looksLikeAuthError(detail)) {
              sawAuthError = true;
            } else {
              sawOtherError = true;
            }
            continue;
          }
          if (parseDonatorDocDisabled(row)) {
            foundExplicitDisable = true;
          } else if (parseDonatorDocEnabled(row)) {
            foundEnabled = true;
          }
        }
        if (!wrappedErr) {
          anyCleanSuccess = true;
        }
      }

      for (final u in uids) {
        inspectResult(await fetchDocById(u));
        if (foundExplicitDisable) {
          return const DonatorResolution(confirmed: true, isDonator: false);
        }
        inspectResult(await fetchByUidField(u));
        if (foundExplicitDisable) {
          return const DonatorResolution(confirmed: true, isDonator: false);
        }
      }

      if (foundEnabled) {
        return const DonatorResolution(confirmed: true, isDonator: true);
      }

      if (anyCleanSuccess && !sawAuthError && !sawOtherError) {
        return const DonatorResolution(confirmed: true, isDonator: false);
      }
      return DonatorResolution(
        confirmed: false,
        isDonator: false,
        authError: sawAuthError,
      );
    }

    var res = await checkOnce();
    // 规避 cloudbase_flutter 数据库查询不自动续期过期 accessToken 的缺陷：强制刷新后重试一次
    if (!res.confirmed && res.authError) {
      final refreshed = await tryRefreshSession();
      if (refreshed) {
        res = await checkOnce();
      }
    }
    return res;
  }

  /// 从本地按 uid 恢复上次确认的 donator 缓存，避免弱网/冷启动时标识闪烁丢失
  Future<void> _hydrateCachedDonator() async {
    final uids = _candidateUids();
    if (uids.isEmpty) {
      _isDonator = false;
      _cachedDonatorUid = null;
      return;
    }
    final primary = uids.first;
    try {
      final prefs = await SharedPreferences.getInstance();
      var cached = false;
      for (final u in uids) {
        if (prefs.getBool('$_kDonatorCachePrefix$u') == true) {
          cached = true;
          break;
        }
      }
      _cachedDonatorUid = primary;
      _isDonator = cached;
    } catch (_) {
      // 读取缓存失败不阻塞登录恢复
    }
  }

  Future<void> _saveCachedDonator(bool value, List<String> uids) async {
    if (uids.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final u in uids) {
        await prefs.setBool('$_kDonatorCachePrefix$u', value);
      }
      _cachedDonatorUid = uids.first;
    } catch (_) {
      // 写缓存失败不影响内存态
    }
  }

  /// 强制用 refreshToken 续期 accessToken，解决 cloudbase_flutter DB 直查遇 401 不自动续期的问题
  Future<bool> _tryRefreshSession() async {
    if (!CloudApp.isReady) return false;
    try {
      final res = await CloudApp.app.auth.refreshSession();
      if (res.error != null) return false;
      final refreshedUser = res.data?.user ?? res.data?.session?.user;
      if (refreshedUser != null) {
        _user = refreshedUser;
        notifyListeners();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 订单核验成功或云函数明确返回权威 donator 状态时立即同步，无需等下一次轮询
  Future<void> syncDonatorFromServer(bool value) async {
    final uids = _candidateUids();
    if (uids.isEmpty) return;
    _lastDonatorCheckConfirmed = true;
    _lastDonatorCheckAt = DateTime.now();
    await _saveCachedDonator(value, uids);
    if (value != _isDonator) {
      _isDonator = value;
      notifyListeners();
    }
    if (value) await _maybeThankDonator();
  }

  /// 自助开通 donator 成功后立刻点亮标识并落盘缓存
  Future<void> markDonatorConfirmed() => syncDonatorFromServer(true);

  /// 切入「我的」页或 App 回到前台时按需静默刷新：
  /// 未确认或当前非 donator 时允许快速重试（5 秒冷却）；已确认 donator 时按 minInterval 节流
  Future<void> refreshDonatorIfNeeded({
    Duration minInterval = const Duration(minutes: 3),
  }) async {
    if (!isLoggedIn || !CloudApp.isReady) return;
    final last = _lastDonatorCheckAt;
    if (last != null) {
      final elapsed = DateTime.now().difference(last);
      final cooldown =
          (_lastDonatorCheckConfirmed && _isDonator)
              ? minInterval
              : const Duration(seconds: 5);
      if (elapsed < cooldown) return;
    }
    await refreshDonator();
  }

  /// 拉取捐赠状态（云函数优先 + 数据库双条件兜底 + 过期 token 自动续期重试）；
  /// 查询未确认时保留本地缓存不误清，跨账号切换或登出时自动丢弃过期请求结果
  Future<void> refreshDonator() {
    final inflight = _donatorRefreshFuture;
    if (inflight != null) return inflight;
    final epoch = _authEpoch;
    late final Future<void> future;
    future = _doRefreshDonator(epoch).whenComplete(() {
      if (identical(_donatorRefreshFuture, future)) {
        _donatorRefreshFuture = null;
      }
    });
    _donatorRefreshFuture = future;
    return future;
  }

  Future<void> _doRefreshDonator(int epoch) async {
    final uids = _candidateUids();
    if (uids.isEmpty || epoch != _authEpoch) {
      if (uids.isEmpty) {
        _cachedDonatorUid = null;
        _lastDonatorCheckConfirmed = false;
        if (_isDonator) {
          _isDonator = false;
          notifyListeners();
        }
      }
      return;
    }
    if (_cachedDonatorUid != uids.first) {
      await _hydrateCachedDonator();
      if (epoch != _authEpoch) return;
      notifyListeners();
    }
    if (!CloudApp.isReady) return;

    try {
      final db = CloudApp.app.database();
      final resolved = await resolveDonatorStatus(
        getCandidateUids: _candidateUids,
        fetchViaCloudFunction: CloudSync.fetchDonatorStatus,
        fetchDocById: (u) async {
          try {
            final r = await db.collection('donators').doc(u).get();
            return DonatorDbQueryResult(
              isSuccess: r.isSuccess,
              rows: r.data,
              code: r.code,
              message: r.message,
            );
          } catch (e) {
            return DonatorDbQueryResult(
              isSuccess: false,
              message: e.toString(),
            );
          }
        },
        fetchByUidField: (u) async {
          try {
            final r = await db.collection('donators').where({'uid': u}).get();
            return DonatorDbQueryResult(
              isSuccess: r.isSuccess,
              rows: r.data,
              code: r.code,
              message: r.message,
            );
          } catch (e) {
            return DonatorDbQueryResult(
              isSuccess: false,
              message: e.toString(),
            );
          }
        },
        tryRefreshSession: _tryRefreshSession,
      );

      // 请求期间账号发生登出或切换，丢弃过期结果防止串号污染缓存
      final latestUids = _candidateUids();
      if (epoch != _authEpoch || latestUids.isEmpty) return;

      _lastDonatorCheckAt = DateTime.now();
      _lastDonatorCheckConfirmed = resolved.confirmed;

      if (!resolved.confirmed) {
        // 网络/鉴权异常未确认：保持现有及缓存状态，绝不把老用户标识误抹成 false
        return;
      }

      await _saveCachedDonator(resolved.isDonator, latestUids);
      if (epoch != _authEpoch) return;
      if (resolved.isDonator != _isDonator) {
        _isDonator = resolved.isDonator;
        notifyListeners();
      }
      if (resolved.isDonator) await _maybeThankDonator();
    } catch (_) {
      // 拉取失败保持现状
    }
  }

  /// 首次识别到捐赠时发一条感谢通知（只发一次）；权限没开就不记次数，下次再试
  Future<void> _maybeThankDonator() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('donator_notified') ?? false) return;
    final shown = await NotificationService.instance
        .show('感谢捐赠', '感谢支持 DIYAss！٩(◕‿◕｡)۶');
    if (shown) await prefs.setBool('donator_notified', true);
  }
}
