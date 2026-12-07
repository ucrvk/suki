import 'package:flutter/material.dart';

import 'services/app_font_loader.dart';

const String appFontFamily = AppFontLoader.fontFamily;

/// 应用主题（亮 / 暗各一份）。
///
/// [fastMode] 为 Web 端快速模式：字体未注册，改用 Flutter 默认字体
/// （系统默认字体栈）。正常模式下 IceMoon 已在 runApp 前由
/// [AppFontLoader] 注册，这里才按名字引用它。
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
