// DIYAss —— DIY 硬件性价比助手
// 设计与创作：CreativeDesign ZkeRurQwQ / 蓝色大肥鱼Accomplish / 哈基米极其猫
// 版权署名，请勿盗用

import 'package:flutter/material.dart';

import 'cloud/auth_service.dart';
import 'cloud/cloud_app.dart';
import 'pages/home_shell.dart';
import 'storage/market_price_store.dart';
import 'theme/app_theme.dart';
import 'theme/theme_controller.dart';
import 'utils/notification_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ThemeController.instance.init();
  await MarketPriceStore.instance.init();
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
          theme: buildLightTheme(seed: c.seed, monochrome: c.useSystemSeed),
          darkTheme: buildDarkTheme(seed: c.seed, monochrome: c.useSystemSeed),
          themeMode: c.mode,
          builder: (context, child) => _AppBackground(
            path: c.backgroundPath,
            blur: c.backgroundBlur,
            monochrome: c.useSystemSeed,
            child: child,
          ),
          home: const HomeShell(),
        );
      },
    );
  }
}

/// 全屏背景层：背景放进独立 RepaintBoundary，键盘动画与输入光标闪烁时不重绘底层模糊图
class _AppBackground extends StatelessWidget {
  const _AppBackground({
    required this.path,
    required this.blur,
    required this.monochrome,
    required this.child,
  });

  final String? path;
  final bool blur;
  final bool monochrome;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        AppBackdropWall(
          path: path,
          blur: blur,
          monochrome: monochrome,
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
