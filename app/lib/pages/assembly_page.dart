import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:share_plus/share_plus.dart';

import '../assembly/assembly_dialogs.dart';
import '../assembly/assembly_model.dart';
import '../assembly/assembly_style.dart' show AssemblyStyleStore;
import '../assembly/design_panel.dart';
import '../assembly/drag_track.dart';
import '../assembly/geometry.dart';
import '../assembly/part_design.dart';
import '../assembly/projection.dart';
import '../assembly/studio_backdrop.dart';
import '../assembly/style_controller.dart';
import '../assembly/view_controls.dart';
import '../assembly/viewport.dart';
import '../models/build_plan.dart';
import '../models/hardware_spec.dart';
import '../theme/app_theme.dart';
import '../utils/category_icons.dart';

enum AssemblyMode { assembled, exploded, steps, design }

enum _Angle {
  threeQuarter('展示视角', AssemblyCamera.defaultYaw, AssemblyCamera.defaultPitch),
  side('侧面', 0, 0),
  front('正面', math.pi / 2, 0),
  rear('背部接口', -math.pi / 2, 0),
  top('顶部', 0, 1.47),
  lower('仰视风扇', 0.45, -0.46),
  back('背线侧', math.pi, 0);

  const _Angle(this.label, this.yaw, this.pitch);
  final String label;
  final double yaw;
  final double pitch;
}

class AssemblyPage extends StatefulWidget {
  const AssemblyPage({
    super.key,
    required this.plan,
    required this.library,
    this.onEdit,
    this.scope = 'guest',
    this.appearanceId,
  });

  final BuildPlan plan;
  final List<HardwareSpec> library;
  final Future<BuildPlan?> Function(AssemblyPart part)? onEdit;

  final String scope;

  final String? appearanceId;

  @override
  State<AssemblyPage> createState() => _AssemblyPageState();
}

class _AssemblyPageState extends State<AssemblyPage>
    with SingleTickerProviderStateMixin {
  late final _panelSize = AnimationController(
    vsync: this,
    value: 0.5,
    duration: const Duration(milliseconds: 216),
  );
  final _viewport = GlobalKey<AssemblyViewportState>();
  final _designPanel = GlobalKey<DesignPanelState>();
  final _image = GlobalKey();
  late final StyleController _styles;
  late AssemblyGeometry _geometry;
  AssemblyModel get _model => _geometry.model;
  AssemblyMode _mode = AssemblyMode.assembled;
  bool get _design => _mode == AssemblyMode.design;
  bool get _stepping => _mode == AssemblyMode.steps;
  bool get _exploded => _mode == AssemblyMode.exploded;
  int _step = 0;
  String? _picked;
  String? _designFocus;
  final _hidden = <String>{};
  final _distance = ValueNotifier<double>(1);
  late final _stageMotion = Listenable.merge([_styles, _distance]);
  bool _single = false;
  bool _full = false;
  bool _orbit = false;
  bool _savingImage = false;

  @override
  void initState() {
    super.initState();
    final model = AssemblyModel.fromPlan(widget.plan, widget.library);
    _styles = StyleController(
      widget.appearanceId ?? widget.plan.id,
      store: AssemblyStyleStore(scope: widget.scope),
      caseFans: model.chassis.fanCount,
    );
    _geometry = _makeGeometry(model);
    _styles.addListener(_onStyle);
    _styles.load();
  }

  AssemblyGeometry _makeGeometry(AssemblyModel model) => AssemblyGeometry(
    model,
    verticalGpu: _styles.value.verticalGpu,
    ramDesign: _styles.value.ramDesign,
    coolerDesign: _styles.value.coolerDesign,
    frameFans: model.chassis.open ? _styles.value.fanCount : 0,
    nameplate: _styles.value.nameplate,
    gpuDesign: _styles.value.gpuDesign,
    boardDesign: _styles.value.boardDesign,
  );

  void _onStyle() {
    if (!mounted) return;
    // 拖动配色只更新预览和当前选项，松手再刷新撤销与配件信息
    if (_styles.previewing && _styles.error == null) return;
    if (_geometry.verticalGpu != _styles.value.verticalGpu ||
        _geometry.ramDesign != _styles.value.ramDesign ||
        _geometry.coolerDesign != _styles.value.coolerDesign ||
        (_model.chassis.open &&
            _geometry.frameFans != _styles.value.fanCount) ||
        _geometry.followGpu != (_styles.value.gpuDesign == GpuDesign.auto) ||
        _geometry.gpuDesign !=
            _model.graphicsAppearance(_styles.value.gpuDesign) ||
        _geometry.boardDesign !=
            _styles.value.boardDesign.resolve(
              _model.plan['motherboard']?.model,
            ) ||
        _geometry.nameplate != _styles.value.nameplate) {
      _geometry = _makeGeometry(_model);
    }
    final error = _styles.error;
    if (error != null) {
      _styles.error = null;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error)));
    }
    setState(() {});
  }

  @override
  void dispose() {
    _styles.removeListener(_onStyle);
    _styles.dispose();
    _distance.dispose();
    _panelSize.dispose();
    super.dispose();
  }

  AssemblyPart? get _part {
    if (_stepping && _model.installed.isNotEmpty) {
      return _model.installed[_step];
    }
    if (_design || _picked == null) return null;
    return _model.parts.where((p) => p.key == _picked).firstOrNull;
  }

  // 查看 CPU 时临时移开散热器，保留手动隐藏列表
  bool get _revealCpu =>
      _mode == AssemblyMode.assembled &&
      !_single &&
      _picked == 'cpu' &&
      _geometry.keys.contains('cooler') &&
      !_hidden.contains('cooler');

  Set<String> get _visible {
    if (_design && _designFocus != null) return {_designFocus!};
    final active = _part;
    if (_single && active != null) return {active.key};
    if (_stepping) {
      return _model.installed.take(_step + 1).map((p) => p.key).toSet();
    }
    final visible = _geometry.keys.difference(_hidden);
    if (_revealCpu) visible.remove('cooler');
    return visible;
  }

  void _modeChanged(int index) {
    _styles.finishDrag();
    setState(() {
      _mode = AssemblyMode.values[index];
      _designFocus = null;
      _step = 0;
      _single = false;
      _hidden.clear();
      _picked = null;
      _orbit = false;
    });
  }

  void _pick(String? key) {
    if (_design) {
      if (key != null) {
        if (_full) setState(() => _full = false);
        _designPanel.currentState?.selectZone(key);
      }
      return;
    }
    setState(() {
      if (_stepping) {
        final index = _model.installed.indexWhere((p) => p.key == key);
        if (index >= 0) _step = index;
        return;
      }
      if (key == null || _picked == key) {
        _picked = null;
        _single = false;
      } else {
        _picked = key;
        _hidden.remove(key);
        if (!_geometry.keys.contains(key)) _single = false;
      }
    });
  }

  void _stopOrbit() {
    if (_orbit) setState(() => _orbit = false);
  }

  void _toggleVisibility(String key) {
    setState(() {
      if (!_hidden.remove(key)) _hidden.add(key);
      if (_picked == key) {
        _single = false;
        _picked = null;
      }
    });
  }

  void _reset() {
    setState(() {
      _designFocus = null;
      _single = false;
      _picked = null;
      _hidden.clear();
      _distance.value = 1;
      _orbit = false;
    });
    _viewport.currentState?.reset();
  }

  Future<void> _edit(AssemblyPart part) async {
    final oldDriveCount = _model.plan.storages.length;
    final result = await widget.onEdit?.call(part);
    if (!mounted || result == null || identical(result, _model.plan)) return;
    final next = AssemblyModel.fromPlan(result, widget.library);
    setState(() {
      _styles.setCaseFans(next.chassis.fanCount);
      _geometry = _makeGeometry(next);
      _step = 0;
      _single = false;
      _hidden.clear();
      final added = part.key == 'storage' && result.storages.isNotEmpty;
      final removed =
          part.driveIndex != null && result.storages.length < oldDriveCount;
      _picked = added
          ? 'storage:${result.storages.length - 1}'
          : !removed && _geometry.keys.contains(part.key)
          ? part.key
          : null;
    });
  }

  Future<void> _allParts() async {
    final parts = widget.onEdit == null ? _model.installed : _model.parts;
    final result = await showGlassDialog<AssemblyPart>(
      context: context,
      title: '配件清单',
      bodyBuilder: (dialog) {
        final theme = Theme.of(dialog);
        final scheme = theme.colorScheme;
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, part) in parts.indexed) ...[
                if (i > 0) const Divider(indent: 56, endIndent: 16),
                ListTile(
                  leading: Icon(
                    categoryIcon(part.component?.category ?? part.label),
                    color: scheme.primary,
                  ),
                  title: Text(
                    part.model,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  subtitle: Text(
                    _geometry.warningFor(part) ??
                        (part.component == null
                            ? '添加到试装'
                            : part.price.isNotEmpty
                            ? '${part.label}  ${part.price}'
                            : part.label),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: _geometry.warningFor(part) == null
                          ? scheme.onSurfaceVariant
                          : context.appColors.warning,
                    ),
                  ),
                  trailing: Icon(
                    part.component == null
                        ? Icons.add
                        : Icons.center_focus_strong,
                    size: 18,
                  ),
                  onTap: () => Navigator.pop(dialog, part),
                ),
              ],
              if (_model.plan.storages.isNotEmpty && widget.onEdit != null)
                ListTile(
                  leading: const Icon(Icons.add),
                  title: const Text('添加硬盘'),
                  onTap: () => Navigator.pop(
                    dialog,
                    const AssemblyPart('storage', '硬盘', null, ''),
                  ),
                ),
            ],
          ),
        );
      },
    );
    if (!mounted || result == null) return;
    if (result.component == null) {
      await _edit(result);
      return;
    }
    _pick(result.key == _picked && !_stepping ? null : result.key);
    if (!_stepping && !_design) {
      setState(() {
        _picked = result.key;
        _hidden.remove(result.key);
        _single = result.key != 'case';
      });
    }
  }

  Future<void> _share() async {
    if (_savingImage) return;
    setState(() => _savingImage = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final boundary =
          _image.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return;
      final picture = await boundary.toImage(
        pixelRatio: (1620 / boundary.size.longestSide).clamp(1.0, 4.0),
      );
      final ByteData? bytes;
      try {
        bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
      } finally {
        picture.dispose();
      }
      if (!mounted || bytes == null) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(bytes.buffer.asUint8List(), mimeType: 'image/png'),
          ],
          fileNameOverrides: const ['DIYAss-3D.png'],
          subject: '${_model.plan.name} 装机示意',
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('效果图生成失败，请重试')));
      }
    } finally {
      if (mounted) setState(() => _savingImage = false);
    }
  }

  Future<void> _chooseAngle() async {
    _stopOrbit();
    final angle = await showGlassDialog<_Angle>(
      context: context,
      title: '切换视角',
      bodyBuilder: (dialog) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final a in _Angle.values) ...[
              if (a.index > 0) const Divider(indent: 56, endIndent: 16),
              ListTile(
                leading: Icon(switch (a) {
                  _Angle.threeQuarter => Icons.view_in_ar_outlined,
                  _Angle.side => Icons.view_sidebar_outlined,
                  _Angle.front => Icons.vertical_split_outlined,
                  _Angle.rear => Icons.settings_input_component_outlined,
                  _Angle.top => Icons.vertical_align_top_rounded,
                  _Angle.lower => Icons.vertical_align_bottom_rounded,
                  _Angle.back => Icons.flip_rounded,
                }, color: Theme.of(dialog).colorScheme.primary),
                title: Text(
                  a.label,
                  style: Theme.of(dialog).textTheme.titleSmall,
                ),
                onTap: () => Navigator.pop(dialog, a),
              ),
            ],
          ],
        ),
      ),
    );
    if (!mounted || angle == null) return;
    _viewport.currentState?.reset(yaw: angle.yaw, pitch: angle.pitch);
  }

  void _background() {
    if (!_design) _modeChanged(AssemblyMode.design.index);
    if (_full) setState(() => _full = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _designPanel.currentState?.showBackground();
    });
  }

  PreferredSizeWidget _appBar(ThemeData theme) {
    final hasCase =
        !_stepping &&
        !_single &&
        _designFocus == null &&
        _geometry.keys.contains('case');
    final hidden = _hidden.contains('case');
    return GlassAppBar(
      title: Text(
        '3D 装机',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
      actions: [
        if (_design) ...[
          IconButton(
            tooltip: '撤销配色',
            icon: const Icon(Icons.undo_rounded, size: 21),
            onPressed: _styles.canUndo ? _styles.undo : null,
          ),
          IconButton(
            tooltip: '重做配色',
            icon: const Icon(Icons.redo_rounded, size: 21),
            onPressed: _styles.canRedo ? _styles.redo : null,
          ),
        ] else
          IconButton(
            tooltip: '配件清单',
            icon: const Icon(Icons.format_list_bulleted_rounded, size: 22),
            onPressed: _allParts,
          ),
        ViewMenu(
          actions: [
            GlassMenuAction(
              label: '复位视角',
              icon: Icons.center_focus_strong_outlined,
              onTap: _reset,
            ),
            if (hasCase)
              GlassMenuAction(
                label: hidden ? '显示机箱' : '隐藏机箱',
                icon: hidden
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                onTap: () => _toggleVisibility('case'),
              ),
            GlassMenuAction(
              label: '切换背景',
              icon: Icons.landscape_outlined,
              onTap: _background,
            ),
            GlassMenuAction(
              label: '分享效果图',
              icon: Icons.ios_share_rounded,
              enabled: !_savingImage,
              onTap: _share,
            ),
          ],
        ),
      ],
    );
  }

  Widget _resizeHeader(Widget tabs, double travel) {
    void settle(double stop) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _panelSize.value = stop;
      } else {
        _panelSize.animateTo(stop, curve: Curves.easeOutCubic);
      }
    }

    return DragTrack(
      child: GestureDetector(
        key: const ValueKey('design-resize'),
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragStart: (_) {
          _panelSize.stop();
        },
        onVerticalDragUpdate: (event) =>
            _panelSize.value -= event.delta.dy / (2 * travel),
        onVerticalDragEnd: (event) {
          final speed = event.primaryVelocity ?? 0;
          final target =
              (_panelSize.value - speed.clamp(-1200.0, 1200.0) * 0.00028).clamp(
                0.0,
                1.0,
              );
          settle((target * 2).round() / 2);
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              container: true,
              label: '配色面板高度',
              onIncrease: () => settle((_panelSize.value + .5).clamp(0.0, 1.0)),
              onDecrease: () => settle((_panelSize.value - .5).clamp(0.0, 1.0)),
              child: SizedBox(
                height: 12,
                child: Center(
                  child: Container(
                    width: 32,
                    height: 3,
                    decoration: ShapeDecoration(
                      shape: const StadiumBorder(),
                      color: Theme.of(context).colorScheme.onSurfaceVariant
                          .withValues(alpha: .24),
                    ),
                  ),
                ),
              ),
            ),
            tabs,
          ],
        ),
      ),
    );
  }

  Widget _panel(ThemeData theme, {double travel = 0}) => GlassSurface(
    child: Material(
      type: MaterialType.transparency,
      child: _design
          ? DesignPanel(
              key: _designPanel,
              offstage: _full,
              wrapTabs: travel > 0
                  ? (tabs) => _resizeHeader(tabs, travel)
                  : null,
              controller: _styles,
              installed: _geometry.keys,
              model: _model,
              focus: _designFocus,
              onFocus: (value) => setState(() {
                _designFocus = value;
                _orbit = false;
              }),
            )
          : _details(theme),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope<Object?>(
      canPop: !_full,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _full) setState(() => _full = false);
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        appBar: _full ? null : _appBar(theme),
        body: SafeArea(
          top: _full,
          child: LayoutBuilder(
            builder: (_, constraints) {
              final wide =
                  constraints.maxWidth >= 450 &&
                  constraints.maxWidth > constraints.maxHeight;
              final modes = GlassSegmentedBar(
                labels: const ['整机', '分解', '装配', '配色'],
                selectedIndex: _mode.index,
                onSelected: _modeChanged,
                padding: const EdgeInsets.only(bottom: 12),
              );
              final controls = ViewControls(
                onAngle: _chooseAngle,
                spinning: _orbit,
                onSpin: MediaQuery.disableAnimationsOf(context)
                    ? null
                    : () => setState(() => _orbit = !_orbit),
                full: _full,
                onFull: () => setState(() => _full = !_full),
              );
              final stage = _stage(theme);
              if (_full) {
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    stage,
                    if (_design) Offstage(child: _panel(theme)),
                    Positioned(
                      bottom: 10,
                      left: 12,
                      right: 12,
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 360),
                          child: controls,
                        ),
                      ),
                    ),
                  ],
                );
              }

              final view = Column(
                children: [
                  Expanded(child: stage),
                  const SizedBox(height: 10),
                  controls,
                ],
              );
              if (wide) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                  child: Row(
                    children: [
                      Expanded(child: view),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: (constraints.maxWidth * 0.46).clamp(
                          _design ? 256.0 : 0.0,
                          390.0,
                        ),
                        child: Column(
                          children: [
                            modes,
                            Expanded(child: _panel(theme)),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }
              final available = math.max(0.0, constraints.maxHeight - 82);
              final panelHeight = _design
                  ? math.min(
                      available * .62,
                      (available * .56).clamp(224.0, 320.0),
                    )
                  : _stepping
                  ? math.min(160.0, available * 0.42)
                  : _part != null
                  ? math.min(
                      _geometry.warningFor(_part!) != null ? 192.0 : 158.0,
                      available * 0.5,
                    )
                  : math.min(
                      available * 0.49,
                      176.0 +
                          (_geometry.firstWarning != null ? 40 : 0) +
                          (_model.parts.length != _model.installed.length
                              ? 44
                              : 0),
                    );
              final travel = _design
                  ? math
                        .min(
                          164.0,
                          math.min(
                            panelHeight - 166.0,
                            available - panelHeight - 142.0,
                          ),
                        )
                        .clamp(0.0, 164.0)
                  : 0.0;
              return Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                child: Column(
                  children: [
                    modes,
                    Expanded(child: view),
                    const SizedBox(height: 12),
                    if (travel < 12)
                      SizedBox(height: panelHeight, child: _panel(theme))
                    else
                      AnimatedBuilder(
                        animation: _panelSize,
                        child: _panel(theme, travel: travel),
                        builder: (_, child) => SizedBox(
                          height:
                              panelHeight + (_panelSize.value * 2 - 1) * travel,
                          child: child,
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _stage(ThemeData theme) => ListenableBuilder(
    listenable: _stageMotion,
    builder: (_, _) => _stageContent(theme),
  );

  Widget _stageContent(ThemeData theme) {
    final style = _styles.value;
    final part = _part;
    final spacing = _exploded && !_single && _geometry.keys.length > 1;
    final view = RepaintBoundary(
      key: _image,
      child: Stack(
        fit: StackFit.expand,
        children: [
          StudioBackdrop(style: style),
          Padding(
            padding: EdgeInsets.only(bottom: _full ? 54 : 0),
            child: AssemblyViewport(
              key: _viewport,
              geometry: _geometry,
              visible: _visible,
              style: style,
              selected: part?.key,
              exploded: _exploded && !_single,
              spread: _distance.value,
              design: _design,
              isolate: _design
                  ? _designFocus
                  : _single
                  ? part?.key
                  : null,
              orbit: _orbit,
              onInteract: _stopOrbit,
              onPick: _pick,
            ),
          ),
        ],
      ),
    );
    return Column(
      children: [
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (_full)
                view
              else
                ClipRRect(
                  borderRadius: BorderRadius.circular(kCardRadius),
                  child: view,
                ),
              if (_hidden.isNotEmpty && _visible.isEmpty)
                Center(
                  child: FilledButton(
                    onPressed: () => setState(_hidden.clear),
                    child: const Text('显示全部配件'),
                  ),
                ),
            ],
          ),
        ),
        if (spacing && !_full)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: SelectionTrackRow(
              title: '分解距离',
              readout: '${(_distance.value * 100).round()}%',
              smallTitle: true,
              slider: SelectionSlider(
                key: const ValueKey('assembly-spread'),
                value: _distance.value,
                format: (v) => '分解距离 ${(v * 100).round()}%',
                onChanged: (v) => _distance.value = v,
              ),
            ),
          ),
      ],
    );
  }

  Widget _partGrid(ThemeData theme, List<AssemblyPart> parts) {
    final scheme = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final count = constraints.maxWidth < 246 ? 3 : 4;
        return Wrap(
          children: [
            for (final p in parts)
              SizedBox(
                height: 44,
                width: constraints.maxWidth / count,
                child: InkWell(
                  borderRadius: BorderRadius.circular(kInnerRadius),
                  onTap: () => _pick(p.key),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _hidden.contains(p.key)
                                ? Icons.visibility_off_outlined
                                : categoryIcon(
                                    p.component?.category ?? p.label,
                                  ),
                            color: _hidden.contains(p.key)
                                ? scheme.onSurfaceVariant
                                : scheme.primary,
                            size: 17,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            p.label,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: scheme.onSurface,
                              decoration: _hidden.contains(p.key)
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _details(ThemeData theme) {
    final scheme = theme.colorScheme;
    final part = _part;
    final all = _model.installed;
    final name = _model.plan.name.isEmpty ? '我的方案' : _model.plan.name;
    final warning = part == null
        ? _geometry.firstWarning
        : _geometry.warningFor(part);
    final title = theme.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w700,
    );
    final caption = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return ListView(
      key: ValueKey((_mode, part?.key)),
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
      children: [
        if (part == null) ...[
          SizedBox(
            height: 44,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: title,
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * 0.42,
                  ),
                  child: Text(
                    identical(_model.plan, widget.plan) && _model.plan.total > 0
                        ? assemblyPrice(_model.plan.total)
                        : '仅本次试装',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Text(
            _hidden.isNotEmpty
                ? '已暂时隐藏 ${_hidden.length} 项，点划线的名称可恢复'
                : _model.plan['case'] == null
                ? '线框为参考机箱，点配件查看安装位置'
                : '拖动旋转，双指缩放，轻点配件查看安装位置',
            style: caption,
          ),
        ] else ...[
          if (_stepping) ...[
            Row(
              children: [
                IconButton(
                  tooltip: '上一步',
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: _step > 0 ? () => setState(() => _step--) : null,
                ),
                Expanded(
                  child: Text(
                    '${_step + 1} / ${all.length}   ${part.label}',
                    textAlign: TextAlign.center,
                    style: title,
                  ),
                ),
                if (_step < all.length - 1)
                  IconButton(
                    tooltip: '下一步',
                    onPressed: () => setState(() => _step++),
                    icon: const Icon(Icons.arrow_forward_rounded),
                  )
                else
                  IconButton(
                    tooltip: '查看整机',
                    onPressed: () => _modeChanged(0),
                    icon: const Icon(Icons.check_rounded),
                  ),
              ],
            ),
            LinearProgressIndicator(
              value: (_step + 1) / all.length,
              minHeight: 2,
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              if (!_stepping) ...[
                Icon(
                  categoryIcon(part.component?.category ?? part.label),
                  size: 19,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  part.model,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: title,
                ),
              ),
              if (!_stepping)
                IconButton(
                  tooltip: '返回配件列表',
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () => _pick(null),
                ),
            ],
          ),
          if (part.price.isNotEmpty)
            Text(
              part.price,
              style: theme.textTheme.labelMedium?.copyWith(
                color: scheme.primary,
              ),
            ),
          const SizedBox(height: 4),
          Text(
            _revealCpu
                ? '${part.position}（已临时移开散热器）'
                : _geometry.positionFor(part),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
        if (warning != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              warning,
              style: caption?.copyWith(color: context.appColors.warning),
            ),
          ),
        if (part == null) ...[
          const Padding(
            padding: EdgeInsets.only(top: 8, bottom: 3),
            child: Divider(),
          ),
          if (all.isNotEmpty) _partGrid(theme, all),
          if (widget.onEdit != null && all.length != _model.parts.length)
            TextButton.icon(
              icon: const Icon(Icons.add_rounded, size: 18),
              onPressed: () {
                final missing = _model.parts.where((p) => p.component == null);
                if (missing.length == 1) {
                  _edit(missing.first);
                } else {
                  _allParts();
                }
              },
              label: Text(
                all.isEmpty
                    ? '选择配件'
                    : all.length == _model.parts.length - 1
                    ? '添加${_model.parts.firstWhere((p) => p.component == null).label}'
                    : '添加配件',
              ),
            ),
        ] else if (!_stepping) ...[
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.spaceAround,
            children: [
              TextButton.icon(
                onPressed: () => setState(() => _single = !_single),
                icon: Icon(
                  _single ? Icons.view_in_ar : Icons.center_focus_strong,
                  size: 18,
                ),
                label: Text(_single ? '返回整机' : '单看配件'),
              ),
              if (!_single && all.length > 1)
                TextButton.icon(
                  onPressed: () => _toggleVisibility(part.key),
                  icon: const Icon(Icons.visibility_off_outlined, size: 18),
                  label: const Text('隐藏'),
                ),
              if (widget.onEdit != null)
                TextButton.icon(
                  onPressed: () => _edit(part),
                  icon: const Icon(Icons.swap_horiz, size: 18),
                  label: const Text('更换'),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
