import '../analysis/hardware_matcher.dart';
import '../data/compact_hardware.dart';
import '../data/hardware_catalog.dart';
import '../data/retail_graphics.dart';
import '../models/hardware_spec.dart';

/// 试装专用目录，保留本地库已有的用户规格，避免改变方案分析和硬件库
List<HardwareSpec> assemblyLibrary(List<HardwareSpec> library) {
  final records = <(String, String), HardwareSpec>{};
  for (final spec in library) {
    records[(spec.category, spec.model)] = spec;
  }
  for (final spec in [...compactHardware, ...retailGraphics]) {
    records.putIfAbsent((spec.category, spec.model), () => spec);
  }
  final specs = List<HardwareSpec>.unmodifiable(records.values);
  registerImmutableMatchIndex(specs);
  return specs;
}

final List<HardwareSpec> assemblyCatalog = assemblyLibrary(kHardwareCatalog);
