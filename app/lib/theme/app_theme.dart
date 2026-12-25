import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:liquid_glass_bottom_navbar_plus/liquid_glass_bottom_navbar_plus.dart';

import 'page_transitions.dart';

export 'app_backdrop.dart';
export 'page_transitions.dart';

/// 预设主题色（用户可在「我的」页一键切换）
const Color kDefaultSeed = Color(0xFFEC4899);

/// 面板圆角，卡片 弹窗 菜单 底部弹层共用
const double kCardRadius = 28;

/// 面板内部元素圆角，按同心原则取 面板圆角 - 内边距 12
const double kInnerRadius = 16;

/// 胶囊圆角，按钮 输入框 分段控件 标签共用
const double kPillRadius = 999;

/// 底部导航外层胶囊的圆角，NavigationBar 高 68 取半高
const double kNavBarRadius = 34;

/// 语义色，深浅色各一套，避免页面里写死固定色
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.warning,
    required this.success,
    required this.danger,
    required this.bonus,
    required this.like,
  });

  final Color warning;
  final Color success;
  final Color danger;
  final Color bonus;
  final Color like;

  static const light = AppColors(
    warning: Color(0xFFB45309),
    success: Color(0xFF15803D),
    danger: Color(0xFFDC2626),
    bonus: Color(0xFFD99A00),
    like: Color(0xFFE11D48),
  );

  static const dark = AppColors(
    warning: Color(0xFFFBBF24),
    success: Color(0xFF4ADE80),
    danger: Color(0xFFF87171),
    bonus: Color(0xFFFFC53D),
    like: Color(0xFFFB7185),
  );

  @override
  AppColors copyWith({
    Color? warning,
    Color? success,
    Color? danger,
    Color? bonus,
    Color? like,
  }) =>
      AppColors(
        warning: warning ?? this.warning,
        success: success ?? this.success,
        danger: danger ?? this.danger,
        bonus: bonus ?? this.bonus,
        like: like ?? this.like,
      );

  @override
  AppColors lerp(AppColors? other, double t) {
    if (other == null) return this;
    return AppColors(
      warning: Color.lerp(warning, other.warning, t)!,
      success: Color.lerp(success, other.success, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      bonus: Color.lerp(bonus, other.bonus, t)!,
      like: Color.lerp(like, other.like, t)!,
    );
  }
}

extension AppColorsX on BuildContext {
  AppColors get appColors {
    final theme = Theme.of(this);
    return theme.extension<AppColors>() ??
        (theme.brightness == Brightness.dark ? AppColors.dark : AppColors.light);
  }

  /// 次要文字色，替代 Colors.grey，在半透明玻璃上对比度更稳
  Color get mutedText => Theme.of(this).colorScheme.onSurfaceVariant;
}

/// 底部导航悬浮在内容上方时，内容底部需预留的高度：
/// 导航高 68 + 上边距 8 + 下边距 12 = 88（系统底部安全区另算）
const double kNavOverlaySpace = 88;

/// 底部导航悬浮时，内容底部需预留的总高度（含系统底部安全区，不随键盘弹出抖动）
double bottomNavClearance(BuildContext context) =>
    kNavOverlaySpace + MediaQuery.viewPaddingOf(context).bottom;

/// 顶部半透明模糊标题栏的总占位高度（含状态栏安全区），供 extendBodyBehindAppBar 页面顶部留白
double glassAppBarClearance(BuildContext context) =>
    MediaQuery.paddingOf(context).top + kToolbarHeight;

/// 顶部液态玻璃分段条的净高度（条高 48 + 上 6 + 下 10 = 64）
const double kGlassSegmentedHeight = 64;

/// 页面头尾渐进模糊方向
enum ProgressiveBlurDirection {
  /// 顶部边缘：最上方模糊最强，向下平滑衰减到 0px
  top,

  /// 底部边缘：最下方模糊最强，向上平滑衰减到 0px
  bottom,
}

/// 纯透明零接缝页面头尾渐进模糊层：
/// 在 Impeller 下通过 progressive_blur.frag 从内边界 0px 平滑过渡到屏边 maxRadius，
/// 不叠加任何发白/发灰蒙版，也不产生硬裁切线；转场运动期自动停用实时模糊以保证 120Hz 流畅
class ProgressiveEdgeBlur extends StatefulWidget {
  const ProgressiveEdgeBlur({
    super.key,
    required this.direction,
    this.maxRadius = 10.0,
  });

  final ProgressiveBlurDirection direction;
  final double maxRadius;

  static const String shaderAsset = 'shaders/progressive_blur.frag';

  @override
  State<ProgressiveEdgeBlur> createState() => _ProgressiveEdgeBlurState();
}

class _ProgressiveEdgeBlurState extends State<ProgressiveEdgeBlur> {
  static Future<ui.FragmentProgram>? _programFuture;
  static bool? _shaderFilterSupported;

  ui.FragmentShader? _shader;
  bool _failed = false;
  Rect? _globalRect;
  bool _syncScheduled = false;

  static bool get _supportsShaderFilter =>
      _shaderFilterSupported ??= _probeShaderFilter();

  static bool _probeShaderFilter() {
    try {
      return ui.ImageFilter.isShaderFilterSupported;
    } catch (_) {
      return false;
    }
  }

  @override
  void initState() {
    super.initState();
    if (_supportsShaderFilter) _load();
  }

  Future<void> _load() async {
    try {
      _programFuture ??=
          ui.FragmentProgram.fromAsset(ProgressiveEdgeBlur.shaderAsset);
      final program = await _programFuture!;
      if (!mounted) return;
      setState(() => _shader = program.fragmentShader());
    } catch (_) {
      if (!mounted) return;
      setState(() => _failed = true);
    }
  }

  void _scheduleSyncRect() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted) return;
      final ro = context.findRenderObject();
      if (ro is! RenderBox || !ro.hasSize) return;
      final origin = ro.localToGlobal(Offset.zero);
      final rect = origin & ro.size;
      if (rect.isFinite && rect != _globalRect) {
        setState(() => _globalRect = rect);
      }
    });
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final throttled = GlassTransitionScope.isTransitioningOf(context);
    // 订阅键盘高度变化，确保底部输入框随键盘抬升/收起时渐进模糊带坐标同步更新
    MediaQuery.viewInsetsOf(context);
    if (!_supportsShaderFilter || _failed) {
      return const SizedBox.shrink();
    }
    _scheduleSyncRect();
    final shader = _shader;
    if (shader == null) return const SizedBox.shrink();

    final screen = MediaQuery.sizeOf(context);
    final sx = screen.width > 0 ? screen.width : 1.0;
    final sy = screen.height > 0 ? screen.height : 1.0;
    final rect = _globalRect;
    final double bandTop;
    final double bandBottom;
    if (rect != null && rect.height > 0) {
      bandTop = (rect.top / sy).clamp(0.0, 1.0);
      bandBottom = (rect.bottom / sy).clamp(0.0, 1.0);
    } else if (widget.direction == ProgressiveBlurDirection.top) {
      bandTop = 0.0;
      bandBottom = (112.0 / sy).clamp(0.0, 1.0);
    } else {
      bandTop = (1.0 - 112.0 / sy).clamp(0.0, 1.0);
      bandBottom = 1.0;
    }

    // 0..1 为引擎填充的 uSize，从索引 2 开始按 GLSL 声明顺序写入
    shader
      ..setFloat(2, bandTop)
      ..setFloat(3, bandBottom)
      ..setFloat(
        4,
        widget.direction == ProgressiveBlurDirection.top ? 0.0 : 1.0,
      )
      ..setFloat(5, widget.maxRadius / sx);

    return ClipRect(
      child: BackdropFilter(
        enabled: !throttled,
        filter: ui.ImageFilter.shader(shader),
        child: const SizedBox.expand(),
      ),
    );
  }
}

/// 顶部透明悬浮壳：标题栏/分段栏自身全透明，仅在页面顶部边缘叠加零接缝渐进模糊，
/// 让滚动内容自然柔焦消融进页面顶部而不割裂
class GlassTopChrome extends StatelessWidget {
  const GlassTopChrome({
    super.key,
    required this.child,
    this.useSafeArea = true,
    this.featherHeight = 32,
    this.maxRadius = 22.0,
  });

  final Widget child;
  final bool useSafeArea;
  final double featherHeight;
  final double maxRadius;

  @override
  Widget build(BuildContext context) {
    final content = useSafeArea ? SafeArea(bottom: false, child: child) : child;

    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: ProgressiveEdgeBlur(
              direction: ProgressiveBlurDirection.top,
              maxRadius: maxRadius,
            ),
          ),
        ),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            content,
            if (featherHeight > 0)
              IgnorePointer(child: SizedBox(height: featherHeight)),
          ],
        ),
      ],
    );
  }
}

/// 底部全透明悬浮壳：输入栏与悬浮按钮区域保持全透明，不叠加背景模糊
class GlassBottomChrome extends StatelessWidget {
  const GlassBottomChrome({
    super.key,
    required this.child,
    this.useSafeArea = true,
    this.featherHeight = 0,
    this.maxRadius = 0.0,
  });

  final Widget child;
  final bool useSafeArea;
  final double featherHeight;
  final double maxRadius;

  @override
  Widget build(BuildContext context) =>
      useSafeArea ? SafeArea(top: false, child: child) : child;
}

/// 全透明标题栏：配合 Scaffold(extendBodyBehindAppBar: true) 使用，
/// 不画实体底色与分割线，由背景层零接缝渐进模糊自然承接滚动经过的内容
class GlassAppBar extends StatelessWidget implements PreferredSizeWidget {
  const GlassAppBar({
    super.key,
    this.title,
    this.leading,
    this.actions,
    this.automaticallyImplyLeading = true,
    this.centerTitle,
  });

  final Widget? title;
  final Widget? leading;
  final List<Widget>? actions;
  final bool automaticallyImplyLeading;
  final bool? centerTitle;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      title: title,
      leading: leading,
      actions: actions,
      automaticallyImplyLeading: automaticallyImplyLeading,
      centerTitle: centerTitle,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      flexibleSpace: const IgnorePointer(
        child: ProgressiveEdgeBlur(
          direction: ProgressiveBlurDirection.top,
          maxRadius: 18.0,
        ),
      ),
    );
  }
}

/// 主操作按钮，带主题色微晕的液态玻璃胶囊
ButtonStyle capsuleButtonStyle(ThemeData theme, {bool fullWidth = true}) {
  final scheme = theme.colorScheme;
  final isDark = theme.brightness == Brightness.dark;
  final fill = Color.alphaBlend(
    scheme.primary.withValues(alpha: isDark ? 0.22 : 0.14),
    scheme.surface.withValues(alpha: isDark ? 0.58 : 0.72),
  );
  return FilledButton.styleFrom(
    minimumSize: fullWidth ? const Size.fromHeight(48) : const Size(0, 48),
    shape: StadiumBorder(
      side: BorderSide(
        color: scheme.primary.withValues(alpha: isDark ? 0.36 : 0.26),
        width: 0.75,
      ),
    ),
    backgroundColor: fill,
    foregroundColor: scheme.primary,
    disabledBackgroundColor: scheme.surface.withValues(alpha: 0.3),
    disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.4),
    textStyle: theme.textTheme.labelLarge?.copyWith(
      fontWeight: FontWeight.w600,
    ),
  );
}

/// 次级操作按钮，清透玻璃胶囊 + 细描边
ButtonStyle capsuleOutlinedButtonStyle(ThemeData theme) {
  final scheme = theme.colorScheme;
  final isDark = theme.brightness == Brightness.dark;
  return OutlinedButton.styleFrom(
    minimumSize: const Size.fromHeight(48),
    shape: const StadiumBorder(),
    side: BorderSide(
      color: isDark
          ? Colors.white.withValues(alpha: 0.16)
          : scheme.outlineVariant.withValues(alpha: 0.55),
      width: 0.75,
    ),
    backgroundColor: scheme.surface.withValues(alpha: isDark ? 0.38 : 0.52),
    foregroundColor: scheme.primary,
    disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.4),
    textStyle: theme.textTheme.labelLarge?.copyWith(
      fontWeight: FontWeight.w600,
    ),
  );
}

/// 统一液态玻璃容器：斜向半透明渐变 + 镜面细边 + 顶部柔光边缘
/// 不用 BackdropFilter，实时模糊在滚动区域会闪烁
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = kCardRadius,
    this.padding,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final body = padding == null ? child : Padding(padding: padding!, child: child);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: scheme.shadow.withValues(alpha: 0.045),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                scheme.surface.withValues(alpha: isDark ? 0.62 : 0.76),
                scheme.surface.withValues(alpha: isDark ? 0.44 : 0.54),
              ],
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.14)
                    : Colors.white.withValues(alpha: 0.75),
                width: 0.75,
              ),
              // 终点必须用透明白而非 Colors.transparent（透明黑），否则渐变中段会插值出一条灰杠
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.38],
                colors: [
                  Colors.white.withValues(alpha: isDark ? 0.08 : 0.32),
                  Colors.white.withValues(alpha: 0),
                ],
              ),
            ),
            child: body,
          ),
        ),
      ),
    );
  }
}

/// 玻璃输入框 / 胶囊外壳，复用 GlassSurface
class GlassField extends StatelessWidget {
  const GlassField({
    super.key,
    required this.child,
    this.radius = kPillRadius,
  });

  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) =>
      GlassSurface(radius: radius, child: child);
}

/// 液态玻璃选项弹窗的单个条目
class GlassChoiceOption<T> {
  const GlassChoiceOption({
    required this.value,
    required this.icon,
    required this.title,
    this.subtitle,
  });

  final T value;
  final IconData icon;
  final String title;
  final String? subtitle;
}

/// 全站统一的居中液态玻璃选择浮层，替代与玻璃风格割裂的底部不透明弹框
Future<T?> showGlassChoiceDialog<T>({
  required BuildContext context,
  required String title,
  required List<GlassChoiceOption<T>> options,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: title,
    barrierColor: Colors.black.withValues(alpha: isDark ? 0.44 : 0.24),
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (ctx, _, _) => _GlassChoiceDialogBody<T>(
      title: title,
      options: options,
    ),
    transitionBuilder: (ctx, animation, _, child) {
      final t = (animation.status == AnimationStatus.reverse
              ? kGlassReverseCurve.flipped
              : kGlassMotionCurve)
          .transform(animation.value.clamp(0.0, 1.0));
      final opacity = animation.value.clamp(0.0, 1.0);
      final scale = 0.90 + 0.10 * t;
      final dy = (1.0 - t) * 14.0;
      return Opacity(
        opacity: opacity,
        child: Transform.translate(
          offset: Offset(0, dy),
          child: Transform.scale(scale: scale, child: child),
        ),
      );
    },
  );
}

class _GlassChoiceDialogBody<T> extends StatelessWidget {
  const _GlassChoiceDialogBody({
    required this.title,
    required this.options,
  });

  final String title;
  final List<GlassChoiceOption<T>> options;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 348),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(kCardRadius),
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(kCardRadius),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        scheme.surface.withValues(alpha: isDark ? 0.80 : 0.88),
                        scheme.surface.withValues(alpha: isDark ? 0.68 : 0.78),
                      ],
                    ),
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(kCardRadius),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.16)
                            : Colors.white.withValues(alpha: 0.82),
                        width: 0.75,
                      ),
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.0, 0.36],
                        colors: [
                          Colors.white.withValues(alpha: isDark ? 0.08 : 0.34),
                          Colors.white.withValues(alpha: 0),
                        ],
                      ),
                    ),
                    child: Material(
                      type: MaterialType.transparency,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 14, 10, 10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  onPressed: () => Navigator.pop(context),
                                  tooltip: '关闭',
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(
                                    Icons.close_rounded,
                                    size: 20,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Divider(indent: 20, endIndent: 20),
                          for (var i = 0; i < options.length; i++) ...[
                            if (i > 0) const Divider(indent: 54, endIndent: 20),
                            InkWell(
                              onTap: () => Navigator.pop(context, options[i].value),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(20, 15, 16, 15),
                                child: Row(
                                  children: [
                                    Icon(
                                      options[i].icon,
                                      size: 22,
                                      color: scheme.primary,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            options[i].title,
                                            style: theme.textTheme.titleSmall
                                                ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          if (options[i].subtitle != null &&
                                              options[i]
                                                  .subtitle!
                                                  .isNotEmpty) ...[
                                            const SizedBox(height: 2),
                                            Text(
                                              options[i].subtitle!,
                                              style: theme.textTheme.bodySmall
                                                  ?.copyWith(
                                                color: scheme.onSurfaceVariant,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      size: 20,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 6),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶部浮层液态玻璃分段条（固定放在非滚动区，使用真实折射材质）
class GlassSegmentedBar extends StatelessWidget {
  const GlassSegmentedBar({
    super.key,
    required this.labels,
    this.subtitles,
    required this.selectedIndex,
    required this.onSelected,
    this.height = 48,
    this.padding = const EdgeInsets.fromLTRB(12, 8, 12, 4),
  });

  final List<String> labels;
  final List<String>? subtitles;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final double height;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final baseLabel = theme.textTheme.labelLarge ?? const TextStyle();
    final subLabel = (theme.textTheme.labelSmall ?? const TextStyle()).copyWith(
      fontWeight: FontWeight.w500,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Padding(
      padding: padding,
      child: GlassPressFeedback(
        clipRadius: height / 2,
        child: LiquidGlassBottomBar(
          items: [
            for (var i = 0; i < labels.length; i++)
              LiquidGlassBarItem(
                label: labels[i],
                subtitle: (subtitles != null && i < subtitles!.length)
                    ? subtitles![i]
                    : null,
              ),
          ],
          selectedIndex: selectedIndex,
          onDestinationSelected: onSelected,
          height: height,
          margin: EdgeInsets.zero,
          applyBottomInset: false,
          theme: LiquidGlassBarTheme(
            iconColor: scheme.onSurfaceVariant,
            selectedIconColor: scheme.primary,
            labelStyle: baseLabel.copyWith(fontWeight: FontWeight.w500),
            selectedLabelStyle: baseLabel.copyWith(fontWeight: FontWeight.w600),
            subtitleStyle: subLabel,
            pillColor: scheme.primary.withValues(alpha: 0.14),
            showLabels: true,
          ),
        ),
      ),
    );
  }
}

/// 可展开的液态玻璃胶囊：收起时是紧凑全圆角胶囊，点击平滑展开内部内容
class GlassExpandable extends StatefulWidget {
  const GlassExpandable({
    super.key,
    required this.header,
    required this.body,
    this.initiallyExpanded = false,
    this.expanded,
    this.onExpansionChanged,
    this.enabled = true,
    this.framed = true,
    this.leading,
    this.helperText,
  });

  final Widget header;
  final Widget body;
  final bool initiallyExpanded;
  final bool? expanded;
  final ValueChanged<bool>? onExpansionChanged;
  final bool enabled;
  final bool framed;
  final Widget? leading;
  final String? helperText;

  @override
  State<GlassExpandable> createState() => _GlassExpandableState();
}

class _GlassExpandableState extends State<GlassExpandable> {
  late bool _localExpanded = widget.initiallyExpanded;

  bool get _isExpanded => widget.expanded ?? _localExpanded;

  void _toggle() {
    if (!widget.enabled) return;
    final next = !_isExpanded;
    if (widget.expanded == null) {
      setState(() => _localExpanded = next);
    }
    widget.onExpansionChanged?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final open = _isExpanded;
    final hPad = widget.framed ? 16.0 : 0.0;

    final inner = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(
              widget.framed ? kCardRadius : kInnerRadius,
            ),
            onTap: widget.enabled ? _toggle : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 10),
                child: Row(
                  children: [
                    if (widget.leading != null) ...[
                      IconTheme(
                        data: IconThemeData(
                          size: 20,
                          color: scheme.onSurfaceVariant,
                        ),
                        child: widget.leading!,
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(child: widget.header),
                    if (widget.enabled) ...[
                      const SizedBox(width: 8),
                      AnimatedRotation(
                        turns: open ? 0.5 : 0.0,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: open
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Divider(indent: hPad, endIndent: hPad),
                    widget.body,
                  ],
                )
              : const SizedBox.shrink(),
        ),
      ],
    );

    final main = widget.framed
        ? GlassPressFeedback(
            clipRadius: kCardRadius,
            child: GlassSurface(radius: kCardRadius, child: inner),
          )
        : inner;

    if (widget.helperText == null) return main;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        main,
        Padding(
          padding: EdgeInsets.only(left: widget.framed ? 16 : 0, top: 4),
          child: Text(
            widget.helperText!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

/// 液态玻璃胶囊选择器：收起为单行胶囊，点击在原位平滑展开选项列表，选中后自动收起
class GlassDropdown<T> extends StatefulWidget {
  const GlassDropdown({
    super.key,
    required this.initialValue,
    required this.items,
    this.onChanged,
    this.decoration,
    this.menuMaxHeight = 260,
    this.framed = true,
  });

  final T initialValue;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final InputDecoration? decoration;
  final double menuMaxHeight;
  final bool framed;

  @override
  State<GlassDropdown<T>> createState() => _GlassDropdownState<T>();
}

class _GlassDropdownState<T> extends State<GlassDropdown<T>> {
  bool _open = false;

  @override
  void didUpdateWidget(covariant GlassDropdown<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialValue != widget.initialValue && _open) {
      _open = false;
    }
  }

  void _select(T? value) {
    setState(() => _open = false);
    if (value != widget.initialValue) {
      widget.onChanged?.call(value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enabled = widget.onChanged != null;
    final label = widget.decoration?.labelText;

    DropdownMenuItem<T>? current;
    for (final item in widget.items) {
      if (item.value == widget.initialValue) {
        current = item;
        break;
      }
    }
    current ??= widget.items.isNotEmpty ? widget.items.first : null;

    final hPad = widget.framed ? 16.0 : 4.0;
    final valueStyle = theme.textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w600,
      color: enabled ? scheme.onSurface : scheme.onSurfaceVariant,
    );

    final header = Row(
      children: [
        if (label != null && label.isNotEmpty) ...[
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: DefaultTextStyle(
            style: valueStyle ?? const TextStyle(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            child: current?.child ?? const SizedBox.shrink(),
          ),
        ),
      ],
    );

    final body = ConstrainedBox(
      constraints: BoxConstraints(maxHeight: widget.menuMaxHeight),
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < widget.items.length; i++) ...[
              if (i > 0) Divider(indent: hPad, endIndent: hPad),
              _optionRow(theme, widget.items[i], hPad),
            ],
          ],
        ),
      ),
    );

    return GlassExpandable(
      expanded: _open,
      onExpansionChanged: (v) => setState(() => _open = v),
      enabled: enabled,
      framed: widget.framed,
      leading: widget.decoration?.prefixIcon,
      helperText: widget.decoration?.helperText,
      header: header,
      body: body,
    );
  }

  Widget _optionRow(ThemeData theme, DropdownMenuItem<T> item, double hPad) {
    final scheme = theme.colorScheme;
    final selected = item.value == widget.initialValue;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: item.enabled ? () => _select(item.value) : null,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 10),
          color: selected ? scheme.primary.withValues(alpha: 0.08) : null,
          child: Row(
            children: [
              Expanded(
                child: DefaultTextStyle(
                  style: (theme.textTheme.bodyMedium ?? const TextStyle())
                      .copyWith(
                    fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                    color: selected ? scheme.primary : scheme.onSurface,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  child: item.child,
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 8),
                Icon(Icons.check_rounded, size: 18, color: scheme.primary),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 玻璃按压反馈，按下微缩并在手指处叠一个跟随高光
/// 用 Listener 监听，不抢子组件的点击和滑动手势
class GlassPressFeedback extends StatefulWidget {
  const GlassPressFeedback({
    super.key,
    required this.child,
    this.scale = 0.97,
    this.spotlightRadius = 90,
    this.clipRadius = kNavBarRadius,
    this.clipInsets = EdgeInsets.zero,
    this.spotlightColor = Colors.white,
    this.spotlightIntensity = 0.5,
  });

  final Widget child;

  /// 按下时的缩放比例（越小收缩越明显）
  final double scale;

  /// 高光半径（逻辑像素，越大光斑越散）
  final double spotlightRadius;

  /// 玻璃胶囊的圆角半径，用于裁剪高光、对齐胶囊形状
  final double clipRadius;

  /// 玻璃胶囊相对外层的边距（底栏自带 margin 时传入，让高光只画在玻璃内）
  final EdgeInsets clipInsets;

  /// 高光颜色（默认白色）
  final Color spotlightColor;

  /// 高光中心的最大强度（0~1，越大越亮）
  final double spotlightIntensity;

  @override
  State<GlassPressFeedback> createState() => _GlassPressFeedbackState();
}

class _GlassPressFeedbackState extends State<GlassPressFeedback> {
  bool _pressed = false;
  Offset? _pos;

  @override
  Widget build(BuildContext context) {
    const duration = Duration(milliseconds: 120);
    return Listener(
      onPointerDown: (e) => setState(() {
        _pressed = true;
        _pos = e.localPosition;
      }),
      onPointerMove: (e) => setState(() => _pos = e.localPosition),
      onPointerUp: (_) => setState(() => _pressed = false),
      onPointerCancel: (_) => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? widget.scale : 1.0,
        duration: duration,
        curve: Curves.easeOut,
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            widget.child,
            if (_pos != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: Padding(
                    padding: widget.clipInsets,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(widget.clipRadius),
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: _pressed ? 1.0 : 0.0),
                        duration: duration,
                        curve: Curves.easeOut,
                        builder: (context, t, _) {
                          return CustomPaint(
                            painter: _SpotlightPainter(
                              center: _pos! -
                                  Offset(
                                    widget.clipInsets.left,
                                    widget.clipInsets.top,
                                  ),
                              radius: widget.spotlightRadius,
                              intensity: t,
                              color: widget.spotlightColor,
                              maxIntensity: widget.spotlightIntensity,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 跟随手指的径向高光，用 plus 混合叠加
class _SpotlightPainter extends CustomPainter {
  _SpotlightPainter({
    required this.center,
    required this.radius,
    required this.intensity,
    required this.color,
    required this.maxIntensity,
  });

  final Offset center;
  final double radius;
  final double intensity;
  final Color color;
  final double maxIntensity;

  @override
  void paint(Canvas canvas, Size size) {
    if (intensity <= 0) return;
    final shader = ui.Gradient.radial(
      center,
      radius,
      [
        color.withValues(alpha: maxIntensity * intensity),
        color.withValues(alpha: maxIntensity * 0.4 * intensity),
        color.withValues(alpha: 0),
      ],
      [0.0, 0.45, 1.0],
    );
    final paint = Paint()
      ..shader = shader
      ..blendMode = BlendMode.plus;
    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(covariant _SpotlightPainter old) =>
      old.center != center ||
      old.radius != radius ||
      old.intensity != intensity ||
      old.color != color ||
      old.maxIntensity != maxIntensity;
}

class SeedOption {
  const SeedOption(this.name, this.color);

  final String name;
  final Color color;
}

const List<SeedOption> kSeedOptions = [
  SeedOption('玫瑰粉', Color(0xFFEC4899)),
  SeedOption('天空蓝', Color(0xFF3B82F6)),
  SeedOption('青绿', Color(0xFF10B981)),
  SeedOption('活力橙', Color(0xFFF97316)),
  SeedOption('优雅紫', Color(0xFF8B5CF6)),
  SeedOption('热情红', Color(0xFFEF4444)),
  SeedOption('湖水青', Color(0xFF06B6D4)),
  SeedOption('深邃靛', Color(0xFF6366F1)),
];

const _cardRadius = BorderRadius.all(Radius.circular(kCardRadius));

const _inputRadius = BorderRadius.all(Radius.circular(kPillRadius));

/// 兼容旧名，统一指向液态玻璃景深转场
typedef FadePageTransitionsBuilder = GlassPageTransitionsBuilder;

ThemeData buildLightTheme({
  Color seed = kDefaultSeed,
  bool monochrome = false,
  bool transparentBackground = true,
}) {
  final scheme = monochrome
      ? ColorScheme.fromSeed(
          seedColor: const Color(0xFF18181B),
          dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
        )
      : ColorScheme.fromSeed(seedColor: seed);
  return _base(scheme, transparentBackground).copyWith(
    scaffoldBackgroundColor: transparentBackground
        ? Colors.transparent
        : (monochrome ? const Color(0xFFF6F6F8) : const Color(0xFFFDF8FB)),
    colorScheme: scheme.copyWith(surface: Colors.white),
    extensions: const [AppColors.light],
  );
}

ThemeData buildDarkTheme({
  Color seed = kDefaultSeed,
  bool monochrome = false,
  bool transparentBackground = true,
}) {
  final scheme = monochrome
      ? ColorScheme.fromSeed(
          seedColor: const Color(0xFF18181B),
          brightness: Brightness.dark,
          dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
        )
      : ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.dark);
  return _base(scheme, transparentBackground).copyWith(
    scaffoldBackgroundColor: transparentBackground
        ? Colors.transparent
        : (monochrome ? const Color(0xFF0E0E10) : const Color(0xFF191216)),
    extensions: const [AppColors.dark],
  );
}

ThemeData _base(ColorScheme scheme, bool transparentBackground) {
  OutlineInputBorder inputBorder(BorderSide side) => OutlineInputBorder(
        borderRadius: _inputRadius,
        borderSide: side,
      );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    // 玻璃元素不用水波纹，按下只保留轻微高亮
    splashFactory: NoSplash.splashFactory,
    highlightColor: scheme.primary.withValues(alpha: 0.06),
    dividerTheme: DividerThemeData(
      thickness: 0.5,
      space: 0.5,
      color: scheme.outlineVariant.withValues(alpha: 0.45),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: scheme.onSurfaceVariant,
      subtitleTextStyle: TextStyle(
        fontSize: 13,
        color: scheme.onSurfaceVariant,
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: transparentBackground
          ? Colors.transparent
          : scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: scheme.onSurface,
        fontSize: 20,
        fontWeight: FontWeight.w700,
      ),
    ),
    cardTheme: CardThemeData(
      color: scheme.surface.withValues(
        alpha: scheme.brightness == Brightness.dark ? 0.52 : 0.7,
      ),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: _cardRadius,
        side: BorderSide(
          color: scheme.brightness == Brightness.dark
              ? Colors.white.withValues(alpha: 0.12)
              : Colors.white.withValues(alpha: 0.72),
          width: 0.75,
        ),
      ),
      clipBehavior: Clip.antiAlias,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
      isDense: true,
      border: inputBorder(BorderSide(color: scheme.outlineVariant)),
      enabledBorder: inputBorder(BorderSide(color: scheme.outlineVariant)),
      focusedBorder:
          inputBorder(BorderSide(color: scheme.primary, width: 1.5)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: const StadiumBorder(),
        minimumSize: const Size(64, 48),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surface,
      elevation: 0,
      height: 68,
      indicatorColor: scheme.primaryContainer,
      indicatorShape: const CircleBorder(),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      backgroundColor: scheme.surface.withValues(alpha: 0.9),
      contentTextStyle: TextStyle(color: scheme.onSurface),
      shape: StadiumBorder(
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: 0.4),
          width: 0.5,
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(kCardRadius)),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surface,
      elevation: 4,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kCardRadius),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(kCardRadius)),
      ),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: GlassPageTransitionsBuilder(),
        TargetPlatform.iOS: GlassPageTransitionsBuilder(),
        TargetPlatform.macOS: GlassPageTransitionsBuilder(),
        TargetPlatform.windows: GlassPageTransitionsBuilder(),
        TargetPlatform.linux: GlassPageTransitionsBuilder(),
      },
    ),
  );
}
