import 'package:flutter_test/flutter_test.dart';

import 'package:diy_helper/analysis/radar_axis.dart';
import 'package:diy_helper/data/hardware_catalog.dart';
import 'package:diy_helper/models/build_plan.dart';
import 'package:diy_helper/models/hardware_spec.dart';

void main() {
  BuildPlan planWithCpu(String brand, String model) {
    return BuildPlan(
      name: model,
      components: {
        'cpu': PlanComponent(
          category: 'CPU',
          brand: brand,
          model: model,
          price: 2000,
          platform: '',
        ),
        'gpu': const PlanComponent(
          category: '显卡',
          brand: 'NVIDIA',
          model: 'GeForce RTX 5080',
          price: 8000,
          platform: '',
        ),
      },
    );
  }

  group('六维雷达图 CPU 多基准融合算法', () {
    test('消除单一 CPU-Z 对 Intel 的偏科：9850X3D 单核高于 i5-14600KF，9950X3D 多核高于 i9-14900K', () {
      final r9850 = computeRadarScores(
        planWithCpu('AMD', '锐龙 7 9850X3D'),
        kHardwareCatalog,
      );
      final r14600 = computeRadarScores(
        planWithCpu('Intel', '酷睿 i5-14600KF'),
        kHardwareCatalog,
      );
      final r9950 = computeRadarScores(
        planWithCpu('AMD', '锐龙 9 9950X3D'),
        kHardwareCatalog,
      );
      final r14900 = computeRadarScores(
        planWithCpu('Intel', '酷睿 i9-14900K'),
        kHardwareCatalog,
      );

      // 单核：9850X3D 虽在 CPU-Z 低于 14600KF，但 GB6 显著领先，融合后应高于 14600KF
      expect(r9850[0].score, greaterThan(r14600[0].score));
      expect(r9850[0].rawText, startsWith('多基准 '));

      // 多核：9950X3D 在 Cinebench R23 多核明显领先 14900K，融合后应高于 14900K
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
        planWithCpu('AMD', '测试自定义CPU'),
        customLib,
      );
      expect(axes[0].score, greaterThan(0.5));
      expect(axes[1].score, greaterThan(0.4));
    });
  });

  group('场景六维雷达图：视频创作评分', () {
    BuildPlan buildPlan({
      required String cpuBrand,
      required String cpuModel,
      required String gpuBrand,
      required String gpuModel,
      String? ramBrand,
      String? ramModel,
    }) {
      return BuildPlan(
        name: '$cpuModel + $gpuModel',
        components: {
          'cpu': PlanComponent(
            category: 'CPU',
            brand: cpuBrand,
            model: cpuModel,
            price: 2000,
            platform: '',
          ),
          'gpu': PlanComponent(
            category: '显卡',
            brand: gpuBrand,
            model: gpuModel,
            price: 4000,
            platform: '',
          ),
          if (ramBrand != null && ramModel != null)
            'ram': PlanComponent(
              category: '内存',
              brand: ramBrand,
              model: ramModel,
              price: 700,
              platform: '',
            ),
        },
      );
    }

    double videoScoreOf(BuildPlan plan) {
      final cap = computeCapabilityScores(plan, kHardwareCatalog);
      return cap.firstWhere((a) => a.label == '视频创作').score;
    }

    test('高端 32G 与主流 4K 剪辑配置得分合理，不再被 96G 内存上限压低', () {
      final highIntel = buildPlan(
        cpuBrand: 'Intel',
        cpuModel: '酷睿 i7-14700K',
        gpuBrand: 'NVIDIA',
        gpuModel: 'GeForce RTX 4070 Super',
        ramBrand: '金士顿',
        ramModel: 'FURY Beast DDR5-6000 32GB（16G×2）',
      );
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
        cpuModel: '锐龙 9 9950X',
        gpuBrand: 'NVIDIA',
        gpuModel: 'GeForce RTX 5090 D',
        ramBrand: '金士顿',
        ramModel: 'FURY DDR4-3200 64GB（32G×2）',
      );

      expect(videoScoreOf(highIntel), greaterThan(0.75));
      expect(videoScoreOf(midMainstream), greaterThan(0.60));
      expect(videoScoreOf(topCreator), greaterThanOrEqualTo(1.0));
    });

    test('内存短板仍有明显惩罚：8G 明显低于 16G，16G 低于 32G，32G 低于 64G', () {
      final s8 = videoScoreOf(buildPlan(
        cpuBrand: 'Intel',
        cpuModel: '酷睿 i7-14700K',
        gpuBrand: 'NVIDIA',
        gpuModel: 'GeForce RTX 4070 Super',
        ramBrand: '金百达',
        ramModel: '天策 DDR4-3200 8GB（8G×1）',
      ));
      final s16 = videoScoreOf(buildPlan(
        cpuBrand: 'Intel',
        cpuModel: '酷睿 i7-14700K',
        gpuBrand: 'NVIDIA',
        gpuModel: 'GeForce RTX 4070 Super',
        ramBrand: '金士顿',
        ramModel: 'FURY DDR4-3200 16GB（8G×2）',
      ));
      final s32 = videoScoreOf(buildPlan(
        cpuBrand: 'Intel',
        cpuModel: '酷睿 i7-14700K',
        gpuBrand: 'NVIDIA',
        gpuModel: 'GeForce RTX 4070 Super',
        ramBrand: '金士顿',
        ramModel: 'FURY Beast DDR5-6000 32GB（16G×2）',
      ));
      final s64 = videoScoreOf(buildPlan(
        cpuBrand: 'Intel',
        cpuModel: '酷睿 i7-14700K',
        gpuBrand: 'NVIDIA',
        gpuModel: 'GeForce RTX 4070 Super',
        ramBrand: '金士顿',
        ramModel: 'FURY DDR4-3200 64GB（32G×2）',
      ));

      expect(s8, lessThan(s16));
      expect(s16, lessThan(s32));
      expect(s32, lessThan(s64));
      // 8G 相比 32G 至少拉开 15 分差距，保留木桶提醒效果
      expect(s32 - s8, greaterThan(0.15));
    });
  });
}
