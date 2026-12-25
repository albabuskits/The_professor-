/// Value models shared by authentication, tenant and team services.
library;

String _str(Object? value, [String fallback = '']) {
  if (value == null) return fallback;
  final text = value.toString();
  return text.isEmpty ? fallback : text;
}

String? _strOrNull(Object? value) {
  if (value == null) return null;
  final text = value.toString();
  return text.isEmpty ? null : text;
}

DateTime? _dateOrNull(Object? value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  return DateTime.tryParse(value.toString());
}

Map<String, dynamic> _mapOrEmpty(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return const <String, dynamic>{};
}

/// Authenticated user profile, merged from Supabase auth and `public.profiles`.
class AuthUser {
  const AuthUser({
    required this.id,
    this.email,
    this.fullName = '',
    this.phone,
    this.locale = 'ar',
    this.preferredTheme = 'system',
    this.emailConfirmed = false,
  });

  final String id;
  final String? email;
  final String fullName;
  final String? phone;
  final String locale;
  final String preferredTheme;
  final bool emailConfirmed;

  String get displayName {
    final trimmed = fullName.trim();
    if (trimmed.isNotEmpty) return trimmed;
    final mail = email;
    if (mail != null && mail.contains('@')) return mail.split('@').first;
    return mail ?? id;
  }

  factory AuthUser.fromJson(Map<String, dynamic> json) {
    final metadata = _mapOrEmpty(json['user_metadata']);
    final profile = _mapOrEmpty(json['profile']);
    return AuthUser(
      id: _str(json['id']),
      email: _strOrNull(json['email']),
      fullName: _str(profile['full_name'] ?? json['full_name'] ?? metadata['full_name']),
      phone: _strOrNull(profile['phone'] ?? json['phone'] ?? metadata['phone']),
      locale: _str(profile['locale'] ?? json['locale'], 'ar'),
      preferredTheme: _str(profile['preferred_theme'] ?? json['preferred_theme'], 'system'),
      emailConfirmed: json['email_confirmed'] == true ||
          json['email_confirmed_at'] != null ||
          json['confirmed_at'] != null,
    );
  }

  factory AuthUser.fromProfile({
    required String id,
    String? email,
    Map<String, dynamic>? userMetadata,
    Map<String, dynamic>? profile,
    bool emailConfirmed = false,
  }) {
    return AuthUser.fromJson({
      'id': id,
      'email': email,
      'user_metadata': userMetadata ?? const <String, dynamic>{},
      'profile': profile,
      'email_confirmed': emailConfirmed,
    });
  }

  AuthUser copyWith({
    String? fullName,
    String? phone,
    String? locale,
    String? preferredTheme,
    bool? emailConfirmed,
  }) {
    return AuthUser(
      id: id,
      email: email,
      fullName: fullName ?? this.fullName,
      phone: phone ?? this.phone,
      locale: locale ?? this.locale,
      preferredTheme: preferredTheme ?? this.preferredTheme,
      emailConfirmed: emailConfirmed ?? this.emailConfirmed,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'email': email,
        'full_name': fullName,
        'phone': phone,
        'locale': locale,
        'preferred_theme': preferredTheme,
        'email_confirmed': emailConfirmed,
      };
}

/// Outcome of `signUp`: a session may be absent while email confirmation is
/// pending, in which case [requiresEmailConfirmation] is true.
class AuthSignUpResult {
  const AuthSignUpResult({this.user, this.requiresEmailConfirmation = false});

  final AuthUser? user;
  final bool requiresEmailConfirmation;
}

/// Authenticator assurance level of the current session.
class MfaAssurance {
  const MfaAssurance({this.currentLevel, this.nextLevel, this.methods = const []});

  final String? currentLevel;
  final String? nextLevel;
  final List<String> methods;

  bool get isAal2 => currentLevel == 'aal2';
  bool get needsSecondFactor => nextLevel == 'aal2' && currentLevel != 'aal2';
}

/// A TOTP factor enrolled on the account.
class MfaFactor {
  const MfaFactor({
    required this.id,
    required this.factorType,
    required this.status,
    this.friendlyName,
    this.createdAt,
  });

  final String id;
  final String factorType;
  final String status;
  final String? friendlyName;
  final DateTime? createdAt;

  bool get isVerified => status == 'verified';
  bool get isTotp => factorType == 'totp';
  String get label => (friendlyName ?? '').trim().isNotEmpty ? friendlyName!.trim() : 'Authenticator';

  factory MfaFactor.fromJson(Map<String, dynamic> json) => MfaFactor(
        id: _str(json['id']),
        factorType: _str(json['factor_type'] ?? json['factorType'], 'totp'),
        status: _str(json['status'], 'unverified'),
        friendlyName: _strOrNull(json['friendly_name'] ?? json['friendlyName']),
        createdAt: _dateOrNull(json['created_at'] ?? json['createdAt']),
      );
}

/// Result of enrolling a new TOTP authenticator. [secret] must be shown once
/// for manual entry; [qrCode] is an SVG data URI.
class MfaEnrollment {
  const MfaEnrollment({
    required this.factorId,
    required this.secret,
    required this.qrCode,
    required this.uri,
  });

  final String factorId;
  final String secret;
  final String qrCode;
  final String uri;
}

/// A user's membership of a tenant (active or pending invitation).
class TenantMembership {
  const TenantMembership({
    required this.memberId,
    required this.tenantId,
    required this.tenantName,
    this.tenantSlug = '',
    this.tenantStatus = 'active',
    required this.roleKey,
    this.roleName = '',
    this.roleNameAr = '',
    this.status = 'active',
    this.branchId,
    this.invitedEmail,
    this.baseCurrency = 'YER',
    this.timezone = 'Asia/Aden',
    this.createdAt,
    this.joinedAt,
  });

  final String memberId;
  final String tenantId;
  final String tenantName;
  final String tenantSlug;
  final String tenantStatus;
  final String roleKey;
  final String roleName;
  final String roleNameAr;
  final String status;
  final String? branchId;
  final String? invitedEmail;
  final String baseCurrency;
  final String timezone;
  final DateTime? createdAt;
  final DateTime? joinedAt;

  bool get isActive => status == 'active';
  bool get isPendingInvitation => status == 'invited';
  bool get isOwner => roleKey == 'owner';
  bool get isAdmin => roleKey == 'owner' || roleKey == 'admin';
  bool get canManageTeam => isAdmin;
  bool get canManageSettings => isAdmin;
  bool get canManageBilling => isOwner;

  String localizedRoleName(bool arabic) {
    if (arabic && roleNameAr.isNotEmpty) return roleNameAr;
    if (roleName.isNotEmpty) return roleName;
    return roleKey;
  }

  /// Parses a `tenant_members` row with embedded `roles` and `tenants`.
  factory TenantMembership.fromRow(Map<String, dynamic> row) {
    final role = _mapOrEmpty(row['roles']);
    final tenant = _mapOrEmpty(row['tenants']);
    return TenantMembership(
      memberId: _str(row['id']),
      tenantId: _str(row['tenant_id']),
      tenantName: _str(tenant['name']),
      tenantSlug: _str(tenant['slug']),
      tenantStatus: _str(tenant['status'], 'active'),
      roleKey: _str(role['key']),
      roleName: _str(role['name']),
      roleNameAr: _str(role['name_ar']),
      status: _str(row['status'], 'active'),
      branchId: _strOrNull(row['branch_id']),
      invitedEmail: _strOrNull(row['invited_email']),
      baseCurrency: _str(tenant['base_currency'], 'YER'),
      timezone: _str(tenant['timezone'], 'Asia/Aden'),
      createdAt: _dateOrNull(row['created_at']),
      joinedAt: _dateOrNull(row['joined_at']),
    );
  }

  /// Parses an element returned by the `get_my_invitations` RPC.
  factory TenantMembership.fromInvitationJson(Map<String, dynamic> json) {
    return TenantMembership(
      memberId: _str(json['member_id']),
      tenantId: _str(json['tenant_id']),
      tenantName: _str(json['tenant_name']),
      tenantSlug: _str(json['tenant_slug']),
      tenantStatus: _str(json['tenant_status'], 'active'),
      roleKey: _str(json['role_key']),
      roleName: _str(json['role_name']),
      roleNameAr: _str(json['role_name_ar']),
      status: 'invited',
      invitedEmail: _strOrNull(json['invited_email']),
      createdAt: _dateOrNull(json['created_at']),
    );
  }
}

/// Tenant created through `register_tenant`.
class RegisteredTenant {
  const RegisteredTenant({
    required this.tenantId,
    required this.slug,
    required this.branchId,
    required this.warehouseId,
    required this.cashAccountId,
    required this.licenseId,
    required this.fiscalYearId,
    required this.trialEndsAt,
  });

  final String tenantId;
  final String slug;
  final String branchId;
  final String warehouseId;
  final String cashAccountId;
  final String licenseId;
  final String fiscalYearId;
  final DateTime? trialEndsAt;

  factory RegisteredTenant.fromJson(Map<String, dynamic> json) => RegisteredTenant(
        tenantId: _str(json['tenant_id']),
        slug: _str(json['slug']),
        branchId: _str(json['branch_id']),
        warehouseId: _str(json['warehouse_id']),
        cashAccountId: _str(json['cash_account_id']),
        licenseId: _str(json['license_id']),
        fiscalYearId: _str(json['fiscal_year_id']),
        trialEndsAt: _dateOrNull(json['trial_ends_at']),
      );
}

/// A member of a tenant's team with profile data when available.
class TeamMember {
  const TeamMember({
    required this.memberId,
    required this.tenantId,
    required this.roleKey,
    this.roleName = '',
    this.roleNameAr = '',
    this.status = 'active',
    this.userId,
    this.email,
    this.fullName = '',
    this.phone,
    this.branchId,
    this.joinedAt,
  });

  final String memberId;
  final String tenantId;
  final String roleKey;
  final String roleName;
  final String roleNameAr;
  final String status;
  final String? userId;
  final String? email;
  final String fullName;
  final String? phone;
  final String? branchId;
  final DateTime? joinedAt;

  bool get isActive => status == 'active';
  bool get isInvited => status == 'invited';
  bool get isOwner => roleKey == 'owner';
  String get displayName => fullName.trim().isNotEmpty ? fullName.trim() : (email ?? memberId);

  String localizedRoleName(bool arabic) {
    if (arabic && roleNameAr.isNotEmpty) return roleNameAr;
    if (roleName.isNotEmpty) return roleName;
    return roleKey;
  }

  factory TeamMember.fromRow(Map<String, dynamic> row, {Map<String, dynamic>? profile}) {
    final role = _mapOrEmpty(row['roles']);
    final prof = profile ?? _mapOrEmpty(row['profiles']);
    return TeamMember(
      memberId: _str(row['id']),
      tenantId: _str(row['tenant_id']),
      roleKey: _str(role['key']),
      roleName: _str(role['name']),
      roleNameAr: _str(role['name_ar']),
      status: _str(row['status'], 'active'),
      userId: _strOrNull(row['user_id']),
      email: _strOrNull(prof['email'] ?? row['invited_email']),
      fullName: _str(prof['full_name']),
      phone: _strOrNull(prof['phone']),
      branchId: _strOrNull(row['branch_id']),
      joinedAt: _dateOrNull(row['joined_at']),
    );
  }
}

/// Role definition available for assignment.
class TenantRole {
  const TenantRole({
    required this.key,
    required this.name,
    this.nameAr = '',
    this.description = '',
    this.isSystem = false,
  });

  final String key;
  final String name;
  final String nameAr;
  final String description;
  final bool isSystem;

  String localizedName(bool arabic) => arabic && nameAr.isNotEmpty ? nameAr : name;

  factory TenantRole.fromJson(Map<String, dynamic> json) => TenantRole(
        key: _str(json['key']),
        name: _str(json['name']),
        nameAr: _str(json['name_ar']),
        description: _str(json['description']),
        isSystem: json['is_system'] == true,
      );
}
