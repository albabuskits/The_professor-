import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:professor_authentication/professor_authentication.dart';
import 'package:professor_core/professor_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const AppUser _user = AppUser(
  id: 'user-1',
  email: 'owner@example.com',
  fullName: 'Owner',
);

class FakeAuthGateway implements AuthGateway {
  AppUser? user;
  MfaAssurance assurance = const MfaAssurance(currentLevel: 'aal1', nextLevel: 'aal1');
  List<MfaFactor> factors = const [];
  Object? signInError;
  Object? signUpError;
  Object? verifyError;
  bool upgradeOnVerify = false;
  bool requiresEmailConfirmation = false;

  int signInCalls = 0;
  int signOutCalls = 0;
  int resetCalls = 0;
  int resendCalls = 0;
  int unenrollCalls = 0;
  final List<String> signedInEmails = [];
  final List<String> verifiedCodes = [];
  final List<String> verifiedFactors = [];
  final List<String> enrolledNames = [];
  final List<String> resetRedirects = [];
  String? lastSignedUpEmail;

  @override
  AppUser? get currentUser => user;

  @override
  Stream<AppUser?> authStateChanges() => const Stream.empty();

  @override
  Future<AppUser> signInWithPassword({required String email, required String password}) async {
    signInCalls++;
    signedInEmails.add(email);
    if (signInError != null) throw signInError!;
    user = _user;
    return _user;
  }

  @override
  Future<AuthSignUpResult> signUp({required String email, required String password, String? fullName}) async {
    lastSignedUpEmail = email;
    if (signUpError != null) throw signUpError!;
    return AuthSignUpResult(
      user: AppUser(id: 'new-user', email: email, fullName: fullName ?? ''),
      requiresEmailConfirmation: requiresEmailConfirmation,
    );
  }

  @override
  Future<void> signOut() async {
    signOutCalls++;
    user = null;
  }

  @override
  Future<void> resetPassword(String email, {String? redirectTo}) async {
    resetCalls++;
    resetRedirects.add(redirectTo ?? '');
  }

  @override
  Future<void> resendConfirmation(String email) async {
    resendCalls++;
  }

  @override
  Future<MfaAssurance> assuranceLevel() async => assurance;

  @override
  Future<List<MfaFactor>> listFactors() async => factors;

  @override
  Future<MfaEnrollment> enrollTotp({String? friendlyName, String? issuer}) async {
    enrolledNames.add('${friendlyName ?? ''}|${issuer ?? ''}');
    return const MfaEnrollment(
      factorId: 'factor-1',
      secret: 'BASE32SECRET',
      qrCode: 'data:image/svg+xml;utf-8,<svg/>',
      uri: 'otpauth://totp/The%20Professor:owner@example.com?secret=BASE32SECRET',
    );
  }

  @override
  Future<void> verifyTotp({required String factorId, required String code}) async {
    verifiedFactors.add(factorId);
    verifiedCodes.add(code);
    if (verifyError != null) throw verifyError!;
    if (upgradeOnVerify) {
      assurance = const MfaAssurance(currentLevel: 'aal2', nextLevel: 'aal2', methods: ['password', 'totp']);
    }
  }

  @override
  Future<void> unenrollFactor(String factorId) async {
    unenrollCalls++;
  }
}

void main() {
  late FakeAuthGateway gateway;
  late InMemoryKvStore store;
  late AuthService auth;

  setUp(() {
    gateway = FakeAuthGateway();
    store = InMemoryKvStore();
    auth = AuthService(gateway: gateway, store: store);
  });

  group('SupabaseConfig', () {
    test('empty --dart-define values are reported as not configured', () {
      const config = SupabaseConfig(url: '', anonKey: '');
      expect(config.isConfigured, isFalse);
      expect(const SupabaseConfig(url: 'not a url', anonKey: 'key').isConfigured, isFalse);
      expect(const SupabaseConfig(url: 'https://abc.supabase.co', anonKey: 'sb-key').isConfigured, isTrue);
      expect(SupabaseConfig.fromEnvironment.isConfigured, isFalse);
    });
  });

  group('AuthService sign in / sign up / sign out', () {
    test('signIn normalizes the email, remembers it and returns the user', () async {
      final user = await auth.signIn(email: '  Owner@Example.COM ', password: 'secret-pass');
      expect(user.id, 'user-1');
      expect(gateway.signedInEmails, ['owner@example.com']);
      expect(await auth.rememberedEmail(), 'owner@example.com');
      expect(auth.currentUser?.email, 'owner@example.com');
    });

    test('signIn validates input before calling the gateway', () async {
      await expectLater(
        auth.signIn(email: 'not-an-email', password: 'secret-pass'),
        throwsA(isA<AppFailure>().having((f) => f.code, 'code', 'VALIDATION_FAILED')),
      );
      await expectLater(
        auth.signIn(email: 'owner@example.com', password: ''),
        throwsA(isA<AppFailure>().having((f) => f.code, 'code', 'VALIDATION_FAILED')),
      );
      expect(gateway.signInCalls, 0);
    });

    test('signIn maps auth and network failures to stable codes', () async {
      gateway.signInError = const AuthException('Invalid login credentials', code: 'invalid_credentials', statusCode: '400');
      await expectLater(
        auth.signIn(email: 'owner@example.com', password: 'wrong-pass'),
        throwsA(isA<AppFailure>().having((f) => f.code, 'code', 'INVALID_CREDENTIALS')),
      );

      gateway.signInError = const AuthException('Email not confirmed', code: 'email_not_confirmed', statusCode: '400');
      await expectLater(
        auth.signIn(email: 'owner@example.com', password: 'secret-pass'),
        throwsA(isA<AppFailure>().having((f) => f.code, 'code', 'EMAIL_NOT_CONFIRMED')),
      );

      gateway.signInError = TimeoutException('slow');
      await expectLater(
        auth.signIn(email: 'owner@example.com', password: 'secret-pass'),
        throwsA(isA<AppFailure>().having((f) => f.code, 'code', 'TIMEOUT')),
      );

      gateway.signInError = Exception('SocketException: Failed host lookup');
      final failure = await auth.signIn(email: 'owner@example.com', password: 'secret-pass').then<Object?>((_) => null, onError: (Object e) => e);
      expect(failure, isA<AppFailure>().having((f) => f.code, 'code', 'NETWORK_ERROR'));
    });

    test('signUp validates password length and forwards full name', () async {
      await expectLater(
        auth.signUp(email: 'new@example.com', password: 'short'),
        throwsA(isA<AppFailure>().having((f) => f.code, 'code', 'VALIDATION_FAILED')),
      );
      final result = await auth.signUp(email: 'New@Example.com', password: 'long-enough-password', fullName: ' New Owner ');
      expect(result.user?.fullName, 'New Owner');
      expect(result.requiresEmailConfirmation, isFalse);
      expect(gateway.lastSignedUpEmail, 'new@example.com');
      expect(await auth.rememberedEmail(), 'new@example.com');

      gateway.requiresEmailConfirmation = true;
      final pending = await auth.signUp(email: 'pending@example.com', password: 'long-enough-password');
      expect(pending.requiresEmailConfirmation, isTrue);

      gateway.signUpError = const AuthException('Password is too weak', code: 'weak_password', statusCode: '422');
      await expectLater(
        auth.signUp(email: 'new@example.com', password: 'long-enough-password'),
        throwsA(isA<AppFailure>().having((f) => f.code, 'code', 'WEAK_PASSWORD')),
      );
    });

    test('signOut clears the selected tenant but keeps the remembered email', () async {
      await auth.signIn(email: 'owner@example.com', password: 'secret-pass');
      await auth.selectTenant('tenant-1');
      expect(await auth.selectedTenantId(), 'tenant-1');
      await auth.signOut();
      expect(gateway.signOutCalls, 1);
      expect(await auth.selectedTenantId(), isNull);
      expect(await auth.rememberedEmail(), 'owner@example.com');
      expect(auth.currentUser, isNull);
    });

    test('resetPassword and resendConfirmation validate and delegate', () async {
      await auth.resetPassword(' Owner@Example.com ', redirectTo: 'https://app.example.com/reset');
      expect(gateway.resetCalls, 1);
      expect(gateway.resetRedirects.single, 'https://app.example.com/reset');
      await auth.resendConfirmation('owner@example.com');
      expect(gateway.resendCalls, 1);
      await expectLater(auth.resetPassword('bad'), throwsA(isA<AppFailure>()));
    });
  });

  group('AuthService MFA', () {
    test('enrollment normalizes friendly name and confirms 6-digit code', () async {
      final enrollment = await auth.beginTotpEnrollment(friendlyName: '  ');
      expect(enrollment.factorId, 'factor-1');
      expect(enrollment.secret, 'BASE32SECRET');
      expect(enrollment.qrCode, startsWith('data:image/svg+xml'));
      expect(gateway.enrolledNames.single, 'The Professor|The Professor');

      await auth.confirmTotpEnrollment(factorId: 'factor-1', code: ' 123 456 ');
      expect(gateway.verifiedFactors, ['factor-1']);
      expect(gateway.verifiedCodes, ['123456']);

      await expectLater(
        auth.confirmTotpEnrollment(factorId: 'factor-1', code: '12345'),
        throwsA(isA<AppFailure>().having((f) => f.code, 'code', 'VALIDATION_FAILED')),
      );
      expect(gateway.verifiedCodes.length, 1);
    });

    test('verifyTotp requires the session to reach AAL2', () async {
      gateway.upgradeOnVerify = true;
      final assurance = await auth.verifyTotp(factorId: 'factor-1', code: '654321');
      expect(assurance.isAal2, isTrue);
      expect(assurance.methods, contains('totp'));

      gateway.verifyError = const AuthException('Invalid TOTP code', code: 'mfa_verification_failed', statusCode: '400');
      await expectLater(
        auth.verifyTotp(factorId: 'factor-1', code: '000000'),
        throwsA(isA<AppFailure>().having((f) => f.code, 'code', 'MFA_INVALID')),
      );

      gateway.verifyError = null;
      gateway.upgradeOnVerify = false;
      gateway.assurance = const MfaAssurance(currentLevel: 'aal1', nextLevel: 'aal1');
      await expectLater(
        auth.verifyTotp(factorId: 'factor-1', code: '111111'),
        throwsA(isA<AppFailure>().having((f) => f.code, 'code', 'MFA_INVALID')),
      );
    });

    test('assurance helpers and factor filtering', () async {
      gateway.assurance = const MfaAssurance(currentLevel: 'aal1', nextLevel: 'aal2');
      expect(await auth.isMfaRequired(), isTrue);
      expect((await auth.assuranceLevel()).needsSecondFactor, isTrue);

      gateway.factors = const [
        MfaFactor(id: 'a', factorType: 'totp', status: 'verified'),
        MfaFactor(id: 'b', factorType: 'totp', status: 'unverified'),
        MfaFactor(id: 'c', factorType: 'phone', status: 'verified'),
      ];
      final verified = await auth.verifiedFactors();
      expect(verified.map((f) => f.id), ['a']);
      expect((await auth.allFactors()).length, 3);

      await auth.removeFactor('b');
      expect(gateway.unenrollCalls, 1);
      await expectLater(auth.removeFactor(' '), throwsA(isA<AppFailure>()));
    });
  });

  group('ErrorMapper', () {
    test('maps PostgREST errors to stable codes', () {
      expect(ErrorMapper.map(const PostgrestException(message: 'permission denied', code: '42501')).code, 'PERMISSION_DENIED');
      expect(ErrorMapper.map(const PostgrestException(message: 'plan limit reached: upgrade your subscription')).code, 'LICENSE_RESTRICTED');
      expect(ErrorMapper.map(const PostgrestException(message: 'no rows', code: 'PGRST116')).code, 'NOT_FOUND');
      expect(ErrorMapper.map(const PostgrestException(message: 'duplicate key', code: '23505')).code, 'DUPLICATE');
      expect(ErrorMapper.map(const PostgrestException(message: 'bad input', code: '22023')).code, 'VALIDATION_FAILED');
      expect(ErrorMapper.map(const PostgrestException(message: 'rule', code: 'P0001')).code, 'BUSINESS_RULE_VIOLATION');
      expect(ErrorMapper.map(const PostgrestException(message: 'jwt', code: 'PGRST301')).code, 'SESSION_EXPIRED');
      expect(ErrorMapper.map(const PostgrestException(message: 'down', code: '08006')).code, 'SERVICE_UNAVAILABLE');
      expect(ErrorMapper.map(const PostgrestException(message: 'weird')).code, 'DATABASE_ERROR');
    });

    test('maps auth, function, storage and unknown errors', () {
      const appFailure = AppFailure('CUSTOM', 'custom');
      expect(ErrorMapper.map(appFailure), same(appFailure));
      expect(ErrorMapper.map(const AuthException('rate limited', code: 'over_request_rate_limit', statusCode: '429')).code, 'RATE_LIMITED');
      expect(ErrorMapper.map(const AuthException('exists', code: 'user_already_exists')).code, 'EMAIL_IN_USE');
      expect(ErrorMapper.map(const AuthException('offline', statusCode: '503')).code, 'SERVICE_UNAVAILABLE');
      expect(ErrorMapper.map(const FunctionException(status: 403, details: {'message': 'forbidden'})).code, 'PERMISSION_DENIED');
      expect(ErrorMapper.map(const FunctionException(status: 422, details: {'message': 'bad'})).code, 'FUNCTION_ERROR');
      expect(ErrorMapper.map(const StorageException('missing', statusCode: '404')).code, 'STORAGE_ERROR');
      expect(ErrorMapper.map(Exception('Connection closed before full header was received')).code, 'NETWORK_ERROR');
      expect(ErrorMapper.map(StateError('boom')).code, 'UNKNOWN');
    });
  });

  group('Models', () {
    test('AppUser merges profile and metadata', () {
      final user = AppUser.fromProfile(
        id: 'u1',
        email: 'a@b.co',
        userMetadata: const {'full_name': 'Meta Name'},
        profile: const {'full_name': 'Profile Name', 'phone': '777', 'locale': 'en', 'preferred_theme': 'dark'},
        emailConfirmed: true,
      );
      expect(user.fullName, 'Profile Name');
      expect(user.displayName, 'Profile Name');
      expect(user.phone, '777');
      expect(user.locale, 'en');
      expect(user.preferredTheme, 'dark');
      expect(user.emailConfirmed, isTrue);
      expect(AppUser.fromProfile(id: 'u2', email: 'john@doe.io').displayName, 'john');
      expect(user.copyWith(fullName: 'New').fullName, 'New');
      expect(AppUser.fromJson(user.toJson()).toJson(), user.toJson());
    });

    test('TenantMembership parses embedded rows and invitations', () {
      final membership = TenantMembership.fromRow({
        'id': 'm1',
        'tenant_id': 't1',
        'branch_id': 'b1',
        'status': 'active',
        'joined_at': '2026-01-02T03:04:05Z',
        'roles': {'key': 'owner', 'name': 'Owner', 'name_ar': 'المالك'},
        'tenants': {'name': 'My Store', 'slug': 'my-store', 'status': 'active', 'base_currency': 'SAR', 'timezone': 'Asia/Riyadh'},
      });
      expect(membership.tenantName, 'My Store');
      expect(membership.roleKey, 'owner');
      expect(membership.isOwner, isTrue);
      expect(membership.canManageBilling, isTrue);
      expect(membership.localizedRoleName(true), 'المالك');
      expect(membership.localizedRoleName(false), 'Owner');
      expect(membership.baseCurrency, 'SAR');
      expect(membership.isActive, isTrue);
      expect(membership.joinedAt, isNotNull);

      final invitation = TenantMembership.fromInvitationJson({
        'member_id': 'm2',
        'tenant_id': 't2',
        'tenant_name': 'Other Store',
        'tenant_slug': 'other-store',
        'tenant_status': 'active',
        'role_key': 'accountant',
        'role_name': 'Accountant',
        'role_name_ar': 'محاسب',
        'invited_email': 'x@y.co',
        'created_at': '2026-02-03T00:00:00Z',
      });
      expect(invitation.isPendingInvitation, isTrue);
      expect(invitation.memberId, 'm2');
      expect(invitation.roleKey, 'accountant');
      expect(invitation.canManageTeam, isFalse);
      expect(invitation.localizedRoleName(true), 'محاسب');
    });

    test('TeamMember and TenantRole parse with profile data', () {
      final member = TeamMember.fromRow(
        {
          'id': 'm1',
          'tenant_id': 't1',
          'user_id': 'u1',
          'status': 'active',
          'invited_email': 'invited@x.co',
          'roles': {'key': 'accountant', 'name': 'Accountant', 'name_ar': 'محاسب'},
        },
        profile: const {'email': 'acc@x.co', 'full_name': 'Acc User', 'phone': '555'},
      );
      expect(member.email, 'acc@x.co');
      expect(member.fullName, 'Acc User');
      expect(member.displayName, 'Acc User');
      expect(member.localizedRoleName(true), 'محاسب');
      expect(member.isActive, isTrue);

      final invited = TeamMember.fromRow({
        'id': 'm2',
        'tenant_id': 't1',
        'status': 'invited',
        'invited_email': 'invited@x.co',
        'roles': {'key': 'viewer', 'name': 'Viewer'},
      });
      expect(invited.email, 'invited@x.co');
      expect(invited.displayName, 'invited@x.co');
      expect(invited.isInvited, isTrue);
      expect(invited.localizedRoleName(false), 'Viewer');

      final role = TenantRole.fromJson(const {'key': 'cashier', 'name': 'Cashier', 'name_ar': 'أمين صندوق', 'is_system': true});
      expect(role.localizedName(true), 'أمين صندوق');
      expect(role.localizedName(false), 'Cashier');
      expect(role.isSystem, isTrue);

      final registered = RegisteredTenant.fromJson(const {
        'tenant_id': 't1',
        'slug': 'my-store-abc123',
        'branch_id': 'b1',
        'warehouse_id': 'w1',
        'cash_account_id': 'c1',
        'license_id': 'l1',
        'fiscal_year_id': 'f1',
        'trial_ends_at': '2027-01-01T00:00:00Z',
      });
      expect(registered.tenantId, 't1');
      expect(registered.trialEndsAt, isNotNull);
    });

    test('SecureKvStore contract', () async {
      final kv = InMemoryKvStore();
      expect(await kv.read('a'), isNull);
      await kv.write('a', '1');
      expect(await kv.read('a'), '1');
      await kv.delete('a');
      expect(await kv.read('a'), isNull);
      await kv.write('b', '2');
      await kv.deleteAll();
      expect(await kv.read('b'), isNull);
    });
  });
}
