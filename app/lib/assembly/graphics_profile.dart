import '../data/retail_graphics.dart';
import '../models/build_plan.dart';
import 'part_design.dart';

class GraphicsProfile {
  const GraphicsProfile._(
    this.length,
    this.height,
    this.thickness,
    this.fans,
    this.supply,
    this.outputs,
    this.caption,
    this.watts,
  );

  final double length;
  final double height;
  final double thickness;
  final int fans;
  final String supply;
  // D 和 H 分别表示 DisplayPort 和 HDMI，排列顺序仅用于示意
  final String outputs;
  final String caption;
  final double? watts;

  int get ports => int.tryParse(supply.split('×').last.trim()) ?? 1;
  GpuDesign get design => switch (fans) {
    1 => GpuDesign.mini,
    2 => GpuDesign.dual,
    _ => thickness >= 60 ? GpuDesign.halo : GpuDesign.triple,
  };
  String get sizeLabel {
    String mm(double v) => v.toString().replaceFirst(RegExp(r'\.0$'), '');
    return '长 ${mm(length)}，高 ${mm(height)}，厚 ${mm(thickness)} mm';
  }

  // 同一芯片的不同零售版本不可共用外廓
  static GraphicsProfile? of(PlanComponent? item) {
    final spec = retailCard(item?.model);
    if (spec == null ||
        item == null ||
        (item.brand.isNotEmpty && item.brand != spec.brand)) {
      return null;
    }
    final values = {for (final field in spec.specs) field.label: field.value};
    double? number(String key) => double.tryParse(
      RegExp(r'\d+(?:\.\d+)?').firstMatch(values[key] ?? '')?[0] ?? '',
    );
    final length = number('显卡长度'),
        height = number('显卡高度'),
        thickness = number('显卡厚度');
    final fans = int.tryParse(values['风扇数量'] ?? '');
    if (length == null || height == null || thickness == null || fans == null) {
      return null;
    }
    final brand =
        const {
          '微星': 'MSI',
          '华硕': 'ASUS',
          '技嘉': 'GIGABYTE',
          '索泰': 'ZOTAC',
          '蓝宝石': 'SAPPHIRE',
        }[spec.brand] ??
        spec.brand;
    final series = RegExp(
      r'VENTUS|GAMING X SLIM|SOLO|LOW PROFILE|SHADOW|PRIME|GAMING TRIO|SUPRIM|PULSE|PURE|NITRO\+',
      caseSensitive: false,
    ).firstMatch(spec.model)?[0]?.toUpperCase();
    final video = RegExp(r'^DP × ([1-4])，HDMI × ([1-4])$')
        .firstMatch(values['视频输出'] ?? '');
    return GraphicsProfile._(
      length,
      height,
      thickness,
      fans,
      values['供电接口'] ?? '',
      video == null
          ? ''
          : 'D' * int.parse(video[1]!) + 'H' * int.parse(video[2]!),
      [brand, ?series].join(' '),
      number('功耗'),
    );
  }
}
