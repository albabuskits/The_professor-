/// Supabase connection settings supplied at build time with
/// `--dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...`.
///
/// Only the public anon key belongs in the client. Service-role keys must
/// never be shipped in any Flutter binary.
class SupabaseConfig {
  const SupabaseConfig({required this.url, required this.anonKey});

  static const String _envUrl = String.fromEnvironment('SUPABASE_URL');
  static const String _envAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  static const SupabaseConfig fromEnvironment = SupabaseConfig(url: _envUrl, anonKey: _envAnonKey);

  final String url;
  final String anonKey;

  bool get isConfigured {
    final uri = Uri.tryParse(url);
    return url.isNotEmpty && anonKey.isNotEmpty && uri != null && uri.hasScheme && uri.host.isNotEmpty;
  }

  SupabaseConfig copyWith({String? url, String? anonKey}) => SupabaseConfig(url: url ?? this.url, anonKey: anonKey ?? this.anonKey);

  @override
  String toString() => 'SupabaseConfig(url: $url, configured: $isConfigured)';
}
