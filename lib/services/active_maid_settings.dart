import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 「仅显示活跃店员」开关的持久化设置，默认关闭（显示全部）。
class ActiveMaidSettings {
  ActiveMaidSettings._();

  static const String key = 'active_maids_only';
  static final ValueNotifier<bool> enabledNotifier = ValueNotifier<bool>(false);
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    enabledNotifier.value = prefs.getBool(key) ?? false;
    _loaded = true;
  }

  static Future<void> setEnabled(bool enabled) async {
    enabledNotifier.value = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, enabled);
    _loaded = true;
  }
}
