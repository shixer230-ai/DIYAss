import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import 'assembly_dialogs.dart';
import 'assembly_model.dart';
import 'assembly_style.dart';
import 'build_looks.dart';
import 'drag_track.dart';
import 'part_thumbnail.dart';
import 'sliding_selection.dart' show SlidingSelection;
import 'style_code.dart';
import 'style_controller.dart';
import 'studio_backdrop.dart';
import 'studio_photos.dart';

enum _PalettePage { quick, all, looks, saved }

class DesignPanel extends StatefulWidget {
  const DesignPanel({
    super.key,
    required this.controller,
    required this.installed,
    required this.model,
    required this.focus,
    required this.onFocus,
    this.offstage = false,
    this.wrapTabs,
  });

  final StyleController controller;
  final Set<String> installed;
  final AssemblyModel model;
  final String? focus;
  final ValueChanged<String?> onFocus;
  final bool offstage;
  final Widget Function(Widget tabs)? wrapTabs;

  @override
  State<DesignPanel> createState() => DesignPanelState();
}

class DesignPanelState extends State<DesignPanel>
    with SingleTickerProviderStateMixin {
  static const _tabs = ['套装', '部件', '灯光', '外观', '背景'];
  static const _swatches = [
    0x16191F,
    0x4B5361,
    0xA0AFBE,
    0xF6F8FF,
    0xF7E7CA,
    0xC69445,
    0xD5253D,
    0xF37E38,
    0xFCCA39,
    0x73A032,
    0x248A5B,
    0x8AF6CC,
    0x21C4C8,
    0x80D9FF,
    0x357BF6,
    0x183866,
    0x8752E7,
    0xD7BAFF,
    0xF73C99,
    0xFFACC8,
    0x6B4546,
    0x894724,
    0x49624F,
    0x302238,
  ];
  final _random = math.Random();
  late final _tabsController = TabController(
    length: _tabs.length,
    vsync: this,
    animationDuration: const Duration(milliseconds: 200),
  );
  final _optionsScroll = ScrollController();
  final _zonesScroll = ScrollController();
  final _panelOffsets = <ScrollController, double>{};
  int _tab = 0;
  int _physicalTab = 0;
  String _zone = 'case';
  double? _zoneWidth;
  String? _lightZone;
  bool _photoBusy = false;
  bool _framing = false;
  _PalettePage _palettePage = _PalettePage.quick;
  String? _mix;
  HSVColor? _hsv;

  StyleController get _controller => widget.controller;
  AssemblyStyle get _style => _controller.value;

  @override
  void didUpdateWidget(DesignPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.offstage == widget.offstage) return;
    // 全屏时隐藏面板仍参与布局，视口变大可能把滚动位置重置到顶部
    if (widget.offstage) {
      for (final scroll in [_optionsScroll, _zonesScroll]) {
        if (scroll.hasClients) _panelOffsets[scroll] = scroll.offset;
      }
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.offstage) return;
      _panelOffsets.forEach((scroll, offset) {
        if (!scroll.hasClients) return;
        final p = scroll.position;
        final target = offset.clamp(p.minScrollExtent, p.maxScrollExtent);
        if (target != p.pixels) scroll.jumpTo(target);
      });
      _panelOffsets.clear();
    });
  }

  @override
  void dispose() {
    _tabsController.dispose();
    _optionsScroll.dispose();
    _zonesScroll.dispose();
    super.dispose();
  }

  void _top() {
    _panelOffsets.clear();
    if (_optionsScroll.hasClients) _optionsScroll.jumpTo(0);
  }

  void _changeTab(int index) {
    if (widget.focus != null && index != 3) widget.onFocus(null);
    _top();
    setState(() {
      _tab = index;
      _framing = false;
      _palettePage = _PalettePage.quick;
      _mix = null;
      _hsv = null;
    });
    if (index == 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _revealZone());
    }
  }

  void _showPalette(_PalettePage page) {
    _top();
    setState(() => _palettePage = page);
  }

  void _closeDetail() => _changeTab(_tab);

  void selectZone(String key) {
    final zone = key.startsWith('storage') ? 'storage' : key;
    if (!zones.containsKey(zone)) return;
    _tabsController.index = 1;
    _zone = zone;
    _changeTab(1);
  }

  static int _zoneSlots(double width) =>
      (width / 72).floor().clamp(1, zones.length);

  void _revealZone() {
    if (!mounted || widget.offstage || !_zonesScroll.hasClients) return;
    final pos = _zonesScroll.position;
    final count = _zoneSlots(pos.viewportDimension);
    final index = zones.keys.toList().indexOf(_zone);
    final extent = pos.viewportDimension / count;
    final first = (index - count ~/ 2).clamp(0, zones.length - count);
    final offset = (first * extent).clamp(0.0, pos.maxScrollExtent);
    if ((offset - pos.pixels).abs() > .1) _zonesScroll.jumpTo(offset);
  }

  void showBackground() {
    _tabsController.index = 4;
    _changeTab(4);
  }

  Future<void> _pickPhoto() async {
    if (_photoBusy) return;
    setState(() => _photoBusy = true);
    final photos = StudioPhotos();
    try {
      final id = await photos.pick();
      if (id == null) return;
      if (!mounted) {
        await photos.remove(id);
        return;
      }
      _controller.commit(
        _style.copyWith(
          studio: Studio.photo,
          photoId: id,
          photoScale: 1,
          photoX: 0,
          photoY: 0,
          photoBlur: 0,
        ),
      );
      setState(() => _framing = true);
      _top();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e is FormatException ? e.message : '照片无法读取，请换一张试试'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  Future<void> _saveFavorite() async {
    final name = await showGlassTextInputDialog(
      context: context,
      title: '收藏配色',
      label: '配色名称',
      initial: _style.presetName ?? '',
      hintText: '给这套配色起个名字',
      validator: (value) {
        if (value.characters.length > 32) return '配色名称最多 32 个字';
        if (_controller.favorites.containsKey(value)) return '已有同名配色，请换一个';
        return null;
      },
    );
    if (!mounted || name == null) return;
    _controller.favorite(name);
    _showPalette(_PalettePage.saved);
  }

  Future<void> _copyCode() async {
    var message = '配色码已复制，不含硬件、价格、铭牌和照片';
    try {
      await Clipboard.setData(ClipboardData(text: StyleCode.encode(_style)));
    } catch (_) {
      message = '未能复制配色码，请重试';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _importCode() async {
    final text = await showGlassTextInputDialog(
      context: context,
      title: '导入配色码',
      label: '配色码',
      hintText: '粘贴 DIY3D 开头的配色码',
      prefixIcon: Icons.palette_outlined,
      confirmLabel: '应用',
      validator: (value) =>
          StyleCode.decode(value) == null ? '配色码无效，请完整复制后重试' : null,
    );
    if (!mounted || text == null) return;
    final next = StyleCode.decode(text);
    if (next == null) return;
    _controller.commit(_style.applyLook(next));
  }

  Future<void> _deleteFavorite(String name) async {
    final remove = await showGlassConfirmDialog(
      context: context,
      title: '取消收藏',
      message: '移除「$name」的收藏？当前外观会保留',
      confirmLabel: '移除',
      destructive: true,
    );
    if (mounted && remove == true) _controller.removeFavorite(name);
  }

  void _openMixer(String key) {
    _top();
    setState(() {
      _mix = key;
      _hsv = HSVColor.fromColor(_style.color(key));
    });
  }

  Future<void> _editPlate() async {
    final text = await showGlassTextInputDialog(
      context: context,
      title: '机箱铭牌',
      initial: _style.nameplate,
      label: '铭牌文字',
      hintText: '最多 14 个字，留空移除',
      allowEmpty: true,
      prefixIcon: Icons.short_text,
      validator: (value) =>
          AssemblyStyle.validNameplate(value) ? null : '请输入不超过 14 个字的单行文字',
    );
    if (!mounted || text == null) return;
    _controller.commit(_style.copyWith(nameplate: text));
  }

  String _hex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  Future<void> _editHex(String key) async {
    final raw = await showGlassTextInputDialog(
      context: context,
      title: '输入色值',
      label: '十六进制颜色',
      initial: _hex(_style.color(key)),
      validator: (s) => RegExp(r'^#?[A-Fa-f0-9]{6}$').hasMatch(s)
          ? null
          : '请输入 6 位色值，如 #36C8FF',
    );
    if (!mounted || raw == null) return;
    final value = int.parse(raw.replaceFirst('#', ''), radix: 16);
    _setColor(key, Color(0xFF000000 | value));
  }

  void _setColor(String key, Color color) {
    setState(() => _hsv = HSVColor.fromColor(color));
    _controller.commit(_style.recolor(key, color));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (!_controller.ready) {
      return const Center(child: CircularProgressIndicator());
    }
    final selector = Padding(
      padding: EdgeInsets.fromLTRB(8, widget.wrapTabs == null ? 5 : 0, 8, 1),
      child: SlidingSelection(
        key: const ValueKey('design-tabs'),
        count: _tabs.length,
        selectedIndex: _tab,
        onSelected: (index) {
          _tabsController.index = index;
          _changeTab(index);
        },
        insets: const EdgeInsets.symmetric(vertical: 6),
        indicator: DecoratedBox(
          decoration: ShapeDecoration(
            shape: const StadiumBorder(),
            color: scheme.primary.withValues(alpha: 0.14),
          ),
        ),
        builder: (_, _, _) => TabBar(
          controller: _tabsController,
          onTap: _changeTab,
          labelStyle: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
          unselectedLabelStyle: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w500,
          ),
          labelColor: scheme.primary,
          unselectedLabelColor: scheme.onSurfaceVariant,
          labelPadding: const EdgeInsets.symmetric(horizontal: 4),
          dividerColor: Colors.transparent,
          indicator: const BoxDecoration(),
          splashFactory: NoSplash.splashFactory,
          tabs: [
            for (final tab in _tabs)
              Tab(
                height: 48,
                child: FittedBox(fit: BoxFit.scaleDown, child: Text(tab)),
              ),
          ],
        ),
      ),
    );
    final tabs = widget.wrapTabs?.call(selector) ?? selector;
    final parts = _tab == 3
        ? _choices(const ['显卡', '主板', '机箱'], _physicalTab, (i) {
            _top();
            if (widget.focus != null) {
              final slot = i == 0 ? 'gpu' : 'motherboard';
              widget.onFocus(
                i == 2 || !widget.installed.contains(slot) ? null : slot,
              );
            }
            setState(() => _physicalTab = i);
          })
        : null;
    final detail =
        _palettePage != _PalettePage.quick ||
        _mix != null ||
        (_framing &&
            _style.studio == Studio.photo &&
            _style.photoId.isNotEmpty);
    return PopScope<Object?>(
      canPop: widget.offstage || !detail,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !widget.offstage && detail) _closeDetail();
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final short =
              constraints.maxHeight < 272 &&
              constraints.maxWidth >= 280 &&
              MediaQuery.textScalerOf(context).scale(14) <= 18;
          final quick = _tab == 0 && _palettePage == _PalettePage.quick;
          Widget body(double height) => ListenableBuilder(
            listenable: _controller,
            builder: (_, _) => _mix != null
                ? _mixer(theme, _mix!)
                : switch (_tab) {
                    1 => _zones(theme),
                    2 => _lighting(theme, short: short),
                    3 => _physical(theme),
                    4 => _backgrounds(theme),
                    _ => switch (_palettePage) {
                      _PalettePage.quick => _quickPresets(theme, height),
                      _PalettePage.all => _allPresets(theme),
                      _PalettePage.looks => _wholeLooks(theme),
                      _PalettePage.saved => _favorites(theme),
                    },
                  },
          );
          // 小窗键盘和横屏时优先保留一个可操作的滚动区
          final pinTabs = constraints.maxHeight >= 120;
          final pinParts = constraints.maxHeight >= 190;
          final horizontal = EdgeInsets.symmetric(
            horizontal: constraints.maxWidth < 250 ? 6 : 12,
          );
          return Column(
            children: [
              if (pinTabs) tabs,
              if (pinParts && parts != null)
                Padding(padding: horizontal, child: parts),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    bottom: !pinTabs || quick && constraints.maxHeight < 222
                        ? 0
                        : constraints.maxHeight < 222
                        ? 4
                        : 12,
                  ),
                  child: LayoutBuilder(
                    builder: (_, viewport) => SingleChildScrollView(
                      controller: _optionsScroll,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!pinTabs) tabs,
                          if (!pinParts && parts != null)
                            Padding(padding: horizontal, child: parts),
                          Padding(
                            padding: quick
                                ? horizontal
                                : horizontal + const EdgeInsets.only(top: 4),
                            child: body(viewport.maxHeight),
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
      ),
    );
  }

  Widget _stripe(AssemblyStyle style, {double width = 64}) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(kInnerRadius),
      child: SizedBox(
        height: 28,
        width: width,
        child: Row(
          children: [
            for (final key in [
              'case',
              'motherboard',
              'gpu',
              'lightA',
              'lightB',
            ])
              Expanded(
                flex: key == 'case' ? 3 : 2,
                child: ColoredBox(
                  color: style.color(key),
                  child: const SizedBox.expand(),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _paletteHeader(
    String title, {
    required String action,
    required IconData icon,
    required VoidCallback onAction,
  }) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, limits) {
        final em = MediaQuery.textScalerOf(context)
            .scale(theme.textTheme.labelLarge!.fontSize!);
        final showLabel =
            limits.maxWidth >= 112 + (title.length + action.length) * em;
        return Row(
          children: [
            IconButton(
              tooltip: '返回配色套装',
              onPressed: _closeDetail,
              icon: const Icon(Icons.arrow_back),
            ),
            Expanded(
              child: FittedBox(
                alignment: Alignment.centerLeft,
                fit: BoxFit.scaleDown,
                child: Text(title, style: theme.textTheme.titleSmall),
              ),
            ),
            if (showLabel)
              TextButton.icon(
                onPressed: onAction,
                icon: Icon(icon, size: 18),
                label: Text(action),
              )
            else
              IconButton(
                tooltip: action,
                onPressed: onAction,
                icon: Icon(icon),
              ),
          ],
        );
      },
    );
  }

  Widget _wholeLooks(ThemeData theme) {
    final current = StyleCode.encode(_style);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _paletteHeader(
          '整机搭配',
          action: '收藏当前搭配',
          icon: Icons.bookmark_add_outlined,
          onAction: _saveFavorite,
        ),
        _gallery<BuildLook>(
          items: buildLooks,
          current: buildLooks.where((e) => e.code == current).firstOrNull,
          label: (e) => e.label,
          height: 102,
          preview: (look) => PartThumbnail.assembled(
            key: ValueKey(look.label),
            model: widget.model,
            style: look.style,
          ),
          onPick: (look) => _controller.commit(_style.applyLook(look.style)),
        ),
        const SizedBox(height: 8),
        Text(
          '只改变外观与背景，保留方案中的硬件、价格和铭牌',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _quickPresets(ThemeData theme, double height) {
    final label = theme.textTheme.labelLarge!;
    final line =
        MediaQuery.textScalerOf(context).scale(label.fontSize!) *
        (label.height ?? 1.5);
    // 给底部操作留出完整的触控高度，上拉面板时按整行增加选项
    final rowHeight = 46 + 4 + line.ceil();
    final rows = ((height - 48 - 8) / (rowHeight + 8)).floor().clamp(1, 5);
    final small = height < rowHeight + 48;
    final selected = _style.presetName;
    final presets = finishPresets.take(rows * 4).toList();
    final current = finishPresets.where((p) => p.name == selected).firstOrNull;
    if (current != null && !presets.contains(current)) presets.last = current;

    Widget row(int first) => Row(
      children: [
        for (final p in presets.skip(first).take(4))
          Expanded(
            child: _preset(
              theme,
              p,
              p.name == selected,
              small: small,
              maxLabelHeight: small
                  ? math.max(16, height - 48 - 32)
                  : double.infinity,
            ),
          ),
      ],
    );

    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: height),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          for (var i = 0; i < presets.length; i += 4) row(i),
          Row(
            children: [
              _actionButton(
                '全部配色',
                const Icon(Icons.palette_outlined, size: 18),
                () => _showPalette(_PalettePage.all),
              ),
              if (widget.installed.isNotEmpty)
                _actionButton(
                  '整机搭配',
                  const Icon(Icons.view_in_ar_outlined, size: 18),
                  () => _showPalette(_PalettePage.looks),
                ),
              _actionButton(
                '我的收藏',
                const Icon(Icons.bookmark_border_rounded, size: 18),
                () => _showPalette(_PalettePage.saved),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _allPresets(ThemeData theme) {
    final selected = _style.presetName;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _paletteHeader(
          '全部配色',
          action: '随机搭配',
          icon: Icons.shuffle,
          onAction: () => _controller.commit(_style.randomPalette(_random)),
        ),
        LayoutBuilder(
          builder: (context, c) {
            final columns = (c.maxWidth / 48).floor().clamp(1, 5);
            return Wrap(
              children: [
                for (final p in finishPresets)
                  SizedBox(
                    width: c.maxWidth / columns,
                    child: _preset(theme, p, p.name == selected, small: true),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _preset(
    ThemeData theme,
    FinishPreset preset,
    bool selected, {
    required bool small,
    double maxLabelHeight = double.infinity,
  }) {
    final scheme = theme.colorScheme;
    final textStyle = small
        ? theme.textTheme.labelMedium
        : theme.textTheme.labelLarge;
    final frame = Color(0xFF000000 | preset.frame);
    final accent = Color(0xFF000000 | preset.accent);
    return Semantics(
      key: ValueKey('design-preset-${preset.name}'),
      button: true,
      selected: selected,
      child: GlassPressFeedback(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () =>
              _controller.commit(_style.copyWith(colors: preset.palette)),
          child: Column(
            children: [
              Container(
                width: small ? 30 : 46,
                height: small ? 30 : 46,
                padding: EdgeInsets.all(small ? 4 : 5),
                foregroundDecoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: selected
                      ? Border.all(color: scheme.primary, width: 2)
                      : null,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: scheme.outlineVariant.withValues(alpha: .65),
                    ),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      stops: const [0, .58, .58, 1],
                      colors: [frame, frame, accent, accent],
                    ),
                  ),
                ),
              ),
              SizedBox(height: small ? 2 : 4),
              ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: 16,
                  maxHeight: maxLabelHeight,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      preset.name,
                      style: textStyle?.copyWith(
                        color: selected ? scheme.primary : scheme.onSurface,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _zoneButton(ThemeData theme, String key) {
    final selected = key == _zone;
    return Semantics(
      selected: selected,
      child: TextButton(
        style: TextButton.styleFrom(
          padding: EdgeInsets.zero,
          foregroundColor: selected
              ? theme.colorScheme.primary
              : theme.colorScheme.onSurfaceVariant,
          textStyle: theme.textTheme.labelLarge?.copyWith(
            fontWeight: selected ? FontWeight.w800 : FontWeight.w400,
          ),
        ),
        onPressed: () => selectZone(key),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _dot(_style.color(key), 16),
            const SizedBox(width: 6),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(key == 'fans' ? '风扇' : zones[key]!),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _zones(ThemeData theme) {
    final available = _zone == 'fans'
        ? widget.installed.contains('case')
        : _zone == 'storage'
        ? widget.installed.any((k) => k.startsWith('storage:'))
        : _zone == 'cables'
        ? _style.cables
        : widget.installed.contains(_zone);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 48,
          child: Row(
            children: [
              Expanded(
                child: DragTrack(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      // 只在可用宽度变化时重新定位，手动横滑仍可浏览其他部件
                      if (!widget.offstage && _zoneWidth != box.maxWidth) {
                        _zoneWidth = box.maxWidth;
                        WidgetsBinding.instance.addPostFrameCallback(
                          (_) => _revealZone(),
                        );
                      }
                      return ListView(
                        key: const ValueKey('design-parts'),
                        dragStartBehavior: DragStartBehavior.down,
                        controller: _zonesScroll,
                        scrollDirection: Axis.horizontal,
                        itemExtent: box.maxWidth / _zoneSlots(box.maxWidth),
                        children: [
                          for (final key in zones.keys) _zoneButton(theme, key),
                        ],
                      );
                    },
                  ),
                ),
              ),
              IconButton(
                tooltip: '自定义颜色',
                onPressed: () => _openMixer(_zone),
                icon: const Icon(Icons.tune),
              ),
            ],
          ),
        ),
        if (!available)
          Text('当前未显示${zones[_zone]}，选色后会保留', style: theme.textTheme.bodySmall),
        _swatchGrid(_zone),
      ],
    );
  }

  Widget _dot(Color color, double size, {bool selected = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: selected
          ? Icon(
              Icons.check,
              size: size * 0.62,
              color: color.computeLuminance() > .18
                  ? scheme.shadow
                  : scheme.brightness == Brightness.dark
                  ? scheme.onSurface
                  : scheme.surface,
            )
          : null,
    );
  }

  Widget _swatchGrid(String key) => LayoutBuilder(
    builder: (_, c) {
      // 24 个常用色均匀分行，末行不留零散色块
      final n = const [
        12,
        8,
        6,
        4,
        3,
        2,
        1,
      ].firstWhere((count) => c.maxWidth >= count * 48, orElse: () => 1);
      return Wrap(
        children: [
          for (final number in _swatches)
            SizedBox(
              width: c.maxWidth / n,
              height: 48,
              child: IconButton(
                tooltip: _hex(Color(0xFF000000 | number)),
                onPressed: () => _setColor(key, Color(0xFF000000 | number)),
                icon: _dot(
                  Color(0xFF000000 | number),
                  30,
                  selected: number == (_style.color(key).toARGB32() & 0xFFFFFF),
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _colorHeader(ThemeData theme, String key, String title) {
    return Row(
      children: [
        IconButton(
          onPressed: _closeDetail,
          tooltip: '返回配色选项',
          icon: const Icon(Icons.arrow_back),
        ),
        _dot(_style.color(key), 24),
        const SizedBox(width: 8),
        Expanded(
          flex: 2,
          child: Text(title, style: theme.textTheme.titleSmall),
        ),
        Expanded(
          flex: 3,
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              onPressed: () => _editHex(key),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(_hex(_style.color(key))),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _mixer(ThemeData theme, String key) {
    final value = _style.color(key);
    final hsv = _hsv != null && _hsv!.toColor() == value
        ? _hsv!
        : HSVColor.fromColor(value);
    void preview(HSVColor next) {
      _hsv = next;
      _controller.preview(_style.recolor(key, next.toColor()));
    }

    return Column(
      children: [
        _colorHeader(theme, key, switch (key) {
          'background' => '背景颜色',
          'blendStart' => '起点颜色',
          'blendEnd' => '终点颜色',
          _ =>
            zones[key] ??
                '${lightZones[_lightZone] ?? '全局'}${key.startsWith('lightA') ? '灯色一' : '灯色二'}',
        }),
        _slider(
          '色相',
          hsv.hue,
          0,
          360,
          (v) => preview(hsv.withHue(v)),
          _degrees,
          active: hsv.withValue(1).withSaturation(0.85).toColor(),
        ),
        _slider(
          '饱和',
          hsv.saturation,
          0,
          1,
          (v) => preview(hsv.withSaturation(v)),
          _percent,
        ),
        _slider(
          '明度',
          hsv.value,
          0,
          1,
          (v) => preview(hsv.withValue(v)),
          _percent,
        ),
        _swatchGrid(key),
      ],
    );
  }

  static String _degrees(double value) => '${value.round()}°';
  static String _percent(double value) => '${(value * 100).round()}%';

  Widget _slider(
    String title,
    double value,
    double min,
    double max,
    ValueChanged<double> preview,
    String Function(double) format, {
    Color? active,
  }) {
    final label = format(value);
    return SelectionTrackRow(
      title: title,
      readout: label,
      sample: min < 0 || label.endsWith('×') ? '-100%' : '100%',
      slider: SelectionSlider(
        key: ValueKey('design-slider-$title'),
        min: min,
        max: max,
        value: value,
        accent: active,
        onChanged: preview,
        onEnd: _controller.finishDrag,
        format: (v) => '$title ${format(v)}',
      ),
    );
  }

  Widget _choices(
    List<String> labels,
    int index,
    ValueChanged<int> select, {
    String? group,
  }) {
    final theme = Theme.of(context);
    Widget button(int i) => Semantics(
      label: group,
      selected: index == i,
      child: TextButton(
        onPressed: () => select(i),
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          minimumSize: const Size(48, 48),
          splashFactory: NoSplash.splashFactory,
          foregroundColor: index == i
              ? theme.colorScheme.primary
              : theme.colorScheme.onSurfaceVariant,
          backgroundColor: group != null && index == i
              ? theme.colorScheme.primary.withValues(alpha: 0.11)
              : null,
        ),
        child: FittedBox(fit: BoxFit.scaleDown, child: Text(labels[i])),
      ),
    );
    if (group == null) {
      return SlidingSelection(
        key: ValueKey('design-row-${labels.first}'),
        count: labels.length,
        selectedIndex: index,
        onSelected: select,
        insets: const EdgeInsets.symmetric(horizontal: 2, vertical: 7),
        indicator: DecoratedBox(
          decoration: ShapeDecoration(
            shape: const StadiumBorder(),
            color: theme.colorScheme.primary.withValues(alpha: 0.11),
          ),
        ),
        builder: (_, _, _) => Row(
          children: [
            for (var i = 0; i < labels.length; i++) Expanded(child: button(i)),
          ],
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, limits) {
        final em = MediaQuery.textScalerOf(context)
            .scale(theme.textTheme.labelLarge!.fontSize!);
        final width = math.max(
          48.0,
          labels.map((s) => s.length).reduce(math.max) * em + 6,
        );
        final perRow = (limits.maxWidth / width).floor().clamp(
          1,
          labels.length,
        );
        final rows = (labels.length / perRow).ceil();
        final columns = (labels.length / rows).ceil();
        return Wrap(
          key: ValueKey(group),
          alignment: WrapAlignment.center,
          children: [
            for (var i = 0; i < labels.length; i++)
              SizedBox(
                width: limits.maxWidth / columns,
                child: GlassPressFeedback(child: button(i)),
              ),
          ],
        );
      },
    );
  }

  Widget _hardwareRow<T extends HardwareOption>(
    String title,
    List<T> options,
    T selected,
    AssemblyStyle Function(T) update,
  ) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 4),
        _choices(
          [for (final item in options) item.label],
          options.indexOf(selected),
          (i) => _controller.commit(update(options[i])),
          group: title,
        ),
      ],
    ),
  );

  Widget _lighting(ThemeData theme, {required bool short}) {
    final keys = <String?>[null, ...lightZones.keys];
    final zone = _lightZone;
    final active = zone == null || !_style.unlit.contains(zone);
    final hasOverride = zone == null
        ? lightZones.keys.any(_style.hasLightOverride)
        : _style.hasLightOverride(zone);
    final compact = short && zone == null;
    Widget brightness() => _slider(
      '亮度',
      _style.intensity,
      0,
      1,
      (v) => _controller.preview(_style.copyWith(intensity: v)),
      _percent,
    );
    Widget lamp(String channel) {
      final key = AssemblyStyle.lightKey(channel, zone);
      final icon = _dot(_style.color(key), 24);
      final title = channel == 'lightA' ? '灯色一' : '灯色二';
      void open() => _openMixer(key);
      if (compact) {
        return IconButton(tooltip: title, icon: icon, onPressed: open);
      }
      return Expanded(
        child: TextButton.icon(icon: icon, label: Text(title), onPressed: open),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _choices(
          GlowMode.values.map((e) => e.label).toList(),
          _style.mode.index,
          (i) => _controller.commit(_style.copyWith(mode: GlowMode.values[i])),
        ),
        if (_style.mode != GlowMode.off) ...[
          _choices(
            const ['全局', '风扇', '内存', '显卡', '散热'],
            keys.indexOf(zone),
            (i) => setState(() => _lightZone = keys[i]),
          ),
          if (zone != null)
            _switch('点亮${lightZones[zone]}', active, (enabled) {
              final next = {..._style.unlit};
              enabled ? next.remove(zone) : next.add(zone);
              _controller.commit(_style.copyWith(unlit: next));
            }),
          if (active)
            Row(
              children: [
                lamp('lightA'),
                if (_style.mode != GlowMode.solid) lamp('lightB'),
                if (compact) Expanded(child: brightness()),
              ],
            ),
          if (hasOverride)
            TextButton.icon(
              icon: const Icon(Icons.sync, size: 18),
              label: Text(zone == null ? '全部跟随全局灯色' : '恢复跟随全局灯色'),
              onPressed: () => _controller.commit(_style.syncLights(zone)),
            ),
          if (zone == null && !compact) brightness(),
          if (zone == null && _style.moving)
            _slider(
              '速度',
              _style.speed,
              0.25,
              3,
              (v) => _controller.preview(_style.copyWith(speed: v)),
              (v) => '${v.toStringAsFixed(1)}×',
            ),
          if (zone != null && active && !hasOverride)
            Text('当前跟随全局，选色后独立控制', style: theme.textTheme.bodySmall),
        ],
      ],
    );
  }

  Widget _switch(String label, bool value, ValueChanged<bool> onChanged) =>
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: value,
        title: Text(label),
        onChanged: onChanged,
        dense: true,
      );

  Widget _gallery<T>({
    required List<T> items,
    required T? current,
    required String Function(T) label,
    required Widget Function(T) preview,
    required ValueChanged<T> onPick,
    double height = 44,
    int maxColumns = 3,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return LayoutBuilder(
      builder: (context, c) {
        final cols = (c.maxWidth / 84).floor().clamp(2, maxColumns);
        return Wrap(
          runSpacing: 8,
          spacing: 8,
          children: [
            for (final item in items)
              SizedBox(
                width: (c.maxWidth - (cols - 1) * 8) / cols,
                child: Semantics(
                  button: true,
                  selected: item == current,
                  child: GlassPressFeedback(
                    clipRadius: kInnerRadius,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(kInnerRadius),
                      onTap: () => onPick(item),
                      child: Column(
                        children: [
                          Container(
                            height: height,
                            clipBehavior: Clip.antiAlias,
                            foregroundDecoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(kInnerRadius),
                              border: Border.all(
                                width: current == item ? 2 : 1,
                                color: current == item
                                    ? scheme.primary
                                    : scheme.outlineVariant.withValues(
                                        alpha: 0.48,
                                      ),
                              ),
                            ),
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(kInnerRadius),
                            ),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                preview(item),
                                if (item == current)
                                  Positioned(
                                    right: 4,
                                    top: 4,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: scheme.primary,
                                      ),
                                      child: Icon(
                                        Icons.check,
                                        size: 16,
                                        color: scheme.onPrimary,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 3),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              label(item),
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: current == item
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant,
                                fontWeight: current == item
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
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

  Widget _actionButton(
    String title,
    Widget icon,
    VoidCallback? onTap, {
    bool selected = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Semantics(
        selected: selected,
        child: TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            backgroundColor: selected
                ? scheme.primary.withValues(alpha: 0.10)
                : null,
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(children: [icon, const SizedBox(width: 6), Text(title)]),
          ),
        ),
      ),
    );
  }

  Widget _blendSettings() => Column(
    children: [
      Row(
        children: [
          _actionButton(
            '起点颜色',
            _dot(_style.color('blendStart'), 23),
            () => _openMixer('blendStart'),
          ),
          IconButton(
            tooltip: '对调渐变颜色',
            onPressed: () => _controller.commit(
              _style.copyWith(
                backdrop: _style.backdropEnd,
                backdropEnd: _style.backdrop,
              ),
            ),
            icon: const Icon(Icons.swap_horiz),
          ),
          _actionButton(
            '终点颜色',
            _dot(_style.color('blendEnd'), 23),
            () => _openMixer('blendEnd'),
          ),
        ],
      ),
      _slider(
        '角度',
        _style.backdropAngle.toDouble(),
        0,
        360,
        (v) => _controller.preview(_style.copyWith(backdropAngle: v.round())),
        _degrees,
      ),
    ],
  );

  Widget _photoSettings(ThemeData theme) {
    String shift(double value) {
      final percent = (value * 100).round();
      return percent == 0 ? '居中' : '$percent%';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: '返回背景选项',
              onPressed: _closeDetail,
              icon: const Icon(Icons.arrow_back),
            ),
            Expanded(child: Text('照片取景', style: theme.textTheme.titleSmall)),
            TextButton(
              onPressed: () => _controller.commit(
                _style.copyWith(
                  photoScale: 1,
                  photoX: 0,
                  photoY: 0,
                  photoDim: 0.35,
                  photoBlur: 0,
                ),
              ),
              child: const Text('重置取景'),
            ),
          ],
        ),
        _slider(
          '缩放',
          _style.photoScale,
          1,
          3,
          (v) => _controller.preview(_style.copyWith(photoScale: v)),
          (v) => '${v.toStringAsFixed(2)}×',
        ),
        _slider(
          '左右',
          _style.photoX,
          -1,
          1,
          (v) => _controller.preview(_style.copyWith(photoX: v)),
          shift,
        ),
        _slider(
          '上下',
          _style.photoY,
          -1,
          1,
          (v) => _controller.preview(_style.copyWith(photoY: v)),
          shift,
        ),
        _slider(
          '压暗',
          _style.photoDim,
          0,
          0.85,
          (v) => _controller.preview(_style.copyWith(photoDim: v)),
          _percent,
        ),
        _slider(
          '虚化',
          _style.photoBlur,
          0,
          14,
          (v) => _controller.preview(_style.copyWith(photoBlur: v)),
          (v) => _percent(v / 14),
        ),
        Text('放大照片可调整更多位置，取景只影响装机背景', style: theme.textTheme.bodySmall),
      ],
    );
  }

  Widget _backgrounds(ThemeData theme) {
    final hasPhoto = _style.photoId.isNotEmpty;
    final photo = _style.studio == Studio.photo;
    final blend = _style.studio == Studio.blend;
    if (_framing && hasPhoto && photo) return _photoSettings(theme);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            _actionButton('自选纯色', _dot(_style.color('background'), 20), () {
              if (_style.studio != Studio.solid) {
                _controller.commit(_style.copyWith(studio: Studio.solid));
              }
              _openMixer('background');
            }, selected: _style.studio == Studio.solid),
            _actionButton(
              '双色渐变',
              ClipOval(
                child: SizedBox.square(
                  dimension: 20,
                  child: StudioBackdrop(
                    style: _style.copyWith(studio: Studio.blend),
                    preview: true,
                  ),
                ),
              ),
              () => _controller.commit(_style.copyWith(studio: Studio.blend)),
              selected: blend,
            ),
            _actionButton(
              _photoBusy
                  ? '读取中'
                  : hasPhoto
                  ? '更换照片'
                  : '相册照片',
              const Icon(Icons.photo_library_outlined, size: 18),
              _photoBusy ? null : _pickPhoto,
              selected: photo,
            ),
          ],
        ),
        if (blend) _blendSettings(),
        if (hasPhoto) ...[
          Row(
            children: [
              _actionButton(
                photo ? '调整取景' : '使用上次照片',
                Icon(photo ? Icons.crop : Icons.image_outlined, size: 18),
                () {
                  _top();
                  if (photo) {
                    setState(() => _framing = true);
                  } else {
                    _controller.commit(_style.copyWith(studio: Studio.photo));
                  }
                },
              ),
              _actionButton(
                '移除照片',
                const Icon(Icons.close, size: 18),
                () => _controller.commit(
                  _style.copyWith(
                    studio: photo ? Studio.auto : _style.studio,
                    photoId: '',
                  ),
                ),
              ),
            ],
          ),
          if (photo) Text('分享效果图时会包含背景照片', style: theme.textTheme.bodySmall),
        ],
        _gallery<Studio>(
          maxColumns: 4,
          items: Studio.values
              .where(
                (e) =>
                    e != Studio.solid && e != Studio.blend && e != Studio.photo,
              )
              .toList(),
          current: _style.studio,
          label: (e) => e.label,
          preview: (e) =>
              StudioBackdrop(style: _style.copyWith(studio: e), preview: true),
          onPick: (e) => _controller.commit(_style.copyWith(studio: e)),
        ),
      ],
    );
  }

  Widget _physical(ThemeData theme) {
    final gpu = _physicalTab == 0;
    final key = gpu ? 'gpu' : 'motherboard';
    final part = gpu ? '显卡' : '主板';
    final installed = widget.installed.contains(key);
    final auto = gpu
        ? _style.gpuDesign == GpuDesign.auto
        : _style.boardDesign == BoardDesign.auto;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_physicalTab != 2) ...[
          Row(
            children: [
              if (installed)
                Expanded(
                  child: TextButton(
                    onPressed: () =>
                        widget.onFocus(widget.focus == key ? null : key),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(widget.focus == key ? '返回整机' : '单看$part'),
                    ),
                  ),
                ),
              if (gpu)
                Expanded(
                  child: TextButton(
                    onPressed: () => _controller.commit(
                      _style.copyWith(verticalGpu: !_style.verticalGpu),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(_style.verticalGpu ? '改回横装' : '显卡竖装'),
                    ),
                  ),
                ),
              Expanded(
                child: TextButton(
                  onPressed: auto
                      ? null
                      : () => _controller.commit(
                          gpu
                              ? _style.copyWith(gpuDesign: GpuDesign.auto)
                              : _style.copyWith(boardDesign: BoardDesign.auto),
                        ),
                  child: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('跟随型号'),
                  ),
                ),
              ),
            ],
          ),
          if (!installed)
            Text('方案未选$part，样式会在添加后生效', style: theme.textTheme.bodySmall),
          if (gpu)
            _gallery<GpuDesign>(
              items: GpuDesign.values.skip(1).toList(),
              current: auto && widget.model.retail != null
                  ? null
                  : widget.model.graphicsAppearance(_style.gpuDesign),
              label: (e) => e.label,
              preview: (e) =>
                  PartThumbnail(model: widget.model, style: _style, gpu: e),
              onPick: (e) => _controller.commit(_style.copyWith(gpuDesign: e)),
            )
          else
            _gallery<BoardDesign>(
              items: BoardDesign.values.skip(1).toList(),
              current: _style.boardDesign.resolve(
                widget.model.plan[key]?.model,
              ),
              label: (e) => e.label,
              height: 51,
              preview: (e) =>
                  PartThumbnail(model: widget.model, style: _style, board: e),
              onPick: (e) =>
                  _controller.commit(_style.copyWith(boardDesign: e)),
            ),
          const SizedBox(height: 8),
          Text(
            gpu && _style.verticalGpu
                ? '竖装请另行核对机箱空间、支架和延长线'
                : '仅预览外观，保留清单中的型号、规格和价格',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ] else ...[
          if (widget.installed.contains('case'))
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('机箱铭牌'),
              trailing: const Icon(Icons.edit_outlined, size: 19),
              subtitle: _style.nameplate.isEmpty
                  ? null
                  : Text(
                      _style.nameplate,
                      style: theme.textTheme.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
              onTap: _editPlate,
            ),
          _switch(
            '侧透玻璃',
            _style.glass,
            (v) => _controller.commit(_style.copyWith(glass: v)),
          ),
          _switch(
            '显示线材',
            _style.cables,
            (v) => _controller.commit(_style.copyWith(cables: v)),
          ),
          _switch(
            '风扇转动',
            _style.rotateFans,
            (v) => _controller.commit(_style.copyWith(rotateFans: v)),
          ),
          Text(
            _style.followCaseFans
                ? '${widget.model.chassis.fanLabel}  ${_style.fanCount} 把'
                : widget.model.chassis.fanLabel,
            style: theme.textTheme.labelLarge,
          ),
          const SizedBox(height: 4),
          _choices(
            const ['自动', '无', '1 把', '2 把', '3 把'],
            _style.followCaseFans ? 0 : _style.fanCount + 1,
            (i) => _controller.commit(
              _style.copyWith(
                fanCount: i == 0 ? widget.model.chassis.fanCount : i - 1,
                followCaseFans: i == 0,
              ),
            ),
            group: '机箱风扇数量',
          ),
          _hardwareRow(
            '风扇叶型',
            RotorDesign.values,
            _style.rotorDesign,
            (v) => _style.copyWith(rotorDesign: v),
          ),
          if (widget.installed.contains('cooler') && !widget.model.stockCooler)
            _hardwareRow(
              widget.model.liquid ? '冷头外观' : '风冷顶盖',
              CoolerDesign.values,
              _style.coolerDesign,
              (v) => _style.copyWith(coolerDesign: v),
            ),
          if (widget.installed.contains('ram'))
            _hardwareRow(
              '内存马甲',
              RamDesign.values,
              _style.ramDesign,
              (v) => _style.copyWith(ramDesign: v),
            ),
          if (_style.cables)
            _hardwareRow(
              '线材样式',
              CableDesign.values,
              _style.cableDesign,
              (v) => _style.copyWith(cableDesign: v),
            ),
          TextButton(
            onPressed: () => _controller.commit(
              AssemblyStyle.forCase(widget.model.chassis.fanCount),
            ),
            child: const Text('还原默认外观'),
          ),
        ],
      ],
    );
  }

  Widget _favorites(ThemeData theme) {
    final all = _controller.favorites;
    return Column(
      children: [
        _paletteHeader(
          '我的收藏',
          action: '收藏当前配色',
          icon: Icons.bookmark_add_outlined,
          onAction: _saveFavorite,
        ),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            TextButton.icon(
              onPressed: _copyCode,
              icon: const Icon(Icons.copy_outlined, size: 17),
              label: const Text('复制配色码'),
            ),
            TextButton.icon(
              onPressed: _importCode,
              icon: const Icon(Icons.content_paste_outlined, size: 17),
              label: const Text('导入配色码'),
            ),
          ],
        ),
        if (all.isEmpty) Text('收藏后可在其他方案中使用', style: theme.textTheme.bodySmall),
        for (final item in all.entries)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: _stripe(item.value),
            title: Text(
              item.key,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
            trailing: IconButton(
              tooltip: '移除${item.key}',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _deleteFavorite(item.key),
            ),
            onTap: () => _controller.commit(item.value),
          ),
      ],
    );
  }
}
