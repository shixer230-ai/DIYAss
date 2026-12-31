import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../storage/preference_writes.dart';
import 'hardware_options.dart';
import 'part_design.dart';
import 'studio_photos.dart';
export 'hardware_options.dart';
export 'part_design.dart';

enum GlowMode {
  gradient('渐变'),
  solid('常亮'),
  breathe('呼吸'),
  flow('流光'),
  off('关闭');

  const GlowMode(this.label);
  final String label;
}

enum Studio {
  auto('跟随主题'),
  light('明亮展台'),
  night('夜景展台'),
  aurora('极光'),
  sakura('花见'),
  grid('工程蓝图'),
  sunset('日落'),
  workshop('工作室'),
  mist('远山'),
  neon('霓虹'),
  circuit('电路'),
  timber('原木桌面'),
  solid('自选纯色'),
  blend('双色渐变'),
  photo('相册照片');

  const Studio(this.label);
  final String label;
}

const zones = {
  'case': '机箱',
  'fans': '机箱风扇',
  'motherboard': '主板',
  'cpu': 'CPU',
  'cooler': '散热',
  'ram': '内存',
  'gpu': '显卡',
  'storage': '硬盘',
  'psu': '电源',
  'cables': '线材',
};

const lightZones = {'fans': '机箱风扇', 'ram': '内存', 'gpu': '显卡', 'cooler': '散热'};

class FinishPreset {
  const FinishPreset(
    this.name,
    this.frame,
    this.inside,
    this.accent,
    this.cable,
    this.lightA,
    this.lightB,
  );
  final String name;
  final int frame;
  final int inside;
  final int accent;
  final int cable;
  final int lightA;
  final int lightB;

  Map<String, int> get palette => {
    'case': frame,
    'fans': frame,
    'motherboard': inside,
    'cpu': 0xB1BBCB,
    'gpu': accent,
    'cooler': accent,
    'ram': accent,
    'storage': inside,
    'psu': frame,
    'cables': cable,
    'lightA': lightA,
    'lightB': lightB,
  };
}

const finishPresets = [
  FinishPreset(
    '曜石黑',
    0x2D3543,
    0x1D4C50,
    0x343F50,
    0x303B4E,
    0x67F8FF,
    0xAE8AFF,
  ),
  FinishPreset(
    '冰川白',
    0xF6F9FF,
    0xB5CADF,
    0xEDF5FA,
    0xF1F2FF,
    0x77D8FF,
    0xF6FFFF,
  ),
  FinishPreset(
    '白金',
    0xFFF8EA,
    0x979084,
    0xDBAE65,
    0xF0DEC0,
    0xFFB65B,
    0xFFF9C4,
  ),
  FinishPreset(
    '樱花粉',
    0xFFC1D7,
    0x955D79,
    0xFFF2F4,
    0xFA98BB,
    0xFF5A9A,
    0xFFCEEE,
  ),
  FinishPreset(
    '极光紫',
    0x463269,
    0x302851,
    0xAE87FF,
    0x7056B7,
    0x984FFF,
    0x42EDFF,
  ),
  FinishPreset(
    '薄荷绿',
    0x99E5CC,
    0x38615F,
    0xF2F9EF,
    0x6FBAAF,
    0x2DFFD4,
    0xCCFF76,
  ),
  FinishPreset(
    '赛车红',
    0x1E222B,
    0x3E3338,
    0xD02D40,
    0xC62239,
    0xFF111F,
    0xFF6256,
  ),
  FinishPreset(
    '钛橙',
    0x59606B,
    0x292E3B,
    0xF08A28,
    0xED7A21,
    0xFF811A,
    0xFFD24E,
  ),
  FinishPreset(
    '深海蓝',
    0x1F456E,
    0x1C354B,
    0x508ADB,
    0x2378CD,
    0x3281FF,
    0x29FFFF,
  ),
  FinishPreset(
    '森林',
    0x305747,
    0x283730,
    0xCCA568,
    0x525E37,
    0x84FC97,
    0xFFC480,
  ),
  FinishPreset(
    '奶油黄',
    0xFFDC7E,
    0xA48563,
    0xFFF2D4,
    0xF3B859,
    0xFFCB49,
    0xFFEABB,
  ),
  FinishPreset(
    '星云',
    0x1D2233,
    0x363447,
    0x6345B6,
    0xAE69E5,
    0xFF46CD,
    0x49F6E4,
  ),
  FinishPreset(
    '黑金',
    0x171719,
    0x272527,
    0xC8964B,
    0xB98542,
    0xFED174,
    0xFFF4D9,
  ),
  FinishPreset(
    '青瓷',
    0xC1E0DD,
    0x3B6266,
    0xECF6F1,
    0x578C8C,
    0xA6FFF4,
    0xF9FFCE,
  ),
  FinishPreset(
    '珊瑚',
    0xFF867D,
    0x833F52,
    0xFFE9C6,
    0xFFB889,
    0xFF4372,
    0xFFEF7B,
  ),
  FinishPreset(
    '极夜',
    0x171E27,
    0x293140,
    0x273846,
    0x364958,
    0x0959FF,
    0x0EFFAF,
  ),
  FinishPreset(
    '薰衣草',
    0xD1C4F1,
    0x5B567B,
    0xF8F1FF,
    0xA495E2,
    0x998AFF,
    0xFFC2F1,
  ),
  FinishPreset(
    '复古米',
    0xD4CBB6,
    0x5D5349,
    0xF6EDD4,
    0xC85232,
    0xFFA342,
    0xFFDC85,
  ),
  FinishPreset(
    '酸橙',
    0x232931,
    0x283941,
    0xADDE29,
    0x99DF21,
    0xBEFF30,
    0x1AFFB8,
  ),
  FinishPreset(
    '棉花糖',
    0xF9ECE9,
    0xA08AA3,
    0x97DEEE,
    0xF9A4CD,
    0xFF81CE,
    0x53ECFF,
  ),
];

class AssemblyStyle {
  AssemblyStyle({
    required Map<String, int> colors,
    this.mode = GlowMode.gradient,
    this.intensity = 0.9,
    this.speed = 1,
    this.fanCount = 3,
    this.followCaseFans = false,
    this.rotateFans = false,
    this.cables = true,
    this.glass = false,
    this.verticalGpu = false,
    this.nameplate = '',
    this.studio = Studio.auto,
    this.gpuDesign = GpuDesign.auto,
    this.boardDesign = BoardDesign.auto,
    this.rotorDesign = RotorDesign.auto,
    this.coolerDesign = CoolerDesign.auto,
    this.ramDesign = RamDesign.auto,
    this.cableDesign = CableDesign.auto,
    this.backdrop = 0x35445C,
    this.backdropEnd = 0xB099EA,
    this.backdropAngle = 120,
    this.photoId = '',
    this.photoDim = 0.35,
    this.photoScale = 1,
    this.photoX = 0,
    this.photoY = 0,
    this.photoBlur = 0,
    Set<String> unlit = const {},
  }) : colors = Map.unmodifiable(colors),
       unlit = Set.unmodifiable(unlit);

  factory AssemblyStyle.initial() =>
      AssemblyStyle(colors: finishPresets.first.palette);
  factory AssemblyStyle.forCase(int count) => AssemblyStyle(
    colors: finishPresets.first.palette,
    fanCount: count,
    followCaseFans: true,
  );
  final Map<String, int> colors;
  final GlowMode mode;
  final double intensity;
  final double speed;
  final int fanCount;

  /// 旧存档和手动指定的数量不会随机箱改变
  final bool followCaseFans;
  final bool rotateFans;
  final bool cables;
  final bool glass;
  final bool verticalGpu;
  final String nameplate;
  final Studio studio;
  final GpuDesign gpuDesign;
  final BoardDesign boardDesign;
  final RotorDesign rotorDesign;
  final CoolerDesign coolerDesign;
  final RamDesign ramDesign;
  final CableDesign cableDesign;
  final int backdrop;
  final int backdropEnd;
  final int backdropAngle;
  final String photoId;
  final double photoDim;
  final double photoScale;
  final double photoX;
  final double photoY;
  final double photoBlur;
  final Set<String> unlit;

  bool get moving =>
      rotateFans ||
      (intensity > 0 &&
          unlit.length < lightZones.length &&
          (mode == GlowMode.flow || mode == GlowMode.breathe));

  Color color(String key) {
    if (key == 'background') return Color(0xFF000000 | backdrop);
    if (key == 'blendStart') return Color(0xFF000000 | backdrop);
    if (key == 'blendEnd') return Color(0xFF000000 | backdropEnd);
    final base = key.split('/').first;
    return Color(0xFF000000 | (colors[key] ?? colors[base] ?? colors['case']!));
  }

  // 独立灯色没有设置时，每一路都跟随全局色
  static String lightKey(String channel, String? zone) =>
      zone == null ? channel : '$channel/$zone';

  Color lightColor(String channel, String zone) =>
      color(lightKey(channel, zone));

  bool hasLightOverride(String zone) =>
      colors.containsKey(lightKey('lightA', zone)) ||
      colors.containsKey(lightKey('lightB', zone));

  AssemblyStyle syncLights([String? zone]) {
    final next = Map.of(colors);
    for (final key in zone == null ? lightZones.keys : [zone]) {
      next.remove(lightKey('lightA', key));
      next.remove(lightKey('lightB', key));
    }
    return copyWith(colors: next);
  }

  static bool validNameplate(String value) =>
      value.length <= 80 &&
      value.characters.length <= 14 &&
      !RegExp(r'[\x00-\x1F\x7F\u202A-\u202E\u2066-\u2069]').hasMatch(value);

  String? get presetName => finishPresets
      .where((preset) => mapEquals(preset.palette, colors))
      .firstOrNull
      ?.name;

  AssemblyStyle copyWith({
    Map<String, int>? colors,
    GlowMode? mode,
    double? intensity,
    double? speed,
    int? fanCount,
    bool? followCaseFans,
    bool? rotateFans,
    bool? cables,
    bool? glass,
    bool? verticalGpu,
    String? nameplate,
    Studio? studio,
    GpuDesign? gpuDesign,
    BoardDesign? boardDesign,
    RotorDesign? rotorDesign,
    CoolerDesign? coolerDesign,
    RamDesign? ramDesign,
    CableDesign? cableDesign,
    int? backdrop,
    int? backdropEnd,
    int? backdropAngle,
    String? photoId,
    double? photoDim,
    double? photoScale,
    double? photoX,
    double? photoY,
    double? photoBlur,
    Set<String>? unlit,
  }) => AssemblyStyle(
    colors: colors ?? this.colors,
    mode: mode ?? this.mode,
    intensity: intensity ?? this.intensity,
    speed: speed ?? this.speed,
    fanCount: fanCount ?? this.fanCount,
    followCaseFans: followCaseFans ?? (fanCount == null && this.followCaseFans),
    rotateFans: rotateFans ?? this.rotateFans,
    cables: cables ?? this.cables,
    glass: glass ?? this.glass,
    verticalGpu: verticalGpu ?? this.verticalGpu,
    nameplate: nameplate ?? this.nameplate,
    studio: studio ?? this.studio,
    gpuDesign: gpuDesign ?? this.gpuDesign,
    boardDesign: boardDesign ?? this.boardDesign,
    rotorDesign: rotorDesign ?? this.rotorDesign,
    coolerDesign: coolerDesign ?? this.coolerDesign,
    ramDesign: ramDesign ?? this.ramDesign,
    cableDesign: cableDesign ?? this.cableDesign,
    backdrop: backdrop ?? this.backdrop,
    backdropEnd: backdropEnd ?? this.backdropEnd,
    backdropAngle: backdropAngle ?? this.backdropAngle,
    photoId: photoId ?? this.photoId,
    photoDim: photoDim ?? this.photoDim,
    photoScale: photoScale ?? this.photoScale,
    photoX: photoX ?? this.photoX,
    photoY: photoY ?? this.photoY,
    photoBlur: photoBlur ?? this.photoBlur,
    unlit: unlit ?? this.unlit,
  );

  /// 套用公开搭配时保留本机铭牌、照片和取景
  AssemblyStyle applyLook(AssemblyStyle look) => look.copyWith(
    nameplate: nameplate,
    photoId: photoId,
    photoDim: photoDim,
    photoScale: photoScale,
    photoX: photoX,
    photoY: photoY,
    photoBlur: photoBlur,
  );

  AssemblyStyle recolor(String key, Color value) {
    final rgb = value.toARGB32() & 0xFFFFFF;
    if (key == 'background') {
      return copyWith(studio: Studio.solid, backdrop: rgb);
    }
    if (key == 'blendStart') {
      return copyWith(studio: Studio.blend, backdrop: rgb);
    }
    if (key == 'blendEnd') {
      return copyWith(studio: Studio.blend, backdropEnd: rgb);
    }
    return copyWith(colors: {...colors, key: rgb});
  }

  AssemblyStyle randomPalette(math.Random random) {
    final hue = random.nextDouble() * 360;
    final shift = [35, 65, 150, 190, 230][random.nextInt(5)];
    int rgb(double offset, double s, double v) =>
        HSVColor.fromAHSV(1, (hue + offset) % 360, s, v).toColor().toARGB32() &
        0xFFFFFF;
    final bright = random.nextBool();
    return copyWith(
      colors: FinishPreset(
        '',
        rgb(0, bright ? 0.19 : 0.58, bright ? 0.97 : 0.32),
        rgb(9, 0.36, bright ? 0.64 : 0.23),
        rgb(shift * 0.6, 0.55, 0.88),
        rgb(shift.toDouble(), 0.47, 0.73),
        rgb(0, 0.75, 1),
        rgb(shift.toDouble(), 0.76, 1),
      ).palette,
    );
  }

  Map<String, dynamic> toJson() => {
    'colors': colors,
    'mode': mode.name,
    'intensity': intensity,
    'speed': speed,
    'fanCount': fanCount,
    if (followCaseFans) 'followCaseFans': true,
    'rotateFans': rotateFans,
    'cables': cables,
    'glass': glass,
    'verticalGpu': verticalGpu,
    'nameplate': nameplate,
    'studio': studio.name,
    'gpuDesign': gpuDesign.name,
    'boardDesign': boardDesign.name,
    if (rotorDesign != RotorDesign.auto) 'rotorDesign': rotorDesign.name,
    if (coolerDesign != CoolerDesign.auto) 'coolerDesign': coolerDesign.name,
    if (ramDesign != RamDesign.auto) 'ramDesign': ramDesign.name,
    if (cableDesign != CableDesign.auto) 'cableDesign': cableDesign.name,
    'backdrop': backdrop,
    'backdropEnd': backdropEnd,
    'backdropAngle': backdropAngle,
    'photoId': photoId,
    'photoDim': photoDim,
    'photoScale': photoScale,
    'photoX': photoX,
    'photoY': photoY,
    'photoBlur': photoBlur,
    'unlit': unlit.toList()..sort(),
  };

  factory AssemblyStyle.fromJson(Map<String, dynamic> data) {
    final colors = finishPresets.first.palette;
    if (data['colors'] case final Map saved) {
      for (final key in [
        ...colors.keys,
        for (final channel in ['lightA', 'lightB'])
          for (final zone in lightZones.keys) lightKey(channel, zone),
      ]) {
        final value = saved[key];
        if (value is int && value >= 0 && value <= 0xFFFFFF) {
          colors[key] = value;
        }
      }
    }
    double number(String key, double min, double max, double fallback) {
      final value = data[key];
      return value is num && value.isFinite
          ? value.clamp(min, max).toDouble()
          : fallback;
    }

    T design<T extends Enum>(String key, List<T> values) =>
        values.where((e) => e.name == data[key]).firstOrNull ?? values.first;

    final photo = data['photoId'];
    final photoId = photo is String && StudioPhotos.validId(photo) ? photo : '';
    final studio = Studio.values
        .where((v) => v.name == data['studio'])
        .firstOrNull;
    return AssemblyStyle(
      colors: colors,
      mode:
          GlowMode.values.where((v) => v.name == data['mode']).firstOrNull ??
          GlowMode.gradient,
      intensity: number('intensity', 0, 1, 0.9),
      speed: number('speed', 0.25, 3, 1),
      fanCount: number('fanCount', 0, 3, 3).round(),
      followCaseFans: data['followCaseFans'] == true,
      rotateFans: data['rotateFans'] == true,
      cables: data['cables'] != false,
      glass: data['glass'] == true,
      verticalGpu: data['verticalGpu'] == true,
      nameplate:
          data['nameplate'] is String &&
              validNameplate(data['nameplate'] as String)
          ? (data['nameplate'] as String).trim()
          : '',
      studio: studio == Studio.photo && photoId.isEmpty
          ? Studio.auto
          : studio ?? Studio.auto,
      gpuDesign: design('gpuDesign', GpuDesign.values),
      boardDesign: design('boardDesign', BoardDesign.values),
      rotorDesign: design('rotorDesign', RotorDesign.values),
      coolerDesign: design('coolerDesign', CoolerDesign.values),
      ramDesign: design('ramDesign', RamDesign.values),
      cableDesign: design('cableDesign', CableDesign.values),
      backdrop: number('backdrop', 0, 0xFFFFFF, 0x35445C).round(),
      backdropEnd: number('backdropEnd', 0, 0xFFFFFF, 0xB099EA).round(),
      backdropAngle: number('backdropAngle', 0, 360, 120).round(),
      photoId: photoId,
      photoDim: number('photoDim', 0, 0.85, 0.35),
      photoScale: number('photoScale', 1, 3, 1),
      photoX: number('photoX', -1, 1, 0),
      photoY: number('photoY', -1, 1, 0),
      photoBlur: number('photoBlur', 0, 14, 0),
      unlit: data['unlit'] is List
          ? (data['unlit'] as List)
                .whereType<String>()
                .where(lightZones.containsKey)
                .toSet()
          : const {},
    );
  }
}

class AssemblyStyleStore {
  AssemblyStyleStore({String scope = 'guest', StudioPhotos? photos})
    : _namespace = '$_root${_token(scope)}.',
      _photos = photos ?? StudioPhotos();

  // 退出页面后的异步保存仍归原账号，名字中的标点不能影响键的边界
  static const _root = 'assembly_style_v2.';
  static String _token(String scope) {
    if (scope.trim().isEmpty || scope == 'guest') return 'guest';
    return 'u_${base64Url.encode(utf8.encode(scope))}';
  }

  final String _namespace;
  final StudioPhotos _photos;
  String _key(String id) => '${_namespace}look.$id';
  String get _swatches => '${_namespace}favorites';
  static final _queue = PreferenceQueue();

  Future<AssemblyStyle> load(String id, {AssemblyStyle? initial}) => _queue.run(
    (prefs) => initial != null && !prefs.containsKey(_key(id))
        ? initial
        : _read(prefs, id),
  );

  AssemblyStyle _read(SharedPreferences prefs, String id) {
    final value = prefs.get(_key(id));
    if (value is! String) return AssemblyStyle.initial();
    try {
      return AssemblyStyle.fromJson(jsonDecode(value) as Map<String, dynamic>);
    } catch (_) {
      return AssemblyStyle.initial();
    }
  }

  Future<void> save(String id, AssemblyStyle style) =>
      _queue.run((prefs) => _write(prefs, id, style));

  Future<void> _write(
    SharedPreferences prefs,
    String id,
    AssemblyStyle style,
  ) => writeStringChecked(
    prefs,
    _key(id),
    jsonEncode(style.toJson()),
    const LocalWriteException('外观未保存'),
  );

  Future<void> duplicate(String sourceId, String targetId) =>
      _queue.run((prefs) async {
        if (!prefs.containsKey(_key(sourceId))) return;
        await _write(prefs, targetId, _read(prefs, sourceId));
      });

  /// 清理已退出的预览，保留方案与收藏引用的照片
  Future<void> prunePreviews(String scope, Set<String> retainedPlanIds) =>
      _queue.run((prefs) async {
        if (scope.trim().isEmpty) return;
        final prefix = _key(scope);
        for (final key in prefs.getKeys().where((k) => k.startsWith(prefix))) {
          final id = key.substring(prefix.length);
          if (!retainedPlanIds.contains(id)) await _remove(prefs, '$scope$id');
        }
      });

  Future<void> remove(String id) => _queue.run((prefs) => _remove(prefs, id));

  Future<void> _remove(SharedPreferences prefs, String id) async {
    final look = _read(prefs, id);
    await writeStringChecked(
      prefs,
      _key(id),
      null,
      const LocalWriteException('外观未移除'),
    );
    if (look.photoId.isNotEmpty) await _releasePhotos(prefs, {look.photoId});
  }

  // 副本、原方案和本机收藏可引用同一张图片，仅在退出编辑后回收无引用的私有副本
  Future<void> releasePhotos(Set<String> candidates) =>
      _queue.run((prefs) => _releasePhotos(prefs, candidates));

  Future<void> _releasePhotos(
    SharedPreferences prefs,
    Set<String> candidates,
  ) async {
    // 图片目录由所有账号共用，旧存档的引用也须保留
    final keys = prefs.getKeys().where(
      (k) =>
          k.startsWith(_root) ||
          k.startsWith('assembly_look_v1_') ||
          k == 'assembly_favorites_v1',
    );
    for (final id in candidates.where(StudioPhotos.validId)) {
      if (keys.any((key) {
        final value = prefs.get(key);
        return value is String && value.contains('"$id"');
      })) {
        continue;
      }
      await _photos.remove(id);
    }
  }

  Future<Map<String, AssemblyStyle>> favorites() => _queue.run(_favorites);

  Map<String, AssemblyStyle> _favorites(SharedPreferences prefs) {
    final value = prefs.get(_swatches);
    if (value is! String) return {};
    try {
      final entries = jsonDecode(value) as Map<String, dynamic>;
      return {
        for (final item in entries.entries)
          if (item.value is Map<String, dynamic>)
            item.key: AssemblyStyle.fromJson(
              item.value as Map<String, dynamic>,
            ),
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> saveFavorites(Map<String, AssemblyStyle> styles) =>
      _queue.run((prefs) => _writeFavorites(prefs, styles));

  Future<void> _writeFavorites(
    SharedPreferences prefs,
    Map<String, AssemblyStyle> styles,
  ) => writeStringChecked(
    prefs,
    _swatches,
    jsonEncode(styles),
    const LocalWriteException('配色未收藏'),
  );

  /// 多个编辑页共享收藏，只写本次改动的名字
  Future<Map<String, AssemblyStyle>> updateFavorite(
    String name,
    AssemblyStyle? style,
  ) => _queue.run((prefs) async {
    final styles = _favorites(prefs);
    if (style == null) {
      styles.remove(name);
    } else {
      styles[name] = style;
    }
    await _writeFavorites(prefs, styles);
    return styles;
  });
}
