import 'dart:developer' as dev;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// IceMoon 字体按需加载器。
///
/// 字体不能声明在 pubspec.yaml 的 `fonts:` 下——Flutter Web 会在启动时
/// 无条件下载 `fonts:` 中声明的全部字体（flutter/flutter#122282），
/// 12MB 的字体会拖慢首屏，快速模式也无法跳过。
/// 这里把字体作为普通 asset，仅在需要时通过 [FontLoader] 注册到引擎。
class AppFontLoader {
  AppFontLoader._();

  static const String fontFamily = 'IceMoon';

  /// 构建期开关：`--dart-define=NO_CUSTOM_FONT=true` 打包无字体版本。
  static const bool noCustomFont = bool.fromEnvironment('NO_CUSTOM_FONT');

  static const String _ttfAssetPath = 'assets/ICE_MOON_FONTS.ttf';
  static const String _woff2AssetPath = 'assets/ICE_MOON_FONTS.woff2';

  /// Web 端用 WOFF2：字形与原 TTF 完全相同，但体积从 12MB 降到 5.5MB。
  /// 原生端 FontLoader 不支持 WOFF2，继续使用原 TTF。
  static String get _assetPath => kIsWeb ? _woff2AssetPath : _ttfAssetPath;

  static bool _loaded = false;
  static bool get isLoaded => _loaded;

  /// 注册字体，使其可用于 TextStyle(fontFamily: 'IceMoon')。
  /// 重复调用是安全的；加载失败会被记录但不阻塞启动。
  static Future<void> load() async {
    if (_loaded || noCustomFont) return;
    try {
      final loader = FontLoader(fontFamily)
        ..addFont(rootBundle.load(_assetPath));
      await loader.load();
      _loaded = true;
    } catch (e, st) {
      dev.log(
        'Failed to load IceMoon font: $e',
        name: 'AppFontLoader',
        stackTrace: st,
      );
    }
  }
}
