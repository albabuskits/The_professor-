import 'package:flutter/material.dart';
import 'package:professor_design_system/professor_design_system.dart';

/// Shown when the app is built without `SUPABASE_URL` / `SUPABASE_ANON_KEY`.
/// No networking is attempted and nothing is faked.
class ConfigMissingApp extends StatelessWidget {
  const ConfigMissingApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'The Professor — Super Admin',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.system,
      home: const Scaffold(body: SafeArea(child: ConfigMissingPage())),
    );
  }
}

class ConfigMissingPage extends StatelessWidget {
  const ConfigMissingPage({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const AppBrandMark(icon: Icons.verified_user_rounded),
              const SizedBox(height: 28),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Supabase configuration required', style: textTheme.headlineSmall),
                    const SizedBox(height: 8),
                    Text(
                      'The Super Admin console is not connected to a backend yet. Build or run it with your project URL and public anon key:',
                      style: textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 16),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                      ),
                      child: SelectableText(
                        'flutter run -d linux \\\n'
                        '  --dart-define=SUPABASE_URL=https://<project>.supabase.co \\\n'
                        '  --dart-define=SUPABASE_ANON_KEY=<public-anon-key>',
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 13, height: 1.5),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text('Backend setup checklist', style: textTheme.titleMedium),
                    const SizedBox(height: 8),
                    const InfoRow(label: '1', value: 'Apply every migration in supabase/migrations to your project.'),
                    const InfoRow(label: '2', value: 'Create the first platform owner account through Supabase Auth.'),
                    const InfoRow(
                      label: '3',
                      value: "Run: select public.bootstrap_platform_admin('owner@example.com', 'owner');",
                    ),
                    const InfoRow(label: '4', value: 'Sign in here and enroll a TOTP authenticator (AAL2 is required).'),
                    const SizedBox(height: 8),
                    Text(
                      'Never embed the service_role key in a client build. Only SUPABASE_URL and the anon key are used.',
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text('THE PROFESSOR • Super Admin', style: textTheme.labelSmall),
            ],
          ),
        ),
      ),
    );
  }
}
