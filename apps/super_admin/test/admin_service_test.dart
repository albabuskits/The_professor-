import 'package:flutter_test/flutter_test.dart';
import 'package:professor_authentication/professor_authentication.dart';
import 'package:professor_core/professor_core.dart';
import 'package:professor_super_admin/src/admin_service.dart';

import 'fakes.dart';

void main() {
  group('AdminService access resolution', () {
    test('returns authorized when admin RPC succeeds', () async {
      final ctx = buildService();
      ctx.authGateway.user = testUser;
      expect(await ctx.service.resolveAccess(), AdminAccess.authorized);
    });

    test('maps AAL2 error to mfa challenge when a verified factor exists', () async {
      final ctx = buildService();
      ctx.authGateway.user = testUser;
      ctx.gateway.dashboardError = mfaRequired;
      ctx.authGateway.factors = const [
        MfaFactor(id: 'f-1', friendlyName: 'Phone', factorType: 'totp', status: 'verified'),
      ];
      expect(await ctx.service.resolveAccess(), AdminAccess.mfaChallenge);
    });

    test('maps AAL2 error to mfa setup when no verified factor exists', () async {
      final ctx = buildService();
      ctx.authGateway.user = testUser;
      ctx.gateway.dashboardError = mfaRequired;
      ctx.authGateway.factors = const [
        MfaFactor(id: 'f-1', friendlyName: 'Phone', factorType: 'totp', status: 'unverified'),
      ];
      expect(await ctx.service.resolveAccess(), AdminAccess.mfaSetup);
    });

    test('maps permission denied without MFA to forbidden', () async {
      final ctx = buildService();
      ctx.authGateway.user = testUser;
      ctx.gateway.dashboardError = const AppFailure('PERMISSION_DENIED', 'not a platform admin');
      expect(await ctx.service.resolveAccess(), AdminAccess.forbidden);
    });

    test('requires a signed-in user', () async {
      final ctx = buildService();
      await expectFailure(ctx.service.resolveAccess(), 'SESSION_EXPIRED');
    });

    test('rethrows other failures', () async {
      final ctx = buildService();
      ctx.authGateway.user = testUser;
      ctx.gateway.dashboardError = const AppFailure('NETWORK_ERROR', 'offline');
      await expectFailure(ctx.service.resolveAccess(), 'NETWORK_ERROR');
    });
  });

  group('AdminService tenant validation', () {
    test('listTenants clamps pagination and forwards filters', () async {
      final ctx = buildService();
      await ctx.service.listTenants(search: 'alpha', status: 'active', limit: 5000, offset: -4);
      final params = ctx.gateway.lastParams.last;
      expect(params['limit'], 200);
      expect(params['offset'], 0);
      expect(params['search'], 'alpha');
      expect(params['status'], 'active');
    });

    test('getTenant rejects empty id', () async {
      final ctx = buildService();
      await expectFailure(ctx.service.getTenant('  '), 'VALIDATION_FAILED');
    });

    test('updateTenantStatus validates status and reason', () async {
      final ctx = buildService();
      await expectFailure(
        ctx.service.updateTenantStatus(tenantId: 't-1', status: 'deleted'),
        'VALIDATION_FAILED',
      );
      await expectFailure(
        ctx.service.updateTenantStatus(tenantId: 't-1', status: 'suspended'),
        'VALIDATION_FAILED',
      );
      await ctx.service.updateTenantStatus(tenantId: 't-1', status: 'suspended', reason: '  non-payment ');
      expect(ctx.gateway.calls.last, 'updateTenantStatus');
      expect(ctx.gateway.lastParams.last['reason'], 'non-payment');
    });

    test('updateTenantStatus allows activation without a reason', () async {
      final ctx = buildService();
      await ctx.service.updateTenantStatus(tenantId: 't-1', status: 'active');
      expect(ctx.gateway.lastParams.last['reason'], isNull);
    });

    test('deleteTenant requires confirmation name and reason', () async {
      final ctx = buildService();
      await expectFailure(
        ctx.service.deleteTenant(tenantId: 't-1', confirmName: ' ', reason: 'dup'),
        'VALIDATION_FAILED',
      );
      await expectFailure(
        ctx.service.deleteTenant(tenantId: 't-1', confirmName: 'Alpha', reason: ''),
        'VALIDATION_FAILED',
      );
      await ctx.service.deleteTenant(tenantId: 't-1', confirmName: ' Alpha ', reason: ' duplicate ');
      expect(ctx.gateway.lastParams.last['confirmName'], 'Alpha');
      expect(ctx.gateway.lastParams.last['reason'], 'duplicate');
    });
  });

  group('AdminService licence operations', () {
    test('issueLicense normalizes plan code and validates inputs', () async {
      final ctx = buildService();
      final start = DateTime.utc(2026, 1, 1);
      final end = DateTime.utc(2026, 12, 31);
      await expectFailure(
        ctx.service.issueLicense(tenantId: 't-1', planCode: 'pro', licenseType: 'free'),
        'VALIDATION_FAILED',
      );
      await expectFailure(
        ctx.service.issueLicense(tenantId: 't-1', planCode: 'pro', graceDays: 400),
        'VALIDATION_FAILED',
      );
      await expectFailure(
        ctx.service.issueLicense(tenantId: 't-1', planCode: 'pro', maxUsers: -1),
        'VALIDATION_FAILED',
      );
      await expectFailure(
        ctx.service.issueLicense(tenantId: 't-1', planCode: 'pro', startsAt: end, expiresAt: start),
        'VALIDATION_FAILED',
      );
      await ctx.service.issueLicense(
        tenantId: 't-1',
        planCode: ' Pro ',
        licenseType: 'paid',
        startsAt: start,
        expiresAt: end,
        graceDays: 7,
        maxUsers: 5,
        notes: '  annual  ',
        supersede: true,
      );
      final params = ctx.gateway.lastParams.last;
      expect(params['planCode'], 'pro');
      expect(params['graceDays'], 7);
      expect(params['maxUsers'], 5);
      expect(params['supersede'], isTrue);
      expect(ctx.gateway.calls.last, 'issueLicense');
    });

    test('updateLicense requires non-empty changes', () async {
      final ctx = buildService();
      await expectFailure(ctx.service.updateLicense(licenseId: 'l-1', changes: const {}), 'VALIDATION_FAILED');
      await ctx.service.updateLicense(licenseId: 'l-1', changes: const {'grace_days': 3}, reason: ' goodwill ');
      expect(ctx.gateway.lastParams.last['reason'], 'goodwill');
    });

    test('extendLicense requires days xor new date', () async {
      final ctx = buildService();
      await expectFailure(ctx.service.extendLicense(licenseId: 'l-1'), 'VALIDATION_FAILED');
      await expectFailure(
        ctx.service.extendLicense(licenseId: 'l-1', days: 5, newExpiresAt: DateTime.utc(2027)),
        'VALIDATION_FAILED',
      );
      await expectFailure(ctx.service.extendLicense(licenseId: 'l-1', days: 0), 'VALIDATION_FAILED');
      await ctx.service.extendLicense(licenseId: 'l-1', days: 30);
      expect(ctx.gateway.lastParams.last['days'], 30);
      await ctx.service.extendLicense(licenseId: 'l-1', newExpiresAt: DateTime.utc(2027, 6, 30));
      expect(ctx.gateway.lastParams.last['days'], isNull);
      expect(ctx.gateway.lastParams.last['newExpiresAt'], isNotNull);
    });

    test('changePlan, renew, suspend, reactivate, cancel delegate', () async {
      final ctx = buildService();
      await ctx.service.renewLicense(licenseId: 'l-1', reason: 'paid');
      await ctx.service.changePlan(licenseId: 'l-1', planCode: ' Business ', reason: 'upgrade');
      await ctx.service.suspendLicense(licenseId: 'l-1', reason: 'abuse');
      await ctx.service.reactivateLicense(licenseId: 'l-1');
      await ctx.service.cancelLicense(licenseId: 'l-1', reason: 'churn');
      expect(ctx.gateway.calls, ['renewLicense', 'changePlan', 'suspendLicense', 'reactivateLicense', 'cancelLicense']);
      expect(ctx.gateway.lastParams[1]['planCode'], 'business');
      await expectFailure(ctx.service.changePlan(licenseId: 'l-1', planCode: ' '), 'VALIDATION_FAILED');
    });
  });

  group('AdminService plans, admins and audits', () {
    test('upsertPlan validates code, name and billing cycle', () async {
      final ctx = buildService();
      await expectFailure(ctx.service.upsertPlan({'code': 'Bad Code', 'name': 'X'}), 'VALIDATION_FAILED');
      await expectFailure(ctx.service.upsertPlan({'code': 'starter', 'name': ' '}), 'VALIDATION_FAILED');
      await expectFailure(
        ctx.service.upsertPlan({'code': 'starter', 'name': 'Starter', 'billing_cycle': 'weekly'}),
        'VALIDATION_FAILED',
      );
      await ctx.service.upsertPlan({'code': ' Starter ', 'name': ' Starter ', 'billing_cycle': 'yearly'});
      final plan = ctx.gateway.lastParams.last;
      expect(plan['code'], 'starter');
      expect(plan['name'], 'Starter');
      expect(ctx.gateway.calls.last, 'upsertPlan');
    });

    test('setPlatformAdmin validates email and role', () async {
      final ctx = buildService();
      await expectFailure(
        ctx.service.setPlatformAdmin(email: 'not-an-email', role: 'owner', isActive: true),
        'VALIDATION_FAILED',
      );
      await expectFailure(
        ctx.service.setPlatformAdmin(email: 'a@b.co', role: 'root', isActive: true),
        'VALIDATION_FAILED',
      );
      await ctx.service.setPlatformAdmin(email: ' Support@Example.COM ', role: 'support', isActive: false, reason: ' leave ');
      final params = ctx.gateway.lastParams.last;
      expect(params['email'], 'support@example.com');
      expect(params['role'], 'support');
      expect(params['isActive'], isFalse);
      expect(params['reason'], 'leave');
    });

    test('listAuditLogs clamps pagination', () async {
      final ctx = buildService();
      await ctx.service.listAuditLogs(limit: 0, offset: -3, action: ' ');
      final params = ctx.gateway.lastParams.last;
      expect(params['limit'], 1);
      expect(params['offset'], 0);
      expect(params['action'], isNull);
    });
  });

  group('AdminService error mapping', () {
    test('maps backend errors through ErrorMapper', () async {
      final ctx = buildService();
      ctx.gateway.dashboardError = Exception('Failed host lookup');
      await expectFailure(ctx.service.dashboardStats(), 'NETWORK_ERROR');
    });

    test('converts permission denied containing MFA text to MFA_REQUIRED', () async {
      final ctx = buildService();
      ctx.gateway.dashboardError = const AppFailure(
        'PERMISSION_DENIED',
        'multi-factor authentication (AAL2) is required for administrative actions',
      );
      try {
        await ctx.service.dashboardStats();
        fail('expected failure');
      } on AppFailure catch (failure) {
        expect(failure.code, 'MFA_REQUIRED');
      }
    });

    test('passes through AppFailure unchanged', () async {
      final ctx = buildService();
      ctx.gateway.dashboardError = const AppFailure('LICENSE_RESTRICTED', 'blocked');
      await expectFailure(ctx.service.dashboardStats(), 'LICENSE_RESTRICTED');
    });
  });
}
