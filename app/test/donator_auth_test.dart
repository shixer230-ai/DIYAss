import 'package:diy_helper/cloud/auth_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AuthService.parseDonatorDocEnabled', () {
    test('支持布尔 true、数字 1、字符串 true 以及嵌套 data/document 解包', () {
      expect(AuthService.parseDonatorDocEnabled({'enabled': true}), isTrue);
      expect(AuthService.parseDonatorDocEnabled({'enabled': 1}), isTrue);
      expect(AuthService.parseDonatorDocEnabled({'enabled': 'true'}), isTrue);
      expect(AuthService.parseDonatorDocEnabled({'enabled': ' TRUE '}), isTrue);
      expect(
        AuthService.parseDonatorDocEnabled({
          'data': {'_id': 'u1', 'enabled': true},
        }),
        isTrue,
      );
      expect(
        AuthService.parseDonatorDocEnabled({
          'document': {'_id': 'u1', 'enabled': true},
        }),
        isTrue,
      );
      expect(AuthService.parseDonatorDocEnabled({'enabled': false}), isFalse);
      expect(AuthService.parseDonatorDocEnabled({'enabled': 'false'}), isFalse);
      expect(AuthService.parseDonatorDocEnabled({'enabled': 0}), isFalse);
      expect(AuthService.parseDonatorDocEnabled({}), isFalse);
    });

    test('识别单文档接口把 HTTP 200 错误体包进 data[0] 的情况', () {
      expect(
        AuthService.isErrorWrappedDoc({
          'code': 'PERMISSION_DENIED',
          'message': 'Access denied',
        }),
        isTrue,
      );
      expect(
        AuthService.isErrorWrappedDoc({
          '_id': 'u1',
          'enabled': true,
        }),
        isFalse,
      );
    });
  });

  group('AuthService.resolveDonatorStatus', () {
    test('云函数权威返回 true/false 时直接采信，不额外打数据库', () async {
      var dbCalls = 0;
      final resTrue = await AuthService.resolveDonatorStatus(
        getCandidateUids: () => ['uid_1'],
        fetchViaCloudFunction: () async => (isDonator: true, authError: false),
        fetchDocById: (_) async {
          dbCalls++;
          return const DonatorDbQueryResult(isSuccess: true);
        },
        fetchByUidField: (_) async {
          dbCalls++;
          return const DonatorDbQueryResult(isSuccess: true);
        },
        tryRefreshSession: () async => false,
      );
      expect(resTrue.confirmed, isTrue);
      expect(resTrue.isDonator, isTrue);
      expect(dbCalls, 0);

      final resFalse = await AuthService.resolveDonatorStatus(
        getCandidateUids: () => ['uid_1'],
        fetchViaCloudFunction: () async => (isDonator: false, authError: false),
        fetchDocById: (_) async {
          dbCalls++;
          return const DonatorDbQueryResult(isSuccess: true);
        },
        fetchByUidField: (_) async {
          dbCalls++;
          return const DonatorDbQueryResult(isSuccess: true);
        },
        tryRefreshSession: () async => false,
      );
      expect(resFalse.confirmed, isTrue);
      expect(resFalse.isDonator, isFalse);
      expect(dbCalls, 0);
    });

    test('老版手工记录只有 _id=uid 没有 uid 字段时，doc(uid) 兜底命中', () async {
      final res = await AuthService.resolveDonatorStatus(
        getCandidateUids: () => ['legacy_uid'],
        fetchViaCloudFunction: () async => (isDonator: null, authError: false),
        fetchDocById: (u) async => DonatorDbQueryResult(
          isSuccess: true,
          rows: [
            {'_id': u, 'enabled': true},
          ],
        ),
        fetchByUidField: (_) async => const DonatorDbQueryResult(isSuccess: true),
        tryRefreshSession: () async => false,
      );
      expect(res.confirmed, isTrue);
      expect(res.isDonator, isTrue);
    });

    test('老版手工记录随机 _id + uid 字段时，where({uid}) 兜底命中', () async {
      final res = await AuthService.resolveDonatorStatus(
        getCandidateUids: () => ['manual_uid'],
        fetchViaCloudFunction: () async => (isDonator: null, authError: false),
        fetchDocById: (_) async => const DonatorDbQueryResult(isSuccess: true),
        fetchByUidField: (u) async => DonatorDbQueryResult(
          isSuccess: true,
          rows: [
            {'_id': 'auto_generated_id', 'uid': u, 'enabled': true},
          ],
        ),
        tryRefreshSession: () async => false,
      );
      expect(res.confirmed, isTrue);
      expect(res.isDonator, isTrue);
    });

    test('accessToken 过期导致 DB 401 时，自动 refreshSession 后重试并找回 donator', () async {
      var tokenRefreshed = false;
      var refreshCount = 0;
      final res = await AuthService.resolveDonatorStatus(
        getCandidateUids: () => ['old_donator'],
        fetchViaCloudFunction: () async => (isDonator: null, authError: !tokenRefreshed),
        fetchDocById: (u) async {
          if (!tokenRefreshed) {
            return const DonatorDbQueryResult(
              isSuccess: false,
              code: 'ACCESS_TOKEN_EXPIRED',
              message: 'Http status error [401]',
            );
          }
          return DonatorDbQueryResult(
            isSuccess: true,
            rows: [
              {'_id': u, 'uid': u, 'enabled': true},
            ],
          );
        },
        fetchByUidField: (_) async {
          if (!tokenRefreshed) {
            return const DonatorDbQueryResult(
              isSuccess: false,
              code: 'ACCESS_TOKEN_EXPIRED',
              message: 'Http status error [401]',
            );
          }
          return const DonatorDbQueryResult(isSuccess: true);
        },
        tryRefreshSession: () async {
          refreshCount++;
          tokenRefreshed = true;
          return true;
        },
      );
      expect(refreshCount, 1);
      expect(res.confirmed, isTrue);
      expect(res.isDonator, isTrue);
    });

    test('断网或鉴权持续失败时返回 confirmed=false，避免误清已缓存的 donator 标识', () async {
      final res = await AuthService.resolveDonatorStatus(
        getCandidateUids: () => ['offline_donator'],
        fetchViaCloudFunction: () async => (isDonator: null, authError: false),
        fetchDocById: (_) async => const DonatorDbQueryResult(
          isSuccess: false,
          code: 'unknown',
          message: 'SocketException: Network unreachable',
        ),
        fetchByUidField: (_) async => const DonatorDbQueryResult(
          isSuccess: false,
          code: 'unknown',
          message: 'SocketException: Network unreachable',
        ),
        tryRefreshSession: () async => false,
      );
      expect(res.confirmed, isFalse);
    });

    test('单文档接口返回 HTTP 200 错误体包进 rows 时，判定为未确认而不是非 donator', () async {
      var refreshTried = false;
      final res = await AuthService.resolveDonatorStatus(
        getCandidateUids: () => ['perm_user'],
        fetchViaCloudFunction: () async => (isDonator: null, authError: false),
        fetchDocById: (_) async => const DonatorDbQueryResult(
          isSuccess: true,
          rows: [
            {'code': 'PERMISSION_DENIED', 'message': 'no permission'},
          ],
        ),
        fetchByUidField: (_) async => const DonatorDbQueryResult(
          isSuccess: false,
          code: 'PERMISSION_DENIED',
          message: 'no permission',
        ),
        tryRefreshSession: () async {
          refreshTried = true;
          return false;
        },
      );
      expect(refreshTried, isTrue);
      expect(res.confirmed, isFalse);
      expect(res.authError, isTrue);
    });

    test('所有查询均干净成功且无开通记录时，明确确认 false（支持撤销或普通用户）', () async {
      final res = await AuthService.resolveDonatorStatus(
        getCandidateUids: () => ['normal_user'],
        fetchViaCloudFunction: () async => (isDonator: null, authError: false),
        fetchDocById: (_) async => const DonatorDbQueryResult(
          isSuccess: true,
          rows: [
            {'_id': 'normal_user', 'enabled': false},
          ],
        ),
        fetchByUidField: (_) async => const DonatorDbQueryResult(
          isSuccess: true,
          rows: [
            {'_id': 'normal_user', 'uid': 'normal_user', 'enabled': false},
          ],
        ),
        tryRefreshSession: () async => false,
      );
      expect(res.confirmed, isTrue);
      expect(res.isDonator, isFalse);
    });

    test('支持副 uid（userMetadata.uid）兜底命中', () async {
      final res = await AuthService.resolveDonatorStatus(
        getCandidateUids: () => ['sub_id_new', 'legacy_meta_uid'],
        fetchViaCloudFunction: () async => (isDonator: null, authError: false),
        fetchDocById: (u) async {
          if (u == 'legacy_meta_uid') {
            return DonatorDbQueryResult(
              isSuccess: true,
              rows: [
                {'_id': u, 'enabled': true},
              ],
            );
          }
          return const DonatorDbQueryResult(isSuccess: true);
        },
        fetchByUidField: (_) async => const DonatorDbQueryResult(isSuccess: true),
        tryRefreshSession: () async => false,
      );
      expect(res.confirmed, isTrue);
      expect(res.isDonator, isTrue);
    });

    test('doc(uid) 显式 enabled=false 时立即拒绝，不被旧随机 _id 记录覆盖（deny-takes-precedence）', () async {
      final res = await AuthService.resolveDonatorStatus(
        getCandidateUids: () => ['revoked_uid'],
        fetchViaCloudFunction: () async => (isDonator: null, authError: false),
        fetchDocById: (u) async => DonatorDbQueryResult(
          isSuccess: true,
          rows: [
            {'_id': u, 'uid': u, 'enabled': false},
          ],
        ),
        fetchByUidField: (u) async => DonatorDbQueryResult(
          isSuccess: true,
          rows: [
            {'_id': 'stale_auto_id', 'uid': u, 'enabled': true},
          ],
        ),
        tryRefreshSession: () async => false,
      );
      expect(res.confirmed, isTrue);
      expect(res.isDonator, isFalse);
    });
  });
}
