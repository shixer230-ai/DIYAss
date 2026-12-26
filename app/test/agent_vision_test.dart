import 'dart:convert';
import 'dart:io';

import 'package:diy_helper/agent/agent_chat_models.dart';
import 'package:diy_helper/agent/agent_controller.dart';
import 'package:diy_helper/agent/agent_models.dart';
import 'package:diy_helper/data/hardware_catalog.dart';
import 'package:diy_helper/pages/build_agent_page.dart';
import 'package:diy_helper/storage/agent_chat_store.dart';
import 'package:diy_helper/storage/market_price_store.dart';
import 'package:diy_helper/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 1x1 合法 PNG 字节（满足 PNG 魔数且 Flutter Image.file 可正常解码）
final _kValidPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class _VisionMockGateway implements AgentCloudGateway, VisionAnalysisGateway {
  _VisionMockGateway({
    this.visionReply = '## 配置分析\n- **RTX 4060** 搭配 i5-12400F 兼容性正常。\n- 1080P 游戏流畅，电源留够 550W 即可。',
    this.isConfig = false,
    this.items = const [],
  });

  final String visionReply;
  final bool isConfig;
  final List<VisionConfigItem> items;
  final List<Map<String, dynamic>> calls = [];

  @override
  Future<({String content, TokenUsageRecord usage})> parseIntent({
    required String text,
    required Map<String, dynamic> context,
    required String sessionId,
  }) async =>
      (
        content: '{"i":"H","r":"收到"}',
        usage: const TokenUsageRecord(llmCalls: 1, totalTokens: 100),
      );

  @override
  Future<({String content, TokenUsageRecord usage})> explainPlan({
    required Map<String, dynamic> facts,
    required String sessionId,
  }) async =>
      (
        content: '{"why":"均衡","trade":""}',
        usage: const TokenUsageRecord(llmCalls: 1, totalTokens: 80),
      );

  @override
  Future<CloudQuotesResult> fetchQuotes({
    required List<Map<String, dynamic>> items,
    bool refresh = true,
    bool includeRamIndex = false,
  }) async =>
      const CloudQuotesResult();

  @override
  Future<
      ({
        String content,
        bool isConfig,
        List<VisionConfigItem> items,
        TokenUsageRecord usage,
        bool visionUsed,
      })> analyzeImages({
    required List<String> imageDataUrls,
    required String prompt,
    required Map<String, dynamic> context,
    required String sessionId,
    String ocrText = '',
    List<Map<String, dynamic>> detectedParts = const [],
  }) async {
    calls.add({
      'imageDataUrls': imageDataUrls,
      'prompt': prompt,
      'context': context,
      'ocrText': ocrText,
      'detectedParts': detectedParts,
    });
    return (
      content: visionReply,
      isConfig: isConfig,
      items: items,
      usage: const TokenUsageRecord(llmCalls: 1, totalTokens: 640),
      visionUsed: true,
    );
  }
}

void main() {
  late Directory tmpDir;
  late File pngFile;
  late File badFile;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('diyass_vision_test_');
    pngFile = File('${tmpDir.path}/sample.png')..writeAsBytesSync(_kValidPngBytes);
    badFile = File('${tmpDir.path}/fake.jpg')..writeAsStringSync('not an image payload');
  });

  tearDown(() async {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    if (await tmpDir.exists()) {
      try {
        await tmpDir.delete(recursive: true);
      } catch (_) {}
    }
  });

  group('AI 聊天图片上传分析端到端验证', () {
    test('handleImageMessage 校验魔数、匹配本地硬件库参考价、清洗文案并写入多轮上下文', () async {
      final gw = _VisionMockGateway();
      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: gw,
        now: DateTime(2026, 12, 26),
        persistMarketCache: false,
      );

      final res = await ctrl.handleImageMessage(
        imagePaths: [pngFile.path],
        text: '帮我看看这套配置坑不坑',
        session: AgentSessionState(sessionId: 'sess_vision_1'),
        ocrExtractor: (_) async => '配置清单 Intel i5-12400F + RTX 4060 8GB',
      );

      expect(gw.calls, hasLength(1));
      final call = gw.calls.first;
      expect((call['imageDataUrls'] as List).first, startsWith('data:image/png;base64,'));
      expect(call['prompt'], '帮我看看这套配置坑不坑');
      final parts = call['detectedParts'] as List<Map<String, dynamic>>;
      expect(parts.any((p) => '${p['model']}'.contains('12400F')), isTrue);
      expect(parts.any((p) => '${p['model']}'.contains('4060')), isTrue);

      // 清洗规则：去掉 Markdown ** / ## 与句尾句号
      expect(res.chatReply, isNotNull);
      expect(res.chatReply, isNot(contains('**')));
      expect(res.chatReply, isNot(contains('##')));
      expect(res.chatReply, isNot(contains('。')));
      expect(res.chatReply, contains('RTX 4060'));

      // 历史上下文应保留图片轮次摘要，便于后续追问
      expect(res.session.recentTurns.length, 2);
      expect(res.session.recentTurns.first.text, contains('[图片×1]'));
      // OCR 识别出 CPU + 显卡 2 个不同品类时，也应自动生成配置单并写入当前会话
      expect(res.importedSnapshots, hasLength(1));
      expect(res.importedSnapshots.first.plan['cpu']?.model, contains('12400F'));
      expect(res.importedSnapshots.first.plan['gpu']?.model, contains('4060'));
      expect(res.session.currentPlan, isNotNull);
    });

    test('图片返回结构化配置单时保留图内标价、补齐行情参考、校验兼容并支持纯非配置图不生成配置单', () async {
      final configGw = _VisionMockGateway(
        visionReply: '这套配置均衡实用，12400F 配 4060 流畅玩 1080P',
        isConfig: true,
        items: const [
          VisionConfigItem(category: 'CPU', brand: 'Intel', model: 'i5-12400F', price: 650, track: PriceTrack.tray),
          VisionConfigItem(category: '主板', brand: '微星', model: 'PRO B660M-G DDR4', price: 399),
          VisionConfigItem(category: '显卡', brand: 'NVIDIA', model: 'RTX 4060', price: 2199),
          VisionConfigItem(category: '内存', brand: '金百达', model: '银爵 DDR4-3600 32GB', price: 0),
          VisionConfigItem(category: '硬盘', brand: '宏碁', model: '掠夺者 GM7 1TB', price: 899),
        ],
      );
      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: configGw,
        now: DateTime(2026, 12, 26),
        persistMarketCache: false,
      );

      final res = await ctrl.handleImageMessage(
        imagePaths: [pngFile.path],
        text: '看看这套配置',
        session: AgentSessionState(sessionId: 'sess_vision_cfg'),
        ocrExtractor: (_) async => '',
      );
      expect(res.hasPlans, isTrue);
      expect(res.importedSnapshots, hasLength(1));
      final snap = res.importedSnapshots.first;
      expect(snap.label, '图内配置单');
      expect(snap.plan['cpu']?.price, 650);
      expect(snap.plan['gpu']?.price, 2199);
      expect(snap.plan.storages, hasLength(1));
      expect(snap.plan.storages.first.price, 899);
      // 图中未标价的内存自动补齐本地参考价
      expect(snap.plan['ram']?.price, greaterThan(0));
      expect(snap.partMeta['cpu']?.freshnessLabel, '图内标价');
      expect(snap.partMeta['cpu']?.track, PriceTrack.tray);
      expect(res.session.request.budget, snap.midTotalYuan);

      // 非配置单图片（如故障灯/走线特写）不应强行生成配置单
      final nonCfgCtrl = AgentController(
        library: kHardwareCatalog,
        gateway: _VisionMockGateway(
          visionReply: '这是主板 DRAM 故障灯亮起，建议断电重插内存条',
          isConfig: false,
          items: const [],
        ),
        persistMarketCache: false,
      );
      final nonCfgRes = await nonCfgCtrl.handleImageMessage(
        imagePaths: [pngFile.path],
        text: '帮我看看这个红灯啥意思',
        session: AgentSessionState(sessionId: 'sess_vision_led'),
        ocrExtractor: (_) async => 'DRAM',
      );
      expect(nonCfgRes.hasPlans, isFalse);
      expect(nonCfgRes.chatReply, contains('DRAM'));
    });

    test('直接粘贴文字配置单（0-Token）自动生成配置单卡片、提取行内标价并检测兼容冲突', () async {
      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: _VisionMockGateway(),
        now: DateTime(2026, 12, 26),
        persistMarketCache: false,
      );

      final res = await ctrl.handleMessage(
        text: '帮我看看这套配置行不行：\n'
            'CPU Intel i5-12400F 650元\n'
            '主板 微星 PRO B660M-G DDR4 399元\n'
            '显卡 RTX 4060 ¥2199\n'
            '内存 金百达 银爵 DDR4-3600 32GB 550元',
        session: AgentSessionState(sessionId: 'sess_text_cfg'),
        enableCloudQuotes: false,
      );
      expect(res.hasPlans, isTrue);
      expect(res.importedSnapshots, hasLength(1));
      expect(res.usage.llmCalls, 0);
      final snap = res.importedSnapshots.first;
      expect(snap.label, '识别配置单');
      expect(snap.plan['cpu']?.price, 650);
      expect(snap.plan['motherboard']?.price, 399);
      expect(snap.plan['gpu']?.price, 2199);
      expect(snap.plan['ram']?.price, 550);
      expect(snap.midTotalYuan, 650 + 399 + 2199 + 550);
      expect(res.session.currentPlan, isNotNull);
    });

    test('伪造的非图片文件在上传前被本地拦截', () async {
      final gw = _VisionMockGateway();
      final ctrl = AgentController(
        library: kHardwareCatalog,
        gateway: gw,
        persistMarketCache: false,
      );

      await expectLater(
        ctrl.handleImageMessage(
          imagePaths: [badFile.path],
          text: '分析一下',
          session: AgentSessionState(sessionId: 'sess_vision_bad'),
          ocrExtractor: (_) async => '',
        ),
        throwsA(isA<Exception>()),
      );
      expect(gw.calls, isEmpty);
    });

    test('云端同步剥离本地 imagePaths 仅传 imageCount，合并回本机时保留缩略图路径', () {
      final msg = AgentChatMessage(
        id: 'u_100',
        role: 'user',
        text: '看看显卡',
        imagePaths: [pngFile.path],
        imageCount: 1,
        createdAt: 1000,
      );
      final localJson = msg.toJson(includeLocalImages: true);
      final cloudJson = msg.toJson(includeLocalImages: false);
      expect(localJson['imagePaths'], [pngFile.path]);
      expect(localJson['imageCount'], 1);
      expect(cloudJson.containsKey('imagePaths'), isFalse);
      expect(cloudJson['imageCount'], 1);

      final localThread = AgentChatThread(
        id: 't_1',
        title: '看看显卡',
        createdAt: 1000,
        updatedAt: 1000,
        messages: [msg],
        session: AgentSessionState(sessionId: 't_1'),
      );
      final cloudThread = AgentChatThread.fromJson(
        localThread.toJson(includeLocalImages: false),
      ).copyWith(updatedAt: 2000);

      final merged = AgentChatStore.mergeWithCloud(
        local: [localThread],
        cloud: [cloudThread],
        pendingDeletes: const {},
      );
      expect(merged.merged.first.messages.first.imagePaths, [pngFile.path]);
      expect(merged.merged.first.messages.first.effectiveImageCount, 1);
    });

    testWidgets('BuildAgentPage 点击上传图片选图预览并发送完成分析', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await MarketPriceStore.instance.init(forceReload: true);

      final gw = _VisionMockGateway(
        visionReply: '这张图里的 RTX 4060 搭配 12400F 非常均衡，供电与电源都足够',
        isConfig: true,
        items: const [
          VisionConfigItem(category: 'CPU', brand: 'Intel', model: 'i5-12400F', price: 650),
          VisionConfigItem(category: '显卡', brand: 'NVIDIA', model: 'RTX 4060', price: 2199),
          VisionConfigItem(category: '主板', brand: '微星', model: 'PRO B660M-G DDR4', price: 399),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: buildLightTheme(transparentBackground: false),
          home: BuildAgentPage(
            gateway: gw,
            imagePicker: (source, maxCount) async => [pngFile.path],
            ocrExtractor: (_) async => 'RTX 4060',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 点击底部输入框内「上传图片」→ 弹出统一液态玻璃菜单 → 选择「从相册选择」
      await tester.tap(find.byTooltip('上传图片'));
      await tester.pumpAndSettle();
      expect(find.text('从相册选择'), findsOneWidget);
      expect(find.text('拍照上传'), findsOneWidget);

      await tester.tap(find.text('从相册选择'));
      await tester.pumpAndSettle();

      // 待发送预览条出现，带「移除图片」按钮
      expect(find.byTooltip('移除图片'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '帮我看看这张图');
      await tester.tap(find.byTooltip('发送'));
      for (var i = 0; i < 20 && gw.calls.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(gw.calls, hasLength(1));
      expect(find.text('帮我看看这张图'), findsOneWidget);
      expect(
        find.textContaining('RTX 4060 搭配 12400F 非常均衡'),
        findsOneWidget,
      );
      // 发送配置图后直接渲染配置单卡片与「采纳方案」按钮
      expect(find.text('图内配置单'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('采纳方案'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('采纳方案'), findsOneWidget);
      // 发送后草稿图片条清空
      expect(find.byTooltip('移除图片'), findsNothing);
    });
  });
}
