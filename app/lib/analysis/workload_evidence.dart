import 'workload_references.dart';

class WorkloadNote {
  final String title;
  final String advice;
  final String details;
  final List<TestSource> links;
  final bool meetsTarget;
  final String? highlight;
  const WorkloadNote(
    this.title,
    this.advice,
    this.details,
    this.links, {
    this.meetsTarget = false,
    this.highlight,
  });
}

String _frames(double value) => value == value.truncateToDouble()
    ? value.toStringAsFixed(0)
    : value.toStringAsFixed(1);

String _advice(LabTest lab, List<(String, Reading)> results) {
  final goal = lab.goal;
  final (mode, (avg, low)) = results.last;
  final hasLower = results.length > 1;
  final (previous, (_, lowerLow)) = results.first;
  if (lab.source == TestSource.cs2) {
    if (low >= goal) return '$mode 的 1% 低帧也超过 144，追求更高刷新率再降抗锯齿';
    if (hasLower && lowerLow >= goal) {
      return '目标 144 帧先试 $previous，$mode 的 1% 低帧为 ${_frames(low)}';
    }
    return avg >= goal
        ? '均帧够 144，交火时仍会掉速，先把多重采样抗锯齿降到 4×'
        : '追求 144 帧先试 1080p 中画质，烟雾交火时再看低帧';
  }
  if (lab.source == TestSource.cyberpunk2026) {
    if (low >= goal) return '1440p 超级光追可作为起点，先关帧生成看基础帧率';
    if (lowerLow >= goal) {
      return '1440p 先关光追，开超级光追后 1% 低帧从 ${_frames(lowerLow)} 降到 ${_frames(low)}';
    }
    if (results.first.$2.$1 >= goal) return '关光追后均帧过 60，低帧仍有回落，先调低体积雾';
    return '1440p 关光追后均帧仍不到 60，先试 1080p 高画质';
  }
  if (low >= goal) return '$mode 可试影视级，先关全景光追看实战帧率';
  if (hasLower && lowerLow >= goal) return '想保 60 帧先用$previous，$mode 的低帧还差一点';
  if (avg >= goal || results.first.$2.$1 >= goal) {
    return '影视级均帧能到 60，低帧仍会掉到 60 以下，战斗优先降到高画质';
  }
  if (results.first.$2.$1 < 40 && !previous.contains('1440p')) {
    return '1080p 影视级均帧不足 40，先用中画质并关闭全景光追';
  }
  return '影视级离 60 帧还有差距，先降到高画质，保留质量档超分';
}

List<WorkloadNote> evidenceFor(String card) {
  final list = <WorkloadNote>[];
  for (final lab in labTests) {
    final results = <(String, Reading)>[
      for (final (mode, scores) in lab.modes)
        if (scores[card] case final result?) (mode, result),
    ];
    if (results.isEmpty) continue;
    String platform = lab.platform;
    if (lab.source == TestSource.cyberpunk2026) {
      final upscale = card.startsWith('arc')
          ? 'XeSS 超高质量'
          : (card.startsWith('rx') ? 'FSR 质量档' : 'DLSS 质量档');
      platform += '，$upscale';
    }
    final measurements = [
      for (final (mode, (avg, low)) in results)
        '$mode\n均帧 ${_frames(avg)}　1% 低帧 ${_frames(low)}',
    ];
    final (sample, (avg, low)) = lab.source == TestSource.cyberpunk2026
        ? results.first
        : results.last;
    final setting = switch (lab.source) {
      TestSource.cyberpunk2026 => '1440p 超级，无光追，超分',
      TestSource.wukong2025 => '$sample 影视级，质量档超分',
      TestSource.wukong2024 => '$sample 影视级',
      _ => sample,
    };
    final extra = switch ((lab.game, card)) {
      ('黑神话：悟空', 'rtx4060/8') =>
        '另一组测试用 7800X3D 跑内置基准，1080p 原生中画质平均 68 帧，关闭光追和帧生成',
      ('黑神话：悟空', 'rtx4090/24') =>
        '另一组测试用 7800X3D 跑内置基准，4K 原生高画质平均 69 帧，关闭光追和帧生成',
      ('黑神话：悟空', 'rx7600/8') =>
        '另一组测试用 7800X3D 跑内置基准，1080p 原生中画质约 60 帧，关闭光追和帧生成',
      _ => null,
    };
    list.add(
      WorkloadNote(
        lab.game,
        _advice(lab, results),
        [platform, ...measurements, ?extra].join('\n\n'),
        [lab.source, ?lab.settings, if (extra != null) TestSource.wukongNative],
        highlight:
            '同卡实测　${lab.game} $setting\n均帧 ${_frames(avg)}　1% 低帧 ${_frames(low)}',
      ),
    );
  }
  if (card == 'rx6600/8') {
    list.add(
      const WorkloadNote(
        '黑神话：悟空',
        '1080p 中画质还不到 60 帧，先试质量档超分',
        '7800X3D，内置基准，1080p 原生中画质，关闭光追和帧生成\n\n平均 50 帧，此处未引用低帧数据',
        [TestSource.wukongNative],
      ),
    );
  }
  final bf = switch (card) {
    'rtx5060ti/16' => '1440p 原生高画质平均 94 帧，调至低画质为 118 帧',
    'rx9060xt/16' => '1440p 原生高画质平均 84 帧，调至低画质为 108 帧',
    'rtx5060ti/8' => '同为 1440p 高画质，8 GB 版相比 16 GB 版均帧低 11%，1% 低帧低 24%',
    'rx9060xt/8' => '同为 1440p 高画质，8 GB 版相比 16 GB 版均帧低 15%，1% 低帧低 33%',
    'rtx4060/8' => '1080p 高画质平均约 70 帧',
    'rx6600/8' => '1080p 高画质平均超过 60 帧',
    'rtx4070/12' || 'rx6800xt/16' => '1080p 高画质平均超过 130 帧',
    'rx9070xt/16' || 'rtx5070ti/16' => '1440p 高画质平均约 150 帧',
    'rtx5090/32' => '4K 原生 Overkill 预设平均 115 帧',
    _ => null,
  };
  if (bf != null) {
    list.add(
      WorkloadNote(
        '战地 6',
        card.endsWith('/8')
            ? '8 GB 先留意贴图占用，转身卡顿时优先降纹理质量'
            : '单人战役可从高画质试起，多人混战要另测处理器负载',
        'Steven Walton 用 9800X3D 和 32 GB 内存测试单人战役第三关\n\n$bf',
        const [TestSource.battlefield],
      ),
    );
  }
  return list;
}

WorkloadNote? integratedEvidence(String? cpuId) => switch (cpuId) {
  'cpu_r7_8700g' => const WorkloadNote(
    'CS2 与博德之门 3',
    'CS2 先试 1080p 低画质，别按 144 帧选屏幕',
    '8700G 核显，32 GB DDR5-6400，1080p 低画质\n\nCS2 平均 119 帧，博德之门 3 平均 49 帧，内存速度和通道数会影响表现',
    [TestSource.ryzen8700g],
  ),
  'cpu_r7_5700g' => const WorkloadNote(
    'CS2',
    '1080p 低画质接近 60 帧，交火时留意卡顿',
    '5700G 核显，1080p 低画质平均 61 帧，测试者同时指出低帧波动较大',
    [TestSource.ryzen8700g],
  ),
  'cpu_r5_5600g' => const WorkloadNote(
    '毁灭战士：永恒',
    '1080p 最低画质仍不足 60 帧，先降渲染分辨率',
    '5600G 核显，未超频，1080p 最低画质平均 46 帧\n\n这组旧版游戏测试只作设置起点',
    [TestSource.ryzen5600g],
  ),
  _ => null,
};
