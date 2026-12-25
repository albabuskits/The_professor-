import 'package:professor_core/professor_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'errors.dart';
import 'models.dart';

/// Loads and updates the signed-in user's own profile row in `public.profiles`.
class ProfileService {
  ProfileService(this._client);

  final SupabaseClient _client;

  static const List<String> supportedLocales = ['ar', 'en'];
  static const List<String> supportedThemes = ['system', 'light', 'dark'];

  Future<AuthUser> loadCurrentUser() async {
    final user = _client.auth.currentUser;
    if (user == null) throw const AppFailure('SESSION_EXPIRED', 'Please sign in again');
    try {
      final row = await _client
          .from('profiles')
          .select('id, email, full_name, phone, avatar_url, locale, preferred_theme')
          .eq('id', user.id)
          .maybeSingle();
      return AuthUser.fromProfile(
        id: user.id,
        email: user.email,
        userMetadata: user.userMetadata,
        profile: row,
        emailConfirmed: user.emailConfirmedAt != null,
      );
    } on AppFailure {
      rethrow;
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }

  Future<AuthUser> updateProfile({
    String? fullName,
    String? phone,
    String? locale,
    String? preferredTheme,
  }) async {
    final user = _client.auth.currentUser;
    if (user == null) throw const AppFailure('SESSION_EXPIRED', 'Please sign in again');
    if (locale != null && !supportedLocales.contains(locale)) {
      throw const AppFailure('VALIDATION_FAILED', 'Unsupported language');
    }
    if (preferredTheme != null && !supportedThemes.contains(preferredTheme)) {
      throw const AppFailure('VALIDATION_FAILED', 'Unsupported theme');
    }
    final updates = <String, dynamic>{
      'id': user.id,
      if (user.email != null) 'email': user.email,
      if (fullName != null) 'full_name': fullName.trim(),
      if (phone != null) 'phone': phone.trim(),
      if (locale != null) 'locale': locale,
      if (preferredTheme != null) 'preferred_theme': preferredTheme,
    };
    if (updates.length <= (user.email == null ? 1 : 2)) return loadCurrentUser();
    try {
      await _client.from('profiles').upsert(updates, onConflict: 'id');
      return loadCurrentUser();
    } on AppFailure {
      rethrow;
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }
}
