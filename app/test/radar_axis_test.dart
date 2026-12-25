import 'package:flutter_test/flutter_test.dart';

import 'package:diy_helper/analysis/radar_axis.dart';
import 'package:diy_helper/data/default_plans.dart';
import 'package:diy_helper/data/hardware_catalog.dart';
import 'package:diy_helper/models/build_plan.dart';
import 'package:diy_helper/models/hardware_spec.dart';

void main() {
  BuildPlan buildPlan({
    required String cpuBrand,
    required String cpuModel,
    String? gpuBrand,
    String? gpuModel,
    String? ramBrand,
    String? ramModel,
    String? mbBrand,
    String? mbModel,
    String? psuBrand,
    String? psuModel,
    double price = 6500,
    double? customPower,
  }) {
    return BuildPlan(
      name: '$cpuModel + ${gpuModel ?? "无独显"}',
      customPower: customPower,
      components: {
        'cpu': PlanComponent(
          category: 'CPU',
          brand: cpuBrand,
          model: cpuModel,
          price: price * 0.35,
          platform: '',
        ),
        if (gpuBrand != null && gpuModel != null)
          'gpu': PlanComponent(
            category: '显卡',
            brand: gpuBrand,
            model: gpuModel,
            price: price * 0.45,
            platform: '',
          ),
        if (ramBrand != null && ramModel != null)
          'ram': PlanComponent(
            category: '内存',
            brand: ramBrand,
            model: ramModel,
            price: price * 0.10,
            platform: '',
          ),
        if (mbBrand != null && mbModel != null)
          'motherboard': PlanComponent(
            category: '主板',
            brand: mbBrand,
            model: mbModel,
            price: price * 0.05,
            platform: '',
          ),
        if (psuBrand != null && psuModel != null)
          'psu': PlanComponent(
            category: '电源',
            brand: psuBrand,
            model: psuModel,
            price: price * 0.05,
            platform: '',
          ),
      },
    );
  }

  group('六维雷达图 CPU 多基准融合算法', () {
    test('消除单一 CPU-Z 对 Intel 的偏科：9850X3D 单核高于 i5-14600KF，9950X3D 多核高于 i9-14900K', () {
      final r9850 = computeRadarScores(
        buildPlan(
          cpuBrand: 'AMD',
          cpuModel: '锐龙 7 9850X3D',
          gpuBrand: 'NVIDIA',
          gpuModel: 'GeForce RTX 5080',
        ),
        kHardwareCatalog,
      );
      final r14600 = computeRadarScores(
        buildPlan(
          cpuBrand: 'Intel',
          cpuModel: '酷睿 i5-14600KF',
          gpuBrand: 'NVIDIA',
          gpuModel: 'GeForce RTX 5080',
        ),
        kHardwareCatalog,
      );
      final r9950 = computeRadarScores(
        buildPlan(
          cpuBrand: 'AMD',
          cpuModel: '锐龙 9 9950X3D',
          gpuBrand: 'NVIDIA',
          gpuModel: 'GeForce RTX 5080',
        ),
        kHardwareCatalog,
      );
      final r14900 = computeRadarScores(
        buildPlan(
          cpuBrand: 'Intel',
          cpuModel: '酷睿 i9-14900K',
          gpuBrand: 'NVIDIA',
          gpuModel: 'GeForce RTX 5080',
        ),
        kHardwareCatalog,
      );

      expect(r9850[0].score, greaterThan(r14600[0].score));
      expect(r9850[0].rawText, startsWith('多基准 '));
      expect(r9950[1].score, greaterThan(r14900[1].score));
      expect(r9950[1].rawText, startsWith('多基准 '));
    });

    test('仅填写 CPU-Z 的自定义 CPU 自动兜底，不掉分为 0', () {
      final customLib = [
        ...kHardwareCatalog,
        const HardwareSpec(
          id: 'custom_cpu_only_cpuz',
          category: 'CPU',
          brand: 'AMD',
          model: '测试自定义CPU',
          specs: [SpecEntry('默认TDP', '65W')],
          benchmarks: [
            SpecEntry('CPU-Z 单核', '约 700'),
            SpecEntry('CPU-Z 多核', '约 8000'),
          ],
        ),
      ];
      final axes = computeRadarScores(
        buildPlan(
          cpuBrand: 'AMD',
          cpuModel: '测试自定义CPU',
          gpuBrand: 'NVIDIA',
          gpuModel: 'GeForce RTX 5080',
        ),
        customLib,
      );
      expect(axes[0].available, isTrue);
      expect(axes[0].score, greaterThan(0.7));
      expect(axes[1].available, isTrue);
      expect(axes[1].score, greaterThan(0.5));
    });

    test('固定版本参考值：新品入库超规格 L3 / 内存 / 显存不拉低已有配置', () {
      final base = computeCapabilityScores(kDefaultPlans[0], kHardwareCatalog);
      final futureLib = [
        ...kHardwareCatalog,
        const HardwareSpec(
          id: 'future_monster_cpu',
          category: 'CPU',
          brand: 'AMD',
          model: '锐龙 9 9995X3D',
          specs: [SpecEntry('三级缓存', '384MB'), SpecEntry('默认TDP', '170W')],
          benchmarks: [
            SpecEntry('Geekbench 6 单核', '约 5000'),
            SpecEntry('Cinebench R23 多核', '约 80000'),
          ],
        ),
        const HardwareSpec(
          id: 'future_monster_ram',
          category: '内存',
          brand: '海盗船',
          model: 'DDR6 256GB',
          specs: [SpecEntry('容量', '256GB')],
          benchmarks: [],
        ),
      ];
      final after = computeCapabilityScores(kDefaultPlans[0], futureLib);
      for (var i = 0; i < base.length; i++) {
        expect(after[i].score, closeTo(base[i].score, 1e-9));
      }
    });
  });

  group('场景六维雷达图：视频创作、游戏与边界鲁棒性', () {
    double capScoreOf(BuildPlan plan, String label) {
      final cap = computeCapabilityScores(plan, kHardwareCatalog);
      return cap.firstWhere((a) => a.label == label).score;
    }

    test('高端 32G 与主流 4K 剪辑配置得分合理，旗舰 64G/96G 达 100%+', () {
      final highIntel = kDefaultPlans[0];
      final highAmd = kDefaultPlans[1];
      final midMainstream = buildPlan(
        cpuBrand: 'Intel',
        cpuModel: '酷睿 i5-14600KF',
        gpuBrand: 'NVIDIA',
        gpuModel: 'GeForce RTX 4070 Super',
        ramBrand: '金士顿',
        ramModel: 'FURY Beast DDR5-6000 32GB（16G×2）',
      );
      final topCreator = buildPlan(
        cpuBrand: 'AMD',
        cpuModel: '锐龙 9 9950X3D',
        gpuBrand: 'NVIDIA',
        gpuModel: 'GeForce RTX 5090 D',
        ramBrand: '金士顿',
        ramModel: 'FURY DDR4-3200 64GB（32G×2）',
      );

      expect(capScoreOf(highIntel, '视频创作'), greaterThan(0.75));
      expect(capScoreOf(highAmd, '视频创作'), greaterThan(0.75));
      expect(capScoreOf(midMainstream, '视频创作'), greaterThan(0.60));
      expect(capScoreOf(topCreator, '视频创作'), greaterThanOrEqualTo(1.0));
    });

    test('内存短板仍有明显惩罚：8G < 16G < 32G < 64G 且 32G-8G >= 15%', () {
      double videoWithRam(String brand, String model) => capScoreOf(
            buildPlan(
              cpuBrand: 'Intel',
              cpuModel: '酷睿 i7-14700K',
              gpuBrand: 'NVIDIA',
              gpuModel: 'GeForce RTX 4070 Super',
              ramBrand: brand,
              ramModel: model,
            ),
            '视频创作',
          );

      final s8 = videoWithRam('金百达', '天策 DDR4-3200 8GB（8G×1）');
      final s16 = videoWithRam('金士顿', 'FURY DDR4-3200 16GB（8G×2）');
      final s32 = videoWithRam('金士顿', 'FURY Beast DDR5-6000 32GB（16G×2）');
      final s64 = videoWithRam('金士顿', 'FURY DDR4-3200 64GB（32G×2）');

      expect(s8, lessThan(s16));
      expect(s16, lessThan(s32));
      expect(s32, lessThan(s64));
      expect(s32 - s8, greaterThanOrEqualTo(0.15));
    });

    test('X3D 游戏优势正确体现：9800X3D + 5080 在 3A 与网游均处于顶级水平', () {
      final esportsKing = buildPlan(
        cpuBrand: 'AMD',
        cpuModel: '锐龙 7 9800X3D',
        gpuBrand: 'NVIDIA',
        gpuModel: 'GeForce RTX 5080',
        ramBrand: '芝奇',
        ramModel: 'Trident Z5 RGB DDR5-6400 32GB（16G×2）',
        psuBrand: '海盗船',
        psuModel: '海盗船 RM850x 850W 金牌',
      );
      expect(capScoreOf(esportsKing, '3A 游戏'), greaterThan(0.95));
      expect(capScoreOf(esportsKing, '网游'), greaterThan(1.0));
    });

    test('未选独显时：无核显 CPU（F/KF/老锐龙非G）保持待测并提示无法亮机；有核显 CPU 自动启用核显估算', () {
      // 1) 无核显 F 处理器
      final noGpuF = buildPlan(
        cpuBrand: 'Intel',
        cpuModel: '酷睿 i5-13400F',
        ramBrand: '金士顿',
        ramModel: 'FURY DDR4-3200 16GB（8G×2）',
        psuBrand: '玄武',
        psuModel: '玄武 500K 铜牌',
      );
      final sumF = computeRadarSummary(noGpuF, kHardwareCatalog);
      final gpuF = sumF.perfAxes.firstWhere((a) => a.label == '显卡性能');
      final aaaF = sumF.capAxes.firstWhere((a) => a.label == '3A 游戏');

      expect(gpuF.available, isFalse);
      expect(gpuF.rawText, '待测');
      expect(aaaF.available, isFalse);
      expect(sumF.notes.any((n) => n.contains('无法亮机')), isTrue);

      // 2) 老锐龙 5600（无核显）同样保持待测
      expect(estimateIntegratedGpu('锐龙 5 5600'), isNull);
      expect(estimateIntegratedGpu('锐龙 5 7500F'), isNull);
      expect(estimateIntegratedGpu('至强 E5-2666 V3'), isNull);

      // 3) 8700G 强核显方案：12 轴全部正常出分，且高于 5600G 与 i5-12400
      final apu8700 = buildPlan(
        cpuBrand: 'AMD',
        cpuModel: '锐龙 7 8700G',
        ramBrand: '金士顿',
        ramModel: 'FURY Beast DDR5-6000 32GB（16G×2）',
        psuBrand: '玄武',
        psuModel: '玄武 500K 铜牌',
        price: 3200,
      );
      final apu5600 = buildPlan(
        cpuBrand: 'AMD',
        cpuModel: '锐龙 5 5600G',
        ramBrand: '金士顿',
        ramModel: 'FURY DDR4-3200 16GB（8G×2）',
        psuBrand: '玄武',
        psuModel: '玄武 500K 铜牌',
        price: 1800,
      );
      final intel12400 = buildPlan(
        cpuBrand: 'Intel',
        cpuModel: '酷睿 i5-12400',
        ramBrand: '金士顿',
        ramModel: 'FURY DDR4-3200 16GB（8G×2）',
        psuBrand: '玄武',
        psuModel: '玄武 500K 铜牌',
        price: 2200,
      );

      final s8700 = computeRadarSummary(apu8700, kHardwareCatalog);
      final s5600 = computeRadarSummary(apu5600, kHardwareCatalog);
      final s12400 = computeRadarSummary(intel12400, kHardwareCatalog);

      expect(s8700.perfAxes.every((a) => a.available), isTrue);
      expect(s8700.capAxes.every((a) => a.available), isTrue);
      expect(s8700.perfAxes[2].rawText, startsWith('核显 ~'));
      expect(s8700.backendHint, isNull);
      expect(s8700.notes.any((n) => n.contains('Radeon 780M')), isTrue);

      // 核显网游梯度：8700G > 5600G > i5-12400
      final e8700 = s8700.capAxes.firstWhere((a) => a.label == '网游').score;
      final e5600 = s5600.capAxes.firstWhere((a) => a.label == '网游').score;
      final e12400 = s12400.capAxes.firstWhere((a) => a.label == '网游').score;
      expect(e8700, greaterThan(e5600));
      expect(e5600, greaterThan(e12400));
    });

    test('存在兼容问题时暂停性价比推荐，并强制限制稳定性上限', () {
      final incompatible = buildPlan(
        cpuBrand: 'AMD',
        cpuModel: '锐龙 7 7800X3D',
        gpuBrand: 'NVIDIA',
        gpuModel: 'GeForce RTX 4070 Super',
        mbBrand: '微星',
        mbModel: 'MAG B760M MORTAR MAX WiFi DDR5', // LGA1700 与 AM5 冲突
        ramBrand: '金士顿',
        ramModel: 'FURY Beast DDR5-6000 32GB（16G×2）',
        psuBrand: '海韵',
        psuModel: '海韵 FOCUS GX-750 金牌全模组',
      );
      final summary = computeRadarSummary(incompatible, kHardwareCatalog);
      final valueAxis = summary.perfAxes.firstWhere((a) => a.label == '性价比');
      final stabAxis = summary.capAxes.firstWhere((a) => a.label == '稳定性');

      expect(summary.compat.level, 2);
      expect(valueAxis.available, isFalse);
      expect(stabAxis.score, lessThanOrEqualTo(0.35));
    });

    test('底层评分核在极端与非法输入下始终返回 12 个有效或 null 的安全区间值', () {
      const reference = <String, Object?>{
        'cpuModel': 'synthetic',
        'gb6': 3168,
        'r23s': 2275,
        'zs': 940,
        'r23m': 39800,
        'zm': 17200,
        'tdp': 125,
        'hasGpu': true,
        'timeSpy': 34000,
        'vram': 24,
        'gpuW': 325,
        'recommendedW': 750,
        'ram': 32,
        'level': 5,
        'psuW': 750,
        'price': 6500,
      };
      for (final k in reference.keys) {
        for (final bad in [null, -1, 0, double.nan, double.infinity, 1e308]) {
          final res = scoreRadarRaw({...reference, k: bad});
          expect(res.axes.length, 12);
          for (final v in res.axes.values) {
            expect(v == null || (v.isFinite && v >= 0 && v <= 2.0), isTrue);
          }
        }
      }
      // 整数精度与金色高亮一致：1.004 显示 100% 时不触发 over
      const border = RadarAxis(label: '测试', score: 1.004, rawText: '100');
      expect(border.over, isFalse);
      const above = RadarAxis(label: '测试', score: 1.006, rawText: '101');
      expect(above.over, isTrue);
    });

    test('手填非内置库内存/电源型号自动提取容量与瓦数，场景六维不掉成待测', () {
      expect(parseRamGbFromModel('金百达 银爵 32GB DDR5 6000'), 32);
      expect(parseRamGbFromModel('光威 龙武 16G×2 DDR5 6000'), 32);
      expect(parseRamGbFromModel('海盗船 复仇者 32GB（16G×2）'), 32);
      expect(parsePsuWattsFromModel('长城 650W 金牌'), 650);
      expect(parsePsuWattsFromModel('微星 A750GL'), 750);
      expect(parseVramGbFromModel('七彩虹 RTX 4060 Ti 16G'), 16);

      final customRamPsu = buildPlan(
        cpuBrand: 'Intel',
        cpuModel: '酷睿 i5-13400F',
        gpuBrand: 'NVIDIA',
        gpuModel: 'GeForce RTX 4060',
        ramBrand: '金百达',
        ramModel: '金百达 银爵 32GB DDR5 6000',
        psuBrand: '长城',
        psuModel: '长城 650W 金牌',
      );
      final summary = computeRadarSummary(customRamPsu, kHardwareCatalog);
      expect(summary.perfAxes.every((a) => a.available), isTrue);
      expect(summary.capAxes.every((a) => a.available), isTrue);
    });

    test('只选 CPU+显卡（未填内存/电源）时优雅降级出分并附透明提示', () {
      final partial = buildPlan(
        cpuBrand: 'AMD',
        cpuModel: '锐龙 7 7800X3D',
        gpuBrand: 'NVIDIA',
        gpuModel: 'GeForce RTX 4070 Super',
      );
      final summary = computeRadarSummary(partial, kHardwareCatalog);
      expect(summary.capAxes.every((a) => a.available), isTrue);
      expect(summary.notes.any((n) => n.contains('16GB')), isTrue);
      expect(summary.notes.any((n) => n.contains('兼容等级')), isTrue);
    });

    test('老款缺 Time Spy 显卡自动按 Fire Strike 折算估算，不掉成待测', () {
      final oldGpu = buildPlan(
        cpuBrand: 'Intel',
        cpuModel: '酷睿 i5-12400F',
        gpuBrand: 'NVIDIA',
        gpuModel: 'GeForce GTX 970',
        ramBrand: '金士顿',
        ramModel: 'FURY DDR4-3200 16GB（8G×2）',
        psuBrand: '玄武',
        psuModel: '玄武 500K 铜牌',
        price: 1500,
      );
      final summary = computeRadarSummary(oldGpu, kHardwareCatalog);
      expect(summary.perfAxes.every((a) => a.available), isTrue);
      expect(summary.capAxes.every((a) => a.available), isTrue);
      expect(summary.notes.any((n) => n.contains('Fire Strike')), isTrue);
    });

    test('同等价位均衡参考随预算单调递增，并能识别配置重点与超参考高亮', () {
      expect(computePriceReference(0), isNull);
      final low = computePriceReference(3500)!;
      final mid = computePriceReference(7500)!;
      final high = computePriceReference(15000)!;
      expect(low['gpu']!, lessThan(mid['gpu']!));
      expect(mid['gpu']!, lessThan(high['gpu']!));
      expect(low['aaa']!, lessThan(high['aaa']!));

      // 6500 元档 7800X3D + RTX 4060 网游偏科配置：网游明显领先同价参考
      final esportsBuild = buildPlan(
        cpuBrand: 'AMD',
        cpuModel: '锐龙 7 7800X3D',
        gpuBrand: 'NVIDIA',
        gpuModel: 'GeForce RTX 4060',
        mbBrand: '微星',
        mbModel: 'MAG B650M MORTAR WiFi',
        ramBrand: '金士顿',
        ramModel: 'FURY Beast DDR5-6000 32GB（16G×2）',
        psuBrand: '玄武',
        psuModel: '玄武 650K 金牌',
        price: 6500,
      );
      final sum = computeRadarSummary(esportsBuild, kHardwareCatalog);
      expect(sum.referencePrice, 6500);
      final esports = sum.capAxes.firstWhere((a) => a.label == '网游');
      expect(esports.refScore, isNotNull);
      expect(esports.beatsRef, isTrue);
      final focus = analyzeRadarFocus(sum.capAxes);
      expect(focus.highlights.any((a) => a.label == '网游'), isTrue);
      expect(focus.headline, contains('偏重'));
    });

    test('垃圾佬二手/寨板/矿卡整机按老化风险下调稳定性，现代全新主机不受影响', () {
      // 现代全新主机稳定性保持 100%
      final modern = buildPlan(
        cpuBrand: 'Intel',
        cpuModel: '酷睿 i5-14400F',
        gpuBrand: 'Intel',
        gpuModel: 'Arc B580 12GB',
        mbBrand: '微星',
        mbModel: 'PRO B660M-G DDR4',
        ramBrand: '光威',
        ramModel: '天策 DDR4-3200 16GB（8G×2）',
        psuBrand: '玄武',
        psuModel: '玄武 650K 金牌',
        price: 5300,
      );
      final modernStab = computeRadarSummary(modern, kHardwareCatalog)
          .capAxes
          .firstWhere((a) => a.label == '稳定性');
      expect(modernStab.score, closeTo(1.0, 1e-6));

      // 普通 500 元垃圾佬：二手拆机电源 + 老平台 + 矿潮老卡，稳定性应明显低于 60%
      final salvage = BuildPlan(
        name: '500元垃圾佬',
        components: {
          'cpu': PlanComponent(category: 'CPU', brand: 'Intel', model: '酷睿 i5-4590', price: 38, platform: ''),
          'gpu': PlanComponent(category: '显卡', brand: 'AMD', model: 'Radeon RX 570', price: 145, platform: ''),
          'motherboard': PlanComponent(category: '主板', brand: '华硕', model: 'B85M-G', price: 75, platform: ''),
          'ram': PlanComponent(category: '内存', brand: '芝奇', model: 'Ripjaws X DDR3-2133 16GB（8G×2）', price: 75, platform: ''),
          'psu': PlanComponent(category: '电源', brand: '拆机', model: '二手拆机 400W 额定电源（淘金）', price: 45, platform: ''),
          'case': PlanComponent(category: '机箱', brand: '淘金', model: '二手铁皮 M-ATX 机箱（淘金）', price: 25, platform: ''),
        },
        storages: [
          PlanComponent(category: '硬盘', brand: '淘金', model: '二手清仓 128GB SATA 固态', price: 28, platform: ''),
        ],
      );
      final salvSum = computeRadarSummary(salvage, kHardwareCatalog);
      final salvStab = salvSum.capAxes.firstWhere((a) => a.label == '稳定性');
      expect(salvStab.score, lessThan(0.55));
      expect(salvStab.score, greaterThan(0.25));
      expect(salvStab.beatsRef, isFalse);
      expect(salvSum.notes.any((n) => n.contains('老化与质保风险')), isTrue);

      // 极限炸机（X99 寨板 + 洋垃圾 E5 + 裸机鞋盒架）稳定性进一步更低
      final extreme = BuildPlan(
        name: '500元极限炸机',
        components: {
          'cpu': PlanComponent(category: 'CPU', brand: 'Intel', model: '至强 E5-2666 V3', price: 45, platform: ''),
          'gpu': PlanComponent(category: '显卡', brand: 'AMD', model: 'Radeon RX 470', price: 115, platform: ''),
          'motherboard': PlanComponent(category: '主板', brand: '华南金牌', model: 'X99-8M-F（寨板）', price: 165, platform: ''),
          'ram': PlanComponent(category: '内存', brand: '三星', model: 'DDR4-2133 ECC 16GB（服务器拆机）', price: 65, platform: ''),
          'psu': PlanComponent(category: '电源', brand: '拆机', model: '二手拆机 400W 额定电源（淘金）', price: 45, platform: ''),
          'case': PlanComponent(category: '机箱', brand: '淘金', model: '开放式裸机鞋盒架（淘金）', price: 10, platform: ''),
        },
        storages: [
          PlanComponent(category: '硬盘', brand: '淘金', model: '二手清仓 128GB SATA 固态', price: 28, platform: ''),
        ],
      );
      final extStab = computeRadarSummary(extreme, kHardwareCatalog)
          .capAxes
          .firstWhere((a) => a.label == '稳定性');
      expect(extStab.score, lessThan(salvStab.score));
      expect(extStab.score, lessThanOrEqualTo(0.40));
    });
  });
}
