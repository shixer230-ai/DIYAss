import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'assembly_painter.dart';
import 'assembly_style.dart';
import 'geometry.dart';
import 'projection.dart';
import 'surfaces.dart';

class AssemblyViewport extends StatefulWidget {
  const AssemblyViewport({
    super.key,
    required this.geometry,
    required this.visible,
    required this.style,
    required this.selected,
    required this.exploded,
    this.spread = 1,
    this.design = false,
    required this.onPick,
    this.orbit = false,
    this.isolate,
    this.onInteract,
  });

  final AssemblyGeometry geometry;
  final Set<String> visible;
  final AssemblyStyle style;
  final String? selected;
  final bool exploded;
  final double spread;
  final bool design;
  final String? isolate;
  final bool orbit;
  final ValueChanged<String?> onPick;
  final VoidCallback? onInteract;

  @override
  State<AssemblyViewport> createState() => AssemblyViewportState();
}

class AssemblyViewportState extends State<AssemblyViewport>
    with TickerProviderStateMixin {
  final _surfaces = SurfaceLibrary();
  late final _spread = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 540),
    value: widget.exploded ? widget.spread : 0,
  );
  late final _light = AnimationController(vsync: this);
  late final _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 18),
  );
  late final _motion = Listenable.merge([_spread, _spin]);

  double _yaw = AssemblyCamera.defaultYaw;
  double _pitch = AssemblyCamera.defaultPitch;
  double _zoom = 1;
  Offset _pan = Offset.zero;
  double _lastScale = 1;
  int _pointers = 0;
  bool _reduceMotion = false;
  ({double yaw, double pitch, double zoom, Offset pan})? _previousCamera;
  (AssemblyGeometry, Size, double, double, double, Offset, double, String?)?
  _cameraInputs;
  late AssemblyCamera _camera;
  AssemblyPainter? _lastPainter;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion && _spread.isAnimating) {
      _spread.value = widget.exploded ? widget.spread : 0;
    }
    _animate();
  }

  @override
  void didUpdateWidget(AssemblyViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 转台刚停时，先把本帧的旋转量结算到离开的视图，避免带入下一视图
    _animate();
    final before = (yaw: _yaw, pitch: _pitch, zoom: _zoom, pan: _pan);
    if (widget.isolate != oldWidget.isolate ||
        oldWidget.exploded != widget.exploded) {
      _zoom = 1;
      _pan = Offset.zero;
    }
    if (widget.design &&
        widget.isolate != null &&
        (oldWidget.isolate != widget.isolate ||
            oldWidget.style.verticalGpu != widget.style.verticalGpu)) {
      _previousCamera ??= before;
      _yaw = 0.23;
      _pitch = widget.isolate == 'gpu' && !widget.style.verticalGpu
          ? -1.19
          : 0.13;
    } else if ((!widget.design || widget.isolate == null) &&
        _previousCamera != null) {
      final saved = _previousCamera!;
      _yaw = saved.yaw;
      _pitch = saved.pitch;
      if (!widget.exploded) {
        _zoom = saved.zoom;
        _pan = saved.pan;
      }
      _previousCamera = null;
    }
    if (widget.exploded != oldWidget.exploded) {
      final end = widget.exploded ? widget.spread : 0.0;
      if (_reduceMotion || widget.isolate != null) {
        _spread.value = end;
      } else {
        _spread.animateTo(end, curve: Curves.easeInOutCubic);
      }
    } else if (widget.exploded && widget.spread != oldWidget.spread) {
      _spread.value = widget.spread;
    }
    if (oldWidget.geometry != widget.geometry) _surfaces.dispose();
  }

  void _animate() {
    final visible = widget.visible;
    final geometry = widget.geometry;
    final fans =
        (visible.contains('case') &&
            geometry.caseHasFans &&
            (widget.style.fanCount > 0 ||
                geometry.chassis.rearFanDiameter > 0)) ||
        (visible.contains('motherboard') &&
            geometry.boardDesign == BoardDesign.active) ||
        (visible.contains('gpu') && geometry.gpuDesign.fans > 0) ||
        visible.contains('cooler');
    final lights =
        widget.style.intensity > 0 &&
        (widget.style.mode == GlowMode.flow ||
            widget.style.mode == GlowMode.breathe) &&
        visible.any((slot) {
          if (slot == 'case' &&
              (!geometry.caseHasFans ||
                  widget.style.fanCount == 0 &&
                      geometry.chassis.rearFanDiameter == 0)) {
            return false;
          }
          if (slot == 'ram' && widget.style.ramDesign == RamDesign.naked) {
            return false;
          }
          final zone = slot == 'case' ? 'fans' : slot;
          if (widget.style.unlit.contains(zone)) return false;
          // 主板装甲灯条使用全局灯色，不单列为可调分区
          return lightZones.containsKey(zone) ||
              (slot == 'motherboard' &&
                  geometry.solids.any(
                    (s) => s.key == slot && s.material == Finish.light,
                  ));
        });
    if (!_reduceMotion && ((widget.style.rotateFans && fans) || lights)) {
      final duration = Duration(
        milliseconds: (4600 / widget.style.speed).round(),
      );
      if (!_light.isAnimating || _light.duration != duration) {
        _light.duration = duration;
        _light.repeat();
      }
    } else {
      _light.stop();
    }
    // 未选机箱时还有可旋转的参考线框
    final hasScene = visible.isNotEmpty || geometry.model.plan['case'] == null;
    if (widget.orbit && !_reduceMotion && hasScene) {
      if (!_spin.isAnimating) _spin.repeat();
    } else if (_spin.isAnimating) {
      _yaw += _spin.value * math.pi * 2;
      _spin.reset();
    }
  }

  @override
  void dispose() {
    _spread.dispose();
    _light.dispose();
    _spin.dispose();
    _surfaces.dispose();
    super.dispose();
  }

  void reset({
    double yaw = AssemblyCamera.defaultYaw,
    double pitch = AssemblyCamera.defaultPitch,
  }) {
    _spin.reset();
    setState(() {
      _previousCamera = null;
      _yaw = yaw;
      _pitch = pitch;
      _zoom = 1;
      _pan = Offset.zero;
    });
  }

  void zoomBy(double factor) {
    setState(() {
      _zoom = (_zoom * factor).clamp(0.72, 3.8);
      if (_zoom <= 1) _pan = Offset.zero;
    });
  }

  void _onScaleUpdate(ScaleUpdateDetails details, Size size) {
    final d = details.focalPointDelta;
    setState(() {
      if (details.pointerCount > 1 || details.scale != 1.0) {
        final previous = _zoom;
        if (_pointers == details.pointerCount && _lastScale > 0) {
          _zoom = (_zoom * details.scale / _lastScale).clamp(0.72, 3.8);
        }
        final focus = details.localFocalPoint - size.center(Offset.zero);
        final next = focus - (focus - _pan - d) * (_zoom / previous);
        final limit = size.shortestSide * (_zoom - 0.78).clamp(0.0, 3.0) / 2;
        _pan = Offset(
          next.dx.clamp(-limit, limit),
          next.dy.clamp(-limit, limit),
        );
      } else if (_pointers <= 1) {
        _yaw -= d.dx * 0.010;
        _pitch = (_pitch + d.dy * 0.009).clamp(-1.47, 1.47);
      }
      _pointers = details.pointerCount;
      _lastScale = details.scale;
    });
  }

  // 仅调背景或颜色时沿用上一次投影，无需再投影每个部件的八个顶点
  AssemblyCamera _cameraFor(Size size) {
    final yaw = _yaw + _spin.value * math.pi * 2;
    final inputs = (
      widget.geometry,
      size,
      yaw,
      _pitch,
      _zoom,
      _pan,
      _spread.value,
      widget.isolate,
    );
    if (_cameraInputs != inputs) {
      _camera = widget.geometry.cameraFor(
        size,
        yaw: yaw,
        pitch: _pitch,
        zoom: _zoom,
        pan: _pan,
        spread: _spread.value,
        isolate: widget.isolate,
      );
      _cameraInputs = inputs;
    }
    return _camera;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return AnimatedBuilder(
          animation: _motion,
          builder: (context, _) {
            final camera = _cameraFor(size);
            return Semantics(
              label: '三维装机模型',
              hint: '拖动旋转，双指缩放和平移，双击复位',
              onIncrease: () => zoomBy(1.22),
              onDecrease: () => zoomBy(1 / 1.22),
              child: Listener(
                onPointerSignal: (event) {
                  if (event is PointerScrollEvent) {
                    zoomBy(math.exp(-event.scrollDelta.dy * 0.0016));
                  }
                },
                child: GestureDetector(
                  key: const ValueKey('assembly-canvas'),
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (e) => widget.onPick(
                    widget.geometry.hitTest(
                      e.localPosition,
                      camera,
                      widget.visible,
                      designFanCount: widget.design
                          ? widget.style.fanCount
                          : null,
                    ),
                  ),
                  onDoubleTap: () {
                    widget.onInteract?.call();
                    reset();
                  },
                  onScaleStart: (details) {
                    _pointers = details.pointerCount;
                    _lastScale = 1;
                    widget.onInteract?.call();
                  },
                  onScaleUpdate: (e) => _onScaleUpdate(e, size),
                  child: RepaintBoundary(
                    child: CustomPaint(
                      size: size,
                      isComplex: true,
                      willChange:
                          _light.isAnimating ||
                          _spin.isAnimating ||
                          _spread.isAnimating,
                      painter: _lastPainter = AssemblyPainter(
                        previous: _lastPainter,
                        camera: camera,
                        geometry: widget.geometry,
                        visible: widget.visible,
                        style: widget.style,
                        surfaces: _surfaces,
                        selected: widget.isolate == null
                            ? widget.selected
                            : null,
                        scheme: scheme,
                        animation: _light,
                        guides: widget.isolate == null,
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
