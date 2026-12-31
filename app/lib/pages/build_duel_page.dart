import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../analysis/build_duel.dart';
import '../models/build_plan.dart';
import '../models/hardware_spec.dart';
import '../theme/app_theme.dart';
import 'duel_versus.dart';

extension _DuelColors on ColorScheme {
  // 取应用内的主题色，在动画帧之间复用明暗两套结果
  static final _sky = _tones('天空蓝');
  static final _violet = _tones('优雅紫');

  static Map<Brightness, Color> _tones(String name) {
    final seed = kSeedOptions.firstWhere((option) => option.name == name);
    return {
      for (final mode in Brightness.values)
        mode: ColorScheme.fromSeed(
          seedColor: seed.color,
          brightness: mode,
          dynamicSchemeVariant: DynamicSchemeVariant.vibrant,
        ).primary,
    };
  }

  Color get opponent {
    final base = HSLColor.fromColor(primary);
    if (base.saturation < 0.05) return secondary;
    final blue = base.hue >= 178 && base.hue < 242;
    return (blue ? _violet : _sky)[brightness]!;
  }
}

class BuildDuelPage extends StatefulWidget {
  const BuildDuelPage({
    super.key,
    required this.plan,
    required this.opponents,
    required this.library,
  });

  final BuildPlan plan;
  final List<BuildPlan> opponents;
  final List<HardwareSpec> library;

  @override
  State<BuildDuelPage> createState() => _BuildDuelPageState();
}

class _BuildDuelPageState extends State<BuildDuelPage>
    with SingleTickerProviderStateMixin {
  final _scroll = ScrollController();
  late final AnimationController _play;
  late List<BuildPlan> _options;
  BuildPlan? _opponent;
  BuildDuel? _duel;
  bool _running = false;
  int _shown = 0;

  @override
  void initState() {
    super.initState();
    _play = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4200),
    )..addListener(_advance);
    _readPlans();
  }

  @override
  void didUpdateWidget(BuildDuelPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.plan != widget.plan ||
        oldWidget.opponents != widget.opponents ||
        oldWidget.library != widget.library) {
      _readPlans();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) && _running) {
      _play.value = 1;
    }
  }

  @override
  void dispose() {
    _play.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _readPlans() {
    _options = duelOpponents(widget.plan, widget.opponents);
    final existing = _options.where((p) => p.id == _opponent?.id).firstOrNull;
    _select(existing ?? _options.firstOrNull);
  }

  void _select(BuildPlan? next) {
    _running = false;
    _shown = 0;
    _play.reset();
    _opponent = next;
    _duel = next == null ? null : BuildDuel(widget.plan, next, widget.library);
  }

  Future<void> _switchOpponent() async {
    final chosen = await showDialog<BuildPlan>(
      context: context,
      builder: (context) =>
          _OpponentList(options: _options, selected: _opponent!),
    );
    if (!mounted || chosen == null || chosen.id == _opponent?.id) return;
    final current = _options.where((p) => p.id == chosen.id).firstOrNull;
    if (current == null) return;
    setState(() => _select(current));
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _advance() {
    if (!_running) return;
    final count = _duel!.rounds.length;
    final shown = (_play.value * count + 0.25).floor().clamp(0, count);
    if (_shown != shown || _play.value == 1) {
      setState(() {
        _shown = shown;
        _running = _play.value < 1;
      });
    }
  }

  void _startOrSkip() {
    if (_running) {
      _play.value = 1;
      return;
    }
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _shown = 0;
      _running = true;
    });
    if (MediaQuery.disableAnimationsOf(context)) {
      _play.value = 1;
    } else {
      _play.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final duel = _duel;
    final theme = Theme.of(context);
    final change = _options.length > 1;
    final narrow =
        MediaQuery.sizeOf(context).width <
        MediaQuery.textScalerOf(context).scale(176) + 132;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassAppBar(
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '配置斗蛐蛐',
            style: theme.textTheme.titleLarge?.merge(
              theme.appBarTheme.titleTextStyle,
            ),
          ),
        ),
        actions: [
          if (change)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: GlassPressFeedback(
                child: narrow
                    ? IconButton(
                        tooltip: '换对手',
                        onPressed: _running ? null : _switchOpponent,
                        icon: const Icon(Icons.swap_horiz_rounded),
                      )
                    : TextButton.icon(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: _running ? null : _switchOpponent,
                        icon: const Icon(Icons.swap_horiz_rounded),
                        label: const Text('换对手'),
                      ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: duel == null
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('再建一套方案，就可以开比了', textAlign: TextAlign.center),
                ),
              )
            : Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: SingleChildScrollView(
                    controller: _scroll,
                    physics: const BouncingScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      16,
                      MediaQuery.paddingOf(context).top + kToolbarHeight + 12,
                      16,
                      16,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _Lineup(
                          left: widget.plan,
                          right: _opponent!,
                          duel: duel,
                          shown: _shown,
                          running: _running,
                          animation: _play,
                        ),
                        const SizedBox(height: 12),
                        for (final (index, round) in duel.rounds.indexed)
                          _Round(
                            index: index,
                            round: round,
                            count: duel.rounds.length,
                            animation: _play,
                            revealed: index < _shown,
                            active: _running && index == _shown,
                          ),
                        if (duel.ranked && _shown == duel.rounds.length)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
                            child: Text(
                              duel.takeaway,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        for (final warning in duel.warnings)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 2, 4, 4),
                            child: Text(
                              warning,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.error,
                              ),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Text(
                            [
                              if (duel.ranked)
                                '每项 1 分，平局不计分'
                              else
                                '仅对照已有数据，暂不计分',
                              if (duel.hasReferencePrice) '总价含参考价',
                            ].join('，'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const _Rules(),
                      ],
                    ),
                  ),
                ),
              ),
      ),
      bottomNavigationBar: GlassBottomChrome(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 648),
              child: GlassPressFeedback(
                child: FilledButton(
                  style: capsuleButtonStyle(theme),
                  onPressed: duel == null
                      ? () => Navigator.maybePop(context)
                      : _startOrSkip,
                  child: Text(
                    duel == null
                        ? '返回'
                        : _running
                        ? '跳过'
                        : _shown > 0
                        ? '再比一次'
                        : '开始对比',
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

String _part(BuildPlan plan, String slot) {
  final model = plan[slot]?.model.trim() ?? '';
  if (model.isEmpty) return slot == 'cpu' ? '未选处理器' : '未选独显';
  return model.replaceFirst(
    RegExp(r'^(?:酷睿|GeForce|Radeon)\s+', caseSensitive: false),
    '',
  );
}

class _Lineup extends StatelessWidget {
  final BuildPlan left;
  final BuildPlan right;
  final BuildDuel duel;
  final int shown;
  final bool running;
  final Animation<double> animation;

  const _Lineup({
    required this.left,
    required this.right,
    required this.duel,
    required this.shown,
    required this.running,
    required this.animation,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (a, b) = duel.scoreAt(shown);
    final status = running && shown < duel.rounds.length
        ? '第 ${shown + 1} 回合'
        : shown == 0
        ? '五项对比'
        : switch (duel.outcome) {
            DuelOutcome.left => '左侧胜出',
            DuelOutcome.right => '右侧胜出',
            DuelOutcome.draw => '平分秋色',
            DuelOutcome.unknown => '仅作对照',
          };

    Widget side(BuildPlan plan, Color color) => Expanded(
      child: Column(
        children: [
          Tooltip(
            message: duelName(plan),
            child: LayoutBuilder(
              builder: (_, bounds) {
                final typography = bounds.maxWidth < 146
                    ? theme.textTheme.titleSmall
                    : theme.textTheme.titleMedium;
                return Text(
                  duelName(plan),
                  style: typography?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w700,
                  ),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                );
              },
            ),
          ),
          const SizedBox(height: 4),
          for (final slot in ['cpu', 'gpu'])
            Tooltip(
              message: _part(plan, slot),
              child: Text(
                _part(plan, slot),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textDirection: TextDirection.ltr,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );

    Widget score(int n, Color color) => Expanded(
      child: TweenAnimationBuilder<double>(
        key: ValueKey(n),
        tween: Tween(begin: n == 0 ? 1.0 : 0.84, end: 1.0),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 200),
        curve: Curves.easeOutBack,
        builder: (context, scale, child) => Transform.scale(
          scale: scale,
          child: Center(child: child),
        ),
        child: Text(
          duel.ranked ? '$n' : '—',
          style: theme.textTheme.headlineMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w800,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );

    return Column(
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            side(left, colors.primary),
            DuelVersus(
              left: colors.primary,
              right: colors.opponent,
              animation: animation,
              rounds: duel.rounds.length,
            ),
            side(right, colors.opponent),
          ],
        ),
        const SizedBox(height: 12),
        Semantics(
          liveRegion: true,
          excludeSemantics: true,
          label: duel.ranked ? '$status，$a 比 $b' : status,
          child: Row(
            children: [
              score(a, colors.primary),
              Flexible(
                flex: 2,
                child: Center(
                  child: Text(
                    status,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              score(b, colors.opponent),
            ],
          ),
        ),
      ],
    );
  }
}

class _Round extends StatelessWidget {
  const _Round({
    required this.index,
    required this.round,
    required this.count,
    required this.animation,
    required this.revealed,
    required this.active,
  });

  final int index;
  final DuelRound round;
  final int count;
  final Animation<double> animation;
  final bool revealed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final winner = revealed ? round.outcome : null;
    final highlight = switch (winner) {
      DuelOutcome.left => scheme.primary,
      DuelOutcome.right => scheme.opponent,
      _ => scheme.onSurfaceVariant,
    };
    final caption = revealed
        ? round.margin
        : switch (round.metric) {
            DuelMetric.single || DuelMetric.multi => 'CPU-Z，越高越好',
            DuelMetric.graphics => 'Time Spy，越高越好',
            DuelMetric.watts => 'CPU 和显卡，越低越好',
            DuelMetric.price => '越低越好',
          };
    final winnerText = switch (winner) {
      DuelOutcome.left => '左侧',
      DuelOutcome.right => '右侧',
      _ => '',
    };
    final animate = !MediaQuery.disableAnimationsOf(context);
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(6, 0, 6, 5),
      child: Row(
        children: [
          Text(
            round.metric.label,
            style: theme.textTheme.titleSmall?.copyWith(
              color: active ? scheme.primary : scheme.onSurface,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              caption,
              textAlign: TextAlign.end,
              style: theme.textTheme.bodySmall?.copyWith(
                color: highlight,
                fontWeight: revealed ? FontWeight.w700 : FontWeight.w400,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );

    return Semantics(
      label: revealed
          ? '${round.metric.label}，左侧 ${round.metric.format(round.left)}，右侧 ${round.metric.format(round.right)}，$winnerText$caption'
          : '${round.metric.label}，$caption',
      excludeSemantics: true,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: animate ? 0.0 : 1.0, end: 1.0),
        duration: animate ? const Duration(milliseconds: 560) : Duration.zero,
        curve: Interval(index * 0.07, 1, curve: Curves.easeOutCubic),
        builder: (_, progress, child) => Opacity(
          opacity: progress,
          child: Transform.translate(
            offset: Offset(0, (1 - progress) * 18),
            child: child,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            children: [
              header,
              RepaintBoundary(
                child: LayoutBuilder(
                  builder: (context, bounds) {
                    final height = math.max(
                      46.0,
                      MediaQuery.textScalerOf(context).scale(16) + 16,
                    );
                    final width = bounds.maxWidth;
                    final known = round.outcome != DuelOutcome.unknown;
                    final live = active && animate && known;
                    Widget bars(double phase) {
                      final drive = Curves.easeInCubic.transform(
                        (phase / 0.42).clamp(0.0, 1.0),
                      );
                      final press = Curves.easeOutBack.transform(
                        ((phase - 0.42) / 0.58).clamp(0.0, 1.0),
                      );
                      final back = math.sin(
                        math.pi * (phase / 0.42).clamp(0.0, 1.0),
                      );
                      final hit = math.sin(
                        math.pi * ((phase - 0.38) / 0.37).clamp(0.0, 1.0),
                      );
                      final distance = 6.0 + back * width * 0.18 - hit * 5.5;
                      final left =
                          (width - distance) *
                          (0.5 + (round.share.clamp(0.32, 0.68) - 0.5) * press);
                      final right = width - distance - left;
                      final mid = left + distance / 2;
                      Widget side(bool first, double extent) {
                        final value = first ? round.left : round.right;
                        final won =
                            round.outcome ==
                            (first ? DuelOutcome.left : DuelOutcome.right);
                        final tint = first ? scheme.primary : scheme.opponent;
                        final rise = won ? hit * 0.07 : -hit * 0.04;
                        return Positioned(
                          left: first ? 0 : null,
                          right: first ? null : 0,
                          width: extent,
                          height: height,
                          child: Transform.scale(
                            scaleY: 1 + rise,
                            child: _DuelCapsule(
                              key: ValueKey(
                                'duel-$index-${first ? 'left' : 'right'}',
                              ),
                              paintLeft: first,
                              tint: tint,
                              strength: known ? math.max(drive, back * 0.8) : 0,
                              winning: won && revealed,
                              sweep: phase,
                              value: revealed
                                  ? round.metric.format(value)
                                  : '—',
                              ready: revealed,
                            ),
                          ),
                        );
                      }

                      return SizedBox(
                        height: height,
                        width: width,
                        child: Stack(
                          key: ValueKey('duel-track-$index'),
                          clipBehavior: Clip.none,
                          children: [
                            side(true, left),
                            side(false, right),
                            if (phase > 0.38 && phase < 0.96)
                              Positioned.fill(
                                child: IgnorePointer(
                                  child: CustomPaint(
                                    painter: _ClashPainter(
                                      x: mid,
                                      progress: (phase - 0.38) / 0.58,
                                      color: switch (round.outcome) {
                                        DuelOutcome.left => scheme.primary,
                                        DuelOutcome.right => scheme.opponent,
                                        _ => scheme.onSurfaceVariant,
                                      },
                                      light: theme.brightness == Brightness.dark
                                          ? scheme.onSurface
                                          : scheme.surface,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    }

                    if (!live) return bars(revealed && known ? 1 : 0);
                    return AnimatedBuilder(
                      animation: animation,
                      builder: (_, _) => bars(
                        ((animation.value * count - index) / 0.75).clamp(
                          0.0,
                          1.0,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// 与性价比排行保持同一条高、边线和高光，右侧沿交锋方向镜像
class _DuelCapsule extends StatelessWidget {
  const _DuelCapsule({
    super.key,
    required this.paintLeft,
    required this.tint,
    required this.strength,
    required this.winning,
    required this.sweep,
    required this.value,
    required this.ready,
  });

  final bool paintLeft, winning, ready;
  final Color tint;
  final double strength, sweep;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final scheme = theme.colorScheme;
    final enabled = !MediaQuery.disableAnimationsOf(context);
    final white = dark ? scheme.onSurface : scheme.surface;
    final color = Color.lerp(
      scheme.outlineVariant,
      tint,
      0.44 + strength * 0.56,
    )!;
    final from = winning ? (dark ? 0.32 : 0.24) : (dark ? 0.22 : 0.16);
    final to = winning ? (dark ? 0.18 : 0.12) : (dark ? 0.10 : 0.07);
    final border = BorderRadius.circular(kPillRadius);
    final outer = paintLeft ? Alignment.centerLeft : Alignment.centerRight;
    final inner = paintLeft ? Alignment.centerRight : Alignment.centerLeft;
    final ratio = 0.52 + 0.48 * strength;
    final streak = (sweep / 0.58).clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: border,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: border,
          gradient: LinearGradient(
            begin: outer,
            end: inner,
            colors: [
              color.withValues(alpha: from * ratio),
              color.withValues(alpha: to * ratio),
            ],
          ),
        ),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: border,
            border: Border.all(
              color: color.withValues(alpha: (winning ? 0.42 : 0.24) * ratio),
              width: 0.75,
            ),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0, 0.45],
              colors: [
                white.withValues(alpha: dark ? 0.08 : 0.28),
                white.withValues(alpha: 0),
              ],
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (streak > 0 && streak < 1)
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment(outer.x * (1.65 - 2.7 * streak), -0.28),
                      end: Alignment(outer.x * (0.97 - 2.7 * streak), 0.28),
                      colors: [
                        white.withValues(alpha: 0),
                        white.withValues(
                          alpha:
                              math.sin(math.pi * streak) * (dark ? 0.24 : 0.68),
                        ),
                        white.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  textDirection: paintLeft
                      ? TextDirection.ltr
                      : TextDirection.rtl,
                  children: [
                    Expanded(
                      child: Align(
                        alignment: outer,
                        child: TweenAnimationBuilder<double>(
                          key: ValueKey(ready),
                          tween: Tween(
                            begin: ready && enabled ? 0.0 : 1.0,
                            end: 1.0,
                          ),
                          duration: enabled
                              ? const Duration(milliseconds: 240)
                              : Duration.zero,
                          curve: Curves.easeOutBack,
                          builder: (_, v, child) => Transform.translate(
                            offset: Offset((1 - v) * (paintLeft ? -10 : 10), 0),
                            child: Transform.scale(
                              alignment: outer,
                              scale: 1 - (1 - v) * (winning ? 0.22 : 0.1),
                              child: child,
                            ),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              value,
                              textDirection: TextDirection.ltr,
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: ready
                                    ? (winning ? tint : scheme.onSurface)
                                    : scheme.onSurfaceVariant,
                                fontWeight: winning
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (winning) ...[
                      const SizedBox(width: 6),
                      TweenAnimationBuilder<double>(
                        tween: Tween(begin: enabled ? 0.25 : 1.0, end: 1.0),
                        duration: enabled
                            ? const Duration(milliseconds: 260)
                            : Duration.zero,
                        curve: Curves.easeOutBack,
                        builder: (_, factor, child) => Transform.scale(
                          scale: factor,
                          child: Transform.rotate(
                            angle: (1 - factor) * (paintLeft ? -0.42 : 0.42),
                            child: child,
                          ),
                        ),
                        child: Icon(
                          Icons.emoji_events_rounded,
                          size: 19,
                          color: context.appColors.bonus,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ClashPainter extends CustomPainter {
  const _ClashPainter({
    required this.x,
    required this.progress,
    required this.color,
    required this.light,
  });
  final double x, progress;
  final Color color, light;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(x, size.height / 2);
    final p = Curves.easeOutCubic.transform(progress.clamp(0.0, 1.0));
    final opacity = math.sin(math.pi * math.sqrt(progress)).clamp(0.0, 1.0);
    final glow = Paint()
      ..shader = RadialGradient(
        colors: [
          light.withValues(alpha: opacity),
          light.withValues(alpha: opacity * 0.56),
          light.withValues(alpha: 0),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: 24));
    canvas.drawCircle(center, 24, glow);

    final radius = 15 * opacity;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-0.18 + progress * 0.36);
    final star = Path()
      ..moveTo(0, -radius)
      ..quadraticBezierTo(radius * 0.09, -radius * 0.11, radius * 0.68, 0)
      ..quadraticBezierTo(radius * 0.09, radius * 0.11, 0, radius)
      ..quadraticBezierTo(-radius * 0.09, radius * 0.11, -radius * 0.68, 0)
      ..quadraticBezierTo(-radius * 0.09, -radius * 0.11, 0, -radius);
    canvas.drawPath(
      star,
      Paint()..color = color.withValues(alpha: opacity * 0.86),
    );
    canvas.scale(0.55);
    canvas.drawPath(star, Paint()..color = light.withValues(alpha: opacity));
    canvas.restore();
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (final sx in [-1.0, 1.0]) {
      for (final sy in [-1.0, 1.0]) {
        final tilt = sx * sy;
        final travel = Offset(sx * (22 + tilt * 7), sy * (14 - tilt * 4));
        final end = center + travel * p;
        canvas.drawLine(
          end - travel * (1 - progress) * 0.28,
          end,
          paint
            ..strokeWidth = 1.5
            ..color = color.withValues(alpha: opacity * 0.84),
        );
        canvas.drawCircle(
          center + Offset(sx * 13 * p, sy * 21 * p),
          1.65 * opacity,
          paint..color = color.withValues(alpha: opacity * 0.72),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_ClashPainter old) =>
      old.progress != progress ||
      old.x != x ||
      old.color != color ||
      old.light != light;
}

class _Rules extends StatelessWidget {
  const _Rules();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassPressFeedback(
      clipRadius: kInnerRadius,
      child: GlassExpandable(
        framed: false,
        header: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text('怎么算分', style: theme.textTheme.titleSmall),
        ),
        body: Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 8),
          child: Text(
            '处理器比 CPU-Z 单核和多核，显卡比 3DMark Time Spy，按硬件库参考分比较\n\n'
            '核心功耗取处理器默认 TDP 加显卡标称功耗，整机实测用电可能不同\n\n'
            '清单总价含所有已选配件，功耗和总价越低越好，奖杯标出胜方，短条最少保留 32% 宽度\n\n'
            '五项各计一分，平局双方都不得分，资料不全或有兼容提醒时只看分项',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
        ),
      ),
    );
  }
}

class _OpponentList extends StatelessWidget {
  const _OpponentList({required this.options, required this.selected});
  final List<BuildPlan> options;
  final BuildPlan selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Dialog(
      backgroundColor: colors.surface.withValues(alpha: 0),
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(vertical: 24, horizontal: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: GlassFrostedSurface(
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 8, 8, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '选择对手',
                          style: theme.textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        tooltip: '关闭',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                ),
                const Divider(indent: 18, endIndent: 18),
                Flexible(
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    shrinkWrap: true,
                    itemCount: options.length,
                    separatorBuilder: (_, _) =>
                        const Divider(indent: 18, endIndent: 18),
                    itemBuilder: (context, index) {
                      final option = options[index];
                      final current = option.id == selected.id;
                      return Semantics(
                        selected: current,
                        child: GlassPressFeedback(
                          clipRadius: kInnerRadius,
                          child: InkWell(
                            onTap: () => Navigator.pop(context, option),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 48),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            duelName(option),
                                            style: theme.textTheme.titleSmall
                                                ?.copyWith(
                                                  color: current
                                                      ? colors.primary
                                                      : colors.onSurface,
                                                ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            "${_part(option, 'cpu')} / ${_part(option, 'gpu')}",
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  color:
                                                      colors.onSurfaceVariant,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (current) ...[
                                      const SizedBox(width: 8),
                                      Icon(
                                        Icons.check_rounded,
                                        color: colors.primary,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
