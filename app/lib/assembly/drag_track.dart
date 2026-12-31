import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'sliding_selection.dart' show SelectionSurface;

/// 仅缩短横条自身的起拖距离，不改页面滚动和返回手势
class DragTrack extends StatelessWidget {
  const DragTrack({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    if ((media.gestureSettings.touchSlop ?? kTouchSlop) <= 4) return child;
    return MediaQuery(
      data: media.copyWith(
        gestureSettings: const DeviceGestureSettings(touchSlop: 4),
      ),
      child: child,
    );
  }
}

class SelectionTrackRow extends StatelessWidget {
  const SelectionTrackRow({
    super.key,
    required this.title,
    required this.readout,
    required this.slider,
    this.sample = '100%',
    this.smallTitle = false,
  });

  final String title;
  final String readout;
  final String sample;
  final bool smallTitle;
  final SelectionSlider slider;

  @override
  Widget build(BuildContext context) {
    final type = Theme.of(context).textTheme;
    final titleStyle = smallTitle ? type.labelMedium! : type.labelLarge!;
    final scaler = MediaQuery.textScalerOf(context);
    final label = Text(title, style: titleStyle);
    final number = _TrackReadout(readout, sample: sample);
    final gap = smallTitle ? 12.0 : 10.0;
    final em = scaler.scale(type.labelMedium!.fontSize!);
    final minimum =
        scaler.scale(titleStyle.fontSize!) * title.length +
        em * sample.length +
        2 * gap;
    return LayoutBuilder(
      builder: (_, limits) {
        if (limits.maxWidth - minimum < (em > 16 ? 108 : 72)) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: label),
                  Flexible(
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: FittedBox(fit: BoxFit.scaleDown, child: number),
                    ),
                  ),
                ],
              ),
              slider,
            ],
          );
        }
        return Row(
          children: [
            label,
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: gap),
                child: slider,
              ),
            ),
            number,
          ],
        );
      },
    );
  }
}

/// 数值从一位变到三位时，轨道端点和手指对应的值保持不变
class _TrackReadout extends StatelessWidget {
  const _TrackReadout(this.text, {required this.sample});

  final String text;
  final String sample;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium
        ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    return Stack(
      alignment: AlignmentDirectional.centerEnd,
      children: [
        ExcludeSemantics(
          child: Opacity(
            opacity: 0,
            child: RichText(
              maxLines: 1,
              textScaler: MediaQuery.textScalerOf(context),
              text: TextSpan(text: sample, style: style),
            ),
          ),
        ),
        Text(text, style: style),
      ],
    );
  }
}

/// 连续值保留系统滑条的键盘与读屏操作，点按过渡和分段选中块共用节奏
class SelectionSlider extends StatefulWidget {
  const SelectionSlider({
    super.key,
    required this.value,
    required this.onChanged,
    required this.format,
    this.onEnd,
    this.min = 0,
    this.max = 1,
    this.accent,
  }) : assert(min < max),
       assert(value >= min && value <= max);

  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final VoidCallback? onEnd;
  final String Function(double) format;
  final Color? accent;

  @override
  State<SelectionSlider> createState() => _SelectionSliderState();
}

class _SelectionSliderState extends State<SelectionSlider>
    with TickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    value: _fraction,
    duration: const Duration(milliseconds: 216),
  );
  late final _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 90),
    reverseDuration: const Duration(milliseconds: 130),
  );
  late final _paint = Listenable.merge([_motion, _press]);
  double get _fraction =>
      (widget.value - widget.min) / (widget.max - widget.min);
  double _value(double fraction) =>
      widget.min + fraction * (widget.max - widget.min);
  bool _reduced = false;
  bool _dragging = false;
  double _initial = 0;
  double _grab = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced) {
      _motion.value = _fraction;
      _press.value = 0;
    }
  }

  @override
  void didUpdateWidget(SelectionSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.min != widget.min || oldWidget.max != widget.max) {
      _motion.value = _fraction;
    } else if (oldWidget.value != widget.value) {
      if (_reduced || _dragging || (_motion.value - _fraction).abs() < 1e-6) {
        _motion.value = _fraction;
      } else {
        _motion.animateTo(_fraction, curve: Curves.easeOutCubic);
      }
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    _press.dispose();
    super.dispose();
  }

  void _end({bool cancel = false}) {
    if (!_reduced) _press.reverse();
    if (!_dragging) return;
    _dragging = false;
    if (cancel) {
      _motion.value = _initial;
      widget.onChanged(_value(_initial));
    }
    widget.onEnd?.call();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return SizedBox(
      height: kMinInteractiveDimension,
      child: RepaintBoundary(
        child: LayoutBuilder(
          builder: (context, limits) {
            final inset = math.min(20.0, limits.maxWidth * 0.21);
            final range = math.max(1.0, limits.maxWidth - inset * 2);
            double position(Offset point) =>
                (rtl ? limits.maxWidth - point.dx - inset : point.dx - inset) /
                range;
            // 保留系统滑条的焦点、键盘和读屏操作，触摸与分段控件共用方向判定
            return Stack(
              fit: StackFit.expand,
              children: [
                AnimatedBuilder(
                  animation: _paint,
                  builder: (context, _) => SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 30,
                      trackShape: _SelectionRail(inset, scheme),
                      thumbShape: _SelectionThumb(inset, scheme, _press.value),
                      overlayShape: SliderComponentShape.noOverlay,
                    ),
                    child: Slider(
                      value: _motion.value,
                      padding: EdgeInsets.zero,
                      activeColor: widget.accent ?? scheme.primary,
                      semanticFormatterCallback: (v) =>
                          widget.format(_value(v)),
                      onChanged: (v) => widget.onChanged(_value(v)),
                      onChangeEnd: (_) => widget.onEnd?.call(),
                    ),
                  ),
                ),
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: SelectionSurface(
                    onDown: (point) {
                      _initial = _fraction;
                      final offset = position(point) - _motion.value;
                      _grab = offset.abs() * range <= inset ? offset : 0;
                      if (!_reduced) _press.forward();
                    },
                    onStart: () {
                      _dragging = true;
                      _motion.stop();
                    },
                    onMove: (point) {
                      final next = (position(point) - _grab).clamp(0.0, 1.0);
                      if (next == _motion.value && next == _fraction) return;
                      _motion.value = next;
                      widget.onChanged(_value(next));
                    },
                    onEnd: (_) => _end(),
                    onCancel: () => _end(cancel: true),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      onTapUp: (event) {
                        final next = position(event.localPosition)
                            .clamp(0.0, 1.0);
                        widget.onChanged(_value(next));
                        widget.onEnd?.call();
                      },
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SelectionRail extends SliderTrackShape {
  const _SelectionRail(this.inset, this.scheme);
  final double inset;
  final ColorScheme scheme;

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = true,
    bool isDiscrete = false,
  }) => Rect.fromCenter(
    center: parentBox.size.center(offset),
    width: parentBox.size.width - 2 * inset,
    height: sliderTheme.trackHeight!,
  );

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = true,
    bool isDiscrete = false,
    required TextDirection textDirection,
  }) {
    final canvas = context.canvas;
    final bounds = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
    );
    final track = Rect.fromLTRB(
      bounds.left - inset,
      bounds.top,
      bounds.right + inset,
      bounds.bottom,
    );
    final path = const StadiumBorder().getOuterPath(track);
    final color = sliderTheme.activeTrackColor!;
    final paint = Paint()..color = scheme.onSurface.withValues(alpha: .06);
    canvas.drawPath(path, paint);
    final reverse = textDirection == TextDirection.rtl;
    final filled = Rect.fromLTRB(
      reverse ? thumbCenter.dx : track.left,
      track.top,
      reverse ? track.right : thumbCenter.dx,
      track.bottom,
    );
    canvas.save();
    canvas.clipRect(filled);
    canvas.drawPath(path, paint..color = color.withValues(alpha: .12));
    canvas.restore();
    final count = bounds.width >= 170 ? 8 : 4;
    for (int i = 0; i <= count; i++) {
      final x = bounds.left + bounds.width * i / count;
      final active = (x <= thumbCenter.dx) != reverse;
      paint.color = active
          ? color.withValues(alpha: .64)
          : scheme.onSurfaceVariant.withValues(alpha: .32);
      canvas.drawCircle(
        Offset(x, bounds.center.dy),
        i.isEven ? 1.55 : 1,
        paint,
      );
    }
  }
}

class _SelectionThumb extends SliderComponentShape {
  const _SelectionThumb(this.inset, this.scheme, this.press);
  final double inset;
  final ColorScheme scheme;
  final double press;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      Size(math.max(4.0, inset * 2 - 6), 24);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    final size = getPreferredSize(true, false);
    final shape = const StadiumBorder().getOuterPath(
      Rect.fromCenter(
        center: center,
        width: math.max(4.0, size.width + press * 4),
        height: size.height + press * 3,
      ),
    );
    final color = sliderTheme.thumbColor!;
    canvas.drawShadow(
      shape,
      scheme.shadow.withValues(alpha: .30),
      1.5 + press,
      false,
    );
    final paint = Paint()..color = color;
    canvas.drawPath(shape, paint);
    paint
      ..color = color == scheme.primary
          ? scheme.onPrimary
          : (color.computeLuminance() < .35) ==
                (scheme.brightness == Brightness.dark)
          ? scheme.onSurface
          : scheme.surface
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.25;
    for (final x in [-3.0, 0.0, 3.0]) {
      canvas.drawLine(center + Offset(x, -3.5), center + Offset(x, 3.5), paint);
    }
  }
}
