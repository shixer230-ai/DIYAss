import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../accessibility/a11y_resolver.dart';
import '../models/liquid_glass_settings.dart';
import '../widgets/fallback_glass_layer.dart';
import 'glass_field.dart';
import 'liquid_glass_uniforms.dart';

/// The primary (Impeller) glass body: the live backdrop is run through
/// `liquid_glass.frag` via [ui.ImageFilter.shader] to produce real edge
/// refraction, specular rim and adaptive tint. [child] (the bar contents) is
/// painted above it.
///
/// While the shader program is still loading — or if loading fails — this
/// gracefully renders the [FallbackGlassLayer] so the bar is never blank.
class ShaderGlassLayer extends StatefulWidget {
  /// Creates the shader glass body.
  const ShaderGlassLayer({
    super.key,
    required this.borderRadius,
    required this.field,
    required this.settings,
    required this.a11y,
    required this.child,
  });

  /// Shape of the clip / glass body.
  final BorderRadius borderRadius;

  /// The SDF field (shapes + blend) sampled by the shader.
  final GlassField field;

  /// Visual tuning.
  final LiquidGlassSettings settings;

  /// Resolved accessibility decisions (used by the fallback).
  final ResolvedA11y a11y;

  /// Bar contents drawn above the glass.
  final Widget child;

  /// Asset key of the bundled fragment program.
  static const String shaderAsset =
      'packages/liquid_glass_bottom_navbar_plus/shaders/liquid_glass.frag';

  @override
  State<ShaderGlassLayer> createState() => _ShaderGlassLayerState();
}

class _ShaderGlassLayerState extends State<ShaderGlassLayer> {
  // The compiled program is process-wide; load it once and share.
  static Future<ui.FragmentProgram>? _programFuture;

  ui.FragmentShader? _shader;
  bool _failed = false;

  /// The bar's top-left in the backdrop's coordinate space. `ImageFilter.shader`
  /// runs over the whole backdrop, so the shapes must be shifted to where the
  /// bar actually sits on screen; this is read from the render object after
  /// layout and fed to [LiquidGlassUniforms.pack].
  Offset _origin = Offset.zero;
  bool _syncScheduled = false;
  bool _originSyncedOnce = false;
  Animation<double>? _routeAnimation;
  GlassField? _lastPackedField;
  LiquidGlassSettings? _lastPackedSettings;
  Offset? _lastPackedOrigin;
  Size? _lastPackedScreen;

  @override
  void initState() {
    super.initState();
    _load();
    _scheduleSyncOrigin();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextAnim = ModalRoute.of(context)?.animation;
    if (nextAnim != _routeAnimation) {
      _routeAnimation?.removeStatusListener(_onRouteStatus);
      _routeAnimation = nextAnim;
      _routeAnimation?.addStatusListener(_onRouteStatus);
    }
    _scheduleSyncOrigin();
  }

  void _onRouteStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _scheduleSyncOrigin();
    }
  }

  @override
  void didUpdateWidget(covariant ShaderGlassLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.field != widget.field ||
        oldWidget.borderRadius != widget.borderRadius) {
      _scheduleSyncOrigin();
    }
  }

  void _scheduleSyncOrigin() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      _syncOrigin();
    });
  }

  // Keep [_origin] in sync with the bar's painted position. Runs after layout
  // (the offset is unknown during build) and only rebuilds when it moves, so it
  // settles after the first frame instead of looping.
  void _syncOrigin() {
    if (!mounted) return;
    final status = _routeAnimation?.status;
    final transitioning = status == AnimationStatus.forward ||
        status == AnimationStatus.reverse;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final origin = box.localToGlobal(Offset.zero);
    if (!transitioning) {
      _originSyncedOnce = true;
    }
    if (origin != _origin) setState(() => _origin = origin);
  }

  Future<void> _load() async {
    try {
      _programFuture ??= ui.FragmentProgram.fromAsset(
        ShaderGlassLayer.shaderAsset,
      );
      final program = await _programFuture!;
      if (!mounted) return;
      setState(() => _shader = program.fragmentShader());
    } catch (error, stack) {
      // Surface *why* the shader path was abandoned rather than silently
      // dropping to the frosted fallback — otherwise "the glass isn't
      // refracting" is undebuggable. The fallback still renders; in release
      // builds this report is stripped and the drop stays silent.
      assert(() {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'liquid_glass_bottom_navbar_plus',
            context: ErrorDescription(
              'loading the Liquid Glass fragment program '
              '("${ShaderGlassLayer.shaderAsset}") — falling back to '
              'frosted glass',
            ),
          ),
        );
        return true;
      }());
      if (!mounted) return;
      setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    _routeAnimation = null;
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_originSyncedOnce) {
      _scheduleSyncOrigin();
    }

    final shader = _shader;
    if (shader == null || _failed) {
      return FallbackGlassLayer(
        borderRadius: widget.borderRadius,
        settings: widget.settings,
        a11y: widget.a11y,
        child: widget.child,
      );
    }

    final screen = MediaQuery.sizeOf(context);
    final needsPack = _lastPackedField != widget.field ||
        _lastPackedSettings != widget.settings ||
        _lastPackedOrigin != _origin ||
        _lastPackedScreen != screen;
    if (needsPack) {
      LiquidGlassUniforms.pack(
        shader,
        widget.field,
        widget.settings,
        _origin,
        screen,
      );
      _lastPackedField = widget.field;
      _lastPackedSettings = widget.settings;
      _lastPackedOrigin = _origin;
      _lastPackedScreen = screen;
    }

    // The frosted blur is done *inside* the shader (it samples the full,
    // un-clipped backdrop), so we don't compose an ImageFilter.blur here:
    // composing a blur with a BackdropFilter inside a ClipRRect produced
    // clip/bounds artifacts (a ghost reflection below the bar, edge falloff and
    // a horizontal seam). A bare shader filter has none of those.
    return ClipRRect(
      borderRadius: widget.borderRadius,
      child: BackdropFilter(
        filter: ui.ImageFilter.shader(shader),
        child: widget.child,
      ),
    );
  }
}
