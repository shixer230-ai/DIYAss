import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:diy_helper/main.dart';

void main() {
  testWidgets('首页默认进入整机方案并展示图片导入与预设方案', (WidgetTester tester) async {
    // 用内存 mock 替代真实的本地存储，避免测试环境缺插件报错
    SharedPreferences.setMockInitialValues({});

    await tester.pumpWidget(const DiyAssApp());
    await tester.pumpAndSettle();

    // 默认停在「整机方案」，重点展示 AI 装机主入口、次级工具行与我的方案区
    expect(find.text('AI 装机'), findsOneWidget);
    expect(find.text('图片导入'), findsOneWidget);
    expect(find.text('我的方案'), findsOneWidget);
    expect(find.text('高端 Intel 游戏主机'), findsOneWidget);
  });
}
