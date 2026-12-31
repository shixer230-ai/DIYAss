import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

class Vec3 {
  const Vec3(this.x, this.y, this.z);
  static const zero = Vec3(0, 0, 0);
  static const right = Vec3(1, 0, 0);
  static const up = Vec3(0, 1, 0);
  static const front = Vec3(0, 0, 1);

  final double x;
  final double y;
  final double z;

  Vec3 operator +(Vec3 b) => Vec3(x + b.x, y + b.y, z + b.z);
  Vec3 operator -(Vec3 b) => Vec3(x - b.x, y - b.y, z - b.z);
  Vec3 operator -() => Vec3(-x, -y, -z);
  Vec3 operator *(double k) => Vec3(x * k, y * k, z * k);
  double dot(Vec3 b) => x * b.x + y * b.y + z * b.z;
  double operator [](int i) => i == 0
      ? x
      : i == 1
      ? y
      : z;
}

enum RoundAxis { x, y, z }

class Bounds3 {
  Bounds3(this.center, this.size, {this.axis})
    : low = center - size * 0.5,
      high = center + size * 0.5;

  final Vec3 center;
  final Vec3 size;
  final RoundAxis? axis;
  final Vec3 low;
  final Vec3 high;

  /// 正值表示射线首先击中的表面距离，按这个值拾取可见部件
  double? intersect(Vec3 origin, Vec3 direction) {
    var near = 0.0;
    var far = double.infinity;
    for (var axis = 0; axis < 3; axis++) {
      final d = direction[axis];
      if (d.abs() < 1e-10) {
        if (origin[axis] < low[axis] || origin[axis] > high[axis]) return null;
        continue;
      }
      final t1 = (low[axis] - origin[axis]) / d;
      final t2 = (high[axis] - origin[axis]) / d;
      near = math.max(near, math.min(t1, t2));
      far = math.min(far, math.max(t1, t2));
      if (near > far) return null;
    }
    // 圆柱的包围盒只作初筛，拾取与线材遮挡按真实圆截面计算
    final round = axis;
    if (round != null) {
      final u = (round.index + 1) % 3, v = (u + 1) % 3;
      final x = origin[u] - center[u], y = origin[v] - center[v];
      final dx = direction[u], dy = direction[v];
      final radius = size[u] / 2;
      final a = dx * dx + dy * dy;
      final b = x * dx + y * dy;
      final c = x * x + y * y - radius * radius;
      if (a < 1e-15) return c <= 0 ? near : null;
      final disc = b * b - a * c;
      if (disc < 0) return null;
      final step = math.sqrt(disc);
      near = math.max(near, (-b - step) / a);
      far = math.min(far, (-b + step) / a);
      if (near > far) return null;
    }
    return near;
  }
}

/// X 朝向机箱前面板，Y 朝上，Z 朝向打开的侧板
class AssemblyCamera {
  AssemblyCamera({
    required this.size,
    required this.yaw,
    required this.pitch,
    this.zoom = 1,
    this.pan = Offset.zero,
    this.spread = 0,
    this.target = Vec3.zero,
  }) : center = size.center(pan) {
    final cy = math.cos(yaw);
    final sy = math.sin(yaw);
    final cp = math.cos(pitch);
    final sp = math.sin(pitch);
    right = Vec3(cy, 0, -sy);
    down = Vec3(sy * sp, -cp, cy * sp);
    normal = Vec3(sy * cp, sp, cy * cp);
    eye = target + normal * distance;
    final room = math.min(
      size.width / (550 + 205 * spread),
      size.height / (558 + 230 * spread),
    );
    scale = room * zoom;
  }

  static const defaultYaw = 0.53;
  static const defaultPitch = 0.23;
  static const distance = 1550.0;
  final Size size;
  final double yaw;
  final double pitch;
  final double zoom;
  final Offset pan;
  final double spread;
  final Vec3 target;
  final Offset center;
  late final Vec3 right;
  late final Vec3 down;
  late final Vec3 normal;
  late final Vec3 eye;
  late final double scale;

  Offset project(Vec3 point) {
    final v = point - target;
    final k = scale / (1 - normal.dot(v) / distance);
    return center + Offset(right.dot(v) * k, down.dot(v) * k);
  }

  Vec3 ray(Offset local) {
    final delta = (local - center) / scale;
    return right * delta.dx + down * delta.dy - normal * distance;
  }

  Rect projectBox(Bounds3 box) {
    var minX = double.infinity, minY = double.infinity;
    var maxX = double.negativeInfinity, maxY = double.negativeInfinity;
    for (var i = 0; i < 8; i++) {
      final point = project(
        Vec3(
          i & 1 == 0 ? box.low.x : box.high.x,
          i & 2 == 0 ? box.low.y : box.high.y,
          i & 4 == 0 ? box.low.z : box.high.z,
        ),
      );
      minX = math.min(minX, point.dx);
      minY = math.min(minY, point.dy);
      maxX = math.max(maxX, point.dx);
      maxY = math.max(maxY, point.dy);
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  /// 把面内坐标直接变换到透视画布，细节与拾取共用同一个相机
  Float64List faceMatrix(Vec3 origin, Vec3 u, Vec3 v) {
    final m = Float64List(16);
    void column(int start, Vec3 vector, double w) {
      final weight = w - normal.dot(vector) / distance;
      m[start] = right.dot(vector) * scale + center.dx * weight;
      m[start + 1] = down.dot(vector) * scale + center.dy * weight;
      m[start + 3] = weight;
    }

    column(0, u, 0);
    column(4, v, 0);
    m[10] = 1;
    column(12, origin - target, 1);
    return m;
  }
}
