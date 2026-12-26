import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_authentication/professor_authentication.dart';
import 'package:professor_core/professor_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin_gateway.dart';
import 'admin_service.dart';

/// Build-time Supabase configuration (`--dart-define=SUPABASE_URL=...`).
final supabaseConfigProvider = Provider<SupabaseConfig>((ref) => SupabaseConfig.fromEnvironment);

/// Initialised Supabase client. Overridden in tests with a fake gateway.
final supabaseClientProvider = Provider<SupabaseClient>((ref) => Supabase.instance.client);

/// Secure key/value storage (last email, UI preferences).
final secureStoreProvider = Provider<SecureKvStore>((ref) => FlutterSecureKvStore());

final authServiceProvider = Provider<AuthService>((ref) {
  final client = ref.watch(supabaseClientProvider);
  return AuthService(gateway: SupabaseAuthGateway(client), store: ref.watch(secureStoreProvider));
});

final adminGatewayProvider = Provider<AdminGateway>((ref) => SupabaseAdminGateway(ref.watch(supabaseClientProvider)));

final adminServiceProvider = Provider<AdminService>((ref) => AdminService(
      gateway: ref.watch(adminGatewayProvider),
      auth: ref.watch(authServiceProvider),
    ));

// ---------------------------------------------------------------------------
// UI preferences (language + theme) persisted in secure storage
// ---------------------------------------------------------------------------
class UiPrefs {
  const UiPrefs({this.language = 'ar', this.themeMode = ThemeMode.system});

  final String language;
  final ThemeMode themeMode;

  UiPrefs copyWith({String? language, ThemeMode? themeMode}) =>
      UiPrefs(language: language ?? this.language, themeMode: themeMode ?? this.themeMode);
}

class UiPrefsNotifier extends StateNotifier<UiPrefs> {
  UiPrefsNotifier(this._store) : super(const UiPrefs()) {
    _load();
  }

  final SecureKvStore _store;

  static const String languageKey = 'superadmin.locale';
  static const String themeKey = 'superadmin.theme';

  Future<void> _load() async {
    try {
      final language = await _store.read(languageKey);
      final theme = await _store.read(themeKey);
      if (!mounted) return;
      state = UiPrefs(
        language: language == 'en' || language == 'ar' ? language! : state.language,
        themeMode: _parseTheme(theme) ?? state.themeMode,
      );
    } catch (_) {
      // Preference storage is best-effort; defaults remain in effect.
    }
  }

  static ThemeMode? _parseTheme(String? raw) {
    switch (raw) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      case 'system':
        return ThemeMode.system;
      default:
        return null;
    }
  }

  static String _themeName(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return 'light';
      case ThemeMode.dark:
        return 'dark';
      case ThemeMode.system:
        return 'system';
    }
  }

  Future<void> setLanguage(String language) async {
    if (language != 'en' && language != 'ar') return;
    state = state.copyWith(language: language);
    try {
      await _store.write(languageKey, language);
    } catch (_) {}
  }

  Future<void> toggleLanguage() => setLanguage(state.language == 'ar' ? 'en' : 'ar');

  Future<void> setThemeMode(ThemeMode mode) async {
    state = state.copyWith(themeMode: mode);
    try {
      await _store.write(themeKey, _themeName(mode));
    } catch (_) {}
  }

  Future<void> toggleTheme(Brightness currentBrightness) =>
      setThemeMode(currentBrightness == Brightness.dark ? ThemeMode.light : ThemeMode.dark);
}

final uiPrefsProvider = StateNotifierProvider<UiPrefsNotifier, UiPrefs>((ref) => UiPrefsNotifier(ref.watch(secureStoreProvider)));

// ---------------------------------------------------------------------------
// Super Admin session state machine
// ---------------------------------------------------------------------------
enum AdminStage { loading, signedOut, mfaChallenge, mfaSetup, authorized, forbidden }

class AdminSessionState {
  const AdminSessionState({
    this.stage = AdminStage.loading,
    this.user,
    this.factors = const [],
    this.enrollment,
    this.error,
    this.busy = false,
  });

  final AdminStage stage;
  final AppUser? user;
  final List<MfaFactor> factors;
  final MfaEnrollment? enrollment;
  final String? error;
  final bool busy;

  bool get isAuthorized => stage == AdminStage.authorized;

  AdminSessionState copyWith({
    AdminStage? stage,
    AppUser? user,
    List<MfaFactor>? factors,
    MfaEnrollment? enrollment,
    String? error,
    bool clearError = false,
    bool clearEnrollment = false,
    bool? busy,
  }) =>
      AdminSessionState(
        stage: stage ?? this.stage,
        user: user ?? this.user,
        factors: factors ?? this.factors,
        enrollment: clearEnrollment ? null : (enrollment ?? this.enrollment),
        error: clearError ? null : (error ?? this.error),
        busy: busy ?? this.busy,
      );
}

class AdminSessionNotifier extends StateNotifier<AdminSessionState> {
  AdminSessionNotifier(this._service) : super(const AdminSessionState()) {
    init();
  }

  final AdminService _service;

  Future<void> init() async {
    if (_service.auth.currentUser == null) {
      state = const AdminSessionState(stage: AdminStage.signedOut);
      return;
    }
    await _resolve();
  }

  Future<void> _resolve() async {
    state = state.copyWith(busy: true, clearError: true, user: _service.auth.currentUser);
    try {
      final access = await _service.resolveAccess();
      if (!mounted) return;
      switch (access) {
        case AdminAccess.authorized:
          state = AdminSessionState(stage: AdminStage.authorized, user: _service.auth.currentUser);
        case AdminAccess.forbidden:
          state = AdminSessionState(stage: AdminStage.forbidden, user: _service.auth.currentUser);
        case AdminAccess.mfaChallenge:
          final factors = await _service.auth.verifiedFactors();
          if (!mounted) return;
          state = AdminSessionState(
            stage: AdminStage.mfaChallenge,
            user: _service.auth.currentUser,
            factors: factors,
          );
        case AdminAccess.mfaSetup:
          final enrollment = await _service.auth.beginTotpEnrollment(friendlyName: 'Super Admin');
          if (!mounted) return;
          state = AdminSessionState(
            stage: AdminStage.mfaSetup,
            user: _service.auth.currentUser,
            enrollment: enrollment,
          );
      }
    } catch (error) {
      if (!mounted) return;
      final failure = ErrorMapper.map(error);
      final msg = failure.message.toLowerCase();
      // Stale session errors should not confuse the user on the login screen.
      // Silently sign out and show a clean signed-out state instead.
      if (msg.contains('verification code') ||
          msg.contains('invalid or expired') ||
          msg.contains('session expired') ||
          msg.contains('refresh token')) {
        try {
          await _service.auth.signOut();
        } catch (_) {
          // Best-effort cleanup.
        }
        if (!mounted) return;
        state = const AdminSessionState(stage: AdminStage.signedOut);
        return;
      }
      state = AdminSessionState(stage: AdminStage.signedOut, error: failure.message, user: _service.auth.currentUser);
    }
  }

  Future<void> signIn({required String email, required String password}) async {
    state = state.copyWith(busy: true, clearError: true);
    try {
      // Clear any stale session before signing in with fresh credentials.
      if (_service.auth.currentUser != null) {
        try {
          await _service.auth.signOut();
        } catch (_) {
          // Best-effort cleanup of expired session.
        }
      }
      await _service.auth.signIn(email: email, password: password);
      if (!mounted) return;
      await _resolve();
    } catch (error) {
      if (!mounted) return;
      final failure = ErrorMapper.map(error);
      state = AdminSessionState(stage: AdminStage.signedOut, error: failure.message);
    }
  }

  Future<void> verifyMfa(String code) async {
    if (state.busy) return;
    state = state.copyWith(busy: true, clearError: true);
    try {
      final factors = await _service.auth.verifiedFactors();
      if (factors.isEmpty) {
        final enrollment = await _service.auth.beginTotpEnrollment(friendlyName: 'Super Admin');
        if (!mounted) return;
        state = AdminSessionState(
          stage: AdminStage.mfaSetup,
          user: _service.auth.currentUser,
          enrollment: enrollment,
        );
        return;
      }
      await _service.auth.verifyTotp(factorId: factors.first.id, code: code);
      final access = await _service.resolveAccess();
      if (!mounted) return;
      state = AdminSessionState(
        stage: access == AdminAccess.authorized ? AdminStage.authorized : AdminStage.forbidden,
        user: _service.auth.currentUser,
      );
    } catch (error) {
      if (!mounted) return;
      state = state.copyWith(busy: false, error: ErrorMapper.map(error).message);
    }
  }

  Future<void> confirmSetup(String code) async {
    if (state.busy) return;
    final enrollment = state.enrollment;
    if (enrollment == null) {
      state = state.copyWith(error: 'Authenticator enrollment is not ready yet. Please try again.');
      return;
    }
    state = state.copyWith(busy: true, clearError: true);
    try {
      await _service.auth.confirmTotpEnrollment(factorId: enrollment.factorId, code: code);
      final access = await _service.resolveAccess();
      if (!mounted) return;
      state = AdminSessionState(
        stage: access == AdminAccess.authorized ? AdminStage.authorized : AdminStage.forbidden,
        user: _service.auth.currentUser,
      );
    } catch (error) {
      if (!mounted) return;
      state = state.copyWith(busy: false, error: ErrorMapper.map(error).message);
    }
  }

  Future<void> restartSetup() async {
    state = state.copyWith(busy: true, clearError: true);
    try {
      final enrollment = await _service.auth.beginTotpEnrollment(friendlyName: 'Super Admin');
      if (!mounted) return;
      state = state.copyWith(busy: false, enrollment: enrollment);
    } catch (error) {
      if (!mounted) return;
      state = state.copyWith(busy: false, error: ErrorMapper.map(error).message);
    }
  }

  Future<void> signOut() async {
    state = state.copyWith(busy: true, clearError: true);
    try {
      await _service.auth.signOut();
    } catch (_) {
      // Local session is cleared by Supabase even if the network call fails.
    }
    if (!mounted) return;
    state = const AdminSessionState(stage: AdminStage.signedOut);
  }

  Future<void> recheck() => _resolve();
}

final adminSessionProvider = StateNotifierProvider<AdminSessionNotifier, AdminSessionState>(
  (ref) => AdminSessionNotifier(ref.watch(adminServiceProvider)),
);

// ---------------------------------------------------------------------------
// Remote data providers
// ---------------------------------------------------------------------------
final dashboardStatsProvider = FutureProvider.autoDispose<Map<String, dynamic>>(
  (ref) => ref.watch(adminServiceProvider).dashboardStats(),
);

final tenantListProvider =
    FutureProvider.autoDispose.family<Map<String, dynamic>, ({String search, String status})>((ref, query) {
  return ref.watch(adminServiceProvider).listTenants(search: query.search, status: query.status);
});

final tenantDetailProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, String>((ref, tenantId) {
  return ref.watch(adminServiceProvider).getTenant(tenantId);
});

final plansProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>(
  (ref) => ref.watch(adminServiceProvider).listPlans(),
);

final adminsProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>(
  (ref) => ref.watch(adminServiceProvider).listAdmins(),
);

final auditLogsProvider =
    FutureProvider.autoDispose.family<Map<String, dynamic>, ({int limit, int offset, String action})>((ref, query) {
  return ref.watch(adminServiceProvider).listAuditLogs(limit: query.limit, offset: query.offset, action: query.action);
});

/// Convenience: invalidate every cached admin view after a mutation.
void invalidateAdminData(WidgetRef ref, {String? tenantId}) {
  ref.invalidate(dashboardStatsProvider);
  ref.invalidate(tenantListProvider);
  ref.invalidate(plansProvider);
  ref.invalidate(adminsProvider);
  ref.invalidate(auditLogsProvider);
  if (tenantId != null) ref.invalidate(tenantDetailProvider(tenantId));
}

/// `AppFailure` helper used by pages to surface mapped messages.
AppFailure failureFrom(Object error) => ErrorMapper.map(error);
