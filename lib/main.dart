import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_shell.dart';
import 'app_theme.dart';
import 'services/active_maid_settings.dart';
import 'services/app_font_loader.dart';
import 'services/global_cache_refresh_service.dart';
import 'services/maid_content_cache_store.dart';
import 'services/queue_tab_settings.dart';
import 'services/supabase_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final userAgent = await SupabaseService.buildUserAgent();
  await Supabase.initialize(
    url: SupabaseService.supabaseUrl,
    publishableKey: SupabaseService.supabasePublishableKey,
    headers: {
      'apikey': SupabaseService.supabasePublishableKey,
      'User-Agent': userAgent,
    },
  );
  await MaidContentCacheStore.ensureInitialized();
  await QueueTabSettings.load();
  await ActiveMaidSettings.load();

  // Web 端 ?fast=1 跳过字体；原生端由 NO_CUSTOM_FONT 构建开关决定。
  final fastMode = kIsWeb
      ? Uri.base.queryParameters['fast'] == '1'
      : AppFontLoader.noCustomFont;
  if (!fastMode) {
    await AppFontLoader.load();
  }

  // 首帧前启动，但不阻塞启动：全局公共数据缓存只刷新一次。
  unawaited(GlobalCacheRefreshService.refreshOnLaunch());
  runApp(MainApp(fastMode: fastMode));
}

class MainApp extends StatelessWidget {
  const MainApp({super.key, this.fastMode = false});

  final bool fastMode;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.system,
      theme: buildAppTheme(Brightness.light, fastMode: fastMode),
      darkTheme: buildAppTheme(Brightness.dark, fastMode: fastMode),
      home: const AppShell(),
    );
  }
}
