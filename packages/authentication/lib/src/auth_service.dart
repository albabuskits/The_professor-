import 'package:professor_core/professor_core.dart';

import 'auth_gateway.dart';
import 'errors.dart';
import 'models.dart';
import 'secure_store.dart';

/// High-level authentication API used by both apps.
///
/// Responsibilities:
///  * validates input before hitting the network,
///  * maps every backend error to a stable [AppFailure],
///  * remembers the last email and the selected tenant in secure storage,
///  * wraps TOTP MFA enrollment and step-up verification (AAL2).
///
/// Platform-admin authorization is never decided here: the server enforces it
/// through RLS and SECURITY DEFINER RPCs. This service only reflects what the
/// backend returns.
class AuthService {
  AuthService({required AuthGateway gateway, required SecureKvStore store})
      : _gateway = gateway,
        _store = store;

  final AuthGateway _gateway;
  final SecureKvStore _store;

  static const String lastEmailKey = 'auth.last_email';
  static const String selectedTenantKey = 'tenant.selected';
  static const String tenantCacheKey = 'tenant.memberships';

  AppUser? get currentUser => _gateway.currentUser;

  Stream<AppUser?> authStateChanges() => _gateway.authStateChanges();

  Future<String?> rememberedEmail() => _store.read(lastEmailKey);

  Future<String?> selectedTenantId() => _store.read(selectedTenantKey);

  Future<void> selectTenant(String tenantId) => _store.write(selectedTenantKey, tenantId);

  Future<void> clearSelectedTenant() => _store.delete(selectedTenantKey);

  Future<AppUser> signIn({required String email, required String password}) async {
    final normalized = _validateEmail(email);
    if (password.isEmpty) {
      throw const AppFailure('VALIDATION_FAILED', 'Password is required');
    }
    final user = await _guard(() => _gateway.signInWithPassword(email: normalized, password: password));
    await _store.write(lastEmailKey, normalized);
    return user;
  }

  Future<AuthSignUpResult> signUp({
    required String email,
    required String password,
    String? fullName,
  }) async {
    final normalized = _validateEmail(email);
    _validatePassword(password);
    final result = await _guard(
      () => _gateway.signUp(
        email: normalized,
        password: password,
        fullName: fullName?.trim(),
      ),
    );
    await _store.write(lastEmailKey, normalized);
    return result;
  }

  Future<void> signOut() async {
    await _guard(_gateway.signOut);
    await _store.delete(selectedTenantKey);
  }

  Future<void> resetPassword(String email, {String? redirectTo}) async {
    final normalized = _validateEmail(email);
    await _guard(() => _gateway.resetPassword(normalized, redirectTo: redirectTo));
    await _store.write(lastEmailKey, normalized);
  }

  Future<void> resendConfirmation(String email) async {
    final normalized = _validateEmail(email);
    await _guard(() => _gateway.resendConfirmation(normalized));
  }

  // ---------------------------------------------------------------------------
  // MFA (TOTP)
  // ---------------------------------------------------------------------------

  Future<MfaAssurance> assuranceLevel() => _guard(_gateway.assuranceLevel);

  /// True when the account has a verified factor and the current session has
  /// not yet completed the second factor.
  Future<bool> isMfaRequired() async {
    final assurance = await assuranceLevel();
    return assurance.needsSecondFactor;
  }

  /// Verified factors on the account (these are the ones usable for sign-in).
  Future<List<MfaFactor>> verifiedFactors() async {
    final factors = await _guard(_gateway.listFactors);
    return factors.where((factor) => factor.isVerified && factor.isTotp).toList(growable: false);
  }

  Future<List<MfaFactor>> allFactors() => _guard(_gateway.listFactors);

  /// Starts TOTP enrollment. The returned secret / QR code must be displayed
  /// once so the user can add it to an authenticator app, then confirmed with
  /// [confirmTotpEnrollment].
  Future<MfaEnrollment> beginTotpEnrollment({String? friendlyName}) {
    return _guard(
      () => _gateway.enrollTotp(
        friendlyName: (friendlyName ?? '').trim().isEmpty ? 'The Professor' : friendlyName!.trim(),
        issuer: 'The Professor',
      ),
    );
  }

  Future<void> confirmTotpEnrollment({required String factorId, required String code}) async {
    if (factorId.trim().isEmpty) {
      throw const AppFailure('VALIDATION_FAILED', 'Missing authenticator reference');
    }
    final normalized = _validateTotp(code);
    await _guard(() => _gateway.verifyTotp(factorId: factorId, code: normalized));
  }

  /// Verifies a TOTP code for the current session (step-up to AAL2) and
  /// confirms the session actually reached AAL2.
  Future<MfaAssurance> verifyTotp({required String factorId, required String code}) async {
    if (factorId.trim().isEmpty) {
      throw const AppFailure('VALIDATION_FAILED', 'Missing authenticator reference');
    }
    final normalized = _validateTotp(code);
    await _guard(() => _gateway.verifyTotp(factorId: factorId, code: normalized));
    final assurance = await assuranceLevel();
    if (!assurance.isAal2) {
      throw const AppFailure('MFA_INVALID', 'Verification did not complete. Please try again');
    }
    return assurance;
  }

  Future<void> removeFactor(String factorId) async {
    if (factorId.trim().isEmpty) {
      throw const AppFailure('VALIDATION_FAILED', 'Missing authenticator reference');
    }
    await _guard(() => _gateway.unenrollFactor(factorId.trim()));
  }

  // ---------------------------------------------------------------------------
  // Validation helpers
  // ---------------------------------------------------------------------------

  static final RegExp _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
  static final RegExp _totpPattern = RegExp(r'^\d{6}$');

  String _validateEmail(String value) {
    final normalized = value.trim().toLowerCase();
    if (normalized.isEmpty) {
      throw const AppFailure('VALIDATION_FAILED', 'Email is required');
    }
    if (!_emailPattern.hasMatch(normalized)) {
      throw const AppFailure('VALIDATION_FAILED', 'Enter a valid email address');
    }
    return normalized;
  }

  void _validatePassword(String password) {
    if (password.length < 8) {
      throw const AppFailure('VALIDATION_FAILED', 'Password must be at least 8 characters');
    }
  }

  String _validateTotp(String value) {
    final normalized = value.replaceAll(RegExp(r'\s+'), '');
    if (!_totpPattern.hasMatch(normalized)) {
      throw const AppFailure('VALIDATION_FAILED', 'Enter the 6-digit verification code');
    }
    return normalized;
  }

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on AppFailure {
      rethrow;
    } catch (error) {
      throw ErrorMapper.map(error);
    }
  }
}
