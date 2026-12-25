import 'package:supabase_flutter/supabase_flutter.dart';

import 'models.dart';

/// Thin abstraction over Supabase authentication so [AuthService] can be
/// unit-tested with a fake gateway and so UI code never touches GoTrue types.
abstract interface class AuthGateway {
  AuthUser? get currentUser;

  Stream<AuthUser?> authStateChanges();

  Future<AuthUser> signInWithPassword({required String email, required String password});

  Future<AuthSignUpResult> signUp({required String email, required String password, String? fullName});

  Future<void> signOut();

  Future<void> resetPassword(String email, {String? redirectTo});

  Future<void> resendConfirmation(String email);

  Future<MfaAssurance> assuranceLevel();

  Future<List<MfaFactor>> listFactors();

  Future<MfaEnrollment> enrollTotp({String? friendlyName, String? issuer});

  Future<void> verifyTotp({required String factorId, required String code});

  Future<void> unenrollFactor(String factorId);
}

/// Production gateway backed by the Supabase GoTrue client.
class SupabaseAuthGateway implements AuthGateway {
  SupabaseAuthGateway(this._client);

  final SupabaseClient _client;

  GoTrueClient get _auth => _client.auth;

  @override
  AuthUser? get currentUser {
    final user = _auth.currentUser;
    return user == null ? null : _toAuthUser(user);
  }

  @override
  Stream<AuthUser?> authStateChanges() {
    return _auth.onAuthStateChange.map((event) {
      final user = event.session?.user;
      return user == null ? null : _toAuthUser(user);
    });
  }

  @override
  Future<AuthUser> signInWithPassword({required String email, required String password}) async {
    final response = await _auth.signInWithPassword(email: email, password: password);
    final user = response.user;
    if (user == null) {
      throw const AuthException('Sign in did not return a user');
    }
    return _toAuthUser(user);
  }

  @override
  Future<AuthSignUpResult> signUp({required String email, required String password, String? fullName}) async {
    final response = await _auth.signUp(
      email: email,
      password: password,
      data: {
        if (fullName != null && fullName.trim().isNotEmpty) 'full_name': fullName.trim(),
      },
    );
    final user = response.user;
    if (user == null) return const AuthSignUpResult();
    // Supabase obfuscates existing accounts: an empty identities list means the
    // email is already registered.
    if (user.identities != null && user.identities!.isEmpty) {
      throw const AuthException('An account with this email already exists', code: 'user_already_exists');
    }
    return AuthSignUpResult(
      user: _toAuthUser(user),
      requiresEmailConfirmation: response.session == null,
    );
  }

  @override
  Future<void> signOut() => _auth.signOut();

  @override
  Future<void> resetPassword(String email, {String? redirectTo}) =>
      _auth.resetPasswordForEmail(email, redirectTo: redirectTo);

  @override
  Future<void> resendConfirmation(String email) async {
    await _auth.resend(email: email, type: OtpType.signup);
  }

  @override
  Future<MfaAssurance> assuranceLevel() async {
    final level = _auth.mfa.getAuthenticatorAssuranceLevel();
    return MfaAssurance(
      currentLevel: level.currentLevel?.name,
      nextLevel: level.nextLevel?.name,
      methods: level.currentAuthenticationMethods.map((entry) => entry.method.code).toList(growable: false),
    );
  }

  @override
  Future<List<MfaFactor>> listFactors() async {
    final response = await _auth.mfa.listFactors();
    return response.all
        .map((factor) => MfaFactor(
              id: factor.id,
              factorType: factor.factorType.name,
              status: factor.status.name,
              friendlyName: factor.friendlyName,
            ))
        .toList(growable: false);
  }

  @override
  Future<MfaEnrollment> enrollTotp({String? friendlyName, String? issuer}) async {
    final response = await _auth.mfa.enroll(
      factorType: FactorType.totp,
      friendlyName: friendlyName,
      issuer: issuer,
    );
    return MfaEnrollment(
      factorId: response.id,
      secret: response.totp.secret,
      qrCode: response.totp.qrCode,
      uri: response.totp.uri,
    );
  }

  @override
  Future<void> verifyTotp({required String factorId, required String code}) async {
    await _auth.mfa.challengeAndVerify(factorId: factorId, code: code);
  }

  @override
  Future<void> unenrollFactor(String factorId) async {
    await _auth.mfa.unenroll(factorId);
  }

  AuthUser _toAuthUser(User user) {
    return AuthUser.fromProfile(
      id: user.id,
      email: user.email,
      userMetadata: user.userMetadata,
      emailConfirmed: user.emailConfirmedAt != null,
    );
  }
}
