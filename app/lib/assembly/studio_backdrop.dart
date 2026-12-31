import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'assembly_style.dart';
import 'studio_photos.dart';

extension StudioContrast on AssemblyStyle {
  bool darkStudio(Brightness brightness) => switch (studio) {
    Studio.auto => brightness == Brightness.dark,
    Studio.light ||
    Studio.sakura ||
    Studio.workshop ||
    Studio.mist ||
    Studio.timber => false,
    Studio.solid => color('background').computeLuminance() < 0.26,
    Studio.blend =>
      Color.lerp(
            color('blendStart'),
            color('blendEnd'),
            0.5,
          )!.computeLuminance() <
          0.26,
    _ => true,
  };
}

/// 同一份绘制同时用于背景选项、装机画面和导出效果图
class StudioBackdrop extends StatelessWidget {
  const StudioBackdrop({super.key, required this.style, this.preview = false});

  final AssemblyStyle style;
  final bool preview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final studio = style.studio;
    if (studio == Studio.auto) {
      // 用当前主题的表面色和主色构建柔光背景，导出的图片也保留这层底色
      final dark = theme.brightness == Brightness.dark;
      Color tinted(double opacity) => Color.alphaBlend(
        scheme.primary.withValues(alpha: opacity),
        scheme.surface,
      );
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(-0.18, -0.18),
            radius: 0.9,
            colors: [
              tinted(dark ? 0.18 : 0),
              tinted(dark ? 0.08 : 0.035),
              tinted(dark ? 0.03 : 0.10),
            ],
          ),
        ),
      );
    }
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(
            painter: _Scene(
              studio,
              style.color('background'),
              style.color('lightA'),
              preview,
              style.color('blendEnd'),
              style.backdropAngle,
            ),
          ),
          if (studio == Studio.photo && style.photoId.isNotEmpty)
            StudioPhotoFrame(
              style: style,
              child: _Photo(
                key: ValueKey(style.photoId),
                id: style.photoId,
                dim: style.photoDim,
                alignment: Alignment(style.photoX, style.photoY),
              ),
            ),
        ],
      ),
    );
  }
}

/// 图片填充和二次放大共用锚点，横竖屏及导出时都不会露出照片边缘
class StudioPhotoFrame extends StatelessWidget {
  const StudioPhotoFrame({super.key, required this.style, required this.child});

  final AssemblyStyle style;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scaled = Transform.scale(
      scale: style.photoScale,
      alignment: Alignment(style.photoX, style.photoY),
      child: child,
    );
    return ClipRect(
      child: style.photoBlur <= 0
          ? scaled
          : ImageFiltered(
              imageFilter: ImageFilter.blur(
                sigmaX: style.photoBlur,
                sigmaY: style.photoBlur,
                tileMode: TileMode.clamp,
              ),
              child: scaled,
            ),
    );
  }
}

class _Photo extends StatefulWidget {
  const _Photo({
    super.key,
    required this.id,
    required this.dim,
    required this.alignment,
  });
  final String id;
  final double dim;
  final Alignment alignment;
  @override
  State<_Photo> createState() => _PhotoState();
}

class _PhotoState extends State<_Photo> {
  late final Future<File> _file = StudioPhotos().file(widget.id);
  bool _warned = false;
  Widget _unavailable() {
    if (!_warned) {
      _warned = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ScaffoldMessenger.maybeOf(context)
              ?.showSnackBar(const SnackBar(content: Text('背景图无法读取，请重新选择照片')));
        }
      });
    }
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<File>(
    future: _file,
    builder: (context, snapshot) {
      if (snapshot.hasError) return _unavailable();
      if (!snapshot.hasData) return const SizedBox.shrink();
      return Image.file(
        snapshot.data!,
        fit: BoxFit.cover,
        alignment: widget.alignment,
        excludeFromSemantics: true,
        color: const Color(0xFF070D1E).withValues(alpha: widget.dim),
        colorBlendMode: BlendMode.srcATop,
        errorBuilder: (_, _, _) => _unavailable(),
      );
    },
  );
}

class _Scene extends CustomPainter {
  const _Scene(
    this.studio,
    this.solid,
    this.accent,
    this.preview,
    this.end,
    this.angle,
  );
  final Studio studio;
  final Color solid;
  final Color accent;
  final bool preview;
  final Color end;
  final int angle;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final w = size.width, h = size.height;
    final bounds = Offset.zero & size;
    final scale = size.shortestSide;
    canvas.save();
    canvas.clipRect(bounds);
    void sky(List<Color> colors, {List<double>? stops}) {
      canvas.drawRect(
        bounds,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: colors,
            stops: stops,
          ).createShader(bounds),
      );
    }

    void glow(double x, double y, double radius, Color color) {
      final rect = Rect.fromCircle(
        center: Offset(w * x, h * y),
        radius: scale * radius,
      );
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [color, color.withValues(alpha: 0)],
            radius: 0.5,
          ).createShader(rect),
      );
    }

    void line(
      double x,
      double y,
      double a,
      double b,
      Color c,
      double thickness,
    ) {
      canvas.drawLine(
        Offset(x * w, y * h),
        Offset(a * w, b * h),
        Paint()
          ..color = c
          ..strokeWidth = thickness,
      );
    }

    void tiles(double horizon, Color ink) {
      for (var i = -10; i <= 10; i++) {
        line(0.5, horizon, 0.5 + i * 0.16, 1, ink, 0.75);
      }
      for (var i = 1; i <= 8; i++) {
        final y = horizon + (1 - horizon) * math.pow(i / 8, 2);
        line(0, y, 1, y, ink, 0.65);
      }
    }

    void sunbeams() {
      for (final start in [-0.18, 0.05, 0.28]) {
        final beam = Path()
          ..moveTo(w * start, 0)
          ..relativeLineTo(w * 0.20, 0)
          ..relativeLineTo(w * 0.51, h * 0.74)
          ..relativeLineTo(-w * 0.20, 0)
          ..close();
        canvas.drawPath(
          beam,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x60FFFFFF), Color(0x0CFFFFFF)],
            ).createShader(bounds),
        );
      }
    }

    switch (studio) {
      case Studio.auto:
      case Studio.light:
      case Studio.night:
      case Studio.photo:
        final dark = studio != Studio.light;
        canvas.drawRect(
          bounds,
          Paint()
            ..shader = RadialGradient(
              center: const Alignment(0.16, -0.25),
              radius: 0.95,
              colors: [
                Color.lerp(
                  dark ? const Color(0xFF313D58) : const Color(0xFFFFFFFF),
                  accent,
                  dark ? 0.1 : 0.04,
                )!,
                dark ? const Color(0xFF0D111B) : const Color(0xFFF4F5F9),
              ],
            ).createShader(bounds),
        );
      case Studio.solid:
        canvas.drawRect(bounds, Paint()..color = solid);
      case Studio.blend:
        // 按屏幕上的真实角度投影，避免宽高比变化时渐变轴跟着倾斜
        final radians = angle * math.pi / 180;
        final dx = math.cos(radians);
        final dy = math.sin(radians);
        final span = dx.abs() * w + dy.abs() * h;
        final axis = Alignment(dx * span / w, dy * span / h);
        canvas.drawRect(
          bounds,
          Paint()
            ..shader = LinearGradient(
              begin: -axis,
              end: axis,
              colors: [solid, end],
            ).createShader(bounds),
        );
      case Studio.aurora:
        sky(const [Color(0xFF081633), Color(0xFF184052), Color(0xFF08131D)]);
        final rng = math.Random(36);
        for (var i = 0; i < (preview ? 24 : 150); i++) {
          canvas.drawCircle(
            Offset(w * rng.nextDouble(), h * rng.nextDouble() * 0.82),
            0.2 + rng.nextDouble() * 0.8,
            Paint()..color = const Color(0x99D4F6FF),
          );
        }
        for (var j = 0; j < 3; j++) {
          final ink = const [
            Color(0xFF53FFC2),
            Color(0xFF54EAF9),
            Color(0xFF9989FF),
          ][j];
          final count = preview ? 80 : 380;
          final brush = Paint()..strokeWidth = w / count + 0.6;
          for (var i = 0; i < count; i++) {
            final t = i / count;
            final x = w * t;
            final y =
                h *
                (0.30 +
                    j * 0.08 +
                    0.072 * math.sin(t * 6 + j * 0.64) -
                    0.08 * t);
            final start = Offset(
              x + 0.18 * w,
              y - h * (0.25 + 0.05 * math.sin(t * 22 + j)),
            );
            final end = Offset(x, y);
            brush.shader = LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: [
                ink.withValues(alpha: 0),
                ink.withValues(alpha: 0.23 + 0.08 * math.sin(t * 45)),
                ink.withValues(alpha: 0),
              ],
              stops: const [0, 0.87, 1],
            ).createShader(Rect.fromPoints(start, end));
            canvas.drawLine(start, end, brush);
          }
        }
        glow(0.03, 0.5, 0.65, const Color(0x4126FFD0));
      case Studio.sakura:
        sky(const [Color(0xFFFFDCE9), Color(0xFFFFF8F6), Color(0xFFFFD8DB)]);
        glow(0.8, 0.22, 0.6, const Color(0xFFFFF6DA));
        final rng = math.Random(56);
        for (var i = 0; i < (preview ? 18 : 63); i++) {
          final x = rng.nextDouble();
          final y = rng.nextDouble();
          if (x > 0.16 && x < 0.84 && y > 0.18 && y < 0.78) continue;
          canvas.save();
          canvas.translate(x * w, y * h);
          canvas.rotate(rng.nextDouble() * 6.28);
          canvas.scale((0.012 + rng.nextDouble() * 0.029) * scale);
          canvas.drawPath(
            Path()
              ..moveTo(0, 0)
              ..quadraticBezierTo(-0.62, 0.65, -0.13, 1)
              ..lineTo(0, 0.83)
              ..lineTo(0.12, 1)
              ..quadraticBezierTo(0.57, 0.54, 0, 0),
            Paint()
              ..color = i.isEven
                  ? const Color(0x88F797B9)
                  : const Color(0xCCFFFFFF),
          );
          canvas.restore();
        }
      case Studio.grid:
        sky(const [Color(0xFF102C50), Color(0xFF145176), Color(0xFF0A2C50)]);
        final n = preview ? 10 : 26;
        final gap = scale / n;
        for (var i = 0; i * gap < w; i++) {
          line(
            i * gap / w,
            0,
            i * gap / w,
            1,
            i % 5 == 0 ? const Color(0x4462DDFF) : const Color(0x2262DDFF),
            0.8,
          );
        }
        for (var i = 0; i * gap < h; i++) {
          line(
            0,
            i * gap / h,
            1,
            i * gap / h,
            i % 5 == 0 ? const Color(0x4462DDFF) : const Color(0x2262DDFF),
            0.8,
          );
        }
        for (final x in [0.055, 0.945]) {
          for (final y in [0.15, 0.85]) {
            canvas.drawCircle(
              Offset(w * x, h * y),
              scale * 0.012,
              Paint()
                ..color = const Color(0x7772E5FF)
                ..style = PaintingStyle.stroke,
            );
            line(x - 0.02, y, x + 0.02, y, const Color(0xAA88F2FF), 1);
            line(x, y - 0.02, x, y + 0.02, const Color(0xAA88F2FF), 1);
          }
        }
      case Studio.sunset:
        sky(
          const [
            Color(0xFF452655),
            Color(0xFFB5556D),
            Color(0xFFFFB262),
            Color(0xFF763E64),
            Color(0xFF271E44),
          ],
          stops: const [0, 0.35, 0.64, 0.65, 1],
        );
        glow(0.77, 0.52, 0.62, const Color(0x99FFCB77));
        canvas.drawCircle(
          Offset(w * 0.77, h * 0.49),
          scale * 0.145,
          Paint()..color = const Color(0xFFFFDE9C),
        );
        tiles(0.65, const Color(0x70F792A7));
      case Studio.workshop:
        sky(
          const [
            Color(0xFFBEC6CE),
            Color(0xFFE2E5EA),
            Color(0xFFFCF9F5),
            Color(0xFFBCC3CA),
          ],
          stops: const [0, 0.72, 0.725, 1],
        );
        for (var i = 0; i < 5; i++) {
          line(i / 4, 0, i / 4, 0.72, const Color(0x2625334B), 1.2);
          for (final t in [0.1, 0.65]) {
            canvas.drawCircle(
              Offset(w * (i / 4 + 0.02), t * h),
              1.4,
              Paint()..color = const Color(0x4425334B),
            );
          }
        }
        sunbeams();
      case Studio.mist:
        sky(const [Color(0xFFB0D9D3), Color(0xFFFFFAE7), Color(0xFF60968E)]);
        canvas.drawCircle(
          Offset(w * 0.70, h * 0.25),
          scale * 0.115,
          Paint()..color = const Color(0xFFFDF4D7),
        );
        for (var j = 0; j < 4; j++) {
          final path = Path()..moveTo(0, h);
          for (var i = 0; i <= 100; i++) {
            final x = i / 100;
            path.lineTo(
              x * w,
              h *
                  (0.48 +
                      j * 0.125 +
                      0.10 * math.sin(x * 6.8 + 0.5 * j) +
                      0.029 * math.cos(19 * x + j) +
                      0.009 * math.sin(x * 86)),
            );
          }
          path
            ..lineTo(w, h)
            ..close();
          canvas.drawPath(
            path,
            Paint()
              ..color = Color.lerp(
                const Color(0x665CA5A0),
                const Color(0xA34C777B),
                j / 3,
              )!,
          );
        }
      case Studio.neon:
        sky(const [Color(0xFF120E2A), Color(0xFF2E2252), Color(0xFF151329)]);
        glow(0.12, 0.49, 0.83, const Color(0x99412BD9));
        glow(0.9, 0.52, 0.7, const Color(0x85FF35CB));
        tiles(0.71, const Color(0x886F56BC));
        for (var i = 0; i < 4; i++) {
          final x = 0.043 + i * 0.1, y = 0.13 + i * 0.095;
          final rect = Rect.fromLTRB(
            w * x,
            h * y,
            w * (1 - x),
            h * (0.81 - i * 0.048),
          );
          for (final width in [8.0, 1.8]) {
            final opacity = (width > 2 ? 0.13 : 0.9) * (1 - i * 0.12);
            canvas.drawRRect(
              RRect.fromRectAndRadius(rect, Radius.circular(scale * 0.023)),
              Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = width * scale / 390
                ..shader = LinearGradient(
                  colors: [
                    const Color(0xFF60FFFF).withValues(alpha: opacity),
                    const Color(0xFFFF84E7).withValues(alpha: opacity),
                  ],
                ).createShader(rect),
            );
          }
        }
      case Studio.circuit:
        sky(const [Color(0xFF101D29), Color(0xFF162931), Color(0xFF0C131B)]);
        final rng = math.Random(83);
        for (var i = 0; i < (preview ? 18 : 72); i++) {
          final x = i.isOdd ? 0.0 : w;
          final dx = i.isOdd ? 1.0 : -1.0;
          final y = h * rng.nextDouble();
          final mid = x + dx * w * (0.035 + rng.nextDouble() * 0.16);
          final end = Offset(mid + dx * scale * 0.12, y + scale * 0.06);
          final color = i % 6 == 0
              ? const Color(0xCC57FFDE)
              : const Color(0x3955A9A8);
          canvas.drawPath(
            Path()
              ..moveTo(x, y)
              ..lineTo(mid, y)
              ..relativeLineTo(dx * scale * 0.06, scale * 0.06)
              ..lineTo(end.dx, end.dy),
            Paint()
              ..color = color
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1,
          );
          canvas.drawCircle(end, 1.6, Paint()..color = color);
        }
      case Studio.timber:
        sky(
          const [
            Color(0xFFECD6B5),
            Color(0xFFFFE9C9),
            Color(0xFFAB7253),
            Color(0xFFD4A87D),
          ],
          stops: const [0, 0.71, 0.714, 1],
        );
        sunbeams();
        final rng = math.Random(44);
        for (var i = 0; i < (preview ? 10 : 98); i++) {
          final y = h * (0.715 + rng.nextDouble() * 0.285);
          final x = w * (rng.nextDouble() - 0.3);
          canvas.drawPath(
            Path()
              ..moveTo(x, y)
              ..relativeCubicTo(0.23 * w, -3, 0.2 * w, 4, 0.75 * w, 0),
            Paint()
              ..color = i % 3 == 0
                  ? const Color(0x30FFF2D5)
                  : const Color(0x2266432F)
              ..strokeWidth = 0.35 + rng.nextDouble()
              ..style = PaintingStyle.stroke,
          );
        }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Scene old) =>
      studio != old.studio ||
      solid != old.solid ||
      end != old.end ||
      angle != old.angle ||
      preview != old.preview ||
      accent != old.accent;
}
