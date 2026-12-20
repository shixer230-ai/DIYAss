// DIYAss —— DIY 硬件性价比助手
// 设计与创作：CreativeDesign ZkeRurQwQ / 蓝色大肥鱼Accomplish / 哈基米极其猫
// 版权署名，请勿盗用

import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';

import 'cloud/auth_service.dart';
import 'cloud/cloud_app.dart';
import 'pages/home_shell.dart';
import 'theme/app_theme.dart';
import 'theme/theme_controller.dart';
import 'utils/notification_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ThemeController.instance.init();
  // 初始化本地通知（感谢捐赠等系统消息）
  await NotificationService.instance.init();
  // 初始化云开发（失败不阻塞启动，未就绪/未登录时再提示）
  await CloudApp.init();
  // 恢复云端登录会话（token 未过期则自动登录）
  await AuthService.instance.restore();
  runApp(const DiyAssApp());
}

class DiyAssApp extends StatelessWidget {
  const DiyAssApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ThemeController.instance,
      builder: (context, _) {
        final c = ThemeController.instance;
        return MaterialApp(
          title: 'DIYAss',
          debugShowCheckedModeBanner: false,
          scrollBehavior: const _AppScrollBehavior(),
          theme: buildLightTheme(seed: c.seed),
          darkTheme: buildDarkTheme(seed: c.seed),
          themeMode: c.mode,
          builder: (context, child) => _AppBackground(
            path: c.backgroundPath,
            blur: c.backgroundBlur,
            child: child,
          ),
          home: const HomeShell(),
        );
      },
    );
  }
}

/// 全屏背景层：有自定义图时铺图可选模糊，默认呈现跟随主题色的柔和液态光晕底
class _AppBackground extends StatelessWidget {
  const _AppBackground({
    required this.path,
    required this.blur,
    required this.child,
  });

  final String? path;
  final bool blur;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    if (path == null) {
      final base = Color.lerp(
        isDark ? const Color(0xFF120F13) : const Color(0xFFFCF9FC),
        scheme.primary,
        isDark ? 0.04 : 0.025,
      )!;
      return Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: base),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.85, -0.82),
                radius: 1.05,
                colors: [
                  scheme.primary.withValues(alpha: isDark ? 0.22 : 0.14),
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
                  scheme.tertiary.withValues(alpha: isDark ? 0.16 : 0.11),
                  scheme.tertiary.withValues(alpha: 0),
                ],
              ),
            ),
          ),
          child ?? const SizedBox.shrink(),
        ],
      );
    }

    Widget image = Image.file(File(path!), fit: BoxFit.cover);
    if (blur) {
      image = ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: image,
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        image,
        // 模糊开时遮罩更淡，模糊关时略重，保证文字可读
        ColoredBox(
          color: scheme.surface.withValues(alpha: blur ? 0.35 : 0.55),
        ),
        child ?? const SizedBox.shrink(),
      ],
    );
  }
}

/// 橡皮筋滚动行为
class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
}
