import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

Future<T?> showGlassDialog<T>({
  required BuildContext context,
  required String title,
  required WidgetBuilder bodyBuilder,
  bool barrierDismissible = true,
  double maxWidth = 348,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: title,
    barrierColor: Colors.black.withValues(alpha: isDark ? 0.44 : 0.24),
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (ctx, _, _) => _GlassDialogShell(
      title: title,
      maxWidth: maxWidth,
      child: bodyBuilder(ctx),
    ),
    transitionBuilder: (ctx, animation, _, child) {
      final t =
          (animation.status == AnimationStatus.reverse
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

class _GlassDialogShell extends StatelessWidget {
  const _GlassDialogShell({
    required this.title,
    required this.child,
    this.maxWidth = 348,
  });

  final String title;
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return AnimatedPadding(
      padding: MediaQuery.viewInsetsOf(context),
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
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
                          scheme.surface.withValues(
                            alpha: isDark ? 0.80 : 0.88,
                          ),
                          scheme.surface.withValues(
                            alpha: isDark ? 0.68 : 0.78,
                          ),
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
                            Colors.white.withValues(
                              alpha: isDark ? 0.08 : 0.34,
                            ),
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
                              padding: const EdgeInsets.fromLTRB(
                                20,
                                14,
                                10,
                                10,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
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
                            child,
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
      ),
    );
  }
}

/// 液态玻璃确认弹窗（用于解构方案、删除、清空等二次确认）
Future<bool?> showGlassConfirmDialog({
  required BuildContext context,
  required String title,
  required String message,
  String confirmLabel = '确定',
  String cancelLabel = '取消',
  bool destructive = false,
}) {
  return showGlassDialog<bool>(
    context: context,
    title: title,
    bodyBuilder: (ctx) {
      final theme = Theme.of(ctx);
      final scheme = theme.colorScheme;
      final isDark = theme.brightness == Brightness.dark;
      final danger = ctx.appColors.danger;
      final confirmStyle = destructive
          ? FilledButton.styleFrom(
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(horizontal: 20),
              shape: StadiumBorder(
                side: BorderSide(
                  color: danger.withValues(alpha: isDark ? 0.42 : 0.30),
                  width: 0.75,
                ),
              ),
              backgroundColor: Color.alphaBlend(
                danger.withValues(alpha: isDark ? 0.22 : 0.12),
                scheme.surface.withValues(alpha: isDark ? 0.58 : 0.72),
              ),
              foregroundColor: danger,
              textStyle: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            )
          : capsuleButtonStyle(theme, fullWidth: false).copyWith(
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 20),
              ),
            );

      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
            child: Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(64, 48),
                    foregroundColor: scheme.onSurfaceVariant,
                    shape: const StadiumBorder(),
                  ),
                  child: Text(cancelLabel),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  style: confirmStyle,
                  child: Text(confirmLabel),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

/// 液态玻璃单行输入弹窗（用于重命名、新建方案、导入命名等）
Future<String?> showGlassTextInputDialog({
  required BuildContext context,
  required String title,
  String initial = '',
  String label = '名称',
  String? hintText,
  String confirmLabel = '确定',
  String cancelLabel = '取消',
  IconData prefixIcon = Icons.edit_outlined,
  TextInputType? keyboardType,
  bool allowEmpty = false,
  String? Function(String trimmed)? validator,
}) {
  return showGlassDialog<String>(
    context: context,
    title: title,
    bodyBuilder: (_) => _GlassTextInputBody(
      initial: initial,
      label: label,
      hintText: hintText,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
      prefixIcon: prefixIcon,
      keyboardType: keyboardType,
      allowEmpty: allowEmpty,
      validator: validator,
    ),
  );
}

class _GlassTextInputBody extends StatefulWidget {
  const _GlassTextInputBody({
    required this.initial,
    required this.label,
    required this.confirmLabel,
    required this.cancelLabel,
    required this.prefixIcon,
    required this.keyboardType,
    required this.allowEmpty,
    this.hintText,
    this.validator,
  });

  final String initial;
  final String label;
  final String? hintText;
  final String confirmLabel;
  final String cancelLabel;
  final IconData prefixIcon;
  final TextInputType? keyboardType;
  final bool allowEmpty;
  final String? Function(String trimmed)? validator;

  @override
  State<_GlassTextInputBody> createState() => _GlassTextInputBodyState();
}

class _GlassTextInputBodyState extends State<_GlassTextInputBody> {
  late final TextEditingController _c = TextEditingController(
    text: widget.initial,
  );
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    final t = _c.text.trim();
    if (t.isEmpty && !widget.allowEmpty) return;
    final err = widget.validator?.call(t);
    if (err != null && err.isNotEmpty) {
      setState(() => _error = err);
      return;
    }
    Navigator.pop(context, t);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final danger = context.appColors.danger;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GlassField(
                child: TextField(
                  controller: _c,
                  autofocus: true,
                  keyboardType: widget.keyboardType,
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  decoration: InputDecoration(
                    labelText: widget.label,
                    hintText: widget.hintText,
                    prefixIcon: Icon(widget.prefixIcon, size: 20),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                  ),
                  onSubmitted: (_) => _submit(),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    _error!,
                    style: theme.textTheme.bodySmall?.copyWith(color: danger),
                  ),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                style: TextButton.styleFrom(
                  minimumSize: const Size(64, 48),
                  foregroundColor: scheme.onSurfaceVariant,
                  shape: const StadiumBorder(),
                ),
                child: Text(widget.cancelLabel),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _submit,
                style: capsuleButtonStyle(theme, fullWidth: false).copyWith(
                  padding: const WidgetStatePropertyAll(
                    EdgeInsets.symmetric(horizontal: 20),
                  ),
                ),
                child: Text(widget.confirmLabel),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
