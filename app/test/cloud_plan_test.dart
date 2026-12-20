import 'package:flutter_test/flutter_test.dart';

import 'package:diy_helper/models/build_plan.dart';
import 'package:diy_helper/models/cloud_plan.dart';

void main() {
  CloudPlan makeCloud({
    required String id,
    required String name,
    required double total,
    int likes = 0,
    required DateTime createdAt,
  }) {
    return CloudPlan(
      id: id,
      owner: 'u1',
      plan: BuildPlan(
        id: 'orig_$id',
        name: name,
        components: {
          'cpu': PlanComponent(
            category: 'CPU',
            brand: 'AMD',
            model: '锐龙 5 7500F',
            price: total,
            platform: '',
          ),
        },
        storages: const [
          PlanComponent(
            category: '硬盘',
            brand: '致态',
            model: 'TiPlus7100 1TB',
            price: 0,
            platform: '',
          ),
        ],
        customPower: 350,
      ),
      likers: List.generate(likes, (i) => 'user_$i'),
      createdAt: createdAt,
      date: '2026-12-07',
    );
  }

  group('云方案克隆到本地', () {
    test('生成新 id，保留配件与自定义功耗，非零价格转为参考价', () {
      final src = makeCloud(
        id: 'c1',
        name: '5000 元甜品机',
        total: 5200,
        createdAt: DateTime(2026, 12, 1),
      );
      final cloned = cloneCloudPlanToLocal(src);

      expect(cloned.id, isNot(equals(src.plan.id)));
      expect(cloned.name, '5000 元甜品机');
      expect(cloned['cpu']?.model, '锐龙 5 7500F');
      expect(cloned['cpu']?.price, 5200);
      expect(cloned['cpu']?.isRefPrice, isTrue);
      expect(cloned.storages.length, 1);
      expect(cloned.storages.first.isRefPrice, isFalse);
      expect(cloned.customPower, 350);
    });

    test('本地已有同名方案时自动加副本后缀避免重名', () {
      final src = makeCloud(
        id: 'c1',
        name: '纯白主机',
        total: 6000,
        createdAt: DateTime(2026, 12, 1),
      );
      final c1 = cloneCloudPlanToLocal(src, existingNames: ['纯白主机']);
      final c2 = cloneCloudPlanToLocal(
        src,
        existingNames: ['纯白主机', '纯白主机（副本）'],
      );
      expect(c1.name, '纯白主机（副本）');
      expect(c2.name, '纯白主机（副本 2）');
    });
  });

  group('云方案预算筛选与排序', () {
    final pZero = makeCloud(
      id: 'p0',
      name: '未填价',
      total: 0,
      likes: 10,
      createdAt: DateTime(2026, 12, 1),
    );
    final pLow = makeCloud(
      id: 'p1',
      name: '入门',
      total: 2600,
      likes: 3,
      createdAt: DateTime(2026, 12, 5),
    );
    final pMid = makeCloud(
      id: 'p2',
      name: '主流',
      total: 5500,
      likes: 8,
      createdAt: DateTime(2026, 12, 3),
    );
    final pHigh = makeCloud(
      id: 'p3',
      name: '高端',
      total: 8800,
      likes: 5,
      createdAt: DateTime(2026, 12, 6),
    );
    final pTop = makeCloud(
      id: 'p4',
      name: '旗舰',
      total: 14500,
      likes: 12,
      createdAt: DateTime(2026, 12, 4),
    );
    final all = [pZero, pLow, pMid, pHigh, pTop];

    test('各预算区间过滤准确', () {
      expect(
        filterAndSortCloudPlans(all, budget: CloudPlanBudgetFilter.under3k)
            .map((e) => e.id),
        ['p1'],
      );
      expect(
        filterAndSortCloudPlans(
          all,
          budget: CloudPlanBudgetFilter.between3kAnd6k,
        ).map((e) => e.id),
        ['p2'],
      );
      expect(
        filterAndSortCloudPlans(
          all,
          budget: CloudPlanBudgetFilter.between6kAnd10k,
        ).map((e) => e.id),
        ['p3'],
      );
      expect(
        filterAndSortCloudPlans(all, budget: CloudPlanBudgetFilter.over10k)
            .map((e) => e.id),
        ['p4'],
      );
    });

    test('获赞最多 / 最新发布 / 总价最低排序准确（0 元排最后）', () {
      expect(
        filterAndSortCloudPlans(all, sort: CloudPlanSort.mostLiked)
            .map((e) => e.id)
            .toList(),
        ['p4', 'p0', 'p2', 'p3', 'p1'],
      );
      expect(
        filterAndSortCloudPlans(all, sort: CloudPlanSort.newest)
            .map((e) => e.id)
            .toList(),
        ['p3', 'p1', 'p4', 'p2', 'p0'],
      );
      expect(
        filterAndSortCloudPlans(all, sort: CloudPlanSort.lowestPrice)
            .map((e) => e.id)
            .toList(),
        ['p1', 'p2', 'p3', 'p4', 'p0'],
      );
    });
  });
}
