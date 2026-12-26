import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:diy_helper/agent/agent_chat_models.dart';
import 'package:diy_helper/agent/agent_controller.dart';
import 'package:diy_helper/agent/agent_models.dart';
import 'package:diy_helper/analysis/compat_check.dart';
import 'package:diy_helper/analysis/hardware_resolver.dart';
import 'package:diy_helper/analysis/radar_axis.dart';
import 'package:diy_helper/analysis/value_index.dart';
import 'package:diy_helper/data/hardware_catalog.dart';
import 'package:diy_helper/models/build_plan.dart';
import 'package:diy_helper/pages/build_agent_page.dart';
import 'package:diy_helper/theme/app_theme.dart';

class _OfflineNoopGateway implements AgentCloudGateway {
  int parseCalls = 0;

  @override
  Future<({String content, TokenUsageRecord usage})> parseIntent({
    required String text,
    required Map<String, dynamic> context,
    required String sessionId,
  }) async {
    parseCalls++;
    return (content: '{}', usage: const TokenUsageRecord());
  }

  @override
  Future<({String content, TokenUsageRecord usage})> explainPlan({
    required Map<String, dynamic> facts,
    required String sessionId,
  }) async =>
      (content: '{}', usage: const TokenUsageRecord());

  @override
  Future<CloudQuotesResult> fetchQuotes({
    required List<Map<String, dynamic>> items,
    bool refresh = true,
    bool includeRamIndex = false,
  }) async =>
      const CloudQuotesResult();
}

PlanComponent _comp(String category, String model, {String brand = '', double price = 1000}) =>
    PlanComponent(
      category: category,
      brand: brand,
      model: model,
      price: price,
      platform: '',
    );

void main() {
  group('L0/L1/L2 HardwareResolver 电商验收与防错配红线', () {
    test('核心验收用例：电商未入库主板/内存/电源 + 缩写 CPU/GPU 全链路识别并拦截 D4/D5 冲突', () {
      final cpu = resolveHardware('CPU', '146kf 散片', kHardwareCatalog);
      final mb = resolveHardware('主板', '铭瑄 B760M 终结者 D4 WiFi', kHardwareCatalog);
      final gpu = resolveHardware('显卡', '七彩虹 RTX 5060Ti 16G 战斧', kHardwareCatalog);
      final ram = resolveHardware('内存', '金百达 银爵 32G(16G×2) DDR5 6000', kHardwareCatalog);
      final psu = resolveHardware('电源', '玄武 550K', kHardwareCatalog);

      expect(cpu.origin, ResolveOrigin.catalog);
      expect(cpu.catalogSpec?.model, '酷睿 i5-14600KF');
      expect(mb.origin, ResolveOrigin.extracted);
      expect(mb.chipset, 'B760');
      expect(mb.socket, 'LGA1700');
      expect(mb.ddrGen, 'DDR4');
      expect(gpu.origin, ResolveOrigin.catalog);
      expect(gpu.catalogSpec?.model, 'GeForce RTX 5060 Ti');
      expect(gpu.needsConfirm, isFalse);
      expect(ram.origin, ResolveOrigin.extracted);
      expect(ram.ddrGen, 'DDR5');
      expect(ram.ramGb, 32);
      expect(psu.psuRatedWatts, 550);
      expect(psu.psuWattsExplicit, isFalse);

      final plan = BuildPlan(
        name: '电商实测单',
        components: {
          'cpu': _comp('CPU', '146kf 散片', price: 1199),
          'motherboard': _comp('主板', '铭瑄 B760M 终结者 D4 WiFi', price: 599),
          'gpu': _comp('显卡', '七彩虹 RTX 5060Ti 16G 战斧', price: 3299),
          'ram': _comp('内存', '金百达 银爵 32G(16G×2) DDR5 6000', price: 699),
          'psu': _comp('电源', '玄武 550K', price: 249),
        },
      );
      final issues = checkCompatibility(plan, kHardwareCatalog);
      expect(issues.any((i) => i.message.contains('DDR5') && i.message.contains('DDR4')), isTrue);

      final summary = computeRadarSummary(plan, kHardwareCatalog);
      expect(summary.perfAxes[0].available, isTrue); // 单核不出待测
      expect(summary.perfAxes[1].available, isTrue); // 多核不出待测
      expect(summary.perfAxes[2].available, isTrue); // 显卡不出待测
      expect(summary.capAxes.firstWhere((a) => a.label == '3A 游戏').available, isTrue);
      expect(summary.capAxes.firstWhere((a) => a.label == '网游').available, isTrue);
    });

    test('红线拦截：严禁把 3050 6G / 6750 GRE 10G / 580 2048SP / 4060 Ti 16G 错配成原版目录卡', () {
      // findSpec 直接查库应拒收显存或核心变体不一致的卡
      expect(findSpec('显卡', '七彩虹 RTX 3050 6G 战斧', kHardwareCatalog), isNull);
      expect(findSpec('显卡', '蓝宝石 RX 6750 GRE 10G 极地版', kHardwareCatalog), isNull);
      expect(findSpec('显卡', '盈通 RX 580 2048SP 8G', kHardwareCatalog), isNull);
      expect(findSpec('显卡', '微星 RTX 4060 Ti 16G 万图师', kHardwareCatalog), isNull);

      // HardwareResolver 走审计过的安全锚点估算，保留真实显存与功耗且标为估
      final r3050 = resolveHardware('显卡', '七彩虹 RTX 3050 6G 战斧', kHardwareCatalog);
      expect(r3050.origin, ResolveOrigin.estimated);
      expect(r3050.isEstimated, isTrue);
      expect(r3050.vramGb, 6);
      expect(r3050.gpuWatts, 70);
      expect(r3050.gpuTimeSpy, isNotNull);

      final r6750 = resolveHardware('显卡', '蓝宝石 RX 6750 GRE 10G 极地版', kHardwareCatalog);
      expect(r6750.origin, ResolveOrigin.estimated);
      expect(r6750.anchorSpec?.id, 'gpu_rx6700');
      expect(r6750.vramGb, 10);
      expect(r6750.gpuTimeSpy, isNotNull);

      final r580 = resolveHardware('显卡', '盈通 RX 580 2048SP 8G', kHardwareCatalog);
      expect(r580.origin, ResolveOrigin.estimated);
      expect(r580.anchorSpec?.id, 'gpu_rx570');

      final r4060ti16 = resolveHardware('显卡', '微星 RTX 4060 Ti 16G 万图师', kHardwareCatalog);
      expect(r4060ti16.origin, ResolveOrigin.estimated);
      expect(r4060ti16.vramGb, 16);
      expect(r4060ti16.gpuWatts, 165);
    });

    test('红线拦截：14790F 按 8P+8E 对齐 13700F、5700 非 X 对齐 5700G 且不继承核显', () {
      final r14790f = resolveHardware('CPU', 'Intel i7-14790F 盒装', kHardwareCatalog);
      expect(r14790f.origin, ResolveOrigin.estimated);
      expect(r14790f.anchorSpec?.id, 'cpu_i7_13700f');
      expect(r14790f.hasIntegratedGpu, isFalse);
      expect(r14790f.socket, 'LGA1700');
      expect(r14790f.canScoreCpu, isTrue);

      final r5700 = resolveHardware('CPU', 'AMD R7 5700 散片', kHardwareCatalog);
      expect(r5700.origin, ResolveOrigin.estimated);
      expect(r5700.anchorSpec?.id, 'cpu_r7_5700g');
      expect(r5700.hasIntegratedGpu, isFalse);

      // 5700 无独显时绝不继承 5700G 的核显跑分
      final noGpuPlan = BuildPlan(
        name: '5700 无独显',
        components: {'cpu': _comp('CPU', 'AMD R7 5700 散片', price: 799)},
      );
      final sum = computeRadarSummary(noGpuPlan, kHardwareCatalog);
      expect(sum.perfAxes[2].available, isFalse);
      expect(sum.notes.any((n) => n.contains('无法亮机')), isTrue);
    });

    test('红线拦截：魔改/移动版硬件严禁套用桌面跑分，峰值电源不冒充额定功率', () {
      expect(findSpec('显卡', 'RTX 3070M 8G', kHardwareCatalog), isNull);
      expect(findSpec('显卡', 'RTX 4060 笔记本魔改版', kHardwareCatalog), isNull);
      expect(findSpec('CPU', 'Intel i9-12900H 魔改板U', kHardwareCatalog), isNull);

      final r3070m = resolveHardware('显卡', 'RTX 3070M 8G', kHardwareCatalog);
      expect(r3070m.origin, ResolveOrigin.review);
      expect(r3070m.gpuTimeSpy, isNull);

      final r12900h = resolveHardware('CPU', 'i9-12900H 魔改', kHardwareCatalog);
      expect(r12900h.origin, ResolveOrigin.review);
      expect(r12900h.canScoreCpu, isFalse);

      final peakPsu = resolveHardware('电源', '杂牌 峰值 800W 电源', kHardwareCatalog);
      expect(peakPsu.psuPeakOnly, isTrue);
      expect(peakPsu.psuRatedWatts, isNull);
      expect(peakPsu.needsConfirm, isTrue);
      expect(parsePsuWattsFromModel('杂牌 峰值 800W 电源'), isNull);
    });

    test('主板防跨代错配与未标 D4/D5 不反推：B760M D4 不误命中 DDR5 目录板，缺 D4/D5 出轻确认', () {
      // 目录里仅有 MAG B760M MORTAR MAX WiFi DDR5，输入 DDR4 版绝不误命中
      expect(findSpec('主板', '微星 MAG B760M MORTAR DDR4', kHardwareCatalog), isNull);
      final mbD4 = resolveHardware('主板', '微星 MAG B760M MORTAR DDR4', kHardwareCatalog);
      expect(mbD4.socket, 'LGA1700');
      expect(mbD4.ddrGen, 'DDR4');

      // 未入库 LGA1700 且未写 D4/D5：推导插槽 LGA1700，但 DDR 代别保持待确认
      final mbAmbiguous = resolveHardware('主板', '铭瑄 MS-终结者 B760M WiFi', kHardwareCatalog);
      expect(mbAmbiguous.socket, 'LGA1700');
      expect(mbAmbiguous.ddrGen, isNull);
      expect(mbAmbiguous.needsConfirm, isTrue);
      expect(mbAmbiguous.options.map((o) => o.label).toList(), ['DDR4 版', 'DDR5 版']);

      // 搭配 AM5 CPU 依然能立即拦下插槽不兼容
      final badSocketPlan = BuildPlan(
        name: '错槽单',
        components: {
          'cpu': _comp('CPU', 'R5 7500F', price: 899),
          'motherboard': _comp('主板', '铭瑄 MS-终结者 B760M WiFi', price: 599),
        },
      );
      expect(
        checkCompatibility(badSocketPlan, kHardwareCatalog)
            .any((i) => i.message.contains('插槽不兼容')),
        isTrue,
      );
    });

    test('板U套装拆分保护 16G+16G 与 80 PLUS，单行电商文本配置 0-Token 生成完整配置单', () async {
      // 套装能正确拆分
      final bundle = splitEcommerceLine('铭瑄 B760M 终结者 D4 WiFi + 14600KF 板U套装 ¥1799', kHardwareCatalog);
      expect(bundle.length, 2);
      expect(bundle.map((e) => e.category).toSet(), {'主板', 'CPU'});

      // 内存 16G+16G 与电源 80 PLUS 不被误拆
      expect(splitEcommerceLine('金百达 16G+16G DDR5 6000 内存', kHardwareCatalog), isEmpty);
      expect(splitEcommerceLine('海韵 650W 80 PLUS 金牌电源', kHardwareCatalog), isEmpty);

      // 粘贴完整电商配置（含未入库主板/内存/电源 + 14490F 估算 CPU + RTX 4070 Ti 估算显卡）
      final gw = _OfflineNoopGateway();
      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: gw,
        persistMarketCache: false,
      );
      const pasted = '''
CPU：i5-14490F 散片 999
主板：铭瑄 B760M 终结者 D4 WiFi 599
显卡：七彩虹 RTX 4070 Ti 战斧 4599
内存：金百达 银爵 32G(16G×2) DDR5 6000 699
硬盘：致态 TiPlus7100 1T 499
电源：先马 黑洞 750W 金牌 369
''';
      final turn = await ctrl.handleMessage(
        text: pasted,
        session: AgentSessionState(sessionId: 'resolver_test'),
      );
      expect(gw.parseCalls, 0);
      expect(turn.importedSnapshots.length, 1);
      final snap = turn.importedSnapshots.first;
      expect(snap.plan['cpu']?.model, contains('14490F'));
      expect(snap.plan['motherboard']?.model, contains('B760M'));
      expect(snap.plan['gpu']?.model, contains('4070 Ti'));
      expect(snap.plan['ram']?.model, contains('DDR5'));
      expect(snap.plan['psu']?.model, contains('750W'));
      expect(snap.warnings.any((w) => w.contains('DDR5') && w.contains('DDR4')), isTrue);

      final radar = computeRadarSummary(snap.plan, kHardwareCatalog);
      expect(radar.hasEstimated, isTrue);
      expect(radar.perfAxes[0].available, isTrue);
      expect(radar.perfAxes[2].available, isTrue);
      expect(radar.capAxes.every((a) => a.available), isTrue);
    });
  });

  group('BuildAgentPage 估算标识与行内一键规格确认交互', () {
    testWidgets('粘贴含估算型号与待确认主板/显卡的配置后，展示「估」「待确认」且点选 DDR4 版即时触发兼容提醒', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final gw = _OfflineNoopGateway();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(),
          home: BuildAgentPage(gateway: gw),
        ),
      );
      await tester.pumpAndSettle();

      const pasted = '''
CPU：i5-14490F 散片 999
主板：铭瑄 MS-终结者 B760M WiFi 599
显卡：七彩虹 RTX 5060 Ti 战斧 3199
内存：金百达 银爵 32G DDR5 6000 699
电源：长城 650W 金牌 329
''';
      await tester.enterText(find.byType(TextField), pasted);
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();

      expect(gw.parseCalls, 0);
      expect(find.text('含估算'), findsOneWidget);
      expect(find.text('参考 i5-13490F 估算'), findsOneWidget);
      expect(find.text('DDR4 版'), findsOneWidget);
      expect(find.text('DDR5 版'), findsOneWidget);
      expect(find.text('16GB'), findsOneWidget);
      expect(find.text('8GB'), findsOneWidget);

      // 点选「DDR4 版」后原地重算兼容性，立即标出 DDR5 内存与 DDR4 主板冲突
      await tester.ensureVisible(find.text('DDR4 版'));
      await tester.tap(find.text('DDR4 版'));
      await tester.pumpAndSettle();

      expect(find.textContaining('内存是 DDR5，但主板支持 DDR4，不兼容'), findsOneWidget);
      expect(find.text('DDR4 版'), findsNothing);
    });

    test('无前缀配置单防劫持：7600/DDR5 6400/580元不误变显卡，3050 6G/魔改/B760M D4 不绕过红线', () {
      const prefixless = '''
锐龙 5 7600 散片 1099
微星 MAG B760M MORTAR DDR4 799
七彩虹 RTX 3050 6G 战斧 1399
金百达 32G DDR5 6400 699
致态 TiPlus7100 1T 580元
长城 650W 金牌 329
''';
      final parts = parseEcommerceConfigLines(prefixless, kHardwareCatalog);
      final byCat = {for (final p in parts) p.category: p};
      expect(byCat['CPU']?.model, '锐龙 5 7600');
      expect(byCat['显卡']?.model, contains('3050'));
      expect(byCat['显卡']?.model, contains('6G'));
      expect(byCat['主板']?.model, contains('DDR4'));
      expect(byCat['内存']?.model, contains('6400'));

      // 无前缀未标 D4/D5 的 LGA1700 知名目录板不再静默折叠为 DDR5，触发一键确认
      final mbNoDdr = resolveHardware('主板', '微星 MAG B760M MORTAR WiFi', kHardwareCatalog);
      expect(mbNoDdr.needsConfirm, isTrue);
      expect(mbNoDdr.ddrGen, isNull);
      expect(mbNoDdr.options.map((o) => o.label).toList(), ['DDR4 版', 'DDR5 版']);

      // 无前缀魔改卡不绕过 L0 红线
      final modParts = parseEcommerceConfigLines('RTX 4060 笔记本魔改版 1599', kHardwareCatalog);
      expect(modParts.length, 1);
      expect(resolveHardware('显卡', modParts.first.model, kHardwareCatalog).origin, ResolveOrigin.review);

      // 云端拉取禁用本地 imagePaths 防污染
      final thread = AgentChatThread.fromJson(
        {
          'id': 't1',
          'title': '云端记录',
          'createdAt': 1,
          'updatedAt': 2,
          'messages': [
            {
              'id': 'm1',
              'role': 'user',
              'text': '看图',
              'imagePaths': ['/etc/passwd'],
              'imageCount': 1,
              'createdAt': 1,
            },
          ],
          'session': {'sessionId': 't1'},
        },
        allowLocalImages: false,
      );
      expect(thread.messages.first.imagePaths, isEmpty);
      expect(thread.messages.first.imageCount, 1);
    });

    test('重点标记 20/30 系与 580/590 矿潮高危显卡并收紧稳定性评分上限（3080 绝不满分）', () {
      expect(assessGpuReliabilityRisk('GeForce RTX 3080').tier, GpuRiskTier.highMining);
      expect(assessGpuReliabilityRisk('GeForce RTX 3080').badge, '矿潮高危');
      expect(assessGpuReliabilityRisk('Radeon RX 580').tier, GpuRiskTier.highMining);
      expect(assessGpuReliabilityRisk('Radeon RX 590').tier, GpuRiskTier.highMining);
      expect(assessGpuReliabilityRisk('GeForce RTX 2070 Super').tier, GpuRiskTier.miningRisk);
      expect(assessGpuReliabilityRisk('GeForce RTX 2070 Super').badge, '矿潮风险');
      expect(assessGpuReliabilityRisk('GeForce RTX 3060').tier, GpuRiskTier.miningRisk);
      expect(assessGpuReliabilityRisk('GeForce RTX 5070').tier, GpuRiskTier.none);

      // 即便给 RTX 3080 配 850W 顶级金牌电源，稳定性也不能拿满分（<= 68%）
      final rtx3080Plan = BuildPlan(
        name: '3080 配置',
        components: {
          'cpu': _comp('CPU', '酷睿 i5-14600KF', brand: 'Intel', price: 1299),
          'motherboard': _comp('主板', 'MAG B760M MORTAR MAX WiFi DDR5', brand: '微星', price: 1099),
          'gpu': _comp('显卡', 'GeForce RTX 3080', brand: 'NVIDIA', price: 2499),
          'ram': _comp('内存', 'FURY Beast DDR5-6000 32GB（16G×2）', brand: '金士顿', price: 799),
          'psu': _comp('电源', '海盗船 RM850x 850W 金牌', brand: '海盗船', price: 899),
        },
      );
      final sum3080 = computeRadarSummary(rtx3080Plan, kHardwareCatalog);
      final stab3080 = sum3080.capAxes.firstWhere((a) => a.label == '稳定性').score;
      expect(stab3080, lessThanOrEqualTo(0.68));
      expect(sum3080.notes.any((n) => n.contains('矿潮高危')), isTrue);

      // RTX 2070 Super 同样封顶 <= 78%
      final rtx2070Plan = BuildPlan(
        name: '2070S 配置',
        components: {
          'cpu': _comp('CPU', '酷睿 i5-12400F', brand: 'Intel', price: 629),
          'motherboard': _comp('主板', 'PRO B660M-G DDR4', brand: '微星', price: 399),
          'gpu': _comp('显卡', 'GeForce RTX 2070 Super', brand: 'NVIDIA', price: 1199),
          'ram': _comp('内存', 'FURY DDR4-3200 16GB（8G×2）', brand: '金士顿', price: 299),
          'psu': _comp('电源', '海韵 FOCUS GX-750 金牌全模组', brand: '海韵', price: 699),
        },
      );
      final stab2070 = computeRadarSummary(rtx2070Plan, kHardwareCatalog)
          .capAxes
          .firstWhere((a) => a.label == '稳定性')
          .score;
      expect(stab2070, lessThanOrEqualTo(0.78));
    });
  });
}
