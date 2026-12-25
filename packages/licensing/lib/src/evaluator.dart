import 'entitlements.dart';
import 'models.dart';

/// Mirrors `app.license_entitlements()` from the backend for offline UI gating
/// and unit tests. The database remains authoritative for every write.
class LicenseEvaluator {
  const LicenseEvaluator._();

  static Entitlements evaluate({
    required String tenantId,
    License? license,
    Plan? plan,
    required DateTime now,
    AccessMode expiredMode = AccessMode.readOnly,
    String tenantStatus = 'active',
    String? currency,
    String? roleKey,
    Set<String> permissions = const {},
  }) {
    final resolvedPlan = plan ?? (license == null ? null : Plan.byCode(license.planCode));
    final features = resolvedPlan?.features ?? const <String>{};

    int? limit(int? overrideValue, int? planValue) => overrideValue ?? planValue;

    Entitlements build({
      required LicenseStatus effectiveStatus,
      required AccessMode accessMode,
      required String? reason,
      bool inGrace = false,
      int daysRemaining = 0,
    }) =>
        Entitlements(
          tenantId: tenantId,
          effectiveStatus: effectiveStatus,
          accessMode: accessMode,
          planCode: license?.planCode ?? resolvedPlan?.code ?? 'free_trial',
          planName: license?.planName ?? resolvedPlan?.name ?? '',
          features: features,
          maxUsers: limit(license?.maxUsersOverride, resolvedPlan?.maxUsers),
          maxBranches: limit(license?.maxBranchesOverride, resolvedPlan?.maxBranches),
          maxWarehouses: limit(license?.maxWarehousesOverride, resolvedPlan?.maxWarehouses),
          maxDevices: limit(license?.maxDevicesOverride, resolvedPlan?.maxDevices),
          inGrace: inGrace,
          daysRemaining: daysRemaining,
          reason: reason,
          currency: currency,
          roleKey: roleKey,
          permissions: permissions,
          expiresAt: license?.expiresAt,
          graceUntil: license?.graceUntil,
        );

    final stored = license?.status ?? LicenseStatus.none;

    if (tenantStatus != 'active') {
      final reason = switch (tenantStatus) {
        'pending' => 'tenant_pending',
        'suspended' => 'tenant_suspended',
        'cancelled' => 'tenant_cancelled',
        'deleted' => 'tenant_deleted',
        _ => 'tenant_$tenantStatus',
      };
      return build(effectiveStatus: stored, accessMode: AccessMode.blocked, reason: reason);
    }
    if (license == null) {
      return const Entitlements(
        tenantId: '',
        effectiveStatus: LicenseStatus.none,
        accessMode: AccessMode.blocked,
        planCode: 'free_trial',
        planName: '',
        features: {},
        maxUsers: 0,
        maxBranches: 0,
        maxWarehouses: 0,
        maxDevices: 0,
        inGrace: false,
        daysRemaining: 0,
        reason: 'no_license',
      ).copyWithTenant(tenantId);
    }
    if (stored == LicenseStatus.suspended || stored == LicenseStatus.cancelled) {
      return build(
        effectiveStatus: stored,
        accessMode: AccessMode.blocked,
        reason: 'license_${stored.name}',
      );
    }
    final expiresAt = license.expiresAt;
    final rawDays = expiresAt == null ? 0 : (expiresAt.difference(now).inSeconds / 86400).floor();
    final daysRemaining = rawDays < 0 ? 0 : rawDays;
    if (now.isBefore(license.startsAt)) {
      return build(effectiveStatus: stored, accessMode: AccessMode.blocked, reason: 'license_not_started');
    }
    if (expiresAt == null || !now.isAfter(expiresAt)) {
      return build(effectiveStatus: stored, accessMode: AccessMode.full, reason: null, daysRemaining: daysRemaining);
    }
    final graceUntil = license.graceUntil ?? expiresAt;
    if (!now.isAfter(graceUntil)) {
      return build(
        effectiveStatus: stored,
        accessMode: AccessMode.full,
        reason: 'grace_period',
        inGrace: true,
        daysRemaining: 0,
      );
    }
    return build(
      effectiveStatus: LicenseStatus.expired,
      accessMode: expiredMode,
      reason: 'license_expired',
      daysRemaining: 0,
    );
  }
}

extension on Entitlements {
  Entitlements copyWithTenant(String id) => Entitlements(
        tenantId: id,
        effectiveStatus: effectiveStatus,
        accessMode: accessMode,
        planCode: planCode,
        planName: planName,
        features: features,
        maxUsers: maxUsers,
        maxBranches: maxBranches,
        maxWarehouses: maxWarehouses,
        maxDevices: maxDevices,
        inGrace: inGrace,
        daysRemaining: daysRemaining,
        reason: reason,
        currency: currency,
        roleKey: roleKey,
        permissions: permissions,
        expiresAt: expiresAt,
        graceUntil: graceUntil,
      );
}
