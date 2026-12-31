import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// The marker tracks the finger independently of the selected page.
class SlidingSelection extends StatefulWidget {
  const SlidingSelection({
    super.key,
    required this.count,
    required this.selectedIndex,
    required this.onSelected,
    required this.indicator,
    required this.builder,
    this.insets = EdgeInsets.zero,
    this.onPressDown,
    this.onPressUp,
    this.draggable = true,
  }) : assert(count > 1),
       assert(selectedIndex >= 0 && selectedIndex < count);

  final int count;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final EdgeInsets insets;
  final Widget indicator;
  final Widget Function(
    BuildContext context,
    Animation<double> position,
    Animation<double> press,
  )
  builder;
  final ValueChanged<Offset>? onPressDown;
  final VoidCallback? onPressUp;
  final bool draggable;

  @override
  State<SlidingSelection> createState() => _SlidingSelectionState();
}

class _SlidingSelectionState extends State<SlidingSelection>
    with TickerProviderStateMixin {
  static final _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 900,
    ratio: .94,
  );
  late final _position = AnimationController.unbounded(
    vsync: this,
    value: widget.selectedIndex.toDouble(),
  );
  late final _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 90),
    reverseDuration: const Duration(milliseconds: 130),
  );
  late final _motion = Listenable.merge([_position, _press]);
  bool _reduced = false;
  bool _tracking = false;
  bool _dragging = false;
  double _grab = 0;
  double _down = 0;
  int? _landing;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced) {
      _press.value = 0;
      if (!_dragging) _position.value = widget.selectedIndex.toDouble();
    }
  }

  @override
  void didUpdateWidget(SlidingSelection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.count != oldWidget.count ||
        widget.draggable != oldWidget.draggable) {
      _release();
      _position.value = widget.selectedIndex.toDouble();
    } else if (widget.selectedIndex != oldWidget.selectedIndex) {
      _release();
      _settle(widget.selectedIndex);
    }
  }

  @override
  void dispose() {
    _position.dispose();
    _press.dispose();
    super.dispose();
  }

  void _settle(int index, {double? velocity}) {
    if (_landing == index && _position.isAnimating) return;
    final end = index.toDouble();
    final distance = end - _position.value;
    _landing = index;
    if (_reduced || distance.abs() < .0005) {
      _position.value = end;
      return;
    }
    // A fast flick may accelerate the landing, never fling past another slot.
    final speed = velocity ?? _position.velocity;
    final limit = math.min(12.0, distance.abs() * 18);
    final initial = speed * distance > 0 ? speed.clamp(-limit, limit) : 0.0;
    _position.animateWith(
      SpringSimulation(
        _spring,
        _position.value,
        end,
        initial,
        snapToEnd: true,
        tolerance: const Tolerance(distance: .0005, velocity: .015),
      ),
    );
  }

  void _release() {
    if (!_tracking) return;
    _tracking = false;
    _dragging = false;
    widget.onPressUp?.call();
    if (!_reduced) _press.reverse();
  }

  void _cancel() {
    final moved = _dragging;
    _release();
    if (moved) _settle(widget.selectedIndex, velocity: 0);
  }

  void _finish(double velocity) {
    if (!_dragging) {
      _release();
      return;
    }
    _release();
    final target = _position.value.round().clamp(0, widget.count - 1);
    _settle(target, velocity: velocity);
    if (target == widget.selectedIndex) return;
    widget.onSelected(target);
    // An owner can decline a change, for example while loading a plan.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          !_tracking &&
          _landing == target &&
          widget.selectedIndex != target) {
        _settle(widget.selectedIndex, velocity: 0);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final reversed = Directionality.of(context) == TextDirection.rtl;
    return LayoutBuilder(
      builder: (context, bounds) {
        final width = bounds.maxWidth;
        final slot = width / widget.count;
        final last = widget.count - 1.0;
        double logical(double x) => (reversed ? width - x : x) / slot - .5;
        final stack = Stack(
          fit: StackFit.passthrough,
          children: [
            Positioned(
              left: widget.insets.left,
              width: math.max(0, slot - widget.insets.horizontal),
              top: widget.insets.top,
              bottom: widget.insets.bottom,
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _motion,
                  child: widget.indicator,
                  builder: (_, child) {
                    final value = _position.value.clamp(0.0, last);
                    final offset = (reversed ? last - value : value) * slot;
                    final press = Curves.easeOut.transform(_press.value);
                    final stretch = _reduced
                        ? 0.0
                        : (_position.velocity.abs() / 24).clamp(0.0, 1.0);
                    final grow = math.min(
                      press * .055 + stretch * .045,
                      widget.insets.horizontal / math.max(1, slot),
                    );
                    return Transform.translate(
                      offset: Offset(offset, 0),
                      child: Transform.scale(
                        scaleX: 1 + grow,
                        scaleY: 1 + press * .055 - stretch * .025,
                        child: child,
                      ),
                    );
                  },
                ),
              ),
            ),
            widget.builder(context, _position, _press),
          ],
        );
        if (!widget.draggable || slot <= 0) return stack;
        return SelectionSurface(
          onDown: (point) {
            _tracking = true;
            _down = point.dx;
            widget.onPressDown?.call(point);
            if (!_reduced) _press.forward();
          },
          onStart: () {
            if (!_tracking) return;
            _dragging = true;
            _position.stop();
            final offset = logical(_down) - _position.value;
            _grab = offset.abs() <= .5 ? offset : 0;
          },
          onMove: (point) {
            if (!_dragging) return;
            final pos = (logical(point.dx) - _grab).clamp(0.0, last);
            if (pos != _position.value) _position.value = pos;
          },
          onEnd: (velocity) => _finish(velocity / slot * (reversed ? -1 : 1)),
          onCancel: _cancel,
          child: stack,
        );
      },
    );
  }
}

/// Horizontal drag input shared by segmented controls and continuous sliders.
class SelectionSurface extends StatelessWidget {
  const SelectionSurface({
    super.key,
    required this.onDown,
    required this.onStart,
    required this.onMove,
    required this.onEnd,
    required this.onCancel,
    required this.child,
  });

  final ValueChanged<Offset> onDown;
  final VoidCallback onStart;
  final ValueChanged<Offset> onMove;
  final ValueChanged<double> onEnd;
  final VoidCallback onCancel;
  final Widget child;

  @override
  Widget build(BuildContext context) => _SelectionPointerScope(
    child: RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      gestures: {
        _SelectionDrag: GestureRecognizerFactoryWithHandlers<_SelectionDrag>(
          _SelectionDrag.new,
          (drag) {
            drag
              ..dragStartBehavior = DragStartBehavior.down
              ..onlyAcceptDragOnThreshold = true
              ..gestureSettings = const DeviceGestureSettings(touchSlop: 3)
              ..onDown = (d) {
                onDown(d.localPosition);
              }
              ..onStart = (_) {
                onStart();
              }
              ..onUpdate = (d) {
                onMove(d.localPosition);
              }
              ..onEnd = (d) {
                if (drag.cancelled) {
                  onCancel();
                } else {
                  onEnd(d.primaryVelocity ?? 0);
                }
              }
              ..onCancel = onCancel;
          },
        ),
      },
      child: child,
    ),
  );
}

// Flutter reports an accepted drag as ended on both pointer-up and cancellation.
class _SelectionDrag extends HorizontalDragGestureRecognizer {
  bool cancelled = false;
  Offset? _origin;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    cancelled = false;
    _origin = event.position;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerCancelEvent) cancelled = true;
    if (_origin != null && event is PointerMoveEvent) {
      final d = event.position - _origin!;
      if (math.max(d.dx.abs(), d.dy.abs()) >
          (gestureSettings?.touchSlop ?? 3)) {
        _origin = null;
        if (d.dy.abs() > d.dx.abs()) {
          resolvePointer(event.pointer, GestureDisposition.rejected);
          return;
        }
      }
    }
    super.handleEvent(event);
  }
}

/// Keep secondary fingers from selecting a different item during a drag.
class _SelectionPointerScope extends SingleChildRenderObjectWidget {
  const _SelectionPointerScope({required super.child});
  @override
  RenderProxyBox createRenderObject(BuildContext context) =>
      _SelectionPointerBox();
}

class _SelectionPointerBox extends RenderProxyBox {
  int? _owner;

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      _owner != null || super.hitTestChildren(result, position: position);

  @override
  void handleEvent(PointerEvent event, covariant BoxHitTestEntry entry) {
    if (event is PointerDownEvent) _owner ??= event.pointer;
    if (_owner == event.pointer &&
        (event is PointerUpEvent || event is PointerCancelEvent)) {
      _owner = null;
    }
    super.handleEvent(event, entry);
  }

  @override
  void detach() {
    _owner = null;
    super.detach();
  }
}
