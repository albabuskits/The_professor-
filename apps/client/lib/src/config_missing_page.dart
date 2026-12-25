import 'package:flutter/material.dart';

/// Shown when the app is built without `SUPABASE_URL` / `SUPABASE_ANON_KEY`.
class ConfigMissingApp extends StatelessWidget {
  const ConfigMissingApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'The Professor — Client',
      home: Scaffold(
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                children: [
                  const Text('Supabase configuration required'),
                  const SizedBox(height: 12),
                  const Text(
                    'Build or run this app with your project URL and public anon key:',
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'flutter run -d linux --dart-define=SUPABASE_URL=https://<project>.supabase.co --dart-define=SUPABASE_ANON_KEY=<public-anon-key>',
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
