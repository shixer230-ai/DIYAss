import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ai/img_import.dart';
import '../app_info.dart';
import '../cloud/auth_service.dart';
import '../cloud/cloud_sync.dart';
import '../models/build_plan.dart';
import '../storage/avatar_image_store.dart';
import '../storage/background_image_store.dart';
import '../storage/build_plan_store.dart';
import '../theme/app_theme.dart';
import '../theme/theme_controller.dart';
import '../utils/version_check.dart';
import 'account_page.dart';
import 'build_plan_page.dart' show kBuildSlots;

/// 「我的」页：个人信息 + 自定义背景 + 主题色 + 外观（深浅色）+ 关于
class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key, this.onOpenPlanTab});

  /// 「我的」页导入图片生成方案后，切到底部「清单 → 整机方案」的回调
  final VoidCallback? onOpenPlanTab;

  Future<void> _pickBackground(BuildContext context) async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 2160,
      maxHeight: 2160,
    );
    if (file == null) return;
    final path = await BackgroundImageStore.saveImage(file);
    if (!context.mounted) return;
    await ThemeController.instance.setBackground(path);
  }

  Future<void> _pickAvatar(BuildContext context) async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 800,
      maxHeight: 800,
    );
    if (file == null) return;
    final path = await AvatarImageStore.saveImage(file);
    if (!context.mounted) return;
    await ThemeController.instance.setAvatar(path);
    // 已登录则自动把新头像上传到云（尽力而为，不打断本地流程）
    if (!context.mounted) return;
    if (AuthService.instance.isLoggedIn) _uploadAvatar(context);
  }

  Future<void> _editNickname(BuildContext context) async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) =>
          _NicknameDialog(initial: ThemeController.instance.nickname),
    );
    if (result == null) return;
    await ThemeController.instance.setNickname(result);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          ListenableBuilder(
            listenable: ThemeController.instance,
            builder: (context, _) {
              final theme = Theme.of(context);
              return CustomScrollView(
                slivers: [
                  SliverAppBar(
                    pinned: false,
                    floating: false,
                    backgroundColor: Colors.transparent,
                    surfaceTintColor: Colors.transparent,
                    title: const Text('我的'),
                  ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      12,
                      12,
                      12,
                      12 + bottomNavClearance(context),
                    ),
                    sliver: SliverList(
                      delegate: SliverChildListDelegate([
                        _accountCard(context, theme),
                        const SizedBox(height: 16),
                        _sectionTitle(theme, '背景'),
                        _backgroundCard(theme, context),
                        const SizedBox(height: 16),
                        _seedHeader(theme),
                        _seedCard(theme),
                        const SizedBox(height: 16),
                        _sectionTitle(theme, '外观'),
                        _appearanceCard(theme),
                        const SizedBox(height: 16),
                        _sectionTitle(theme, '工具'),
                        _toolsCard(theme, context),
                        const SizedBox(height: 16),
                        _sectionTitle(theme, '关于'),
                        _aboutCard(context, theme),
                      ]),
                    ),
                  ),
                ],
              );
            },
          ),
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: GlassTopChrome(
              featherHeight: 14,
              child: SizedBox.shrink(),
            ),
          ),
        ],
      ),
    );
  }

  /// 顶部卡片：头像 + 昵称 + 账号与云同步（登录/注册、上传头像、退出登录）合并为一块
  Widget _accountCard(BuildContext context, ThemeData theme) {
    final nickname = ThemeController.instance.nickname;
    final avatarPath = ThemeController.instance.avatarPath;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          // 头像 + 昵称
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                _avatar(theme, context, avatarPath),
                const SizedBox(width: 14),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(kPillRadius),
                    onTap: () => _editNickname(context),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ListenableBuilder(
                            listenable: AuthService.instance,
                            builder: (context, _) {
                              final isDonator = AuthService.instance.isDonator;
                              return Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      nickname,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  if (isDonator) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        gradient: const LinearGradient(
                                          colors: [
                                            Color(0xFFFF9800),
                                            Color(0xFFE91E63),
                                          ],
                                        ),
                                        borderRadius: BorderRadius.circular(kPillRadius),
                                      ),
                                      child: Text(
                                        'donator',
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '点击修改昵称',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Icon(
                  Icons.edit_outlined,
                  size: 20,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
          const Divider(indent: 16, endIndent: 16),
          // 账号与云同步区域
          ListenableBuilder(
            listenable: AuthService.instance,
            builder: (context, _) {
              final auth = AuthService.instance;
              if (!auth.isLoggedIn) {
                return ListTile(
                  leading: const Icon(Icons.cloud_outlined),
                  title: const Text('登录 / 注册'),
                  subtitle: const Text('登录后把整机方案同步到云端'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    GlassPageRoute(
                      builder: (_) => const AccountPage(),
                    ),
                  ),
                );
              }
              final accountLabel = (auth.username?.isNotEmpty ?? false)
                  ? auth.username!
                  : (auth.user?.email ?? '');
              return Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.cloud_done_outlined),
                    title: const Text('账号已登录'),
                    subtitle: Text(accountLabel),
                    onTap: () async {
                      await AuthService.instance.refreshUser();
                      await AuthService.instance.refreshDonator();
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.logout),
                    title: const Text('退出登录'),
                    onTap: () => AuthService.instance.signOut(),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  /// 把本地头像图片上传到云存储并存入账号资料
  Future<void> _uploadAvatar(BuildContext context) async {
    final path = ThemeController.instance.avatarPath;
    if (path == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('还没有头像，先点头像从相册选一张')));
      return;
    }
    try {
      final bytes = await File(path).readAsBytes();
      final ext = path.contains('.') ? path.split('.').last : 'jpg';
      await CloudSync.uploadAvatar(bytes, ext);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('头像已上传到云')));
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  /// 头像：有自定义图片则显示图片，否则显示默认人形图标；点击更换，右下角相机小标提示
  Widget _avatar(ThemeData theme, BuildContext context, String? path) {
    return InkWell(
      customBorder: const CircleBorder(),
      onTap: () => _pickAvatar(context),
      child: Stack(
        children: [
          Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: theme.colorScheme.primary.withValues(alpha: 0.35),
                width: 1.5,
              ),
            ),
            child: CircleAvatar(
              radius: 27,
              backgroundColor: theme.colorScheme.primaryContainer,
              backgroundImage: path == null ? null : FileImage(File(path)),
              child: path == null
                  ? Icon(
                      LucideIcons.user_round,
                      size: 28,
                      color: theme.colorScheme.onPrimaryContainer,
                    )
                  : null,
            ),
          ),
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                shape: BoxShape.circle,
                border: Border.all(color: theme.colorScheme.surface, width: 2),
              ),
              child: Icon(
                Icons.camera_alt,
                size: 12,
                color: theme.colorScheme.onPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _backgroundCard(ThemeData theme, BuildContext context) {
    final c = ThemeController.instance;
    final path = c.backgroundPath;
    final hasBg = path != null;
    return Card(
      child: Column(
        children: [
          ListTile(
            leading: const Icon(LucideIcons.image),
            title: Text(hasBg ? '更换背景图片' : '上传背景图片'),
            subtitle: Text(hasBg ? '已设置背景，点此更换' : '从手机相册选一张图片'),
            onTap: () => _pickBackground(context),
          ),
          if (hasBg) ...[
            const Divider(indent: 56, endIndent: 16),
            ListTile(
              leading: const Icon(LucideIcons.image_off),
              title: const Text('移除背景'),
              onTap: () => ThemeController.instance.clearBackground(),
            ),
          ],
          const Divider(indent: 56, endIndent: 16),
          SwitchListTile(
            secondary: const Icon(Icons.blur_on),
            title: const Text('背景模糊'),
            subtitle: const Text('让背景变柔、文字更清晰'),
            value: c.backgroundBlur,
            onChanged: hasBg
                ? (v) => ThemeController.instance.setBackgroundBlur(v)
                : null,
          ),
        ],
      ),
    );
  }

  String _currentSeedName() {
    final c = ThemeController.instance;
    if (c.useSystemSeed) return '系统主题色（黑白）';
    final v = c.seed.toARGB32();
    for (final o in kSeedOptions) {
      if (o.color.toARGB32() == v) return o.name;
    }
    return '';
  }

  Widget _seedHeader(ThemeData theme) {
    final name = _currentSeedName();
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Row(
        children: [
          Text(
            '主题色',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          if (name.isNotEmpty)
            Text(
              name,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }

  Widget _seedCard(ThemeData theme) {
    final c = ThemeController.instance;
    final useSystem = c.useSystemSeed;
    final current = c.seed.toARGB32();
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Row(
          children: [
            Expanded(child: _systemSwatch(theme, useSystem)),
            for (final option in kSeedOptions)
              Expanded(
                child: _swatch(
                  theme,
                  option,
                  !useSystem && current == option.color.toARGB32(),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _systemSwatch(ThemeData theme, bool selected) {
    final scheme = theme.colorScheme;
    return Tooltip(
      message: '系统主题色（黑白）',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => ThemeController.instance.setUseSystemSeed(),
        child: SizedBox(
          height: 44,
          child: Center(
            child: Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(0xFF18181B),
                    Color(0xFF18181B),
                    Color(0xFFF4F4F5),
                    Color(0xFFF4F4F5),
                  ],
                  stops: [0.0, 0.5, 0.5, 1.0],
                ),
                border: Border.all(
                  color: selected
                      ? scheme.onSurface
                      : scheme.outlineVariant.withValues(alpha: 0.7),
                  width: selected ? 2.5 : 0.75,
                ),
              ),
              child: selected
                  ? Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: scheme.onSurface,
                        border: Border.all(color: scheme.surface, width: 1.5),
                      ),
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }

  Widget _swatch(ThemeData theme, SeedOption option, bool selected) {
    return Tooltip(
      message: option.name,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => ThemeController.instance.setSeed(option.color),
        child: SizedBox(
          height: 44,
          child: Center(
            child: Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: option.color,
                shape: BoxShape.circle,
                border: selected
                    ? Border.all(color: theme.colorScheme.onSurface, width: 2.5)
                    : null,
              ),
              child: selected
                  ? const Icon(Icons.check, color: Colors.white, size: 15)
                  : null,
            ),
          ),
        ),
      ),
    );
  }

  Widget _appearanceCard(ThemeData theme) {
    final mode = ThemeController.instance.mode;
    return Card(
      child: Column(
        children: [
          _modeTile(
            theme,
            mode,
            ThemeMode.system,
            Icons.brightness_auto_outlined,
            '跟随系统',
            '跟随手机系统的深浅色设置',
          ),
          const Divider(indent: 56, endIndent: 16),
          _modeTile(
            theme,
            mode,
            ThemeMode.light,
            Icons.light_mode_outlined,
            '浅色',
            '一直使用浅色外观',
          ),
          const Divider(indent: 56, endIndent: 16),
          _modeTile(
            theme,
            mode,
            ThemeMode.dark,
            Icons.dark_mode_outlined,
            '深色',
            '一直使用深色外观',
          ),
        ],
      ),
    );
  }

  Widget _toolsCard(ThemeData theme, BuildContext context) {
    return Card(
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.image_outlined),
            title: const Text('图片导入'),
            subtitle: const Text('识别电商截图生成整机方案'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _importFromImage(context),
          ),
          const Divider(indent: 56, endIndent: 16),
          ListTile(
            leading: const Icon(Icons.ios_share),
            title: const Text('导出配置单'),
            subtitle: const Text('生成纯文本分享到微信或备忘录'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _exportConfig(context),
          ),
          const Divider(indent: 56, endIndent: 16),
          ListTile(
            leading: const Icon(Icons.download),
            title: const Text('导入配置单'),
            subtitle: const Text('粘贴导出的配置单文本还原方案'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _importConfig(context),
          ),
        ],
      ),
    );
  }

  /// 一键图片导入：选图 → 识别 → 命名 → 生成，成功后切到整机方案
  Future<void> _importFromImage(BuildContext context) async {
    final plan = await importPlanFromGallery(context);
    if (plan == null || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已导入「${plan.name}」')),
    );
    onOpenPlanTab?.call();
  }

  /// 一键导出配置单：列出所有整机方案，选一个后用系统分享面板分享
  Future<void> _exportConfig(BuildContext context) async {
    final plans = await BuildPlanStore().loadAll();
    if (!context.mounted) return;
    if (plans.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('还没有整机方案，先去「整机方案」页创建一个')));
      return;
    }
    final plan = await showModalBottomSheet<BuildPlan>(
      context: context,
      builder: (_) => _ExportSheet(plans: plans),
    );
    if (plan == null || !context.mounted) return;
    final name = _planName(plan);
    await SharePlus.instance.share(
      ShareParams(text: configText(plan), subject: '$name 配置单'),
    );
  }

  /// 一键导入配置单：读取剪贴板文本（可手动粘贴修改），解析后还原成新方案
  Future<void> _importConfig(BuildContext context) async {
    String initial = '';
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      initial = data?.text ?? '';
    } catch (_) {
      // 剪贴板读取失败就留空，让用户手动粘贴
    }
    if (!context.mounted) return;
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _ImportDialog(initialText: initial),
    );
    if (text == null || !context.mounted) return;
    final parsed = parseConfig(text);
    if (parsed == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('没识别到配置单内容，请粘贴「导出配置单」生成的文本')),
      );
      return;
    }
    final store = BuildPlanStore();
    final plans = await store.loadAll();
    // 与已有方案重名时追加序号，避免列表里混淆
    var name = parsed.name;
    var n = 2;
    while (plans.any((p) => p.name == name)) {
      name = '${parsed.name} $n';
      n++;
    }
    final plan = BuildPlan(name: name, components: parsed.components);
    plans.add(plan);
    await store.saveAll(plans);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('已导入「$name」')));
  }

  Widget _aboutCard(BuildContext context, ThemeData theme) {
    return Card(
      child: Column(
        children: [
          const _VersionTile(),
          const Divider(indent: 56, endIndent: 16),
          ListTile(
            leading: const Icon(Icons.receipt_long_outlined),
            title: const Text('版本更新日志'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _showVersionLog(context),
          ),
          const Divider(indent: 56, endIndent: 16),
          ListTile(
            leading: Icon(Icons.favorite, color: context.appColors.like),
            title: const Text('增加云服务额度'),
            subtitle: const Text('捐赠支持后，提升 AI 分析、AI 装机与云方案额度'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openDonate(context),
          ),
          const Divider(indent: 56, endIndent: 16),
          ListenableBuilder(
            listenable: AuthService.instance,
            builder: (context, _) {
              final isDonator = AuthService.instance.isDonator;
              final bonus = context.appColors.bonus;
              return ListTile(
                leading: Icon(
                  isDonator
                      ? Icons.workspace_premium
                      : Icons.workspace_premium_outlined,
                  color: isDonator ? bonus : null,
                ),
                title: Text(isDonator ? 'donator 已开通' : '开通 donator'),
                subtitle: Text(
                  isDonator
                      ? '感谢支持，专属标识、50 次 AI、30 万装机额度、5 次云方案已生效'
                      : '捐赠后填订单号自动开通',
                ),
                trailing: isDonator
                    ? Icon(Icons.check_circle, color: bonus)
                    : const Icon(Icons.chevron_right),
                onTap: isDonator ? null : () => _openDonator(context),
              );
            },
          ),
          const Divider(indent: 56, endIndent: 16),
          ListTile(
            leading: const Icon(Icons.gavel_outlined),
            title: const Text('免责声明'),
            subtitle: const Text('分析结果、数据准确性与隐私说明'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openDisclaimer(context),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '© $kCredit',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openDonate(BuildContext context) async {
    final url = kDonateUrl;
    if (url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('捐赠链接尚未配置')),
      );
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// 开通 donator：填爱发电订单号，云函数查单后自动开通
  Future<void> _openDonator(BuildContext context) async {
    if (!AuthService.instance.isLoggedIn) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先登录，再开通 donator')),
      );
      return;
    }
    final orderNo = await showDialog<String>(
      context: context,
      builder: (_) => const _DonatorDialog(),
    );
    if (orderNo == null || !context.mounted) return;
    try {
      await CloudSync.verifyDonation(orderNo);
      await AuthService.instance.markDonatorConfirmed();
      await AuthService.instance.refreshDonator();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('开通成功，感谢支持！٩(◕‿◕｡)۶')),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  void _showVersionLog(BuildContext context) {
    Navigator.push(
      context,
      GlassPageRoute(
        builder: (_) => const _VersionLogPage(),
      ),
    );
  }

  void _openDisclaimer(BuildContext context) {
    Navigator.push(
      context,
      GlassPageRoute(
        builder: (_) => const _DisclaimerPage(),
      ),
    );
  }

  Widget _sectionTitle(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
      child: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.bold,
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  Widget _modeTile(
    ThemeData theme,
    ThemeMode current,
    ThemeMode value,
    IconData icon,
    String title,
    String subtitle,
  ) {
    final selected = current == value;
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: selected
          ? Icon(Icons.check_circle, color: theme.colorScheme.primary)
          : null,
      selected: selected,
      onTap: () => ThemeController.instance.setMode(value),
    );
  }
}

/// 免责声明整页：说明性价比分析、数据准确性、云服务与 AI 功能的边界，以及隐私与数据处理
class _DisclaimerPage extends StatelessWidget {
  const _DisclaimerPage();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: const GlassAppBar(
        title: Text('免责声明'),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          glassAppBarClearance(context) + 16,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          Text(
            '使用本应用前，请阅读以下说明',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          _section(theme, '一、分析与 AI 装机结果', [
            '本应用的性价比排行、六维雷达图、AI 分析、AI 装机配单与整机功耗估算等结果，均为基于算法、参考数据与大模型生成的估算内容，仅供参考，不构成任何购买建议或承诺',
            'AI 生成内容可能存在型号遗漏、价格偏差、兼容判断疏漏或信息滞后，下单前请务必自行核实硬件规格、实付价格、机箱尺寸与供电兼容性，独立做出判断',
          ]),
          _section(theme, '二、数据与行情准确性', [
            '应用内的硬件型号、参考价、跑分、功耗、规格等数据，来自公开资料整理、近期市场行情参考与用户录入，可能存在误差或滞后',
            '硬件与内存等配件价格随市场实时波动，实际以购买平台展示为准；二手或老旧硬件成色与稳定性差异较大，评分仅作参考；跑分与功耗为参考约值，随平台、驱动与测试环境不同会有差异',
            '应用不保证数据绝对准确、完整或实时，因数据偏差造成的任何损失，应用方不承担责任',
          ]),
          _section(theme, '三、云服务与 AI 功能', [
            '账号云同步、AI 分析、AI 装机、对话云同步与 donator 权益等功能，依赖云服务器与第三方服务（如 DeepSeek、爱发电等）',
            '为保障服务稳定，AI 分析、AI 装机与云方案上传均设有每日使用额度；受项目资金、维护成本与第三方政策等因素影响，上述功能及额度可能随时调整、限流或停用，不构成持续提供的承诺',
            '若相关功能停用，本地已保存的数据（整机方案、硬件清单等）不会丢失，核心的本地功能仍可正常使用',
          ]),
          _section(theme, '四、隐私与数据', [
            '本应用以本地功能为主，硬件库浏览、整机方案、性价比分析、兼容性检测、配置单导入导出等均无需登录、无需联网',
            '使用 AI 分析或 AI 装机时，你的配置信息与提问文本会发送至云端 AI 服务用于生成回复，请勿在对话中输入密码、手机号、证件号等个人敏感信息',
            '图片导入在本地完成文字识别，原始图片不会上传；仅当本地识别信息不足时，才把识别出的文字（非图片）发送给云端 AI 做结构化解析',
            '账号功能需要邮箱（用于注册、登录与验证码），仅用于身份识别与云同步，不用于其他用途',
            '登录后，整机方案、自定义硬件项目、AI 装机对话记录可同步至云端以便跨设备查看，头像也可上传到云端存储，你可以随时在应用内删除云端记录；未登录时数据仅保存在本机',
            '开通 donator 需填写爱发电订单号用于核验，不涉及支付密码、银行卡等敏感信息',
            '本应用不收集通讯录、位置、短信等与功能无关的信息，也不会向第三方出售或共享你的数据',
          ]),
          _section(theme, '五、其他', [
            '本应用为独立开发者项目，若因使用本应用（含 AI 生成配置与建议）产生任何直接或间接损失，应用方不承担法律责任',
            '最终解释权归开发者所有',
          ]),
        ],
      ),
    );
  }

  Widget _section(ThemeData theme, String title, List<String> paragraphs) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.bold,
            color: theme.colorScheme.primary,
          ),
        ),
        const SizedBox(height: 8),
        for (final p in paragraphs)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              p,
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
            ),
          ),
        const SizedBox(height: 12),
      ],
    );
  }
}

/// 版本更新日志整页：按版本分组展示，最新在前
class _VersionLogPage extends StatelessWidget {
  const _VersionLogPage();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: const GlassAppBar(
        title: Text('版本更新日志'),
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          glassAppBarClearance(context) + 16,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          for (final entry in kVersionLog) ...[
            Text(
              entry.version,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 8),
            for (final item in entry.items)
              Padding(
                padding: const EdgeInsets.only(bottom: 6, left: 4),
                child: Text(item),
              ),
            const SizedBox(height: 20),
          ],
        ],
      ),
    );
  }
}

/// 修改昵称的对话框，返回非空昵称
class _NicknameDialog extends StatefulWidget {
  const _NicknameDialog({required this.initial});

  final String initial;

  @override
  State<_NicknameDialog> createState() => _NicknameDialogState();
}

class _NicknameDialogState extends State<_NicknameDialog> {
  late final TextEditingController _c = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    final t = _c.text.trim();
    if (t.isEmpty) return;
    Navigator.pop(context, t);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('修改昵称'),
      content: TextField(
        controller: _c,
        autofocus: true,
        maxLength: 20,
        decoration: const InputDecoration(labelText: '昵称'),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          style: capsuleButtonStyle(Theme.of(context), fullWidth: false),
          child: const Text('确定'),
        ),
      ],
    );
  }
}

/// 开通 donator 的对话框：填爱发电订单号
class _DonatorDialog extends StatefulWidget {
  const _DonatorDialog();

  @override
  State<_DonatorDialog> createState() => _DonatorDialogState();
}

class _DonatorDialogState extends State<_DonatorDialog> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    final t = _c.text.trim();
    if (t.isEmpty) return;
    Navigator.pop(context, t);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('开通 donator'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('捐赠后在爱发电订单记录里找到订单号，填到下面即可自动开通'),
          const SizedBox(height: 12),
          TextField(
            controller: _c,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: '爱发电订单号',
              hintText: '形如 2026xxxxx...',
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          style: capsuleButtonStyle(Theme.of(context), fullWidth: false),
          child: const Text('开通'),
        ),
      ],
    );
  }
}

/// 「版本」条目：显示当前版本，后台检测 GitHub 最新 release，有新版本时提示
class _VersionTile extends StatefulWidget {
  const _VersionTile();

  @override
  State<_VersionTile> createState() => _VersionTileState();
}

class _VersionTileState extends State<_VersionTile> {
  String? _latest;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final v = await VersionCheck.latestVersion();
    if (!mounted) return;
    setState(() => _latest = v);
  }

  Future<void> _openUpdate() async {
    final uri = Uri.tryParse(VersionCheck.kReleasesUrl);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final latest = _latest;
    final hasUpdate =
        latest != null && VersionCheck.isNewer(latest, kAppVersion);
    final theme = Theme.of(context);
    final danger = context.appColors.danger;
    return ListTile(
      leading: const Icon(Icons.info_outline),
      title: const Text('版本'),
      subtitle: hasUpdate ? Text('发现新版本 v$latest，点击前往下载') : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasUpdate)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: danger.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(kPillRadius),
              ),
              child: Text(
                '有新版',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: danger,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          const SizedBox(width: 8),
          Text(kAppVersion),
        ],
      ),
      onTap: hasUpdate ? _openUpdate : null,
    );
  }
}

/// 选择要导出的方案
class _ExportSheet extends StatelessWidget {
  const _ExportSheet({required this.plans});

  final List<BuildPlan> plans;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '选择要导出的方案',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (var i = 0; i < plans.length; i++) ...[
                    if (i > 0) const Divider(indent: 40),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        Icons.folder,
                        color: theme.colorScheme.primary,
                        size: 26,
                      ),
                      title: Text(_planName(plans[i])),
                      subtitle: Text('${plans[i].filledCount} 件'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '¥${_fmt(plans[i].total)}',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.primary,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.chevron_right),
                        ],
                      ),
                      onTap: () => Navigator.pop(context, plans[i]),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _planName(BuildPlan plan) => plan.name.isEmpty ? '未命名方案' : plan.name;

String _fmt(double p) =>
    p == p.roundToDouble() ? p.toStringAsFixed(0) : p.toStringAsFixed(2);

/// 把单个整机方案排版成纯文本配置单
String configText(BuildPlan plan) {
  final buf = StringBuffer();
  buf.writeln('【DIYAss 配置单】${_planName(plan)}');
  buf.writeln('──────────────');
  for (final slot in kBuildSlots) {
    if (slot.key == 'storage') {
      for (final c in plan.storages) {
        final brand = c.brand.isEmpty ? '' : ' · ${c.brand}';
        buf.writeln('${slot.label}  ${c.model}$brand  ¥${_fmt(c.price)}');
      }
      continue;
    }
    final c = plan[slot.key];
    if (c == null) continue;
    final brand = c.brand.isEmpty ? '' : ' · ${c.brand}';
    buf.writeln('${slot.label}  ${c.model}$brand  ¥${_fmt(c.price)}');
  }
  buf.writeln('──────────────');
  buf.writeln('总价：¥${_fmt(plan.total)}');
  buf.writeln('—— 来自 DIYAss ——');
  return buf.toString();
}

/// 解析「导出配置单」生成的文本，还原成整机方案；识别不到任何配件时返回 null
/// 格式与 [configText] 一致：方案名从头部读取，配件行按槽位标签+型号+品牌+价格解析
BuildPlan? parseConfig(String text) {
  final lines = text.split('\n').map((e) => e.trim()).toList();

  String name = '';
  const marker = '【DIYAss 配置单】';
  for (final l in lines) {
    final i = l.indexOf(marker);
    if (i >= 0) {
      name = l.substring(i + marker.length).trim();
      break;
    }
  }
  if (name.isEmpty) name = '导入的方案';

  final components = <String, PlanComponent>{};
  final storages = <PlanComponent>[];
  for (final slot in kBuildSlots) {
    for (final l in lines) {
      final prefix = '${slot.label} ';
      if (!l.startsWith(prefix)) continue;
      final rest = l.substring(prefix.length).trim();
      if (rest.isEmpty) break;

      final yen = rest.lastIndexOf('¥');
      var modelBrand = rest;
      var price = 0.0;
      if (yen >= 0) {
        price = double.tryParse(rest.substring(yen + 1).trim()) ?? 0;
        modelBrand = rest.substring(0, yen).trim();
      }
      final parts = modelBrand.split('·');
      final model = parts.first.trim();
      final brand = parts.length > 1 ? parts[1].trim() : '';
      if (model.isEmpty) break;

      final comp = PlanComponent(
        category: slot.category,
        brand: brand,
        model: model,
        price: price,
        platform: '',
      );
      if (slot.key == 'storage') {
        storages.add(comp);
      } else {
        components[slot.key] = comp;
      }
      break;
    }
  }

  if (components.isEmpty && storages.isEmpty) return null;
  return BuildPlan(name: name, components: components, storages: storages);
}

/// 粘贴配置单文本的对话框；打开时自动填充剪贴板内容
class _ImportDialog extends StatefulWidget {
  const _ImportDialog({required this.initialText});

  final String initialText;

  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  late final TextEditingController _c = TextEditingController(
    text: widget.initialText,
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    final t = _c.text.trim();
    if (t.isEmpty) return;
    Navigator.pop(context, t);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('导入配置单'),
      content: TextField(
        controller: _c,
        minLines: 6,
        maxLines: 10,
        decoration: const InputDecoration(
          labelText: '配置单文本',
          hintText: '自动读取剪贴板，也可长按粘贴',
          alignLabelWithHint: true,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          style: capsuleButtonStyle(Theme.of(context), fullWidth: false),
          child: const Text('导入'),
        ),
      ],
    );
  }
}
