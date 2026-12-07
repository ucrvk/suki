import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_shell.dart';
import 'app_theme.dart';
import 'services/app_font_loader.dart';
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
  await AppFontLoader.load();
  runApp(const BookingTestApp());
}

class BookingTestApp extends StatelessWidget {
  const BookingTestApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(Brightness.light),
      home: const AppShell(forceAllBookableForTest: true),
    );
  }
}
