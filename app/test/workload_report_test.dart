import 'dart:convert';

import 'package:diy_helper/analysis/radar_axis.dart';
import 'package:diy_helper/analysis/workload_evidence.dart';
import 'package:diy_helper/analysis/workload_hardware.dart';
import 'package:diy_helper/analysis/workload_references.dart';
import 'package:diy_helper/analysis/workload_report.dart';
import 'package:diy_helper/data/default_plans.dart';
import 'package:diy_helper/data/hardware_catalog.dart';
import 'package:diy_helper/models/build_plan.dart';
import 'package:flutter_test/flutter_test.dart';

BuildPlan sample([int n = 0]) => BuildPlan.fromJson(kDefaultPlans[n].toJson());

BuildPlan card(String model, [int n = 0]) {
  final p = sample(n);
  p.set(
    'gpu',
    p['gpu']!.copyWith(
      model: model,
      brand: model.contains('RX')
          ? 'AMD'
          : (model.contains('Arc') ? 'Intel' : 'NVIDIA'),
    ),
  );
  return p;
}

WorkloadReport report(BuildPlan p) => describeWorkloads(p, kHardwareCatalog);
WorkloadHardware read(BuildPlan p) =>
    WorkloadHardware.read(p, kHardwareCatalog);

void main() {
  test('五个内置方案都有同款数据和独立的应用建议，读取不改变任何方案和原评分', () {
    for (final (index, plan) in kDefaultPlans.indexed) {
      final before = jsonEncode(plan.toJson());
      final radar = computeRadarSummary(plan, kHardwareCatalog);
      final axes = [
        ...radar.perfAxes,
        ...radar.capAxes,
      ].map((e) => (e.score, e.rawText)).toList();
      final r = describeWorkloads(plan, kHardwareCatalog, summary: radar);
      expect(r.measurements, isNotEmpty, reason: '$index ${r.hint}');
      expect(r.games.length, 3);
      expect(r.creative.map((e) => e.title), [
        'Premiere',
        'Blender',
        'Lightroom AI 降噪',
      ]);
      expect(r.hint, contains('同卡实测'));
      expect(
        [...radar.perfAxes, ...radar.capAxes].map((e) => (e.score, e.rawText)),
        axes,
      );
      expect(jsonEncode(plan.toJson()), before);
    }
  });
  test('公开实测带测试条件、独立低帧和可追溯的静态来源', () {
    var count = 0;
    final keys = <String>{};
    for (final test in labTests) {
      expect(test.platform, contains('X3D'));
      for (final (setting, values) in test.modes) {
        expect(setting, isNotEmpty);
        for (final entry in values.entries) {
          final (average, p1) = entry.value;
          expect(p1, greaterThan(0));
          expect(p1, lessThanOrEqualTo(average));
          expect(entry.key, matches(r'^[a-z0-9]+/\d+$'));
          keys.add(entry.key);
          count++;
        }
      }
    }
    expect(count, 104);
    expect(keys.length, greaterThanOrEqualTo(25));
    for (final ref in TestSource.values) {
      final url = Uri.parse(ref.url);
      expect(url.scheme, 'https');
      expect(
        url.host,
        isIn([
          'gamersnexus.net',
          'www.techspot.com',
          'www.computerbase.de',
          'www.playstation.com',
          'playvalorant.com',
          'helpx.adobe.com',
          'www.blender.org',
        ]),
      );
      expect(url.hasQuery, isFalse);
    }
  });
  test('均帧过 144 的 CS2 不冒充稳 144，2K 和 1080p 的低帧与实测一致', () {
    final r = report(sample());
    final cs = r.measurements.singleWhere((e) => e.title == 'CS2');
    expect(cs.details, contains('187.1'));
    expect(cs.details, contains('130.9'));
    expect(cs.details, contains('198.2'));
    expect(cs.advice, contains('1080p'));
    expect(cs.links, [TestSource.cs2]);
    expect(r.games[1].advice, contains('1440p'));
    expect(r.games[1].details, contains('75 GB'));
    expect(r.games[2].details, contains('150 GB'));
  });
  test('2077 同一显卡分别比较光追和非光追，标明软件辅助条件', () {
    final cyber = report(sample(1)).measurements
        .firstWhere((e) => e.title.contains('2077'));
    expect(cyber.details, contains('94.9'));
    expect(cyber.details, contains('41.3'));
    expect(cyber.details, contains('35.2'));
    expect(cyber.details, contains('FSR'));
    expect(cyber.details, contains('关闭帧生成'));
    expect(cyber.links, [TestSource.cyberpunk2026, TestSource.bench2026]);
    final arc = evidenceFor('arcb580/12')
        .firstWhere((e) => e.title.contains('2077'));
    expect(arc.details, contains('XeSS'));
  });
  test('不同评测者在悟空测的原生和超分两种环境单独标注', () {
    final r = report(sample(2));
    final wk = r.measurements.singleWhere((e) => e.title.contains('悟空'));
    expect(wk.details, contains('35.7'));
    expect(wk.details, contains('平均 68 帧'));
    expect(wk.details, contains('7950X3D'));
    expect(wk.details, contains('7800X3D'));
    expect(wk.links, [TestSource.wukong2024, TestSource.wukongNative]);
    expect(r.creative.first.details, contains('F 系列'));
    expect(r.creative.first.advice, contains('代理'));
  });
  test('不把 8 GB 版的 5060 Ti 当作 16 GB，未注明版本不承诺帧率', () {
    final a = report(card('RTX 5060 Ti 8G'));
    final b = report(card('RTX 5060 Ti 16G'));
    expect(
      a.measurements.firstWhere((e) => e.title.contains('悟空')).details,
      contains('37.2'),
    );
    expect(
      b.measurements.firstWhere((e) => e.title.contains('悟空')).details,
      contains('38.7'),
    );
    expect(a.measurements.any((e) => e.title.contains('2077')), isFalse);
    expect(b.measurements.any((e) => e.title.contains('2077')), isTrue);
    for (final name in [
      'RTX 5060 Ti',
      'GeForce RTX 5060 Ti',
      'RTX 3060',
      'RTX 5060 Ti 8G 16G',
    ]) {
      final r = report(card(name));
      expect(r.hint, contains('显存'), reason: name);
      expect(r.measurements, isEmpty);
      expect(r.games, isEmpty);
    }
  });
  test('不拿相近型号、混合标题、魔改和笔记本显卡套桌面实测', () {
    for (final model in [
      'RTX 4070 Ti',
      'RTX 4070m',
      'RTX 4070 Super 16G',
      'RTX 4070 / RTX 4080',
      'RTX 4070/4080',
      'RTX 4090 Laptop',
      '移动版 4060',
      '魔改 RTX4090',
      '影驰 RTX4070S 12G',
      'RTX 4060 Ti 16G',
      '临时显卡',
    ]) {
      final r = report(card(model));
      expect(r.measurements, isEmpty, reason: model);
      expect(r.games, isEmpty, reason: model);
    }
    expect(read(card('RTX 4070 Ti Super')).card, 'rtx4070tisuper/16');
    expect(read(card('RTX 4090 D')).card, 'rtx4090d/24');
    expect(report(card('RTX 4090 D')).measurements, isEmpty);
    expect(read(card('RTX 4070')).card, 'rtx4070/12');
  });
  test('弱显卡不借高端处理器达标，旗舰可给 4K 档', () {
    final low = report(card('GeForce GTX 1050 Ti'));
    expect(low.games[1].meetsTarget, isFalse);
    expect(low.games[1].advice, contains('显卡'));
    expect(low.creative.last.advice, contains('单张'));
    final top = report(card('RTX 4080'));
    expect(top.games[1].advice, contains('4K'));
    expect(top.games[2].advice, contains('4K'));
    expect(top.measurements, isEmpty);
  });
  test('同一显卡换旧处理器会改变建议，缺 CPU、RAM 和独显不取雷达的默认值', () {
    final p = sample();
    p.set('cpu', p['cpu']!.copyWith(model: '酷睿 i3-12100F'));
    expect(report(p).games[1].meetsTarget, isFalse);
    p.set('ram', null);
    expect(report(p).games, isEmpty);
    expect(report(p).hint, contains('内存'));
    expect(read(p).verifiedCpu, isTrue);
    p.set('gpu', null);
    expect(report(p).hint, contains('独显'));
    p.set('cpu', null);
    expect(report(p).hint, contains('处理器'));
    expect(report(BuildPlan()).measurements, isEmpty);
  });
  test('CPU 和主板不兼容、功耗明显超额时，优先处理风险', () {
    final p = sample();
    p.set('motherboard', sample(1)['motherboard']);
    expect(report(p).headline, contains('兼容'));
    expect(report(p).measurements, isEmpty);
    final scarce = sample();
    scarce.set('psu', scarce['psu']!.copyWith(model: '电源 额定 200W'));
    expect(report(scarce).headline, contains('兼容'));
    expect(report(scarce).games, isEmpty);
  });
  test('硬盘只比较单个 SSD，不把机械盘或多块小盘相加', () {
    final p = sample();
    final ssd = p.storages.single.copyWith(model: 'SSD 128GB');
    p.storages
      ..clear()
      ..addAll([ssd, ssd, ssd.copyWith(model: '机械 HDD 4TB')]);
    expect(read(p).drive.capacity, 128);
    expect(report(p).games[1].meetsTarget, isTrue);
    expect(report(p).games[2].meetsTarget, isFalse);
    p.storages.clear();
    expect(report(p).games[1].meetsTarget, isFalse);
    expect(report(p).hint, contains('硬盘'));
  });
  test('核显按处理器取独立参考，选上独显后不显示核显成绩', () {
    for (final (model, result) in [
      ('锐龙 7 8700G', '119 帧'),
      ('锐龙 7 5700G', '61 帧'),
      ('锐龙 5 5600G', '46 帧'),
    ]) {
      final p = sample(1);
      p.set('cpu', p['cpu']!.copyWith(model: model));
      p.set('gpu', null);
      p.set('motherboard', null);
      final r = report(p);
      expect(r.games, isEmpty);
      expect(r.measurements.single.details, contains(result));
      p.set('gpu', sample(1)['gpu']);
      expect(report(p).measurements.first.details, isNot(contains(result)));
    }
  });
}
