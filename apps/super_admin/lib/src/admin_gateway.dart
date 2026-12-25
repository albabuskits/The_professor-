import 'package:supabase_flutter/supabase_flutter.dart';

/// Transport abstraction for every Super Admin RPC.
///
/// The backend re-checks platform-admin membership, role and AAL2 on every
/// call; nothing here can widen access.
abstract interface class AdminGateway {
  Future<Map<String, dynamic>> dashboardStats();

  Future<Map<String, dynamic>> listTenants({String? search, String? status, int limit = 50, int offset = 0});

  Future<Map<String, dynamic>> getTenant(String tenantId);

  Future<Map<String, dynamic>> updateTenantStatus({required String tenantId, required String status, String? reason});

  Future<Map<String, dynamic>> deleteTenant({required String tenantId, required String confirmName, required String reason});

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
  });

  Future<Map<String, dynamic>> updateLicense({required String licenseId, required Map<String, dynamic> changes, String? reason});

  Future<Map<String, dynamic>> extendLicense({required String licenseId, int? days, DateTime? newExpiresAt, String? reason});

  Future<Map<String, dynamic>> renewLicense({required String licenseId, String? reason});

  Future<Map<String, dynamic>> changePlan({required String licenseId, required String planCode, String? reason});

  Future<Map<String, dynamic>> suspendLicense({required String licenseId, String? reason});

  Future<Map<String, dynamic>> reactivateLicense({required String licenseId, String? reason});

  Future<Map<String, dynamic>> cancelLicense({required String licenseId, String? reason});

  Future<List<Map<String, dynamic>>> listPlans();

  Future<Map<String, dynamic>> upsertPlan(Map<String, dynamic> plan);

  Future<List<Map<String, dynamic>>> listAdmins();

  Future<Map<String, dynamic>> setPlatformAdmin({required String email, required String role, required bool isActive, String? reason});

  Future<Map<String, dynamic>> listAuditLogs({int limit = 50, int offset = 0, String? tenantId, String? action});
}

class SupabaseAdminGateway implements AdminGateway {
  SupabaseAdminGateway(this._client);

  final SupabaseClient _client;

  Future<Map<String, dynamic>> _rpcMap(String fn, [Map<String, dynamic>? params]) async {
    final raw = await _client.rpc(fn, params: params);
    return raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
  }

  Future<List<Map<String, dynamic>>> _rpcList(String fn, [Map<String, dynamic>? params]) async {
    final raw = await _client.rpc(fn, params: params);
    if (raw is List) {
      return raw.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList(growable: false);
    }
    if (raw is Map && raw['items'] is List) {
      return (raw['items'] as List).whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList(growable: false);
    }
    return const [];
  }

  static String? _iso(DateTime? value) => value?.toUtc().toIso8601String();

  @override
  Future<Map<String, dynamic>> dashboardStats() => _rpcMap('admin_dashboard_stats');

  @override
  Future<Map<String, dynamic>> listTenants({String? search, String? status, int limit = 50, int offset = 0}) {
    final trimmed = search?.trim();
    return _rpcMap('admin_list_tenants', {
      'p_search': trimmed == null || trimmed.isEmpty ? null : trimmed,
      'p_status': status == null || status.isEmpty ? null : status,
      'p_limit': limit,
      'p_offset': offset,
    });
  }

  @override
  Future<Map<String, dynamic>> getTenant(String tenantId) => _rpcMap('admin_get_tenant', {'p_tenant_id': tenantId});

  @override
  Future<Map<String, dynamic>> updateTenantStatus({required String tenantId, required String status, String? reason}) =>
      _rpcMap('admin_update_tenant_status', {'p_tenant_id': tenantId, 'p_status': status, 'p_reason': reason});

  @override
  Future<Map<String, dynamic>> deleteTenant({required String tenantId, required String confirmName, required String reason}) =>
      _rpcMap('admin_delete_tenant', {'p_tenant_id': tenantId, 'p_confirm_name': confirmName, 'p_reason': reason});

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
  }) =>
      _rpcMap('admin_issue_license', {
        'p_tenant_id': tenantId,
        'p_plan_code': planCode,
        'p_license_type': licenseType,
        'p_starts_at': _iso(startsAt),
        'p_expires_at': _iso(expiresAt),
        'p_grace_days': graceDays,
        'p_max_users': maxUsers,
        'p_max_branches': maxBranches,
        'p_max_warehouses': maxWarehouses,
        'p_max_devices': maxDevices,
        'p_auto_renew': autoRenew,
        'p_notes': notes,
        'p_supersede': supersede,
      });

  @override
  Future<Map<String, dynamic>> updateLicense({required String licenseId, required Map<String, dynamic> changes, String? reason}) =>
      _rpcMap('admin_update_license', {'p_license_id': licenseId, 'p_changes': changes, 'p_reason': reason});

  @override
  Future<Map<String, dynamic>> extendLicense({required String licenseId, int? days, DateTime? newExpiresAt, String? reason}) =>
      _rpcMap('admin_extend_license', {
        'p_license_id': licenseId,
        'p_days': days,
        'p_new_expires_at': _iso(newExpiresAt),
        'p_reason': reason,
      });

  @override
  Future<Map<String, dynamic>> renewLicense({required String licenseId, String? reason}) =>
      _rpcMap('admin_renew_license', {'p_license_id': licenseId, 'p_reason': reason});

  @override
  Future<Map<String, dynamic>> changePlan({required String licenseId, required String planCode, String? reason}) =>
      _rpcMap('admin_change_plan', {'p_license_id': licenseId, 'p_plan_code': planCode, 'p_reason': reason});

  @override
  Future<Map<String, dynamic>> suspendLicense({required String licenseId, String? reason}) =>
      _rpcMap('admin_suspend_license', {'p_license_id': licenseId, 'p_reason': reason});

  @override
  Future<Map<String, dynamic>> reactivateLicense({required String licenseId, String? reason}) =>
      _rpcMap('admin_reactivate_license', {'p_license_id': licenseId, 'p_reason': reason});

  @override
  Future<Map<String, dynamic>> cancelLicense({required String licenseId, String? reason}) =>
      _rpcMap('admin_cancel_license', {'p_license_id': licenseId, 'p_reason': reason});

  @override
  Future<List<Map<String, dynamic>>> listPlans() => _rpcList('admin_list_plans');

  @override
  Future<Map<String, dynamic>> upsertPlan(Map<String, dynamic> plan) => _rpcMap('admin_upsert_plan', {'p_plan': plan});

  @override
  Future<List<Map<String, dynamic>>> listAdmins() => _rpcList('admin_list_admins');

  @override
  Future<Map<String, dynamic>> setPlatformAdmin({required String email, required String role, required bool isActive, String? reason}) =>
      _rpcMap('admin_set_platform_admin', {
        'p_user_email': email,
        'p_role': role,
        'p_is_active': isActive,
        'p_reason': reason,
      });

  @override
  Future<Map<String, dynamic>> listAuditLogs({int limit = 50, int offset = 0, String? tenantId, String? action}) =>
      _rpcMap('admin_list_audit_logs', {
        'p_limit': limit,
        'p_offset': offset,
        'p_tenant_id': tenantId,
        'p_action': action,
      });
}
