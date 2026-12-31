import '../analysis/compat_check.dart' show CompatIssue;
import '../analysis/hardware_resolver.dart';
import '../analysis/value_index.dart';
import '../models/build_plan.dart';
import '../models/hardware_spec.dart';

const kStockCoolerModel = '原装散热';

// 预览按精确规格检查装配关系，警告只在 3D 页使用，不参与原版雷达评分
final _socketSpacing = RegExp(r'\s+');
String? normalizeSocket(String? raw) {
  final value = raw?.toUpperCase().replaceAll(_socketSpacing, '');
  return value == null || value.isEmpty ? null : value;
}

final _formToken = RegExp(
  r'(?<![A-Z0-9-])(?:(?:(?:E|M|MICRO)[-\s]*)?ATX|(?:MINI[-\s]*)?ITX)(?![A-Z0-9])',
);
final _formSeparator = RegExp(r'[-\s]+');

Set<String> parseCaseForms(String? raw) {
  if (raw == null || raw.isEmpty) return const {};
  final forms = <String>{};
  for (final token in _formToken.allMatches(raw.toUpperCase())) {
    final form = token.group(0)!.replaceAll(_formSeparator, '');
    forms.add(switch (form) {
      'MICROATX' => 'MATX',
      'MINIITX' => 'ITX',
      _ => form,
    });
  }
  return forms;
}

String? normalizeBoardForm(String? raw) {
  final forms = parseCaseForms(raw);
  return forms.length == 1 ? forms.single : null;
}

Set<String>? _boardForms(ResolvedHardware? part) {
  if (part == null) return null;

  final spec = part.catalogSpec;
  if (!part.isCatalogExact || spec == null) return const {};
  final board = part.category == '主板';
  for (final entry in spec.specs) {
    if (entry.label != (board ? '板型' : '兼容主板')) continue;
    if (!board) return parseCaseForms(entry.value);
    final form = normalizeBoardForm(entry.value);
    return form == null ? const {} : {form};
  }
  return const {};
}

double? _ratedWatts(ResolvedHardware? psu) =>
    psu != null &&
        !psu.psuPeakOnly &&
        (psu.isCatalogExact || psu.psuWattsExplicit)
    ? psu.psuRatedWatts
    : null;

List<CompatIssue> assemblyCompatibility(
  BuildPlan plan,
  List<HardwareSpec> lib,
) {
  final issues = <CompatIssue>[];

  final cpuRes = _resolve(plan['cpu'], 'CPU', lib);
  final mbRes = _resolve(plan['motherboard'], '主板', lib);
  final ramRes = _resolve(plan['ram'], '内存', lib);
  final gpuRes = _resolve(plan['gpu'], '显卡', lib);

  if ((plan['cpu']?.model.contains('散片') ?? false) &&
      plan['cooler']?.model == kStockCoolerModel) {
    issues.add(const CompatIssue('已选散片，需确认是否另备散热器'));
  }

  final cpuSocket = normalizeSocket(cpuRes?.socket);
  final mbSocket = normalizeSocket(mbRes?.socket);
  if (cpuSocket != null && mbSocket != null && cpuSocket != mbSocket) {
    issues.add(CompatIssue('CPU 是 $cpuSocket，主板是 $mbSocket，插槽不兼容'));
  }

  final ramType = ramRes?.ddrGen;
  final mbMem = mbRes?.ddrGen;
  if (mbRes != null && mbRes.isDualComboBoard) {
    issues.add(const CompatIssue('主板含双代内存插槽，DDR4 与 DDR5 不可混插'));
  } else if (ramType != null && mbMem != null && ramType != mbMem) {
    issues.add(CompatIssue('内存是 $ramType，但主板支持 $mbMem，不兼容'));
  }

  if (mbRes != null && plan['case'] != null) {
    final boardForm = _boardForms(mbRes)?.firstOrNull;
    final caseForms = _boardForms(_resolve(plan['case'], '机箱', lib));
    if (boardForm != null &&
        caseForms != null &&
        caseForms.isNotEmpty &&
        !caseForms.contains(boardForm)) {
      issues.add(
        CompatIssue('主板为 $boardForm，机箱支持 ${caseForms.join('/')}，板型不兼容'),
      );
    }
  }

  final psuRes = _resolve(plan['psu'], '电源', lib);
  final psuPower = _ratedWatts(psuRes);
  final custom = plan.customPower;
  final auto = totalPower(plan, lib);
  final sysPower =
      custom != null &&
          custom.isFinite &&
          custom > 0 &&
          (auto == null || custom > auto)
      ? custom
      : auto;
  if (psuPower != null && sysPower != null && psuPower < sysPower) {
    issues.add(
      CompatIssue(
        '整机功耗约 ${sysPower.toStringAsFixed(0)}W，但电源额定功率仅 ${psuPower.toStringAsFixed(0)}W，可能不够',
      ),
    );
  }

  if (cpuRes != null && !cpuRes.isReview && mbRes != null && gpuRes == null) {
    final model = cpuRes.catalogSpec?.model ?? cpuRes.rawModel;
    final cpu = parseCpuPlatformAttributes(model);
    if (cpu.hasIgpu == false &&
        (cpu.socket == 'AM4' ||
            RegExp(
              r'\d{3,5}K?F(?:\b|PLUS)',
              caseSensitive: false,
            ).hasMatch(model))) {
      issues.add(const CompatIssue('当前 CPU 没有核显，连接显示器还需要独立显卡'));
    }
  }

  final cpuYear = cpuRes?.releaseYear;
  final gpuYear = gpuRes?.releaseYear;
  if (cpuYear != null && gpuYear != null) {
    final gap = (cpuYear - gpuYear).abs();
    if (gap > 10) {
      issues.add(
        CompatIssue('CPU（$cpuYear 年）与显卡（$gpuYear 年）发行相差 $gap 年，代差过大，兼容性下降'),
      );
    }
  }

  return issues;
}

ResolvedHardware? _resolve(
  PlanComponent? comp,
  String category,
  List<HardwareSpec> lib,
) {
  if (comp == null) return null;
  return resolveHardware(category, comp.model, lib, brand: comp.brand);
}
