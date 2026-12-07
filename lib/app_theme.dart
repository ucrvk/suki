import 'package:flutter/material.dart';

const String appFontFamily = 'IceMoon';

/// 应用主题（亮 / 暗各一份）。
///
/// [fastMode] 为 Web 端快速模式：不加载 12MB 的 IceMoon 字体，
/// 改用 Flutter 默认字体（系统默认字体栈）。
ThemeData buildAppTheme(Brightness brightness, {bool fastMode = false}) {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFFFF5DAF),
    brightness: brightness,
  );

  return ThemeData(
    scaffoldBackgroundColor: brightness == Brightness.dark
        ? const Color(0xFF141218)
        : const Color(0xFFF3EFF5),
    colorScheme: scheme,
    useMaterial3: true,
    fontFamily: fastMode ? null : appFontFamily,
  );
}
