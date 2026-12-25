import 'package:professor_authentication/professor_authentication.dart';
import 'package:professor_core/professor_core.dart';

import 'admin_gateway.dart';

/// Result of probing the backend for the signed-in account's admin access.
enum AdminAccess { authorized, mfaChallenge, mfaSetup, forbidden }

/// Business layer for the Super Admin console.
///
/// All authorization, licence evaluation and audit logging happens in the
/// database. This service validates form input, maps errors to [AppFailure]
/// and translates backend states (AAL2 required, not an admin) into UI states.
class AdminService {
  AdminService({required AdminGateway gateway, required AuthService auth})
      : _gateway = gateway,
        _auth = auth;

  final AdminGateway _gateway;
  final AuthService _auth;

  AuthService get auth => _auth;

  // ---------------------------------------------------------------------------
  // Access probing
  // ---------------------------------------------------------------------------

  /// Checks whether the current session can call admin RPCs, or needs a TOTP
  /// step-up (AAL2), or is not a platform administrator.
  Future<AdminAccess> resolveAccess() async {
    if (_auth.currentUser == null) {
      throw const AppFailure('SESSION_EXPIRED', 'Please sign in again');
    }
    try {
      await _gateway.dashboardStats();
      return AdminAccess.authorized;
    } on AppFailure catch (failure) {
      if (_isMfaRequired(failure)) return _mfaStage();
      if (failure.code == 'PERMISSION_DENIED') return AdminAccess.forbidden;
      rethrow;
    } catch (error) {
      final failure = _map(error);
      if (_isMfaRequired(failure)) return _mfaStage();
      if (failure.code == 'PERMISSION_DENIED') return AdminAccess.forbidden;
      throw failure;
    }
  }

  Future<AdminAccess> _mfaStage() async {
    final factors = await _guard(_auth.verifiedFactors);
    return factors.isEmpty ? AdminAccess.mfaSetup : AdminAccess.mfaChallenge;
  }

  bool _isMfaRequired(AppFailure failure) {
    final text = '${failure.message} ${failure.details ?? ''}'.toLowerCase();
    return failure.code == 'MFA_REQUIRED' ||
        failure.code == 'MFA_REQUIRED_ERROR' ||
        text.contains('aal2') ||
        text.contains('multi-factor') ||
        text.contains('mfa is required');
  }

  // ---------------------------------------------------------------------------
  // Dashboard / tenants
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> dashboardStats() => _guard(_gateway.dashboardStats);

  Future<Map<String, dynamic>> listTenants({String? search, String? status, int limit = 50, int offset = 0}) {
    final safeLimit = limit.clamp(1, 200).toInt();
    final safeOffset = offset < 0 ? 0 : offset;
    return _guard(() => _gateway.listTenants(search: search, status: status, limit: safeLimit, offset: safeOffset));
  }

  Future<Map<String, dynamic>> getTenant(String tenantId) {
    _requireId(tenantId, 'tenant');
    return _guard(() => _gateway.getTenant(tenantId));
  }

  Future<Map<String, dynamic>> updateTenantStatus({required String tenantId, required String status, String? reason}) {
    _requireId(tenantId, 'tenant');
    if (!const ['active', 'suspended', 'cancelled'].contains(status)) {
      throw const AppFailure('VALIDATION_FAILED', 'Choose a valid business status');
    }
    final trimmed = _optional(reason);
    if (status != 'active' && trimmed == null) {
      throw const AppFailure('VALIDATION_FAILED', 'A reason is required for this status change');
    }
    return _guard(() => _gateway.updateTenantStatus(tenantId: tenantId, status: status, reason: trimmed));
  }

  Future<Map<String, dynamic>> deleteTenant({required String tenantId, required String confirmName, required String reason}) {
    _requireId(tenantId, 'tenant');
    if (confirmName.trim().isEmpty) {
      throw const AppFailure('VALIDATION_FAILED', 'Type the business name to confirm deletion');
    }
    _requireText(reason, 'Deletion reason');
    return _guard(() => _gateway.deleteTenant(tenantId: tenantId, confirmName: confirmName.trim(), reason: reason.trim()));
  }

  // ---------------------------------------------------------------------------
  // Licences
  // ---------------------------------------------------------------------------

  static const List<String> licenseTypes = ['paid', 'trial', 'internal'];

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
  }) {
    _requireId(tenantId, 'tenant');
    _requireText(planCode, 'Plan');
    if (!licenseTypes.contains(licenseType)) {
      throw const AppFailure('VALIDATION_FAILED', 'Choose a valid licence type');
    }
    if (graceDays != null && (graceDays < 0 || graceDays > 365)) {
      throw const AppFailure('VALIDATION_FAILED', 'Grace days must be between 0 and 365');
    }
    for (final entry in {'users': maxUsers, 'branches': maxBranches, 'warehouses': maxWarehouses, 'devices': maxDevices}.entries) {
      final value = entry.value;
      if (value != null && value < 0) {
        throw AppFailure('VALIDATION_FAILED', 'Limit for ${entry.key} cannot be negative');
      }
    }
    if (startsAt != null && expiresAt != null && !expiresAt.isAfter(startsAt)) {
      throw const AppFailure('VALIDATION_FAILED', 'Expiry must be after the start date');
    }
    return _guard(() => _gateway.issueLicense(
          tenantId: tenantId,
          planCode: planCode.trim().toLowerCase(),
          licenseType: licenseType,
          startsAt: startsAt,
          expiresAt: expiresAt,
          graceDays: graceDays,
          maxUsers: maxUsers,
          maxBranches: maxBranches,
          maxWarehouses: maxWarehouses,
          maxDevices: maxDevices,
          autoRenew: autoRenew,
          notes: _optional(notes),
          supersede: supersede,
        ));
  }

  Future<Map<String, dynamic>> updateLicense({required String licenseId, required Map<String, dynamic> changes, String? reason}) {
    _requireId(licenseId, 'licence');
    if (changes.isEmpty) {
      throw const AppFailure('VALIDATION_FAILED', 'Nothing to update');
    }
    return _guard(() => _gateway.updateLicense(licenseId: licenseId, changes: changes, reason: _optional(reason)));
  }

  Future<Map<String, dynamic>> extendLicense({required String licenseId, int? days, DateTime? newExpiresAt, String? reason}) {
    _requireId(licenseId, 'licence');
    if ((days == null) == (newExpiresAt == null)) {
      throw const AppFailure('VALIDATION_FAILED', 'Provide either a number of days or a new expiry date');
    }
    if (days != null && (days < 1 || days > 3660)) {
      throw const AppFailure('VALIDATION_FAILED', 'Days must be between 1 and 3660');
    }
    return _guard(() => _gateway.extendLicense(
          licenseId: licenseId,
          days: days,
          newExpiresAt: newExpiresAt,
          reason: _optional(reason),
        ));
  }

  Future<Map<String, dynamic>> renewLicense({required String licenseId, String? reason}) {
    _requireId(licenseId, 'licence');
    return _guard(() => _gateway.renewLicense(licenseId: licenseId, reason: _optional(reason)));
  }

  Future<Map<String, dynamic>> changePlan({required String licenseId, required String planCode, String? reason}) {
    _requireId(licenseId, 'licence');
    _requireText(planCode, 'Plan');
    return _guard(() => _gateway.changePlan(licenseId: licenseId, planCode: planCode.trim().toLowerCase(), reason: _optional(reason)));
  }

  Future<Map<String, dynamic>> suspendLicense({required String licenseId, String? reason}) {
    _requireId(licenseId, 'licence');
    return _guard(() => _gateway.suspendLicense(licenseId: licenseId, reason: _optional(reason)));
  }

  Future<Map<String, dynamic>> reactivateLicense({required String licenseId, String? reason}) {
    _requireId(licenseId, 'licence');
    return _guard(() => _gateway.reactivateLicense(licenseId: licenseId, reason: _optional(reason)));
  }

  Future<Map<String, dynamic>> cancelLicense({required String licenseId, String? reason}) {
    _requireId(licenseId, 'licence');
    return _guard(() => _gateway.cancelLicense(licenseId: licenseId, reason: _optional(reason)));
  }

  // ---------------------------------------------------------------------------
  // Plans
  // ---------------------------------------------------------------------------

  static const String planCodePattern = r'^[a-z0-9_]+$';
  static const List<String> billingCycles = ['monthly', 'quarterly', 'yearly', 'lifetime'];
  static const List<String> planFeatureKeys = ['pos', 'purchases', 'inventory', 'reports', 'multi_branch', 'api'];

  Future<List<Map<String, dynamic>>> listPlans() => _guard(_gateway.listPlans);

  Future<Map<String, dynamic>> upsertPlan(Map<String, dynamic> plan) {
    final code = (plan['code'] ?? '').toString().trim().toLowerCase();
    if (!RegExp(planCodePattern).hasMatch(code)) {
      throw const AppFailure('VALIDATION_FAILED', 'Plan code must contain lowercase letters, digits and underscores');
    }
    final name = (plan['name'] ?? '').toString().trim();
    if (name.isEmpty) {
      throw const AppFailure('VALIDATION_FAILED', 'Plan name is required');
    }
    final cycle = (plan['billing_cycle'] ?? 'monthly').toString();
    if (!billingCycles.contains(cycle)) {
      throw const AppFailure('VALIDATION_FAILED', 'Choose a valid billing cycle');
    }
    final clean = Map<String, dynamic>.from(plan);
    clean['code'] = code;
    clean['name'] = name;
    return _guard(() => _gateway.upsertPlan(clean));
  }

  // ---------------------------------------------------------------------------
  // Platform admins & audit logs
  // ---------------------------------------------------------------------------

  static const List<String> adminRoles = ['owner', 'admin', 'billing', 'support'];

  Future<List<Map<String, dynamic>>> listAdmins() => _guard(_gateway.listAdmins);

  Future<Map<String, dynamic>> setPlatformAdmin({
    required String email,
    required String role,
    required bool isActive,
    String? reason,
  }) {
    final normalized = email.trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(normalized)) {
      throw const AppFailure('VALIDATION_FAILED', 'Enter a valid email address');
    }
    if (!adminRoles.contains(role)) {
      throw const AppFailure('VALIDATION_FAILED', 'Choose a valid admin role');
    }
    return _guard(() => _gateway.setPlatformAdmin(
          email: normalized,
          role: role,
          isActive: isActive,
          reason: _optional(reason),
        ));
  }

  Future<Map<String, dynamic>> listAuditLogs({int limit = 50, int offset = 0, String? tenantId, String? action}) {
    final safeLimit = limit.clamp(1, 200).toInt();
    final safeOffset = offset < 0 ? 0 : offset;
    return _guard(() => _gateway.listAuditLogs(
          limit: safeLimit,
          offset: safeOffset,
          tenantId: _optional(tenantId),
          action: _optional(action),
        ));
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on AppFailure {
      rethrow;
    } catch (error) {
      throw _map(error);
    }
  }

  AppFailure _map(Object error) {
    final failure = ErrorMapper.map(error);
    final text = '${failure.message} ${failure.details ?? ''}'.toLowerCase();
    if (failure.code == 'PERMISSION_DENIED' &&
        (text.contains('aal2') || text.contains('multi-factor') || text.contains('mfa'))) {
      return AppFailure('MFA_REQUIRED', failure.message, details: failure.details, statusCode: failure.statusCode);
    }
    return failure;
  }

  String? _optional(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  void _requireText(String? value, String label) {
    if (value == null || value.trim().isEmpty) {
      throw AppFailure('VALIDATION_FAILED', '$label is required');
    }
  }

  void _requireId(String value, String label) {
    if (value.trim().isEmpty) {
      throw AppFailure('VALIDATION_FAILED', 'Missing $label reference');
    }
  }
}
