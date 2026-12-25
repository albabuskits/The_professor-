import 'models.dart';

/// Server-computed entitlements snapshot (from `get_my_entitlements` or the
/// `validate-license` Edge Function). UI gating only.
class Entitlements {
  const Entitlements({
    required this.tenantId,
    required this.effectiveStatus,
    required this.accessMode,
    required this.planCode,
    required this.planName,
    required this.features,
    required this.maxUsers,
    required this.maxBranches,
    required this.maxWarehouses,
    required this.maxDevices,
    required this.inGrace,
    required this.daysRemaining,
    this.reason,
    this.currency,
    this.roleKey,
    this.permissions = const {},
    this.expiresAt,
    this.graceUntil,
  });

  final String tenantId;
  final LicenseStatus effectiveStatus;
  final AccessMode accessMode;
  final String planCode;
  final String planName;
  final Set<String> features;
  final int? maxUsers;
  final int? maxBranches;
  final int? maxWarehouses;
  final int? maxDevices;
  final bool inGrace;
  final int daysRemaining;
  final String? reason;
  final String? currency;
  final String? roleKey;
  final Set<String> permissions;
  final DateTime? expiresAt;
  final DateTime? graceUntil;

  bool get canWrite => accessMode == AccessMode.full;
  bool get canRead => accessMode != AccessMode.blocked;
  bool get isReadOnly => accessMode == AccessMode.readOnly;

  bool hasFeature(String feature) => features.contains(feature) || features.contains('*');
  bool hasPermission(String permission) =>
      permissions.contains('*') || permissions.contains(permission);
  bool isUnlimited(String limit) => switch (limit) {
        'users' => maxUsers == null,
        'branches' => maxBranches == null,
        'warehouses' => maxWarehouses == null,
        'devices' => maxDevices == null,
        _ => true,
      };

  static int? _intOrNull(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    final parsed = int.tryParse(value.toString());
    return parsed;
  }

  static Set<String> _stringSet(Object? value) {
    if (value is List) return value.map((e) => e.toString()).toSet();
    if (value is Set) return value.map((e) => e.toString()).toSet();
    if (value is Map) {
      return value.entries.where((e) => e.value == true || e.value == 1).map((e) => e.key.toString()).toSet();
    }
    return const {};
  }

  static DateTime? _date(Object? value) {
    if (value == null) return null;
    return DateTime.tryParse(value.toString());
  }

  static int? _limitFrom(Map<String, dynamic> limits, List<String> keys) {
    for (final key in keys) {
      if (limits.containsKey(key)) {
        final v = _intOrNull(limits[key]);
        return v;
      }
    }
    return null;
  }

  /// Parses the JSON returned by the backend. Supports both the raw
  /// `app.license_entitlements` shape and nested `limits` objects.
  factory Entitlements.fromJson(Map<String, dynamic> json) {
    final limits = (json['limits'] is Map) ? Map<String, dynamic>.from(json['limits'] as Map) : const <String, dynamic>{};
    final source = {...limits, ...json};
    return Entitlements(
      tenantId: (json['tenant_id'] ?? '').toString(),
      effectiveStatus: LicenseStatus.parse(json['effective_status'] ?? json['status']),
      accessMode: AccessMode.parse(json['access_mode']),
      planCode: (json['plan_code'] ?? json['plan'] ?? 'free_trial').toString(),
      planName: (json['plan_name'] ?? '').toString(),
      features: _stringSet(json['features']),
      maxUsers: _limitFrom(source, ['max_users', 'users']),
      maxBranches: _limitFrom(source, ['max_branches', 'branches']),
      maxWarehouses: _limitFrom(source, ['max_warehouses', 'warehouses']),
      maxDevices: _limitFrom(source, ['max_devices', 'devices']),
      inGrace: json['in_grace'] == true,
      daysRemaining: _intOrNull(json['days_remaining']) ?? 0,
      reason: json['reason']?.toString(),
      currency: json['currency']?.toString(),
      roleKey: json['role_key']?.toString(),
      permissions: _stringSet(json['permissions']),
      expiresAt: _date(json['expires_at']),
      graceUntil: _date(json['grace_until']),
    );
  }

  Map<String, dynamic> toJson() => {
        'tenant_id': tenantId,
        'effective_status': effectiveStatus.name,
        'access_mode': accessMode == AccessMode.readOnly ? 'read_only' : accessMode.name,
        'plan_code': planCode,
        'plan_name': planName,
        'features': features.toList(),
        'max_users': maxUsers,
        'max_branches': maxBranches,
        'max_warehouses': maxWarehouses,
        'max_devices': maxDevices,
        'in_grace': inGrace,
        'days_remaining': daysRemaining,
        'reason': reason,
        'currency': currency,
        'role_key': roleKey,
        'permissions': permissions.toList(),
        'expires_at': expiresAt?.toIso8601String(),
        'grace_until': graceUntil?.toIso8601String(),
      };
}
