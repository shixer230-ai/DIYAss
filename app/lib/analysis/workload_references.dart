typedef Reading = (double average, double percentile1);

enum TestSource {
  cs2(
    'ComputerBase 2024-04',
    'https://www.computerbase.de/artikel/gaming/counter-strike-2-benchmark-test.87904/',
  ),
  wukong2024(
    'ComputerBase 2024-08',
    'https://www.computerbase.de/artikel/gaming/black-myth-wukong-benchmark-test.89281/seite-3',
  ),
  wukong2025(
    'ComputerBase 2025-06',
    'https://www.computerbase.de/artikel/grafikkarten/radeon-rx-9060-xt-test.92929/seite-3',
  ),
  bench2025(
    '测试平台与画质',
    'https://www.computerbase.de/artikel/grafikkarten/nvidia-geforce-amd-radeon-benchmark-test-2025.90695/',
  ),
  cyberpunk2026(
    'ComputerBase 2026',
    'https://www.computerbase.de/artikel/grafikkarten/nvidia-geforce-amd-radeon-benchmark-test-2026.97097/seite-5',
  ),
  bench2026(
    '画质与光追设置',
    'https://www.computerbase.de/artikel/grafikkarten/nvidia-geforce-amd-radeon-benchmark-test-2026.97097/',
  ),
  battlefield(
    'TechSpot 2025-10',
    'https://www.techspot.com/review/3042-battlefield-6-benchmark/',
  ),
  wukongNative(
    'TechSpot 2024-08',
    'https://www.techspot.com/review/2883-black-myth-wukong-benchmark/',
  ),
  ryzen8700g(
    'TechSpot 2024-01',
    'https://www.techspot.com/review/2796-amd-ryzen-8700g/',
  ),
  ryzen5600g(
    'TechSpot 2021-08',
    'https://www.techspot.com/review/2302-amd-ryzen-5600g/',
  ),
  lows(
    'GamersNexus 帧率解读',
    'https://gamersnexus.net/site-news/2513-testing-methodology-explained-1percent-lows-and-delta-t',
  ),
  scaling(
    'TechSpot 处理器对比',
    'https://www.techspot.com/review/3017-ryzen-9800x3d-vs-7600x-cpu-scaling/',
  ),
  horizon(
    'PlayStation 配置表',
    'https://www.playstation.com/en-ie/games/horizon-forbidden-west/pc/',
  ),
  ghost(
    'PlayStation 配置表',
    'https://www.playstation.com/en-au/support/games/ghost-of-tsushima-pc/',
  ),
  premiere(
    'Adobe 硬件建议',
    'https://helpx.adobe.com/premiere/desktop/get-started/technical-requirements/adobe-premiere-pro-technical-requirements.html',
  ),
  blender('Blender 硬件建议', 'https://www.blender.org/download/requirements/'),
  lightroom(
    'Adobe 照片处理建议',
    'https://helpx.adobe.com/lightroom/desktop/introduction/system-requirements.html',
  ),
  riot('拳头游戏配置表', 'https://playvalorant.com/en-us/specs/');

  const TestSource(this.label, this.url);
  final String label;
  final String url;
}

// 同一行只比较同一平台、同一游戏版本的数据，键包含桌面芯片和显存容量
class LabTest {
  final String game;
  final String platform;
  final TestSource source;
  final TestSource? settings;
  final int goal;
  final List<(String, Map<String, Reading>)> modes;
  const LabTest(
    this.game,
    this.platform,
    this.source,
    this.goal,
    this.modes, {
    this.settings,
  });
}

const labTests = [
  LabTest('CS2', '7950X3D，远古遗迹烟雾交火回放', TestSource.cs2, 144, [
    ('1080p 中画质', _csMedium),
    ('1080p 极高，8× MSAA', _csFhd),
    ('1440p 极高，8× MSAA', _csQhd),
  ]),
  LabTest('赛博朋克 2077', '9800X3D，1440p，关闭帧生成', TestSource.cyberpunk2026, 60, [
    ('超级画质，关闭光追', _nightCity),
    ('超级光追', _nightCityRt),
  ], settings: TestSource.bench2026),
  LabTest('黑神话：悟空', '7950X3D，蛇径实机，影视级，关闭全景光追', TestSource.wukong2024, 60, [
    ('1080p 质量档超分', _wukongFhd),
    ('1440p 平衡档超分', _wukongQhd),
  ]),
  LabTest('黑神话：悟空', '9800X3D，影视级，质量档超分', TestSource.wukong2025, 60, [
    ('1080p', _wukongQualityFhd),
    ('1440p', _wukongQualityQhd),
  ], settings: TestSource.bench2025),
];

const _csFhd = <String, Reading>{
  'gtx1660super/6': (98.3, 66.7),
  'rtx3060ti/8': (176.3, 125.1),
  'rtx4060/8': (157.4, 110.8),
  'rtx4070/12': (234.1, 162.6),
  'rtx4070super/12': (282.9, 198.2),
  'rtx4070tisuper/16': (330.5, 221.8),
  'rtx4080super/16': (365.9, 235),
  'rtx4090/24': (395.7, 276.6),
  'rx6600/8': (103.1, 69.8),
  'rx6650xt/8': (127, 88.2),
  'rx6700xt/12': (157.5, 106.2),
  'rx7600/8': (120.2, 88.6),
  'rx7700xt/12': (183.1, 131.9),
  'rx7800xt/16': (228, 161.1),
  'rx7900gre/16': (239.9, 172),
  'rx7900xt/20': (300.4, 211.2),
  'rx7900xtx/24': (347.8, 245.4),
};

const _csMedium = <String, Reading>{
  'gtx1660super/6': (261.1, 132),
  'rtx4060/8': (433.9, 299.8),
  'rx6600/8': (342.5, 250.8),
  'rx6650xt/8': (409.1, 297.2),
  'rx7600/8': (380.8, 292.1),
};

const _csQhd = <String, Reading>{
  'rtx4070/12': (157.4, 114.3),
  'rtx4070super/12': (187.1, 130.9),
  'rtx4070tisuper/16': (222.5, 156.2),
  'rtx4080super/16': (258.8, 169.9),
  'rtx4090/24': (350.6, 210.7),
  'rx7700xt/12': (114.9, 86.4),
  'rx7800xt/16': (149.5, 112.5),
  'rx7900gre/16': (154.1, 115.3),
  'rx7900xt/20': (199.7, 144.7),
  'rx7900xtx/24': (243.8, 176.2),
};

const _wukongFhd = <String, Reading>{
  'rtx3060ti/8': (37.6, 30.6),
  'rtx4060/8': (35.7, 29.4),
  'rtx4070/12': (53.2, 42),
  'rtx4070super/12': (64.7, 51.5),
  'rtx4070tisuper/16': (73.3, 58),
  'rtx4080super/16': (83.8, 68),
  'rtx4090/24': (99.4, 79.9),
  'rx6650xt/8': (27.1, 22.6),
  'rx6700xt/12': (32.1, 27.4),
  'rx7600/8': (29.6, 23.4),
  'rx7700xt/12': (43.1, 36.9),
  'rx7800xt/16': (48.4, 40.8),
  'rx7900gre/16': (53.2, 45.3),
  'rx7900xt/20': (65.5, 53.3),
  'rx7900xtx/24': (72.7, 58.3),
};

const _wukongQhd = <String, Reading>{
  'rtx4070/12': (48.7, 40.1),
  'rtx4070super/12': (59, 48.5),
  'rtx4070tisuper/16': (67, 55.3),
  'rtx4080super/16': (76.9, 59.4),
  'rtx4090/24': (91.9, 70.1),
  'rx7800xt/16': (46.1, 38.8),
  'rx7900gre/16': (51, 43.6),
  'rx7900xt/20': (61.5, 52.5),
  'rx7900xtx/24': (68.7, 57.2),
};

const _wukongQualityFhd = <String, Reading>{
  'rtx5060/8': (31.7, 26.9),
  'rtx5060ti/8': (37.2, 31.5),
  'rtx5060ti/16': (38.7, 32.5),
  'rx9060xt/16': (33, 28.4),
  'arcb580/12': (21.3, 19.1),
  'rtx4060ti/8': (32.9, 28.7),
};

const _wukongQualityQhd = <String, Reading>{
  'rtx5060/8': (27.1, 23.3),
  'rtx5060ti/8': (32, 27.2),
  'rtx5060ti/16': (32.8, 28),
  'rx9060xt/16': (28.1, 24.5),
  'arcb580/12': (18.6, 16.7),
  'rtx4060ti/8': (28.2, 24.3),
  'rtx5070/12': (43.2, 35.9),
  'rtx5070ti/16': (48.9, 41.8),
  'rtx5080/16': (54.7, 47.3),
  'rtx5090/32': (71.6, 61.7),
  'rx9070/16': (40.1, 34.5),
  'rx9070xt/16': (45.3, 39.3),
};

const _nightCity = <String, Reading>{
  'rtx4060/8': (47.2, 43.6),
  'rtx4070/12': (78, 68.6),
  'rtx4090/24': (149.3, 119.4),
  'rtx5060ti/16': (77, 69.2),
  'rtx5070/12': (108.5, 95.4),
  'rtx5070ti/16': (124.6, 107.8),
  'rtx5080/16': (143.1, 123.7),
  'rtx5090/32': (202.6, 155.2),
  'rx7600/8': (55.3, 48.8),
  'rx7800xt/16': (94.9, 80.7),
  'rx9060xt/16': (72.3, 60.6),
  'rx9070/16': (109.4, 89.6),
  'rx9070xt/16': (120.4, 97.9),
  'rx9070gre/12': (94.3, 77.1),
  'arcb580/12': (66, 59),
};

const _nightCityRt = <String, Reading>{
  'rtx4060/8': (25.5, 13.5),
  'rtx4070/12': (58.1, 51.8),
  'rtx4090/24': (115.5, 95.5),
  'rtx5060ti/16': (51, 45.4),
  'rtx5070/12': (68.1, 60),
  'rtx5070ti/16': (87.5, 74.4),
  'rtx5080/16': (97.7, 82.7),
  'rtx5090/32': (140.2, 114.7),
  'rx7600/8': (13, 10.6),
  'rx7800xt/16': (41.3, 35.2),
  'rx9060xt/16': (43.6, 38.3),
  'rx9070/16': (63.6, 53.5),
  'rx9070xt/16': (73.5, 62.5),
  'rx9070gre/12': (57.9, 50.1),
  'arcb580/12': (36.9, 33.8),
};
