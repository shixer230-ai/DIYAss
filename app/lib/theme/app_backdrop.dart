import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'theme_controller.dart';

/// 预烘焙模糊壁纸缓存：壁纸或模糊开关切换后仅离屏模糊一次，全局与转场底板共享同一纹理
class _BlurredWallpaperCache {
  _BlurredWallpaperCache._();

  static final instance = _BlurredWallpaperCache._();

  final ValueNotifier<int> version = ValueNotifier<int>(0);
  String? _key;
  ui.Image? _baked;
  bool _baking = false;

  ui.Image? imageFor(String key) => _key == key ? _baked : null;

  void ensureBaked({
    required String key,
    required String path,
    required int width,
    required int height,
  }) {
    if (_key == key && (_baked != null || _baking)) return;
    _key = key;
    _baking = true;
    _bake(key, path, width, height);
  }

  Future<void> _bake(String key, String path, int width, int height) async {
    ui.Codec? codec;
    ui.Image? src;
    ui.Picture? pic;
    try {
      final file = File(path);
      if (!await file.exists()) return;
      final bytes = await file.readAsBytes();
      codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: width,
      );
      final frame = await codec.getNextFrame();
      src = frame.image;
      final outW = src.width;
      final outH = src.height;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final paint = Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: 16,
          sigmaY: 16,
          tileMode: TileMode.clamp,
        );
      canvas.drawImage(src, Offset.zero, paint);
      pic = recorder.endRecording();
      final baked = await pic.toImage(outW, outH);
      if (_key != key) {
        baked.dispose();
        return;
      }
      final prev = _baked;
      _baked = baked;
      version.value++;
      // 延后到下一帧绘制完成后释放旧纹理，避免转场中尚未重建的 RawImage 读到已释放图像
      if (prev != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => prev.dispose());
      }
    } catch (_) {
      // 解码失败时静默回退到实时滤镜，不影响正常显示
    } finally {
      pic?.dispose();
      src?.dispose();
      codec?.dispose();
      if (_key == key) _baking = false;
    }
  }
}

/// 全站统一的 100% 不透明同源背景底板：
/// 同时用于根视图与入场路由/展开容器内部，保证容器内像素完全遮蔽下层旧页且与全局壁纸无缝融合
class AppBackdropWall extends StatelessWidget {
  const AppBackdropWall({
    super.key,
    this.path,
    this.blur,
    this.monochrome,
  });

  final String? path;
  final bool? blur;
  final bool? monochrome;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ExcludeSemantics(
        child: RepaintBoundary(
          child: ListenableBuilder(
            listenable: ThemeController.instance,
            builder: (context, _) {
              final ctrl = ThemeController.instance;
              final effectivePath = path ?? ctrl.backgroundPath;
              final effectiveBlur = blur ?? ctrl.backgroundBlur;
              final effectiveMono = monochrome ?? ctrl.useSystemSeed;
              return _BackdropPaint(
                path: effectivePath,
                blur: effectiveBlur,
                monochrome: effectiveMono,
              );
            },
          ),
        ),
      ),
    );
  }
}

class _BackdropPaint extends StatelessWidget {
  const _BackdropPaint({
    required this.path,
    required this.blur,
    required this.monochrome,
  });

  final String? path;
  final bool blur;
  final bool monochrome;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final base = monochrome
        ? (isDark ? const Color(0xFF0E0E10) : const Color(0xFFF5F5F7))
        : Color.lerp(
            isDark ? const Color(0xFF120F13) : const Color(0xFFFCF9FC),
            scheme.primary,
            isDark ? 0.04 : 0.025,
          )!;
    final opaqueBase = base.withAlpha(255);

    if (path == null) {
      return Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: opaqueBase),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.85, -0.82),
                radius: 1.05,
                colors: [
                  scheme.primary.withValues(
                    alpha: monochrome
                        ? (isDark ? 0.07 : 0.05)
                        : (isDark ? 0.22 : 0.14),
                  ),
                  scheme.primary.withValues(alpha: 0),
                ],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-0.88, 0.78),
                radius: 1.1,
                colors: [
                  scheme.tertiary.withValues(
                    alpha: monochrome
                        ? (isDark ? 0.05 : 0.04)
                        : (isDark ? 0.16 : 0.11),
                  ),
                  scheme.tertiary.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ],
      );
    }

    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final targetWidth = (size.width * dpr).round().clamp(480, 1280);
    final blurWidth = (targetWidth ~/ 2).clamp(320, 640);
    final overlayColor = scheme.surface.withValues(alpha: blur ? 0.35 : 0.55);

    if (blur) {
      final cacheKey = '$path@$blurWidth';
      final cache = _BlurredWallpaperCache.instance;
      cache.ensureBaked(
        key: cacheKey,
        path: path!,
        width: blurWidth,
        height: (size.height * dpr ~/ 2).clamp(320, 1280),
      );
      return ValueListenableBuilder<int>(
        valueListenable: cache.version,
        builder: (context, _, _) {
          final baked = cache.imageFor(cacheKey);
          final Widget art = baked != null
              ? RawImage(
                  image: baked,
                  fit: BoxFit.cover,
                  filterQuality: FilterQuality.low,
                )
              : ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(
                    sigmaX: 24,
                    sigmaY: 24,
                    tileMode: TileMode.clamp,
                  ),
                  child: Image.file(
                    File(path!),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    cacheWidth: blurWidth,
                    filterQuality: FilterQuality.low,
                  ),
                );
          return Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: opaqueBase),
              art,
              ColoredBox(color: overlayColor),
            ],
          );
        },
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: opaqueBase),
        Image.file(
          File(path!),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          cacheWidth: targetWidth,
          filterQuality: FilterQuality.medium,
        ),
        ColoredBox(color: overlayColor),
      ],
    );
  }
}

/// 局部视口（如内嵌在底部导航壳与分段栏下方的子容器）对齐根屏幕坐标的不透明同源背景
class ScreenAlignedBackdropWall extends StatelessWidget {
  const ScreenAlignedBackdropWall({
    super.key,
    required this.localOrigin,
    required this.screenSize,
  });

  final Offset localOrigin;
  final Size screenSize;

  @override
  Widget build(BuildContext context) {
    if (localOrigin == Offset.zero) {
      return const AppBackdropWall();
    }
    return ClipRect(
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned(
            left: -localOrigin.dx,
            top: -localOrigin.dy,
            width: screenSize.width,
            height: screenSize.height,
            child: const AppBackdropWall(),
          ),
        ],
      ),
    );
  }
}
