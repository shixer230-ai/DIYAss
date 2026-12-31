import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'assembly_dialogs.dart';

/// 与原版方案页的快捷操作栏共用相同的主题、分隔线和按压反馈
class ViewControls extends StatelessWidget {
  const ViewControls({
    super.key,
    required this.onAngle,
    required this.onFull,
    required this.full,
    required this.spinning,
    this.onSpin,
  });

  final VoidCallback onAngle;
  final VoidCallback onFull;
  final bool full;
  final VoidCallback? onSpin;
  final bool spinning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget action(IconData icon, String title, String tip, VoidCallback onTap) {
      return Expanded(
        child: Tooltip(
          message: tip,
          excludeFromSemantics: true,
          child: Semantics(
            label: tip,
            button: true,
            excludeSemantics: true,
            onTap: onTap,
            child: InkWell(
              onTap: onTap,
              child: SizedBox(
                height: 44,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, color: scheme.primary, size: 17),
                        const SizedBox(width: 6),
                        Text(
                          title,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: scheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final divider = Container(
      height: 18,
      width: 0.5,
      color: scheme.outlineVariant.withValues(alpha: 0.45),
    );
    return GlassPressFeedback(
      clipRadius: kPillRadius,
      child: GlassSurface(
        radius: kPillRadius,
        child: Material(
          type: MaterialType.transparency,
          child: Row(
            children: [
              action(Icons.view_in_ar_outlined, '视角', '切换视角', onAngle),
              if (onSpin != null) ...[
                divider,
                action(
                  spinning ? Icons.pause_rounded : Icons.rotate_right_rounded,
                  spinning ? '暂停' : '旋转',
                  spinning ? '停止旋转' : '自动旋转',
                  onSpin!,
                ),
              ],
              divider,
              action(
                full ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
                full ? '退出' : '全屏',
                full ? '退出全屏' : '全屏查看',
                onFull,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 原版菜单按固定行高定位，横屏或大字号放不下时使用可滚动的弹窗
class ViewMenu extends StatelessWidget {
  const ViewMenu({super.key, required this.actions});
  final List<GlassMenuAction> actions;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final scale = MediaQuery.textScalerOf(context);
    final height = size.height - MediaQuery.viewPaddingOf(context).vertical;
    const tooltip = '更多视图选项';
    if (height >= 112 + 50 * actions.length && scale.scale(14) <= 17) {
      return GlassMoreMenuButton(
        tooltip: tooltip,
        itemsBuilder: (_) => actions,
      );
    }
    return IconButton(
      tooltip: tooltip,
      icon: const Icon(Icons.more_vert_rounded),
      onPressed: () async {
        final choice = await showGlassDialog<GlassMenuAction>(
          context: context,
          title: '更多选项',
          bodyBuilder: (dialog) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final action in actions)
                ListTile(
                  leading: Icon(action.icon),
                  title: Text(action.label),
                  enabled: action.enabled,
                  onTap: () => Navigator.pop(dialog, action),
                ),
            ],
          ),
        );
        if (context.mounted) choice?.onTap();
      },
    );
  }
}
