import 'package:flutter/material.dart';

import '../models/build_plan.dart';
import 'assembly_model.dart';
import 'assembly_painter.dart';
import 'assembly_style.dart';
import 'geometry.dart';
import 'studio_backdrop.dart';
import 'surfaces.dart';

/// 缩略图单独取景，即使用户还没加显卡，也可以预选之后使用的外观
class PartThumbnail extends StatefulWidget {
  const PartThumbnail({
    super.key,
    required this.model,
    required this.style,
    this.gpu,
    this.board,
  }) : assert((gpu == null) != (board == null));

  const PartThumbnail.assembled({
    super.key,
    required this.model,
    required this.style,
  }) : gpu = null,
       board = null;

  final AssemblyModel model;
  final AssemblyStyle style;
  final GpuDesign? gpu;
  final BoardDesign? board;

  @override
  State<PartThumbnail> createState() => _PartThumbnailState();
}

class _PartThumbnailState extends State<PartThumbnail> {
  final _surfaces = SurfaceLibrary();
  AssemblyGeometry? _geometry;
  static final _example = AssemblyModel.fromPlan(
    BuildPlan(
      components: {
        'gpu': const PlanComponent(
          category: '显卡',
          brand: '',
          model: 'GPU',
          price: 0,
          platform: '',
        ),
        'motherboard': const PlanComponent(
          category: '主板',
          brand: '',
          model: 'PCB',
          price: 0,
          platform: '',
        ),
      },
    ),
    const [],
  );

  @override
  void didUpdateWidget(PartThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = oldWidget.style;
    final current = widget.style;
    final shapeChanged =
        widget.gpu == null &&
        widget.board == null &&
        (before.verticalGpu != current.verticalGpu ||
            before.gpuDesign != current.gpuDesign ||
            before.boardDesign != current.boardDesign ||
            before.fanCount != current.fanCount ||
            before.ramDesign != current.ramDesign ||
            before.coolerDesign != current.coolerDesign ||
            before.nameplate != current.nameplate);
    if (oldWidget.model != widget.model ||
        oldWidget.gpu != widget.gpu ||
        oldWidget.board != widget.board ||
        shapeChanged) {
      _geometry = null;
      _surfaces.dispose();
    }
  }

  @override
  void dispose() {
    _surfaces.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.gpu == null && widget.board == null) {
      final style = widget.style;
      final geometry = _geometry ??= AssemblyGeometry(
        widget.model,
        verticalGpu: style.verticalGpu,
        gpuDesign: style.gpuDesign,
        boardDesign: style.boardDesign,
        frameFans: style.fanCount,
        ramDesign: style.ramDesign,
        coolerDesign: style.coolerDesign,
        nameplate: style.nameplate,
      );
      return RepaintBoundary(
        child: Stack(
          fit: StackFit.expand,
          children: [
            StudioBackdrop(style: style, preview: true),
            LayoutBuilder(
              builder: (context, c) {
                final camera = geometry.cameraFor(
                  c.biggest,
                  yaw: 0.48,
                  pitch: style.verticalGpu ? 0.2 : -0.18,
                );
                return CustomPaint(
                  size: c.biggest,
                  painter: AssemblyPainter(
                    camera: camera,
                    geometry: geometry,
                    visible: geometry.keys,
                    surfaces: _surfaces,
                    scheme: Theme.of(context).colorScheme,
                    selected: null,
                    style: style,
                  ),
                );
              },
            ),
          ],
        ),
      );
    }
    final gpu = widget.gpu != null;
    final key = gpu ? 'gpu' : 'motherboard';
    final geometry = _geometry ??= AssemblyGeometry(
      widget.model.plan[key] == null ? _example : widget.model,
      verticalGpu: true,
      gpuDesign: widget.gpu ?? GpuDesign.auto,
      boardDesign: widget.board ?? BoardDesign.auto,
    );
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, c) {
          final camera = geometry.cameraFor(
            c.biggest,
            yaw: gpu ? 0.11 : 0.12,
            pitch: gpu ? 0.14 : 0.10,
            isolate: key,
          );
          return CustomPaint(
            size: c.biggest,
            painter: AssemblyPainter(
              camera: camera,
              geometry: geometry,
              visible: {key},
              surfaces: _surfaces,
              scheme: Theme.of(context).colorScheme,
              selected: null,
              style: widget.style,
              guides: false,
            ),
          );
        },
      ),
    );
  }
}
