import 'package:professor_core/professor_core.dart';
import 'package:professor_licensing/professor_licensing.dart';
import 'package:test/test.dart';

void main() {
  final start = DateTime.utc(2026, 1, 1);
  License activeLicense({
    LicenseStatus status = LicenseStatus.active,
    String planCode = 'professional',
    DateTime? expiresAt,
    DateTime? graceUntil,
    int? maxUsers,
  }) =>
      License(
        id: 'lic-1',
        tenantId: 't-1',
        planCode: planCode,
        status: status,
        startsAt: start,
        expiresAt: expiresAt ?? DateTime.utc(2026, 6, 1),
        graceUntil: graceUntil,
        maxUsersOverride: maxUsers,
      );

  group('LicenseEvaluator', () {
    test('active licence gives full access with plan limits and features', () {
      final e = LicenseEvaluator.evaluate(
        tenantId: 't-1',
        license: activeLicense(),
        now: DateTime.utc(2026, 3, 1),
      );
      expect(e.accessMode, AccessMode.full);
      expect(e.effectiveStatus, LicenseStatus.active);
      expect(e.maxUsers, 20);
      expect(e.maxWarehouses, 5);
      expect(e.hasFeature('manual_journals').toString(), 'false');
      expect(e.hasFeature('multi_warehouse'), isTrue);
      expect(e.daysRemaining, 92);
      expect(e.reason, isNull);
    });

    test('trial expires into grace (full) then read-only after grace', () {
      final trial = License(
        id: 'trial',
        tenantId: 't-1',
        planCode: 'free_trial',
        status: LicenseStatus.trial,
        startsAt: start,
        expiresAt: DateTime.utc(2026, 1, 15),
        graceUntil: DateTime.utc(2026, 1, 19),
      );
      final during = LicenseEvaluator.evaluate(tenantId: 't-1', license: trial, now: DateTime.utc(2026, 1, 10));
      expect(during.accessMode, AccessMode.full);
      expect(during.daysRemaining, 4);
      expect(during.maxDevices, 2);

      final grace = LicenseEvaluator.evaluate(tenantId: 't-1', license: trial, now: DateTime.utc(2026, 1, 17));
      expect(grace.accessMode, AccessMode.full);
      expect(grace.inGrace, isTrue);
      expect(grace.reason, 'grace_period');
      expect(grace.effectiveStatus, LicenseStatus.trial);

      final expired = LicenseEvaluator.evaluate(tenantId: 't-1', license: trial, now: DateTime.utc(2026, 1, 20));
      expect(expired.accessMode, AccessMode.readOnly);
      expect(expired.effectiveStatus, LicenseStatus.expired);
      expect(expired.reason, 'license_expired');
      expect(expired.canWrite, isFalse);
      expect(expired.canRead, isTrue);

      final blocked = LicenseEvaluator.evaluate(
        tenantId: 't-1',
        license: trial,
        now: DateTime.utc(2026, 1, 20),
        expiredMode: AccessMode.blocked,
      );
      expect(blocked.canRead, isFalse);

      final fullMode = LicenseEvaluator.evaluate(
        tenantId: 't-1',
        license: trial,
        now: DateTime.utc(2026, 1, 20),
        expiredMode: AccessMode.full,
      );
      expect(fullMode.accessMode, AccessMode.full);
    });

    test('suspended and cancelled licences block access', () {
      for (final status in [LicenseStatus.suspended, LicenseStatus.cancelled]) {
        final e = LicenseEvaluator.evaluate(
          tenantId: 't-1',
          license: activeLicense(status: status),
          now: DateTime.utc(2026, 3, 1),
        );
        expect(e.accessMode, AccessMode.blocked);
        expect(e.reason, 'license_${status.name}');
      }
    });

    test('tenant status overrides licence', () {
      final e = LicenseEvaluator.evaluate(
        tenantId: 't-1',
        license: activeLicense(),
        now: DateTime.utc(2026, 3, 1),
        tenantStatus: 'suspended',
      );
      expect(e.accessMode, AccessMode.blocked);
      expect(e.reason, 'tenant_suspended');
      final d = LicenseEvaluator.evaluate(
        tenantId: 't-1',
        license: activeLicense(),
        now: DateTime.utc(2026, 3, 1),
        tenantStatus: 'deleted',
      );
      expect(d.reason, 'tenant_deleted');
    });

    test('no licence is blocked', () {
      final e = LicenseEvaluator.evaluate(tenantId: 't-1', now: DateTime.utc(2026, 3, 1));
      expect(e.accessMode, AccessMode.blocked);
      expect(e.reason, 'no_license');
      expect(e.tenantId, 't-1');
    });

    test('licence overrides beat plan limits', () {
      final e = LicenseEvaluator.evaluate(
        tenantId: 't-1',
        license: activeLicense(planCode: 'basic', maxUsers: 9),
        now: DateTime.utc(2026, 3, 1),
      );
      expect(e.planCode, 'basic');
      expect(e.maxUsers, 9);
      expect(e.maxBranches, 2);
    });

    test('not-yet-started licence blocks', () {
      final future = License(
        id: 'f',
        tenantId: 't-1',
        planCode: 'basic',
        status: LicenseStatus.active,
        startsAt: DateTime.utc(2026, 5, 1),
        expiresAt: DateTime.utc(2026, 6, 1),
      );
      final e = LicenseEvaluator.evaluate(tenantId: 't-1', license: future, now: DateTime.utc(2026, 4, 1));
      expect(e.accessMode, AccessMode.blocked);
      expect(e.reason, 'license_not_started');
    });
  });

  group('Entitlements.fromJson', () {
    test('parses backend get_my_entitlements payload', () {
      final e = Entitlements.fromJson({
        'tenant_id': 't-1',
        'plan_code': 'professional',
        'plan_name': 'Professional',
        'effective_status': 'active',
        'access_mode': 'full',
        'in_grace': false,
        'reason': null,
        'days_remaining': 12,
        'max_users': 20,
        'max_branches': 5,
        'max_warehouses': 5,
        'max_devices': 20,
        'features': ['sales', 'pos'],
        'role_key': 'owner',
        'permissions': ['*'],
        'expires_at': '2027-01-01T00:00:00+00:00',
      });
      expect(e.accessMode, AccessMode.full);
      expect(e.maxUsers, 20);
      expect(e.features, contains('pos'));
      expect(e.permissions, contains('*'));
      expect(e.hasPermission('anything'), isTrue);
      expect(e.expiresAt, DateTime.utc(2027, 1, 1));
      expect(Entitlements.fromJson(e.toJson()).toJson()['max_users'], 20);
    });

    test('enterprise unlimited limits are null', () {
      final e = Entitlements.fromJson({
        'tenant_id': 't-1',
        'plan_code': 'enterprise',
        'effective_status': 'active',
        'access_mode': 'full',
        'max_users': null,
        'max_branches': null,
        'max_warehouses': null,
        'max_devices': null,
        'features': ['*'],
      });
      expect(e.isUnlimited('users'), isTrue);
      expect(e.isUnlimited('warehouses'), isTrue);
      expect(e.isUnlimited('unknown'), isTrue);
    });
  });

  group('LimitChecker', () {
    final trial = LicenseEvaluator.evaluate(
      tenantId: 't-1',
      license: License(
        id: 'l',
        tenantId: 't-1',
        planCode: 'free_trial',
        status: LicenseStatus.trial,
        startsAt: start,
        expiresAt: DateTime.utc(2026, 1, 15),
      ),
      now: DateTime.utc(2026, 1, 5),
    );

    test('trial limits enforce users/branches/warehouses/devices', () {
      expect(LimitChecker.canAdd(trial, LimitResource.users, 0).allowed, isTrue);
      expect(LimitChecker.canAdd(trial, LimitResource.users, 1).allowed, isTrue);
      final full = LimitChecker.canAdd(trial, LimitResource.users, 2);
      expect(full.allowed, isFalse);
      expect(full.limit, 2);
      expect(full.remaining, 0);
      expect(full.toResult().failureOrNull!.code, 'PLAN_LIMIT_REACHED');
      expect(LimitChecker.canAdd(trial, LimitResource.branches, 1).allowed, isFalse);
      expect(LimitChecker.checkCount(trial, LimitResource.devices, 2).allowed, isTrue);
      expect(LimitChecker.checkCount(trial, LimitResource.devices, 3).allowed, isFalse);
    });

    test('unlimited plan never blocks', () {
      final ent = LicenseEvaluator.evaluate(
        tenantId: 't-1',
        license: activeLicense(planCode: 'enterprise', expiresAt: DateTime.utc(2027, 1, 1)),
        now: DateTime.utc(2026, 3, 1),
      );
      final check = LimitChecker.canAdd(ent, LimitResource.users, 10000);
      expect(check.allowed, isTrue);
      expect(check.isUnlimited, isTrue);
      expect(check.remaining, isNull);
      expect(check.toResult().isOk, isTrue);
    });
  });
}
