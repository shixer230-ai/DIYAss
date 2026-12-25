import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PredictiveBackEvent;

import 'app_backdrop.dart';
import 'app_theme.dart' show kCardRadius;

/// 保留给非路由局部弹层/抽屉使用的非线性减速曲线
const Curve kGlassMotionCurve = Cubic(0.22, 1.0, 0.36, 1.0);

/// 保留给非路由局部弹层/抽屉使用的退场曲线
const Curve kGlassReverseCurve = Cubic(0.32, 0.0, 0.67, 1.0);

/// 将进度 p 映射到子区间 [a, b] 并钳制到 [0, 1]
double glassInterval(double p, double a, double b) {
  if (b <= a) return p >= b ? 1.0 : 0.0;
  return ((p - a) / (b - a)).clamp(0.0, 1.0).toDouble();
}

/// 前后严格对称的无过冲几何曲线（Push、Pop 与 Android 预测性返回沿同一轨迹可逆运行）
double glassGeometry(double p) {
  final x = p.clamp(0.0, 1.0);
  return 0.38 * x + 0.62 * x * x * (3.0 - 2.0 * x);
}

/// 轻快缓出曲线，用于内容显隐与面板材质渐隐
double glassEaseOut(double x) {
  final v = x.clamp(0.0, 1.0);
  return 1.0 - (1.0 - v) * (1.0 - v);
}

/// 供 Hero 与容器展开共享同一几何进度的对称曲线
class GlassGeometryCurve extends Curve {
  const GlassGeometryCurve();

  @override
  double transformInternal(double t) => glassGeometry(t);
}

/// 全局页面转场构建器：
/// 1) 根路由（HomeShell）直接原样返回，禁止对其做 FadeTransition/Opacity 避免底部液态玻璃导航闪白
/// 2) 卡片/条目进详情走 Container Transform（内置 100% 不透明同源背景底板 + 锚点内容位移动画）
/// 3) 设置/表单/普通子页走 Depth Slide（固定根坐标同源背景底板 + 横向玻璃页滑入 + 底层压暗）
class GlassPageTransitionsBuilder extends PageTransitionsBuilder {
  const GlassPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T>? route,
    BuildContext? context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // 根路由（如 HomeShell）直接保持原始绘制路径，不套透明/缩放壳，杜绝折射底栏闪白
    if (route == null || route.isFirst) {
      return child;
    }

    final originRect = route is GlassPageRoute<T> ? route.originRect : null;
    final originRadius =
        route is GlassPageRoute<T> ? route.originRadius : kCardRadius;

    final Widget stage = (originRect != null && context != null)
        ? ContainerBloom(
            animation: animation,
            originRect: originRect,
            originRadius: originRadius,
            child: child,
          )
        : _GlassDepthSlide(
            animation: animation,
            child: child,
          );

    // 接入 Android 14+ 预测性返回手势（旧页不做二次淡出，压暗由上层页面自行绘制）
    return _GlassPredictiveBackScope(
      route: route,
      child: stage,
    );
  }
}

/// Android 预测性返回手势监听器：把系统手势进度直接映射为路由可见进度 p（1 → 0）
class _GlassPredictiveBackScope extends StatefulWidget {
  const _GlassPredictiveBackScope({
    required this.route,
    required this.child,
  });

  final PageRoute<dynamic> route;
  final Widget child;

  @override
  State<_GlassPredictiveBackScope> createState() =>
      _GlassPredictiveBackScopeState();
}

class _GlassPredictiveBackScopeState extends State<_GlassPredictiveBackScope>
    with WidgetsBindingObserver {
  bool _gestureOwned = false;
  double _gestureBase = 1.0;

  bool get _canHandle =>
      widget.route.isCurrent &&
      !widget.route.isFirst &&
      widget.route.popGestureEnabled;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    if (backEvent.isButtonEvent || !_canHandle) return false;
    _gestureOwned = true;
    // 若在入场动画尚未走完时就快速侧滑，以当前进度为基准缩放，避免进度突跳闪回
    _gestureBase = (widget.route.animation?.value ?? 1.0).clamp(0.0, 1.0);
    final next = (_gestureBase * (1.0 - backEvent.progress)).clamp(0.0, 1.0);
    widget.route.handleStartBackGesture(progress: next);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    if (!_gestureOwned) return;
    final next = (_gestureBase * (1.0 - backEvent.progress)).clamp(0.0, 1.0);
    widget.route.handleUpdateBackGestureProgress(progress: next);
  }

  @override
  void handleCancelBackGesture() {
    if (!_gestureOwned) return;
    _gestureOwned = false;
    widget.route.handleCancelBackGesture();
  }

  @override
  void handleCommitBackGesture() {
    if (!_gestureOwned) return;
    _gestureOwned = false;
    widget.route.handleCommitBackGesture();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 路由转场活跃状态作用域：仅在「静止 ↔ 运动」边界翻转 bool（整段转场最多触发 2 次），
/// 供移动中的路由内部半透明磨砂栏临时停用实时 BackdropFilter，让 RepaintBoundary 以 120Hz 顺滑位移/缩放
class GlassTransitionScope extends InheritedNotifier<ValueNotifier<bool>> {
  const GlassTransitionScope({
    super.key,
    required ValueNotifier<bool> super.notifier,
    required super.child,
  });

  static bool isTransitioningOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<GlassTransitionScope>()
          ?.notifier
          ?.value ??
      false;
}

class _TransitionMotionHost extends StatefulWidget {
  const _TransitionMotionHost({
    required this.animation,
    required this.child,
  });

  final Animation<double> animation;
  final Widget child;

  @override
  State<_TransitionMotionHost> createState() => _TransitionMotionHostState();
}

class _TransitionMotionHostState extends State<_TransitionMotionHost> {
  late final ValueNotifier<bool> _active;

  @override
  void initState() {
    super.initState();
    _active = ValueNotifier<bool>(widget.animation.value < 0.999);
    widget.animation.addListener(_sync);
  }

  @override
  void didUpdateWidget(covariant _TransitionMotionHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      oldWidget.animation.removeListener(_sync);
      widget.animation.addListener(_sync);
      _sync();
    }
  }

  void _sync() {
    final next = widget.animation.value < 0.999;
    if (next != _active.value) _active.value = next;
  }

  @override
  void dispose() {
    widget.animation.removeListener(_sync);
    _active.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GlassTransitionScope(
        notifier: _active,
        child: widget.child,
      );
}

/// Depth Slide：用于设置、表单、选择器与普通二级页
/// 全程保持恒定子树拓扑（杜绝 p=1↔0.99 时卸载重建页面状态导致闪烁），同源不透明底板锚定根坐标
class _GlassDepthSlide extends StatelessWidget {
  const _GlassDepthSlide({
    required this.animation,
    required this.child,
  });

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    const wall = AppBackdropWall();
    final cachedChild = _TransitionMotionHost(
      animation: animation,
      child: RepaintBoundary(child: child),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest.isFinite && !constraints.biggest.isEmpty
            ? constraints.biggest
            : MediaQuery.sizeOf(context);
        final fullRect = Offset.zero & size;

        return AnimatedBuilder(
          animation: animation,
          child: cachedChild,
          builder: (context, content) {
            final p = animation.value.clamp(0.0, 1.0);
            final atRest = p >= 0.999;
            final q = reducedMotion ? (p >= 0.5 ? 1.0 : 0.0) : glassGeometry(p);
            final dx = (atRest || reducedMotion)
                ? 0.0
                : (isRtl ? -1.0 : 1.0) * size.width * (1.0 - q);
            final visibleRect = fullRect.shift(Offset(dx, 0));
            final scrimOpacity =
                (atRest || reducedMotion) ? 0.0 : (isDark ? 0.20 : 0.10) * q;
            final edgeAlpha = (atRest || reducedMotion)
                ? 0.0
                : (isDark ? 0.14 : 0.68) * (1.0 - q).clamp(0.0, 1.0);
            final showShadow = !atRest &&
                !reducedMotion &&
                !isRtl &&
                visibleRect.left > 0.5 &&
                visibleRect.left < size.width;
            final hideReduced = reducedMotion && p < 0.5;

            return Stack(
              fit: StackFit.expand,
              children: [
                IgnorePointer(
                  child: scrimOpacity > 0.002
                      ? ColoredBox(
                          color: Colors.black.withValues(alpha: scrimOpacity),
                        )
                      : const SizedBox.shrink(),
                ),
                Positioned(
                  left: showShadow ? visibleRect.left - 18 : -18,
                  top: 0,
                  bottom: 0,
                  width: 18,
                  child: IgnorePointer(
                    child: showShadow
                        ? DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.centerLeft,
                                end: Alignment.centerRight,
                                colors: [
                                  Colors.black.withValues(alpha: 0),
                                  Colors.black.withValues(
                                    alpha: (isDark ? 0.22 : 0.08) * q,
                                  ),
                                ],
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
                // 稳态用 Clip.none 零裁切开销，且与动画态保持完全一致的 Element 树，绝不卸载重建 content
                Offstage(
                  offstage: hideReduced,
                  child: ClipRect(
                    clipper: _RectClipper(visibleRect),
                    clipBehavior: atRest ? Clip.none : Clip.hardEdge,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        wall,
                        Transform.translate(
                          offset: Offset(dx, 0),
                          child: content,
                        ),
                        Positioned(
                          left: visibleRect.left,
                          top: 0,
                          bottom: 0,
                          width: 0.75,
                          child: IgnorePointer(
                            child: (!isRtl && edgeAlpha > 0.005)
                                ? ColoredBox(
                                    color: Colors.white
                                        .withValues(alpha: edgeAlpha),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// Container Transform：从点击卡片/条目区域展开成完整视图
/// 内部自带 100% 不透明同源背景底板（w_O = 0 根治双曝光重影）与锚点驱动的内容位移（消除窗帘式裁切感）
class ContainerBloom extends StatelessWidget {
  const ContainerBloom({
    super.key,
    required this.animation,
    required this.originRect,
    required this.originRadius,
    required this.child,
    this.localOrigin = Offset.zero,
    this.screenSize,
    this.topContentInset,
  });

  final Animation<double> animation;
  final Rect originRect;
  final double originRadius;
  final Widget child;

  /// 当 ContainerBloom 位于非全屏局部容器（如方案列表页内）时，传入容器相对屏幕左上角偏移
  final Offset localOrigin;

  /// 根屏幕逻辑尺寸，配合 localOrigin 对齐同源壁纸
  final Size? screenSize;

  /// 目标页顶部内容起点（全屏路由默认取状态栏高度，SafeArea 内部容器可传 0）
  final double? topContentInset;

  /// 纯几何计算：保证目标页顶部标题锚点在展开/收起全程与源卡片顶部对齐，消除底半截窗帘感
  static ({Rect rect, double radius, double scale, Offset translation})
      computeFrame({
    required Rect originRect,
    required Rect fullRect,
    required double originRadius,
    required double q,
    required double topInset,
  }) {
    final rect = Rect.lerp(originRect, fullRect, q)!;
    final maxStartRadius = originRadius
        .clamp(0.0, originRect.shortestSide / 2)
        .clamp(0.0, 32.0);
    final radius = lerpDouble(maxStartRadius, 0.0, q)!;
    final scale = 0.97 + 0.03 * q;
    const sourceAnchor = Offset(16, 12);
    final targetAnchor = Offset(16, topInset + 12);
    final anchor = rect.topLeft + Offset.lerp(sourceAnchor, targetAnchor, q)!;
    final translation = anchor - targetAnchor * scale;
    return (
      rect: rect,
      radius: radius,
      scale: scale,
      translation: translation,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final effectiveScreen = screenSize ?? MediaQuery.sizeOf(context);
    final topInset = topContentInset ?? MediaQuery.paddingOf(context).top;
    final Widget wall = localOrigin == Offset.zero
        ? const AppBackdropWall()
        : ScreenAlignedBackdropWall(
            localOrigin: localOrigin,
            screenSize: effectiveScreen,
          );
    final cachedChild = _TransitionMotionHost(
      animation: animation,
      child: RepaintBoundary(child: child),
    );
    final veilBase = Color.alphaBlend(
      scheme.surface.withValues(alpha: isDark ? 0.62 : 0.78),
      isDark ? const Color(0xFF120F13) : const Color(0xFFFCF9FC),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest.isFinite && !constraints.biggest.isEmpty
            ? constraints.biggest
            : effectiveScreen;
        final fullRect = Offset.zero & size;
        final clampedOrigin = Rect.fromLTRB(
          originRect.left.clamp(0.0, size.width),
          originRect.top.clamp(0.0, size.height),
          originRect.right.clamp(0.0, size.width),
          originRect.bottom.clamp(0.0, size.height),
        );

        return AnimatedBuilder(
          animation: animation,
          child: cachedChild,
          builder: (context, content) {
            final p = animation.value.clamp(0.0, 1.0);
            final atRest = p >= 0.999;
            final hideReduced = reducedMotion && p < 0.5;
            final q = (atRest || reducedMotion) ? 1.0 : glassGeometry(p);
            final frame = (atRest || reducedMotion)
                ? (
                    rect: fullRect,
                    radius: 0.0,
                    scale: 1.0,
                    translation: Offset.zero,
                  )
                : computeFrame(
                    originRect: clampedOrigin,
                    fullRect: fullRect,
                    originRadius: originRadius,
                    q: q,
                    topInset: topInset,
                  );
            final scrimOpacity =
                (atRest || reducedMotion) ? 0.0 : (isDark ? 0.24 : 0.12) * q;
            // 用内容上方单层玻璃面纱取代整页分数 Opacity（零 saveLayer 分配），
            // p <= 0.16 时面纱已达 100% 不透明，此时 content 切到 0.0 直接跳过绘制，全程 C0 连续无闪烁
            final hideContent = !atRest && !reducedMotion && p < 0.16;
            final double veilAlpha;
            if (atRest || reducedMotion) {
              veilAlpha = 0.0;
            } else if (p >= 0.16) {
              veilAlpha = 1.0 - glassEaseOut(glassInterval(p, 0.16, 0.72));
            } else {
              final tail = glassInterval(p, 0.0, 0.16);
              veilAlpha = lerpDouble(isDark ? 0.58 : 0.72, 1.0, tail)!;
            }
            final borderAlpha = (atRest || reducedMotion)
                ? 0.0
                : (isDark ? 0.16 : 0.78) *
                    (1.0 - glassEaseOut(glassInterval(p, 0.12, 0.72)));

            // 稳态与动画态保持完全一致的 Element 树结构，绝不卸载重建 content；
            // Opacity 仅取 0.0 或 1.0（永不取分数），彻底规避整页离屏 saveLayer 卡顿
            return Stack(
              fit: StackFit.expand,
              children: [
                IgnorePointer(
                  child: scrimOpacity > 0.002
                      ? ColoredBox(
                          color: Colors.black.withValues(alpha: scrimOpacity),
                        )
                      : const SizedBox.shrink(),
                ),
                Offstage(
                  offstage: hideReduced,
                  child: ClipRRect(
                    clipper: _RRectClipper(
                      rect: frame.rect,
                      radius: frame.radius,
                    ),
                    clipBehavior: atRest ? Clip.none : Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // 100% 不透明同源背景底板：展开窗内完全遮蔽底层旧页
                        wall,
                        Opacity(
                          opacity: hideContent ? 0.0 : 1.0,
                          child: Transform.translate(
                            offset: frame.translation,
                            child: Transform.scale(
                              alignment: Alignment.topLeft,
                              scale: frame.scale,
                              child: content,
                            ),
                          ),
                        ),
                        // 顶层液态玻璃面纱：收起时单次矩形混合柔化覆盖内容，零离屏渲染开销
                        Positioned.fromRect(
                          rect: frame.rect,
                          child: IgnorePointer(
                            child: (veilAlpha > 0.005 || borderAlpha > 0.005)
                                ? DecoratedBox(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(
                                        frame.radius,
                                      ),
                                      color: veilBase.withValues(
                                        alpha: veilAlpha,
                                      ),
                                      border: borderAlpha > 0.005
                                          ? Border.all(
                                              color: Colors.white.withValues(
                                                alpha: borderAlpha,
                                              ),
                                              width: 0.75,
                                            )
                                          : null,
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _RectClipper extends CustomClipper<Rect> {
  const _RectClipper(this.rect);

  final Rect rect;

  @override
  Rect getClip(Size size) => rect;

  @override
  bool shouldReclip(covariant _RectClipper old) => old.rect != rect;
}

class _RRectClipper extends CustomClipper<RRect> {
  const _RRectClipper({required this.rect, required this.radius});

  final Rect rect;
  final double radius;

  @override
  RRect getClip(Size size) =>
      RRect.fromRectAndRadius(rect, Radius.circular(radius));

  @override
  bool shouldReclip(covariant _RRectClipper old) =>
      old.rect != rect || old.radius != radius;
}

/// 液态玻璃路由：
/// 传 originRect 时采用 Container Transform（380/300ms）；不传时采用 Depth Slide（300/250ms）
/// 关闭截图式快照转场，避免与折射玻璃和自定义底板冲突
class GlassPageRoute<T> extends MaterialPageRoute<T> {
  GlassPageRoute({
    required super.builder,
    this.originRect,
    this.originRadius = kCardRadius,
    this.originAlignment,
    super.settings,
    super.maintainState,
    super.fullscreenDialog,
  });

  final Rect? originRect;
  final double originRadius;
  final Alignment? originAlignment;

  @override
  bool get allowSnapshotting => false;

  @override
  Duration get transitionDuration => originRect != null
      ? const Duration(milliseconds: 340)
      : const Duration(milliseconds: 260);

  @override
  Duration get reverseTransitionDuration => originRect != null
      ? const Duration(milliseconds: 240)
      : const Duration(milliseconds: 200);

  @override
  void handleCommitBackGesture() {
    // Flutter 默认 TransitionRoute.handleCommitBackGesture 会强行 reverse(from: 1.0)，
    // 导致快速侧滑松手时页面瞬间闪回全屏再退场；这里从当前手势进度线性收尾到 0，
    // 交给外层 glassGeometry(p) 独自完成减速，避免二次缓动造成尾段发粘卡顿
    final ctrl = controller;
    if (isCurrent) {
      final cur = (ctrl?.value ?? 1.0).clamp(0.0, 1.0);
      navigator?.pop();
      if (ctrl != null && ctrl.isAnimating) {
        final fullMs = reverseTransitionDuration.inMilliseconds;
        final ms = (fullMs * cur).round().clamp(80, fullMs);
        ctrl.animateBack(
          0.0,
          duration: Duration(milliseconds: ms),
          curve: Curves.linear,
        );
      }
    }
    if (ctrl?.isAnimating ?? false) {
      late final AnimationStatusListener listener;
      listener = (AnimationStatus status) {
        if (status == AnimationStatus.dismissed ||
            status == AnimationStatus.completed) {
          navigator?.didStopUserGesture();
          ctrl!.removeStatusListener(listener);
        }
      };
      ctrl!.addStatusListener(listener);
    } else {
      navigator?.didStopUserGesture();
    }
  }
}

/// 相对当前 Navigator Overlay 坐标系测量点击元素区域，供 Container Transform 使用
Rect? rectFromContext(BuildContext? context) {
  if (context == null || !context.mounted) return null;
  final render = context.findRenderObject();
  if (render is! RenderBox || !render.hasSize) return null;
  final overlay =
      Navigator.maybeOf(context)?.overlay?.context.findRenderObject();
  final topLeft = render.localToGlobal(
    Offset.zero,
    ancestor: overlay is RenderBox ? overlay : null,
  );
  final rect = topLeft & render.size;
  if (!rect.isFinite || rect.isEmpty) return null;
  return rect;
}

/// 计算点击组件中心在屏幕上的归一化对齐点
Alignment? alignmentFromContext(BuildContext? context) {
  final rect = rectFromContext(context);
  if (rect == null || context == null || !context.mounted) return null;
  final screen = MediaQuery.maybeSizeOf(context);
  if (screen == null || screen.width <= 0 || screen.height <= 0) return null;
  final ax = ((rect.center.dx / screen.width) * 2 - 1).clamp(-0.85, 0.85);
  final ay = ((rect.center.dy / screen.height) * 2 - 1).clamp(-0.85, 0.85);
  return Alignment(ax, ay);
}

/// 文字共享元素：
/// 相同文案飞行全程仅渲染单份字形（固定排版盒 + GPU 缩放 + 颜色插值），根治双字模糊重影与省略号跳变；
/// 不同文案采用严格互斥交替（α_old * α_new = 0），杜绝叠字
class TextHero extends StatelessWidget {
  const TextHero({
    super.key,
    required this.tag,
    required this.text,
    required this.style,
    this.child,
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
    this.textAlign,
    this.alignment = Alignment.centerLeft,
  });

  final Object? tag;
  final String text;
  final TextStyle? style;
  final Widget? child;
  final int maxLines;
  final TextOverflow overflow;
  final TextAlign? textAlign;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).textTheme.bodyMedium ?? const TextStyle();
    final resolvedStyle = base
        .merge(DefaultTextStyle.of(context).style)
        .merge(style)
        .copyWith(inherit: false);
    final display = child ??
        Text(
          text,
          maxLines: maxLines,
          overflow: overflow,
          textAlign: textAlign,
          style: resolvedStyle,
        );
    if (tag == null) return display;

    return Hero(
      tag: tag!,
      curve: const GlassGeometryCurve(),
      reverseCurve: const GlassGeometryCurve(),
      transitionOnUserGestures: true,
      createRectTween: _linearRectTween,
      flightShuttleBuilder: (
        flightContext,
        animation,
        flightDirection,
        fromHeroContext,
        toHeroContext,
      ) {
        final fromPayload = _extractPayload(fromHeroContext);
        final toPayload = _extractPayload(toHeroContext);
        final isPush = flightDirection == HeroFlightDirection.push;
        final lower = isPush ? fromPayload : toPayload;
        final upper = isPush ? toPayload : fromPayload;
        final lowerStyle = lower?.style ?? resolvedStyle;
        final upperStyle = upper?.style ?? resolvedStyle;
        final lowerLabel = lower?.text ?? text;
        final upperLabel = upper?.text ?? text;
        final lowerAlign = lower?.alignment ?? alignment;
        final upperAlign = upper?.alignment ?? alignment;
        final upperTextAlign = upper?.textAlign ?? textAlign;
        final lowerTextAlign = lower?.textAlign ?? textAlign;
        final lowerSize = lowerStyle.fontSize ?? 16.0;
        final upperSize = upperStyle.fontSize ?? 16.0;
        final sameText = lowerLabel == upperLabel;
        final upperBoxW = _boxWidth(isPush ? toHeroContext : fromHeroContext);
        final lowerBoxW = _boxWidth(isPush ? fromHeroContext : toHeroContext);

        return Material(
          type: MaterialType.transparency,
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, _) {
              final t = animation.value.clamp(0.0, 1.0);
              final align =
                  AlignmentGeometry.lerp(lowerAlign, upperAlign, t) ??
                      upperAlign;

              if (sameText) {
                // 单份字形 + 固定目标排版宽度 + 纯 GPU 等比缩放，全程仅 1 份清晰字形
                final scale =
                    lerpDouble(lowerSize / upperSize, 1.0, t)!.clamp(0.45, 2.2);
                final blendedStyle = upperStyle.copyWith(
                  color: Color.lerp(lowerStyle.color, upperStyle.color, t),
                );
                final fixedW = upperBoxW ?? lowerBoxW;
                return OverflowBox(
                  minWidth: 0,
                  maxWidth: double.infinity,
                  minHeight: 0,
                  maxHeight: double.infinity,
                  alignment: align,
                  child: Transform.scale(
                    scale: scale,
                    alignment: align,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: fixedW != null && fixedW > 12 ? fixedW : 320,
                      ),
                      child: Text(
                        upperLabel,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        textAlign: upperTextAlign,
                        style: blendedStyle,
                      ),
                    ),
                  ),
                );
              }

              // 不同文案采用严格互斥交替（0..0.42 淡出，0.48..1 淡入），永不叠字
              final showLower = t < 0.45;
              final opacity = showLower
                  ? 1.0 - glassEaseOut(glassInterval(t, 0.0, 0.42))
                  : glassEaseOut(glassInterval(t, 0.48, 1.0));
              final targetSize = lerpDouble(lowerSize, upperSize, t)!;
              final activeScale = showLower
                  ? (targetSize / lowerSize).clamp(0.45, 2.2)
                  : (targetSize / upperSize).clamp(0.45, 2.2);
              final fixedW = showLower ? lowerBoxW : upperBoxW;

              return OverflowBox(
                minWidth: 0,
                maxWidth: double.infinity,
                minHeight: 0,
                maxHeight: double.infinity,
                alignment: align,
                child: Opacity(
                  opacity: opacity,
                  child: Transform.scale(
                    scale: activeScale,
                    alignment: align,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: fixedW != null && fixedW > 12 ? fixedW : 320,
                      ),
                      child: Text(
                        showLower ? lowerLabel : upperLabel,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        textAlign: showLower ? lowerTextAlign : upperTextAlign,
                        style: showLower ? lowerStyle : upperStyle,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
      child: _HeroTextPayload(
        text: text,
        style: resolvedStyle,
        alignment: alignment,
        textAlign: textAlign,
        child: display,
      ),
    );
  }

  static _HeroTextPayload? _extractPayload(BuildContext heroContext) {
    final widget = heroContext.widget;
    if (widget is Hero && widget.child is _HeroTextPayload) {
      return widget.child as _HeroTextPayload;
    }
    return null;
  }

  static double? _boxWidth(BuildContext ctx) {
    final ro = ctx.findRenderObject();
    if (ro is RenderBox && ro.hasSize && ro.size.width > 0) {
      return ro.size.width;
    }
    return null;
  }
}

class _HeroTextPayload extends StatelessWidget {
  const _HeroTextPayload({
    required this.text,
    required this.style,
    required this.alignment,
    required this.textAlign,
    required this.child,
  });

  final String text;
  final TextStyle style;
  final AlignmentGeometry alignment;
  final TextAlign? textAlign;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// 图标或组合元素共享衔接：
/// 与容器展开共用对称几何曲线，采用严格单份切换（0..0.44 退出、0.48..1 进入），杜绝中段半透明重影
class ElementHero extends StatelessWidget {
  const ElementHero({
    super.key,
    required this.tag,
    required this.child,
    this.alignment = Alignment.center,
  });

  final Object? tag;
  final Widget child;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    if (tag == null) return child;
    return Hero(
      tag: tag!,
      curve: const GlassGeometryCurve(),
      reverseCurve: const GlassGeometryCurve(),
      transitionOnUserGestures: true,
      createRectTween: _linearRectTween,
      flightShuttleBuilder: (
        flightContext,
        animation,
        flightDirection,
        fromHeroContext,
        toHeroContext,
      ) {
        final isPush = flightDirection == HeroFlightDirection.push;
        final lowerCtx = isPush ? fromHeroContext : toHeroContext;
        final upperCtx = isPush ? toHeroContext : fromHeroContext;
        final lowerHero = lowerCtx.widget;
        final upperHero = upperCtx.widget;
        final lowerChild = lowerHero is Hero ? lowerHero.child : child;
        final upperChild = upperHero is Hero ? upperHero.child : child;
        final lowerSize = _boxSize(lowerCtx);
        final upperSize = _boxSize(upperCtx);
        final lowerH = (lowerSize?.height ?? 0) > 1 ? lowerSize!.height : 1.0;
        final upperH = (upperSize?.height ?? 0) > 1 ? upperSize!.height : 1.0;
        final canScale = lowerSize != null &&
            upperSize != null &&
            lowerSize.height > 1 &&
            upperSize.height > 1;
        // 相同组件类型且尺寸接近时直接全程单份缩放，无中段闪烁
        final singlePass = lowerChild.runtimeType == upperChild.runtimeType &&
            canScale &&
            (lowerSize.width - upperSize.width).abs() <= 16 &&
            (lowerH - upperH).abs() <= 12;

        return Material(
          type: MaterialType.transparency,
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, _) {
              final t = animation.value.clamp(0.0, 1.0);
              final targetH = lerpDouble(lowerH, upperH, t)!;

              if (singlePass) {
                final scale = (targetH / upperH).clamp(0.6, 1.6);
                return OverflowBox(
                  minWidth: 0,
                  maxWidth: double.infinity,
                  minHeight: 0,
                  maxHeight: double.infinity,
                  alignment: alignment,
                  child: Transform.scale(
                    scale: scale,
                    alignment: alignment,
                    child: upperChild,
                  ),
                );
              }

              final showLower = t < 0.46;
              final opacity = showLower
                  ? 1.0 - glassEaseOut(glassInterval(t, 0.0, 0.44))
                  : glassEaseOut(glassInterval(t, 0.48, 1.0));
              final scale = canScale
                  ? (targetH / (showLower ? lowerH : upperH)).clamp(0.55, 1.8)
                  : 1.0;

              return OverflowBox(
                minWidth: 0,
                maxWidth: double.infinity,
                minHeight: 0,
                maxHeight: double.infinity,
                alignment: alignment,
                child: Opacity(
                  opacity: opacity,
                  child: Transform.scale(
                    scale: scale,
                    alignment: alignment,
                    child: showLower ? lowerChild : upperChild,
                  ),
                ),
              );
            },
          ),
        );
      },
      child: child,
    );
  }

  static Size? _boxSize(BuildContext ctx) {
    final ro = ctx.findRenderObject();
    if (ro is RenderBox && ro.hasSize) return ro.size;
    return null;
  }
}

/// 同页分段切换容器（Exclusive Fade-Through）：
/// 同一时刻仅挂载单份内容，严格满足 α_old(t) * α_new(t) = 0（0~32% 退场，32~35% 交接，35~100% 进场），
/// 快速连点自动合并目标索引，根治多子节点重叠重影
class SharedAxisSwitcher extends StatefulWidget {
  const SharedAxisSwitcher({
    super.key,
    required this.index,
    required this.previousIndex,
    required this.child,
    this.duration = const Duration(milliseconds: 220),
    this.expand = true,
  });

  final int index;
  final int previousIndex;
  final Widget child;
  final Duration duration;
  final bool expand;

  @override
  State<SharedAxisSwitcher> createState() => _SharedAxisSwitcherState();
}

class _SharedAxisSwitcherState extends State<SharedAxisSwitcher>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late int _displayedIndex;
  late Widget _displayedChild;
  int? _pendingIndex;
  Widget? _pendingChild;
  bool _forward = true;

  @override
  void initState() {
    super.initState();
    _displayedIndex = widget.index;
    _displayedChild = widget.child;
    _ctrl = AnimationController(vsync: this, duration: widget.duration)
      ..addListener(_onTick)
      ..addStatusListener(_onStatus);
  }

  @override
  void didUpdateWidget(covariant SharedAxisSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.duration != widget.duration) {
      _ctrl.duration = widget.duration;
    }
    final changed = widget.index != _displayedIndex ||
        widget.child.key != _displayedChild.key;
    if (!changed) {
      // 同分段内部状态刷新直接更新当前展示内容，不触发切换动画
      _displayedChild = widget.child;
      return;
    }

    _forward = widget.index >= _displayedIndex;
    _pendingIndex = widget.index;
    _pendingChild = widget.child;

    // 减少动画时直接切换，不播放位移
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _commitPending();
      _ctrl.value = 1.0;
      return;
    }

    // 尚在退场期则只需刷新待切目标；若静止或已进入新内容阶段则重新走一遍完整互斥交接
    if (!_ctrl.isAnimating || _ctrl.value >= 0.34) {
      _ctrl.forward(from: 0.0);
    }
  }

  void _onTick() {
    if (_pendingChild != null && _ctrl.value >= 0.33) {
      setState(_commitPending);
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _pendingChild != null) {
      setState(_commitPending);
    }
  }

  void _commitPending() {
    if (_pendingChild == null) return;
    _displayedIndex = _pendingIndex ?? _displayedIndex;
    _displayedChild = _pendingChild!;
    _pendingIndex = null;
    _pendingChild = null;
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onTick);
    _ctrl.removeStatusListener(_onStatus);
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 稳态与动画态保持完全一致的 Element 树（Opacity(1.0) 与 Offset.zero 零开销），
    // 杜绝动画结束时卸载重建子面板导致分析页柱状条等入场动画二次闪烁
    return AnimatedBuilder(
      animation: _ctrl,
      child: _displayedChild,
      builder: (context, active) {
        final idle = !_ctrl.isAnimating && _pendingChild == null;
        final double opacity;
        final double dx;

        if (idle) {
          opacity = 1.0;
          dx = 0.0;
        } else {
          final t = _ctrl.value.clamp(0.0, 1.0);
          if (t < 0.33) {
            final u = glassInterval(t, 0.0, 0.32);
            opacity = 1.0 - u * u;
            dx = (_forward ? -8.0 : 8.0) * u;
          } else if (t < 0.35) {
            opacity = 0.0;
            dx = _forward ? 12.0 : -12.0;
          } else {
            final u = glassInterval(t, 0.35, 1.0);
            final ease = glassEaseOut(u);
            opacity = ease;
            dx = (_forward ? 12.0 : -12.0) * (1.0 - ease);
          }
        }

        final content = Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: Offset(dx, 0),
            child: active,
          ),
        );
        return widget.expand ? SizedBox.expand(child: content) : content;
      },
    );
  }
}

RectTween _linearRectTween(Rect? begin, Rect? end) =>
    RectTween(begin: begin, end: end);
