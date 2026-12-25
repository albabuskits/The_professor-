import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_authentication/professor_authentication.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'src/app.dart';
import 'src/pages/config_missing_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final config = SupabaseConfig.fromEnvironment;
  if (!config.isConfigured) {
    runApp(const ProviderScope(child: ConfigMissingApp()));
    return;
  }
  await Supabase.initialize(url: config.url, anonKey: config.anonKey);
  runApp(const ProviderScope(child: SuperAdminApp()));
}
