import 'package:diy_helper/analysis/value_index.dart';
import 'package:diy_helper/assembly/assembly_catalog.dart'
    show assemblyCatalog, assemblyLibrary;
import 'package:diy_helper/data/compact_hardware.dart';
import 'package:diy_helper/data/hardware_catalog.dart'
    show HardwareSearchIndex, kHardwareCatalog;
import 'package:diy_helper/data/retail_graphics.dart';
import 'package:diy_helper/models/build_plan.dart';
import 'package:diy_helper/models/hardware_spec.dart';
import 'package:flutter_test/flutter_test.dart';

String? _field(HardwareSpec card, String label) =>
    card.specs.where((e) => e.label == label).singleOrNull?.value;

void main() {
  final existing = assemblyCatalog
      .where((s) => s.category == '显卡' && !s.id.startsWith('gpu_retail_'))
      .toList();
  final combined = [...existing, ...retailGraphics];

  test('原方案库不引入试装条目，试装合并保留同型号的本地资料', () {
    final extra = [...compactHardware, ...retailGraphics];
    final ids = extra.map((item) => item.id).toSet();
    expect(kHardwareCatalog.where((item) => ids.contains(item.id)), isEmpty);
    expect(
      assemblyCatalog.take(kHardwareCatalog.length),
      orderedEquals(kHardwareCatalog),
    );
    expect(
      assemblyCatalog.where((item) => ids.contains(item.id)),
      unorderedEquals(extra),
    );
    final sample = retailGraphics.first;
    final local = HardwareSpec(
      id: 'local_card_1',
      category: sample.category,
      brand: sample.brand,
      model: sample.model,
      specs: const [SpecEntry('备注', '本地收藏')],
      benchmarks: const [],
    );
    final library = [...kHardwareCatalog, local];
    final original = library.toList();
    final merged = assemblyLibrary(library);
    expect(library, orderedEquals(original));
    expect(merged.take(original.length), orderedEquals(original));
    expect(merged.where((s) => s.model == sample.model).single, same(local));
    expect(assemblyLibrary(merged), orderedEquals(merged));
    expect(retailCard(sample.model), same(sample));
  });

  test('零售型号和硬件编号唯一，只有完整的型号才可取到实物尺寸', () {
    expect(retailGraphics, hasLength(16));
    expect(combined.map((s) => s.id).toSet(), hasLength(combined.length));
    expect(combined.map((s) => s.model).toSet(), hasLength(combined.length));
    for (final card in retailGraphics) {
      expect(card.category, '显卡');
      expect(card.brand, isNotEmpty);
      expect(card.benchmarks, isEmpty);
      expect(
        card.specs.map((e) => e.label).toSet(),
        hasLength(card.specs.length),
      );
      expect(retailCard(card.model), same(card));
      expect(retailCard('${card.model} V2'), isNull);
      expect(retailCard(' ${card.model}'), isNull);
      expect(retailCard(card.model.toLowerCase()), isNull);
      expect(retailCard(_field(card, '板卡型号')), isNull);
      expect(_field(card, '显存'), matches(RegExp(r'^\d+GB GDDR[67]X?$')));
    }
    for (final query in [
      null,
      '',
      'RTX 4070 SUPER',
      'GeForce RTX 5070 Ti',
      'GeForce RTX 5070 Ti 16G GAMING TRIO OC',
      'PULSE AMD Radeon RX 9060 XT OC 8GB',
      'NITRO+ AMD Radeon RX 9070 XT OC 16GB PhantomLink',
    ]) {
      expect(retailCard(query), isNull, reason: query);
    }
    for (final item in existing) {
      expect(retailCard(item.model), isNull, reason: item.model);
    }
  });

  test('尺寸、扇数和板卡功耗保持原厂口径，解析时保留小数毫米', () {
    // 独立列出已核对的外形尺寸，避免型号串行和高度、厚度颠倒
    const verified = <String, (num, num, num, int, int?)>{
      'gb_4060_lp': (182, 69, 40, 3, null),
      'msi_4060ti_ventus': (199, 120, 42, 2, 160),
      'msi_4070s_ventus': (242, 125, 43, 2, 220),
      'msi_4070s_gaming_slim': (307, 125, 46, 3, 245),
      'zotac_5060_solo': (164.5, 111.2, 36.4, 1, 145),
      'gb_5060_lp': (182, 69, 36, 3, null),
      'msi_5060ti_ventus_plus': (227, 126, 41, 2, 180),
      'msi_5070_shadow': (231, 126, 50, 2, 250),
      'asus_5070_prime_oc': (304, 126, 50, 3, null),
      'msi_5070ti_gaming_trio': (338, 140, 50, 3, 300),
      'msi_5080_suprim_soc': (359, 150, 76, 3, 360),
      'sapphire_7600_pulse': (240, 107.1, 44.07, 2, 185),
      'sapphire_7800xt_pulse': (280, 128.75, 52.57, 2, 266),
      'sapphire_9060xt_pulse': (240, 111.25, 46.08, 2, 170),
      'sapphire_9070xt_pure': (320, 120.25, 61.6, 3, 317),
      'sapphire_9070xt_nitro': (330.8, 128.5, 65.68, 3, 330),
    };
    for (final entry in verified.entries) {
      final card = retailGraphics.singleWhere(
        (e) => e.id == 'gpu_retail_${entry.key}',
      );
      final (length, height, thickness, fans, watts) = entry.value;
      expect(_field(card, '显卡长度'), '${length}mm', reason: card.model);
      expect(_field(card, '显卡高度'), '${height}mm', reason: card.model);
      expect(_field(card, '显卡厚度'), '${thickness}mm', reason: card.model);
      expect(_field(card, '风扇数量'), '$fans', reason: card.model);
      expect(
        _field(card, '功耗'),
        watts == null ? null : '${watts}W',
        reason: card.model,
      );
      expect(_field(card, '建议电源'), matches(RegExp(r'^\d+W$')));
      expect(_field(card, '供电接口'), isNotEmpty);
      final part = PlanComponent(
        category: '显卡',
        model: card.model,
        brand: card.brand,
        price: 0,
        platform: '',
      );
      expect(powerOf(part, combined), watts, reason: card.model);
    }
  });

  test('按具体板卡核对后挡板实体输出，区分两张半高卡和三口的 RX 9060 XT', () {
    const outputs = {
      'DP × 2，HDMI × 2': {
        'gb_4060_lp',
        'sapphire_7800xt_pulse',
        'sapphire_9070xt_pure',
        'sapphire_9070xt_nitro',
      },
      'DP × 1，HDMI × 2': {'sapphire_9060xt_pulse'},
      'DP × 3，HDMI × 1': {
        'gb_5060_lp',
        'msi_4060ti_ventus',
        'msi_4070s_ventus',
        'msi_4070s_gaming_slim',
        'zotac_5060_solo',
        'msi_5060ti_ventus_plus',
        'msi_5070_shadow',
        'asus_5070_prime_oc',
        'msi_5070ti_gaming_trio',
        'msi_5080_suprim_soc',
        'sapphire_7600_pulse',
      },
    };
    final expected = {
      for (final group in outputs.entries)
        for (final id in group.value) 'gpu_retail_$id': group.key,
    };
    expect(expected.keys, unorderedEquals(retailGraphics.map((e) => e.id)));
    for (final card in retailGraphics) {
      expect(_field(card, '视频输出'), expected[card.id], reason: card.model);
    }
  });

  test('原有搜索顺序不变，中文风扇形式和原厂编号均可检索', () {
    final previous = HardwareSearchIndex(existing);
    final updated = HardwareSearchIndex(combined);
    for (final text in [
      '4060',
      'RTX 4070 Super',
      'RTX 5070',
      'RX 7800 XT',
      'RX9070XT',
    ]) {
      final first = previous.search(text);
      expect(updated.search(text).take(first.length), orderedEquals(first));
    }
    expect(
      updated.search('半高三扇').where((e) => retailCard(e.model) != null),
      hasLength(2),
    );
    expect(
      updated.search('ZT-B50600G-10L').single.model,
      contains('5060 SOLO'),
    );
    expect(updated.search('11348-02-20G').single.model, startsWith('PURE'));
    expect(updated.search('11348-01-20G').single.model, startsWith('NITRO+'));
    expect(updated.search('PRIME-RTX5070-O12G').single.brand, '华硕');
  });
}
