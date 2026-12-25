import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:diy_helper/storage/settings_store.dart';
import 'package:diy_helper/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('无记录时默认跟随系统', () async {
    final store = SettingsStore();
    expect(await store.loadThemeMode(), ThemeMode.system);
  });

  test('保存并读取主题模式', () async {
    final store = SettingsStore();
    await store.saveThemeMode(ThemeMode.dark);
    expect(await store.loadThemeMode(), ThemeMode.dark);
    await store.saveThemeMode(ThemeMode.light);
    expect(await store.loadThemeMode(), ThemeMode.light);
  });

  test('主题模式与字符串映射', () {
    expect(SettingsStore.themeModeToName(ThemeMode.system), 'system');
    expect(SettingsStore.themeModeToName(ThemeMode.light), 'light');
    expect(SettingsStore.themeModeToName(ThemeMode.dark), 'dark');
    expect(SettingsStore.themeModeFromName(null), ThemeMode.system);
    expect(SettingsStore.themeModeFromName('dark'), ThemeMode.dark);
    expect(SettingsStore.themeModeFromName('bad'), ThemeMode.system);
  });

  test('无记录时主题色默认玫瑰粉', () async {
    final store = SettingsStore();
    expect((await store.loadSeed()).toARGB32(), kDefaultSeed.toARGB32());
  });

  test('保存并读取主题色', () async {
    final store = SettingsStore();
    await store.saveSeed(const Color(0xFF3B82F6));
    expect((await store.loadSeed()).toARGB32(), const Color(0xFF3B82F6).toARGB32());
  });

  test('系统主题色开关默认关，保存后可读回，且黑白单色主题在浅色黑/深色白正确切换', () async {
    final store = SettingsStore();
    expect(await store.loadUseSystemSeed(), false);
    await store.saveUseSystemSeed(true);
    expect(await store.loadUseSystemSeed(), true);

    final lightMono = buildLightTheme(monochrome: true);
    final darkMono = buildDarkTheme(monochrome: true);
    expect(lightMono.colorScheme.primary.computeLuminance(), lessThan(0.05));
    expect(darkMono.colorScheme.primary.computeLuminance(), greaterThan(0.90));
  });

  test('背景模糊默认关，保存后可读回', () async {
    final store = SettingsStore();
    expect(await store.loadBackgroundBlur(), false);
    await store.saveBackgroundBlur(true);
    expect(await store.loadBackgroundBlur(), true);
  });

  test('昵称默认与保存读取', () async {
    final store = SettingsStore();
    expect(await store.loadNickname(), SettingsStore.defaultNickname);
    await store.saveNickname('小明');
    expect(await store.loadNickname(), '小明');
  });
}
