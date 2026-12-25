// 市场参考价与分层基准锚点表（由维护者查价整理，仅供冷启动与估算参考）
//
// 说明：
// - 价格随渠道、优惠券与行情波动，仅标注查价月份作为参考，不代表实时售价
// - 键格式统一为「品类|型号」，型号须与 hardware_catalog.dart 完全一致

/// 最近一次参考价更新月份（展示给用户，让参考时效透明可见）
const String kRefPriceDate = '2026.12';

/// 参考价采集基准日期（供 PriceEngine 按年龄衰减可信度上限）
final DateTime kRefPriceUpdatedAt = DateTime(2026, 12, 1);

/// 品类|型号 -> 市场参考价（元），覆盖入门到旗舰分层锚点（共 128 款）
const Map<String, double> kReferencePrices = {
  // ===== 方案 1：高端 Intel 游戏主机 =====
  'CPU|酷睿 i7-14700K': 2060,
  '显卡|GeForce RTX 4070 Super': 5899,
  '主板|MAG B760M MORTAR MAX WiFi DDR5': 955,
  '内存|FURY Beast DDR5-6000 32GB（16G×2）': 5249,
  '硬盘|990 PRO 1TB': 955,
  '电源|海韵 FOCUS GX-750 金牌全模组': 799,
  '机箱|联力 LANCOOL 216': 449,

  // ===== 方案 2：高端 AMD 游戏主机 =====
  'CPU|锐龙 7 7800X3D': 1799,
  '显卡|Radeon RX 7800 XT': 4079,
  '主板|MAG B650M MORTAR WiFi': 785,
  '内存|Trident Z5 RGB DDR5-6400 32GB（16G×2）': 3338,
  '硬盘|黑盘 SN850X 1TB': 1498,
  '电源|海盗船 RM850x 850W 金牌': 899,
  '机箱|联力 包豪斯 O11 Dynamic': 549,

  // ===== 方案 3：中端 Intel 主流主机 =====
  'CPU|酷睿 i5-13400F': 856,
  '显卡|GeForce RTX 4060': 2559,
  '主板|TUF GAMING B760M-PLUS WiFi D4': 515,
  '内存|FURY DDR4-3200 16GB（8G×2）': 1130,
  '硬盘|TiPlus7100 1TB': 1199,
  '电源|玄武 650K 金牌': 289,
  '机箱|乔思伯 D31 标准版': 266,

  // ===== 方案 4：中端 AMD 高性价比主机 =====
  'CPU|锐龙 5 5600': 638,
  '显卡|Radeon RX 6650 XT': 1699,
  '主板|TUF GAMING B550M-PLUS WiFi II': 641,
  '内存|银爵 DDR4-3600 32GB（16G×2）': 1415,
  '硬盘|Ti600 1TB': 976,
  '电源|玄武 500K 铜牌': 149,
  '机箱|九州风神 魔方110': 169,

  // ===== 方案 5：入门高性价比主机 =====
  'CPU|酷睿 i3-12100F': 400,
  '显卡|Radeon RX 6600': 1499,
  '主板|PRIME B760M-K DDR4': 452,
  '内存|天策 DDR4-3200 16GB（8G×2）': 580,
  '硬盘|Ti600 500GB': 479,
  '机箱|先马 平头哥M1': 129,

  // ===== 其他已查价型号 =====
  '硬盘|EXCERIA RC20 1TB': 2447,
  '硬盘|980 PRO 500GB': 1050,
  'CPU|锐龙 5 7500F': 566,
  'CPU|酷睿 i5-12400F': 794,
  '显卡|GeForce RTX 4060 Ti': 3099,

  // ===== 分层基准锚点：CPU（入门 / 核显 / 主流 / X3D / 旗舰）=====
  'CPU|酷睿 i3-12100': 560,
  'CPU|酷睿 i5-12400': 880,
  'CPU|酷睿 i5-12600KF': 999,
  'CPU|酷睿 i5-13600KF': 1249,
  'CPU|酷睿 i5-14400F': 929,
  'CPU|酷睿 i5-14600KF': 1349,
  'CPU|酷睿 i7-14700KF': 1949,
  'CPU|酷睿 i9-14900K': 2999,
  'CPU|酷睿 Ultra 5 245KF': 1499,
  'CPU|酷睿 Ultra 7 265K': 2299,
  'CPU|酷睿 Ultra 9 285K': 3999,
  'CPU|锐龙 5 5500': 469,
  'CPU|锐龙 5 5600G': 659,
  'CPU|锐龙 7 5700X': 849,
  'CPU|锐龙 7 5700X3D': 1299,
  'CPU|锐龙 5 7600': 1049,
  'CPU|锐龙 7 7700': 1399,
  'CPU|锐龙 5 8600G': 1149,
  'CPU|锐龙 7 8700G': 1699,
  'CPU|锐龙 5 9600X': 1299,
  'CPU|锐龙 7 9700X': 1799,
  'CPU|锐龙 7 9800X3D': 3199,
  'CPU|锐龙 9 9900X': 2599,
  'CPU|锐龙 9 9950X': 3699,
  'CPU|锐龙 9 9950X3D': 4999,

  // ===== 分层基准锚点：显卡（入门 / 甜品 / 2K / 4K / 旗舰）=====
  '显卡|Arc A380 6GB': 849,
  '显卡|Radeon RX 6500 XT': 1049,
  '显卡|Arc A580 8GB': 1349,
  '显卡|GeForce RTX 3050': 1499,
  '显卡|GeForce RTX 3060': 1899,
  '显卡|GeForce RTX 4070': 4299,
  '显卡|GeForce RTX 4070 Ti Super': 6499,
  '显卡|GeForce RTX 4080 Super': 8299,
  '显卡|GeForce RTX 4090 D': 13999,
  '显卡|GeForce RTX 5050': 1899,
  '显卡|GeForce RTX 5060': 2499,
  '显卡|GeForce RTX 5060 Ti 8GB': 3199,
  '显卡|GeForce RTX 5060 Ti': 3599,
  '显卡|GeForce RTX 5070': 4599,
  '显卡|GeForce RTX 5070 Ti': 6299,
  '显卡|GeForce RTX 5080': 8299,
  '显卡|GeForce RTX 5090 D': 16499,
  '显卡|GeForce RTX 5090': 18999,
  '显卡|Radeon RX 6750 GRE': 2199,
  '显卡|Radeon RX 7600': 1899,
  '显卡|Radeon RX 7700 XT': 3199,
  '显卡|Radeon RX 7900 GRE': 4299,
  '显卡|Radeon RX 7900 XT': 5299,
  '显卡|Radeon RX 7900 XTX': 6999,
  '显卡|Radeon RX 9060 XT 8GB': 2499,
  '显卡|Radeon RX 9060 XT 16GB': 2899,
  '显卡|Radeon RX 9070 GRE': 3999,
  '显卡|Radeon RX 9070': 4499,
  '显卡|Radeon RX 9070 XT': 4999,
  '显卡|Arc B570 10GB': 1699,
  '显卡|Arc B580 12GB': 1999,

  // ===== 分层基准锚点：主板（AM4 / AM5 / LGA1700 / LGA1851）=====
  '主板|PRO B660M-G DDR4': 399,
  '主板|MAG B550M MORTAR WiFi': 699,
  '主板|B650M AORUS ELITE AX': 949,
  '主板|TUF GAMING B650-PLUS WiFi': 1099,
  '主板|TUF GAMING B850M-PLUS WiFi': 1199,
  '主板|MAG B850M MORTAR WiFi': 1299,
  '主板|MAG X870 TOMAHAWK WiFi': 1999,
  '主板|PRO Z790-A MAX WiFi': 1399,
  '主板|ROG STRIX Z790-A GAMING WiFi': 1899,
  '主板|MAG B860M MORTAR WiFi': 1249,
  '主板|MAG Z890 TOMAHAWK WiFi': 1999,

  // ===== 分层基准锚点：内存（按 2026.12 涨价后行情校准，覆盖 DDR4 / DDR5 主流容量）=====
  '内存|天策 DDR4-3200 8GB（8G×1）': 319,
  '内存|FURY DDR4-3200 16GB（16G×1）': 649,
  '内存|铂胜 DDR4-3600 16GB（8G×2）': 699,
  '内存|铂胜 DDR4-3200 32GB（32G×1）': 1299,
  '内存|FURY DDR4-3200 64GB（32G×2）': 2399,
  '内存|FURY Beast DDR5-6000 16GB（16G×1）': 899,
  '内存|黑爵 DDR5-6800 32GB（16G×2）': 1699,
  '内存|Trident Z5 DDR5-6000 32GB（32G×1）': 1799,
  '内存|Vengeance DDR5-5600 32GB（16G×2）': 1999,
  '内存|FURY Beast DDR5-6400 32GB（16G×2）': 2399,
  '内存|Vengeance DDR5-7200 32GB（16G×2）': 2599,
  '内存|Trident Z5 RGB DDR5-7200 32GB（16G×2）': 2899,
  '内存|黑爵 DDR5-6000 48GB（24G×2）': 2499,
  '内存|Vengeance DDR5-6000 96GB（48G×2）': 4599,

  // ===== 分层基准锚点：硬盘（500GB / 1TB / 2TB / 4TB）=====
  '硬盘|NV2 500GB': 289,
  '硬盘|NV2 1TB': 449,
  '硬盘|掠夺者 GM7 1TB': 529,
  '硬盘|Ti600 2TB': 899,
  '硬盘|NV2 2TB': 799,
  '硬盘|TiPlus7100 2TB': 1099,
  '硬盘|990 PRO 2TB': 1499,
  '硬盘|黑盘 SN850X 2TB': 1399,
  '硬盘|990 PRO 4TB': 2699,

  // ===== 分层基准锚点：电源（500W ~ 1300W）=====
  '电源|安钛克 NE650M 650W 金牌': 349,
  '电源|酷冷至尊 MWE 750W 金牌': 469,
  '电源|玄武 850K 金牌': 399,
  '电源|长城 巨龙 850W 金牌': 499,
  '电源|海韵 FOCUS GX-850 金牌全模组': 899,
  '电源|ROG STRIX 1000W 金牌全模组': 1299,
  '电源|ROG STRIX 1200W 金牌全模组': 1599,
  '电源|振华 LEADEX VII 1300W 金牌全模组': 1699,

  // ===== 分层基准锚点：机箱（M-ATX / ATX / ITX / 海景房）=====
  '机箱|乔思伯 D31 Mesh': 279,
  '机箱|先马 趣造 I\'m': 199,
  '机箱|联力 A3-mATX 迷你': 399,
  '机箱|海盗船 4000D Airflow': 529,
  '机箱|九州风神 CH560 中塔': 399,
  '机箱|恩杰 H7 Flow 中塔': 699,

  // ===== 垃圾佬 / 二手淘金行情锚点（仅在垃圾佬模式或 ≤1800 元预算下启用）=====
  'CPU|酷睿 i5-3470': 25,
  'CPU|酷睿 i5-4590': 38,
  'CPU|至强 E5-2666 V3': 45,
  'CPU|至强 E3-1230 V3': 48,
  'CPU|至强 E3-1231 V3': 55,
  'CPU|至强 E5-2680 V4': 65,
  'CPU|至强 E5-2678 V3': 75,
  'CPU|酷睿 i7-4790K': 165,
  'CPU|锐龙 5 2600': 165,
  'CPU|至强 E5-2696 V3': 185,
  '主板|H61M-P31': 55,
  '主板|P8B75-M LE': 68,
  '主板|B85M-G': 75,
  '主板|GA-B85M-D3H': 85,
  '主板|X99-8M-F（寨板）': 165,
  '主板|X99-A': 245,
  '内存|骇客神条 DDR3-1600 8GB（4G×2）': 32,
  '内存|Ripjaws X DDR3-2133 16GB（8G×2）': 75,
  '内存|DDR4-2133 ECC 16GB（服务器拆机）': 65,
  '显卡|Radeon RX 460': 85,
  '显卡|GeForce GTX 950': 90,
  '显卡|GeForce GTX 960': 115,
  '显卡|Radeon RX 470': 115,
  '显卡|Radeon RX 570': 145,
  '显卡|GeForce GTX 1050 Ti': 155,
  '显卡|GeForce GTX 1060 3GB': 175,
  '显卡|Radeon RX 580': 185,
  '显卡|GeForce GTX 1060 6GB': 255,
  '显卡|GeForce GTX 1650 Super': 345,
  '显卡|Radeon RX Vega 56': 450,
  '显卡|GeForce GTX 1070': 480,
  '显卡|GeForce GTX 1660 Super': 485,
  '显卡|Radeon RX Vega 64': 550,
  '显卡|GeForce RTX 2060': 599,
  '显卡|Radeon RX 5700': 650,
  '显卡|GeForce GTX 1080': 650,
  '硬盘|二手清仓 128GB SATA 固态': 28,
  '硬盘|二手清仓 256GB SATA 固态': 55,
  '电源|二手拆机 400W 额定电源（淘金）': 45,
  '电源|二手拆机 500W 额定电源（淘金）': 68,
  '机箱|开放式裸机鞋盒架（淘金）': 10,
  '机箱|二手铁皮 M-ATX 机箱（淘金）': 25,
};

/// 按品类与型号查市场参考价；未收录返回 null
double? lookupReferencePrice(String category, String model) {
  return kReferencePrices['${category.trim()}|${model.trim()}'];
}
