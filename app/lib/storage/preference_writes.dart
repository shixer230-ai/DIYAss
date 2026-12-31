import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

class LocalWriteException implements Exception {
  const LocalWriteException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 同一组键共用一个队列，一次只做本机读、改、写，避免跨页同时读取旧列表
class PreferenceQueue {
  Future<void>? _tail;

  Future<T> run<T>(FutureOr<T> Function(SharedPreferences prefs) action) async {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    try {
      if (previous != null) await previous;
      return await action(await SharedPreferences.getInstance());
    } finally {
      if (identical(_tail, done.future)) _tail = null;
      done.complete();
    }
  }
}

/// 平台确认写盘前，SharedPreferences 已经改动了内存缓存
/// 失败时仅恢复当前键，避免全局 reload 冲掉其他页面刚提交的值
Future<void> writeStringChecked(
  SharedPreferences prefs,
  String key,
  String? value,
  Exception failure,
) async {
  final previous = prefs.get(key);
  if (previous == value) return;
  // 某些旧键曾用其他类型存储，修复失败也要把它按原类型放回
  Future<bool> assign(Object? data) => switch (data) {
    null => prefs.remove(key),
    String text => prefs.setString(key, text),
    bool flag => prefs.setBool(key, flag),
    int number => prefs.setInt(key, number),
    double number => prefs.setDouble(key, number),
    List items => prefs.setStringList(key, items.cast<String>()),
    _ => throw failure,
  };
  try {
    if (await assign(value)) return;
  } catch (_) {
    // 平台既可能返回 false 也可能抛异常
  }
  try {
    await assign(previous);
  } catch (_) {
    // 即使设备仍不可写，缓存也已恢复为失败前的值
  }
  throw failure;
}
