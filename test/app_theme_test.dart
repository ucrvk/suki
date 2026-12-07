import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:suki/app_theme.dart';

String? themeFontFamily(ThemeData theme) => theme.textTheme.bodyMedium?.fontFamily;

void main() {
  group('buildAppTheme', () {
    test('默认模式使用 IceMoon 字体', () {
      final light = buildAppTheme(Brightness.light);
      final dark = buildAppTheme(Brightness.dark);

      expect(themeFontFamily(light), appFontFamily);
      expect(themeFontFamily(dark), appFontFamily);
    });

    test('快速模式不加载 IceMoon 字体（回退到默认字体）', () {
      final light = buildAppTheme(Brightness.light, fastMode: true);
      final dark = buildAppTheme(Brightness.dark, fastMode: true);

      expect(themeFontFamily(light), isNot(appFontFamily));
      expect(themeFontFamily(dark), isNot(appFontFamily));
    });
  });
}
