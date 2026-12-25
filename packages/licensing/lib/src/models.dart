enum LicenseStatus {
  trial,
  active,
  grace,
  expired,
  suspended,
  cancelled,
  none;

  static LicenseStatus parse(Object? value) {
    final v = value?.toString().toLowerCase();
    for (final s in LicenseStatus.values) {
      if (s.name == v) return s;
    }
    return LicenseStatus.none;
  }

  String get label => switch (this) {
        LicenseStatus.trial => 'Trial',
        LicenseStatus.active => 'Active',
        LicenseStatus.grace => 'Grace period',
        LicenseStatus.expired => 'Expired',
        LicenseStatus.suspended => 'Suspended',
        LicenseStatus.cancelled => 'Cancelled',
        LicenseStatus.none => 'No licence',
      };
}

enum AccessMode {
  full,
  readOnly,
  blocked;

  static AccessMode parse(Object? value) {
    final v = value?.toString().toLowerCase();
    if (v == 'full') return AccessMode.full;
    if (v == 'read_only' || v == 'readonly') return AccessMode.readOnly;
    return AccessMode.blocked;
  }
}

enum BillingCycle {
  monthly,
  quarterly,
  yearly,
  once,
  free;

  static BillingCycle parse(Object? value) {
    final v = value?.toString().toLowerCase();
    for (final c in BillingCycle.values) {
      if (c.name == v) return c;
    }
    return BillingCycle.monthly;
  }
}

class Plan {
  const Plan({
    required this.code,
    required this.name,
    required this.nameAr,
    required this.price,
    required this.billingCycle,
    required this.maxUsers,
    required this.maxBranches,
    required this.maxWarehouses,
    required this.maxDevices,
    this.features = const {},
    this.isSelfService = false,
    this.trialDays = 0,
    this.isActive = true,
  });

  final String code;
  final String name;
  final String nameAr;
  final String price;
  final BillingCycle billingCycle;
  final int? maxUsers;
  final int? maxBranches;
  final int? maxWarehouses;
  final int? maxDevices;
  final Set<String> features;
  final bool isSelfService;
  final int trialDays;
  final bool isActive;

  bool get isUnlimited =>
      maxUsers == null && maxBranches == null && maxWarehouses == null && maxDevices == null;

  static final List<Plan> builtIn = [
    const Plan(
      code: 'free_trial',
      name: 'Free Trial',
      nameAr: 'تجربة مجانية',
      price: '0',
      billingCycle: BillingCycle.free,
      maxUsers: 2,
      maxBranches: 1,
      maxWarehouses: 1,
      maxDevices: 2,
      isSelfService: true,
      trialDays: 14,
      features: {'sales', 'purchases', 'inventory', 'basic_reports'},
    ),
    const Plan(
      code: 'basic',
      name: 'Basic',
      nameAr: 'أساسي',
      price: '19',
      billingCycle: BillingCycle.monthly,
      maxUsers: 5,
      maxBranches: 2,
      maxWarehouses: 2,
      maxDevices: 5,
      features: {'sales', 'purchases', 'inventory', 'basic_reports', 'pos'},
    ),
    const Plan(
      code: 'professional',
      name: 'Professional',
      nameAr: 'احترافي',
      price: '49',
      billingCycle: BillingCycle.monthly,
      maxUsers: 20,
      maxBranches: 5,
      maxWarehouses: 5,
      maxDevices: 20,
      features: {
        'sales', 'purchases', 'inventory', 'basic_reports', 'advanced_reports',
        'pos', 'multi_warehouse', 'cash_closing', 'bank_reconciliation', 'manufacturing_lite',
      },
    ),
    const Plan(
      code: 'enterprise',
      name: 'Enterprise',
      nameAr: 'المؤسسات',
      price: '990',
      billingCycle: BillingCycle.yearly,
      maxUsers: null,
      maxBranches: null,
      maxWarehouses: null,
      maxDevices: null,
      features: {
        'sales', 'purchases', 'inventory', 'basic_reports', 'advanced_reports',
        'pos', 'multi_warehouse', 'cash_closing', 'bank_reconciliation',
        'manufacturing_lite', 'api_access', 'priority_support',
      },
    ),
  ];

  static Plan? byCode(String code) {
    for (final p in builtIn) {
      if (p.code == code) return p;
    }
    return null;
  }
}

class License {
  const License({
    required this.id,
    required this.tenantId,
    this.planCode = 'free_trial',
    this.planName = 'Free Trial',
    this.status = LicenseStatus.trial,
    required this.startsAt,
    this.expiresAt,
    this.graceUntil,
    this.cancelledAt,
    this.suspendedAt,
    this.priceOverride,
    this.maxUsersOverride,
    this.maxBranchesOverride,
    this.maxWarehousesOverride,
    this.maxDevicesOverride,
  });

  final String id;
  final String tenantId;
  final String planCode;
  final String planName;
  final LicenseStatus status;
  final DateTime startsAt;
  final DateTime? expiresAt;
  final DateTime? graceUntil;
  final DateTime? cancelledAt;
  final DateTime? suspendedAt;

  /// Optional per-tenant overrides configured by the platform admin.
  final String? priceOverride;
  final int? maxUsersOverride;
  final int? maxBranchesOverride;
  final int? maxWarehousesOverride;
  final int? maxDevicesOverride;
}
