import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_authentication/professor_authentication.dart';
import 'package:professor_core/professor_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'src/app.dart';
import 'src/config_missing_page.dart';
import 'src/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final config = SupabaseConfig.fromEnvironment;
  if (!config.isConfigured) {
    runApp(const ProviderScope(child: ConfigMissingApp()));
    return;
  }
  await Supabase.initialize(url: config.url, anonKey: config.anonKey);

  var deviceId = '';
  try {
    final store = FlutterSecureKvStore();
    deviceId = (await store.read('client.device_id')) ?? '';
    if (deviceId.isEmpty) {
      deviceId = Uuid.v4();
      await store.write('client.device_id', deviceId);
    }
  } catch (_) {
    deviceId = Uuid.v4();
  }

  runApp(
    ProviderScope(
      overrides: [deviceIdProvider.overrideWithValue(deviceId)],
      child: const ProfessorClientApp(),
    ),
  );
}
