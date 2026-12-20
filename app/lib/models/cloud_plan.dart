import '../utils/json_safe.dart';
import 'build_plan.dart';

/// 云端公开方案：用户上传到「硬件库 → 云方案」栏目后的公开条目
/// 含完整方案数据、点赞人列表、上传时间与展示用日期
class CloudPlan {
  final String id;
  final String owner;
  final BuildPlan plan;
  final List<String> likers;
  final DateTime createdAt;
  final String date;

  CloudPlan({
    required this.id,
    required this.owner,
    required this.plan,
    required this.likers,
    required this.createdAt,
    required this.date,
  });

  String get name => plan.name.isEmpty ? '未命名方案' : plan.name;

  double get total => plan.total;

  int get filledCount => plan.filledCount;

  int get likeCount => likers.length;

  bool likedBy(String uid) => likers.contains(uid);

  CloudPlan copyWith({List<String>? likers}) => CloudPlan(
        id: id,
        owner: owner,
        plan: plan,
        likers: likers ?? this.likers,
        createdAt: createdAt,
        date: date,
      );

  factory CloudPlan.fromJson(Map<String, dynamic> json) {
    return CloudPlan(
      id: asString(json['id']),
      owner: asString(json['owner']),
      plan: BuildPlan.fromJson(asStringMap(json['plan'])),
      likers: asList(json['likers']).whereType<String>().toList(),
      createdAt: asDate(json['createdAt']),
      date: asString(json['date']),
    );
  }
}

/// 云方案预算筛选档位（本地筛选，无需改云函数）
enum CloudPlanBudgetFilter {
  all('全部'),
  under3k('3000 内'),
  between3kAnd6k('3000–6000'),
  between6kAnd10k('6000–10000'),
  over10k('10000+');

  const CloudPlanBudgetFilter(this.label);
  final String label;

  bool matches(double total) {
    switch (this) {
      case CloudPlanBudgetFilter.all:
        return true;
      case CloudPlanBudgetFilter.under3k:
        return total > 0 && total <= 3000;
      case CloudPlanBudgetFilter.between3kAnd6k:
        return total > 3000 && total <= 6000;
      case CloudPlanBudgetFilter.between6kAnd10k:
        return total > 6000 && total <= 10000;
      case CloudPlanBudgetFilter.over10k:
        return total > 10000;
    }
  }
}

/// 云方案本地排序方式
enum CloudPlanSort {
  mostLiked('获赞最多'),
  newest('最新发布'),
  lowestPrice('总价最低');

  const CloudPlanSort(this.label);
  final String label;
}

/// 按预算档位过滤并排序云方案（不修改原列表）
List<CloudPlan> filterAndSortCloudPlans(
  List<CloudPlan> source, {
  CloudPlanBudgetFilter budget = CloudPlanBudgetFilter.all,
  CloudPlanSort sort = CloudPlanSort.mostLiked,
}) {
  final list = source.where((p) => budget.matches(p.total)).toList();
  switch (sort) {
    case CloudPlanSort.mostLiked:
      list.sort((a, b) {
        final cmp = b.likeCount.compareTo(a.likeCount);
        return cmp != 0 ? cmp : b.createdAt.compareTo(a.createdAt);
      });
    case CloudPlanSort.newest:
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    case CloudPlanSort.lowestPrice:
      list.sort((a, b) {
        // 0 元（未填价）排在最后，避免干扰低价查找
        final aZero = a.total <= 0;
        final bZero = b.total <= 0;
        if (aZero != bZero) return aZero ? 1 : -1;
        final cmp = a.total.compareTo(b.total);
        return cmp != 0 ? cmp : b.likeCount.compareTo(a.likeCount);
      });
  }
  return list;
}

/// 将云方案克隆为本地整机方案：生成新 id、防重名、保留配件并将价格标为参考价
BuildPlan cloneCloudPlanToLocal(
  CloudPlan source, {
  Iterable<String> existingNames = const [],
}) {
  final used = existingNames.map((n) => n.trim()).toSet();
  final base = source.name.trim().isEmpty ? '云方案' : source.name.trim();
  var name = base;
  if (used.contains(name)) {
    name = '$base（副本）';
    var idx = 2;
    while (used.contains(name)) {
      name = '$base（副本 $idx）';
      idx++;
    }
  }

  PlanComponent cloneComp(PlanComponent c) => PlanComponent(
        category: c.category,
        brand: c.brand,
        model: c.model,
        price: c.price,
        platform: c.platform,
        // 别人填写的价格标为参考价，方便用户改为自己的实付价
        isRefPrice: c.price > 0,
      );

  final comps = <String, PlanComponent>{};
  source.plan.components.forEach((k, v) {
    comps[k] = cloneComp(v);
  });
  final storages = source.plan.storages.map(cloneComp).toList();

  return BuildPlan(
    name: name,
    components: comps,
    storages: storages,
    customPower: source.plan.customPower,
  );
}
