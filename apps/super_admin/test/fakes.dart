import 'dart:async';

import 'package:professor_authentication/professor_authentication.dart';
import 'package:professor_core/professor_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:professor_super_admin/src/admin_gateway.dart';
import 'package:professor_super_admin/src/admin_service.dart';

const AppUser testUser = AppUser(
  id: 'admin-user',
  email: 'owner@example.com',
  fullName: 'Platform Owner',
);

class FakeAuthGateway implements AuthGateway {
  AppUser? user;
  List<MfaFactor> factors = const [];
  bool upgradeOnVerify = false;
  MfaAssurance assurance = const MfaAssurance(currentLevel: 'aal1', nextLevel: 'aal1');
  Object? verifyError;
  Object? signInError;
  int signOutCalls = 0;
  final List<String> verifiedCodes = [];

  @override
  AppUser? get currentUser => user;

  @override
  Stream<AppUser?> authStateChanges() => const Stream.empty();

  @override
  Future<AppUser> signInWithPassword({required String email, required String password}) async {
    if (signInError != null) throw signInError!;
    user = AppUser(id: testUser.id, email: email, fullName: testUser.fullName);
    return user!;
  }

  @override
  Future<AuthSignUpResult> signUp({required String email, required String password, String? fullName}) async =>
      AuthSignUpResult(user: AppUser(id: 'new', email: email, fullName: fullName ?? ''));

  @override
  Future<void> signOut() async {
    signOutCalls++;
    user = null;
  }

  @override
  Future<void> resetPassword(String email, {String? redirectTo}) async {}

  @override
  Future<void> resendConfirmation(String email) async {}

  @override
  Future<MfaAssurance> assuranceLevel() async => assurance;

  @override
  Future<List<MfaFactor>> listFactors() async => factors;

  @override
  Future<MfaEnrollment> enrollTotp({String? friendlyName, String? issuer}) async => const MfaEnrollment(
        factorId: 'factor-1',
        secret: 'JBSWY3DPEHPK3PXP',
        qrCode: 'data:image/svg+xml;utf-8,<svg/>',
        uri: 'otpauth://totp/The%20Professor:owner@example.com?secret=JBSWY3DPEHPK3PXP',
      );

  @override
  Future<void> verifyTotp({required String factorId, required String code}) async {
    verifiedCodes.add(code);
    if (verifyError != null) throw verifyError!;
    if (upgradeOnVerify) {
      assurance = const MfaAssurance(currentLevel: 'aal2', nextLevel: 'aal2', methods: ['password', 'totp']);
    }
  }

  @override
  Future<void> unenrollFactor(String factorId) async {}
}

class FakeAdminGateway implements AdminGateway {
  Map<String, dynamic> dashboard = {
    'total_businesses': 3,
    'active_businesses': 2,
    'suspended_businesses': 1,
    'cancelled_businesses': 0,
    'trial_accounts': 1,
    'active_subscriptions': 2,
    'expired_subscriptions': 0,
    'suspended_licenses': 0,
    'cancelled_licenses': 0,
    'expiring_soon': 1,
    'total_users': 7,
    'new_businesses_30d': 1,
    'new_users_30d': 2,
    'subscription_revenue_monthly': {'2026-12': 120},
    'recent_tenants': [
      {'id': 't-1', 'name': 'Alpha Trading', 'slug': 'alpha', 'plan_code': 'pro', 'status': 'active'},
    ],
    'recent_admin_activity': [
      {'action': 'license.issued', 'admin_name': 'Platform Owner', 'created_at': '2026-12-20T10:00:00Z'},
    ],
  };

  Object? dashboardError;
  int dashboardCalls = 0;

  Map<String, dynamic> tenantsResponse = {
    'items': [
      {
        'id': 't-1',
        'name': 'Alpha Trading',
        'slug': 'alpha',
        'email': 'owner@alpha.test',
        'status': 'active',
        'base_currency': 'YER',
        'country_code': 'YE',
        'member_count': 2,
        'entitlements': {'plan_code': 'pro', 'effective_status': 'active'},
      },
    ],
    'total': 1,
    'limit': 50,
    'offset': 0,
  };

  List<Map<String, dynamic>> plans = [
    {
      'id': 'p-1',
      'code': 'pro',
      'name': 'Professional',
      'price': 49.5,
      'currency': 'USD',
      'billing_cycle': 'monthly',
      'trial_days': 14,
      'max_users': 10,
      'max_branches': 3,
      'max_warehouses': 4,
      'max_devices': 6,
      'features': {'pos': true, 'reports': true},
      'is_active': true,
      'is_self_service': true,
      'sort_order': 1,
    },
  ];

  List<Map<String, dynamic>> admins = [
    {'user_id': 'admin-user', 'email': 'owner@example.com', 'full_name': 'Platform Owner', 'role': 'owner', 'is_active': true, 'created_at': '2026-01-01T00:00:00Z'},
  ];

  Map<String, dynamic> auditResponse = {
    'items': [
      {
        'action': 'license.issued',
        'admin_name': 'Platform Owner',
        'admin_email': 'owner@example.com',
        'tenant_name': 'Alpha Trading',
        'target_type': 'license',
        'target_id': 'lic-1',
        'previous_state': null,
        'new_state': {'status': 'active'},
        'metadata': {'reason': 'sale'},
        'created_at': '2026-12-20T10:00:00Z',
      },
    ],
    'total': 1,
    'limit': 50,
    'offset': 0,
  };

  final List<String> calls = [];
  final List<Map<String, dynamic>> lastParams = [];

  void _record(String name, [Map<String, dynamic>? params]) {
    calls.add(name);
    lastParams.add(params ?? const {});
  }

  @override
  Future<Map<String, dynamic>> dashboardStats() async {
    dashboardCalls++;
    _record('dashboardStats');
    if (dashboardError != null) throw dashboardError!;
    return dashboard;
  }

  @override
  Future<Map<String, dynamic>> listTenants({String? search, String? status, int limit = 50, int offset = 0}) async {
    _record('listTenants', {'search': search, 'status': status, 'limit': limit, 'offset': offset});
    return tenantsResponse;
  }

  @override
  Future<Map<String, dynamic>> getTenant(String tenantId) async {
    _record('getTenant', {'tenantId': tenantId});
    return {
      'tenant': {'id': tenantId, 'name': 'Alpha Trading', 'slug': 'alpha', 'status': 'active'},
      'entitlements': {'plan_code': 'pro', 'plan_name': 'Professional', 'access_mode': 'full', 'effective_status': 'active'},
      'members': [],
      'licenses': [],
      'license_history': [],
      'subscriptions': [],
      'counts': {'customers': 4},
    };
  }

  @override
  Future<Map<String, dynamic>> updateTenantStatus({required String tenantId, required String status, String? reason}) async {
    _record('updateTenantStatus', {'tenantId': tenantId, 'status': status, 'reason': reason});
    return {'ok': true};
  }

  @override
  Future<Map<String, dynamic>> deleteTenant({required String tenantId, required String confirmName, required String reason}) async {
    _record('deleteTenant', {'tenantId': tenantId, 'confirmName': confirmName, 'reason': reason});
    return {'ok': true};
  }

  @override
  Future<Map<String, dynamic>> issueLicense({
    required String tenantId,
    required String planCode,
    String licenseType = 'paid',
    DateTime? startsAt,
    DateTime? expiresAt,
    int? graceDays,
    int? maxUsers,
    int? maxBranches,
    int? maxWarehouses,
    int? maxDevices,
    bool autoRenew = false,
    String? notes,
    bool supersede = false,
  }) async {
    _record('issueLicense', {
      'tenantId': tenantId,
      'planCode': planCode,
      'licenseType': licenseType,
      'expiresAt': expiresAt,
      'graceDays': graceDays,
      'maxUsers': maxUsers,
      'supersede': supersede,
    });
    return {'id': 'lic-1'};
  }

  @override
  Future<Map<String, dynamic>> updateLicense({required String licenseId, required Map<String, dynamic> changes, String? reason}) async {
    _record('updateLicense', {'licenseId': licenseId, 'changes': changes, 'reason': reason});
    return {'id': licenseId};
  }

  @override
  Future<Map<String, dynamic>> extendLicense({required String licenseId, int? days, DateTime? newExpiresAt, String? reason}) async {
    _record('extendLicense', {'licenseId': licenseId, 'days': days, 'newExpiresAt': newExpiresAt, 'reason': reason});
    return {'id': licenseId};
  }

  @override
  Future<Map<String, dynamic>> renewLicense({required String licenseId, String? reason}) async {
    _record('renewLicense', {'licenseId': licenseId, 'reason': reason});
    return {'id': licenseId};
  }

  @override
  Future<Map<String, dynamic>> changePlan({required String licenseId, required String planCode, String? reason}) async {
    _record('changePlan', {'licenseId': licenseId, 'planCode': planCode, 'reason': reason});
    return {'id': licenseId};
  }

  @override
  Future<Map<String, dynamic>> suspendLicense({required String licenseId, String? reason}) async {
    _record('suspendLicense', {'licenseId': licenseId, 'reason': reason});
    return {'id': licenseId};
  }

  @override
  Future<Map<String, dynamic>> reactivateLicense({required String licenseId, String? reason}) async {
    _record('reactivateLicense', {'licenseId': licenseId, 'reason': reason});
    return {'id': licenseId};
  }

  @override
  Future<Map<String, dynamic>> cancelLicense({required String licenseId, String? reason}) async {
    _record('cancelLicense', {'licenseId': licenseId, 'reason': reason});
    return {'id': licenseId};
  }

  @override
  Future<List<Map<String, dynamic>>> listPlans() async {
    _record('listPlans');
    return plans;
  }

  @override
  Future<Map<String, dynamic>> upsertPlan(Map<String, dynamic> plan) async {
    _record('upsertPlan', plan);
    plans = [...plans.where((p) => p['code'] != plan['code']), {...plan, 'id': 'p-${plan['code']}'}];
    return plan;
  }

  @override
  Future<List<Map<String, dynamic>>> listAdmins() async {
    _record('listAdmins');
    return admins;
  }

  @override
  Future<Map<String, dynamic>> setPlatformAdmin({
    required String email,
    required String role,
    required bool isActive,
    String? reason,
  }) async {
    _record('setPlatformAdmin', {'email': email, 'role': role, 'isActive': isActive, 'reason': reason});
    return {'role': role};
  }

  @override
  Future<Map<String, dynamic>> listAuditLogs({int limit = 50, int offset = 0, String? tenantId, String? action}) async {
    _record('listAuditLogs', {'limit': limit, 'offset': offset, 'tenantId': tenantId, 'action': action});
    return auditResponse;
  }
}

({AdminService service, FakeAdminGateway gateway, FakeAuthGateway authGateway, InMemoryKvStore store}) buildService() {
  final gateway = FakeAdminGateway();
  final authGateway = FakeAuthGateway();
  final store = InMemoryKvStore();
  final auth = AuthService(gateway: authGateway, store: store);
  return (service: AdminService(gateway: gateway, auth: auth), gateway: gateway, authGateway: authGateway, store: store);
}

Future<void> expectFailure(Future<Object?> future, String code) async {
  try {
    await future;
    fail('Expected AppFailure($code)');
  } on AppFailure catch (failure) {
    expect(failure.code, code);
  }
}

/// Some AdminService validation errors throw synchronously (before any
/// await), so those calls must be wrapped in a closure.
Future<void> expectFailureSync(void Function() action, String code) async {
  try {
    action();
    fail('Expected AppFailure($code)');
  } on AppFailure catch (failure) {
    expect(failure.code, code);
  }
}

const AppFailure mfaRequired = AppFailure(
  'PERMISSION_DENIED',
  'multi-factor authentication (AAL2) is required for administrative actions',
);
