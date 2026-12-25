import 'package:professor_core/professor_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'errors.dart';
import 'models.dart';

/// Tenant discovery, onboarding, team and settings operations.
///
/// Every call here goes through RLS / SECURITY DEFINER RPCs; the client never
/// bypasses tenant isolation. Errors are mapped to [AppFailure].
class TenantService {
  TenantService(this._client);

  final SupabaseClient _client;

  static const String _membershipColumns =
      'id, tenant_id, branch_id, role_id, status, invited_email, joined_at, created_at, '
      'roles(key, name, name_ar), tenants(name, slug, status, base_currency, timezone)';

  /// Active and suspended memberships of the signed-in user.
  Future<List<TenantMembership>> listMyMemberships() async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) throw const AppFailure('SESSION_EXPIRED', 'Please sign in again');
    return _guard(() async {
      final rows = await _client
          .from('tenant_members')
          .select(_membershipColumns)
          .eq('user_id', uid)
          .order('created_at', ascending: true);
      return rows
          .map(TenantMembership.fromRow)
          .where((membership) => membership.tenantId.isNotEmpty && !membership.isPendingInvitation)
          .toList(growable: false);
    });
  }

  /// Pending invitations addressed to the signed-in user's email.
  Future<List<TenantMembership>> listPendingInvitations() async {
    return _guard(() async {
      final raw = await _client.rpc('get_my_invitations');
      final List<dynamic> list = raw is List ? raw : const <dynamic>[];
      return list
          .whereType<Map<String, dynamic>>()
          .map(TenantMembership.fromInvitationJson)
          .toList(growable: false);
    });
  }

  /// Creates a tenant with default branch, warehouse, chart of accounts,
  /// fiscal year and trial licence. Returns the created identifiers.
  Future<RegisteredTenant> registerTenant({
    required String businessName,
    String countryCode = 'YE',
    String baseCurrency = 'YER',
    String timezone = 'Asia/Aden',
    String? planCode,
  }) async {
    final name = businessName.trim();
    if (name.length < 2) {
      throw const AppFailure('VALIDATION_FAILED', 'Business name must be at least 2 characters');
    }
    final country = countryCode.trim().toUpperCase();
    if (!RegExp(r'^[A-Z]{2}$').hasMatch(country)) {
      throw const AppFailure('VALIDATION_FAILED', 'Country code must be a two-letter ISO code');
    }
    final currency = baseCurrency.trim().toUpperCase();
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw const AppFailure('VALIDATION_FAILED', 'Currency must be a three-letter ISO code');
    }
    final params = <String, dynamic>{
      'p_business_name': name,
      'p_country_code': country,
      'p_base_currency': currency,
      'p_timezone': timezone.trim(),
    };
    final plan = planCode?.trim();
    if (plan != null && plan.isNotEmpty) params['p_plan_code'] = plan;
    return _guard(() async {
      final raw = await _client.rpc('register_tenant', params: params);
      return RegisteredTenant.fromJson(Map<String, dynamic>.from(raw as Map));
    });
  }

  /// Accepts a pending invitation and returns the tenant id.
  Future<String> acceptInvitation(String memberId) async {
    if (memberId.trim().isEmpty) {
      throw const AppFailure('VALIDATION_FAILED', 'Missing invitation reference');
    }
    return _guard(() async {
      final raw = await _client.rpc('accept_tenant_invitation', params: {'p_member_id': memberId.trim()});
      return raw.toString();
    });
  }

  Future<Map<String, dynamic>> fetchTenant(String tenantId) async {
    return _guard(() async {
      final row = await _client.from('tenants').select().eq('id', tenantId).single();
      return Map<String, dynamic>.from(row);
    });
  }

  Future<List<TenantRole>> listRoles(String tenantId) async {
    return _guard(() async {
      final rows = await _client
          .from('roles')
          .select('key, name, name_ar, description, is_system')
          .or('tenant_id.is.null,tenant_id.eq.$tenantId')
          .order('name', ascending: true);
      return rows.map(TenantRole.fromJson).toList(growable: false);
    });
  }

  Future<List<TeamMember>> listMembers(String tenantId) async {
    return _guard(() async {
      final rows = await _client
          .from('tenant_members')
          .select('id, tenant_id, user_id, branch_id, status, invited_email, joined_at, created_at, roles(key, name, name_ar)')
          .eq('tenant_id', tenantId)
          .order('created_at', ascending: true);
      final userIds = rows.map((row) => row['user_id']).whereType<String>().toList(growable: false);
      final profiles = <String, Map<String, dynamic>>{};
      if (userIds.isNotEmpty) {
        final profileRows = await _client
            .from('profiles')
            .select('id, email, full_name, phone')
            .inFilter('id', userIds);
        for (final profile in profileRows) {
          final id = profile['id'];
          if (id != null) profiles[id.toString()] = Map<String, dynamic>.from(profile);
        }
      }
      return rows
          .map((row) {
            final userId = row['user_id']?.toString();
            return TeamMember.fromRow(row, profile: userId == null ? null : profiles[userId]);
          })
          .toList(growable: false);
    });
  }

  /// Invites an email to the tenant. Existing accounts are added as active
  /// members immediately; new accounts receive a pending invitation.
  Future<String> inviteMember({
    required String tenantId,
    required String email,
    required String roleKey,
  }) async {
    final normalized = email.trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(normalized)) {
      throw const AppFailure('VALIDATION_FAILED', 'Enter a valid email address');
    }
    if (roleKey.trim().isEmpty) {
      throw const AppFailure('VALIDATION_FAILED', 'Select a role');
    }
    return _guard(() async {
      final raw = await _client.rpc('invite_tenant_member', params: {
        'p_tenant_id': tenantId,
        'p_email': normalized,
        'p_role_key': roleKey.trim(),
      });
      return raw.toString();
    });
  }

  /// Changes a member's role and/or status. Pass `null` to leave a field as is.
  Future<void> updateMember({required String memberId, String? roleKey, String? status}) async {
    await _guard(() async {
      await _client.rpc('update_tenant_member', params: {
        'p_member_id': memberId,
        'p_role_key': roleKey,
        'p_status': status,
      });
    });
  }

  /// Merges [settings] into the tenant's JSON settings and returns the result.
  Future<Map<String, dynamic>> updateSettings({
    required String tenantId,
    required Map<String, dynamic> settings,
  }) async {
    return _guard(() async {
      final raw = await _client.rpc('update_tenant_settings', params: {
        'p_tenant_id': tenantId,
        'p_settings': settings,
      });
      return Map<String, dynamic>.from(raw as Map);
    });
  }

  /// Server-evaluated licence entitlements and the caller's role/permissions.
  Future<Map<String, dynamic>> myEntitlements(String tenantId) async {
    return _guard(() async {
      final raw = await _client.rpc('get_my_entitlements', params: {'p_tenant_id': tenantId});
      return Map<String, dynamic>.from(raw as Map);
    });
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
