import 'package:professor_core/professor_core.dart';

import 'entitlements.dart';

enum LimitResource { users, branches, warehouses, devices }

/// Result of a plan-limit check. Mirrors the backend `app.check_plan_limit`
/// which raises `P0001` when a limit is exceeded.
class LimitCheck {
  const LimitCheck({required this.allowed, required this.resource, required this.current, required this.limit, this.message});

  final bool allowed;
  final LimitResource resource;
  final int current;
  final int? limit;
  final String? message;

  bool get isUnlimited => limit == null;
  int? get remaining => limit == null ? null : (limit! - current).clamp(0, 1 << 30).toInt();

  Result<void> toResult() => allowed ? const Ok(null) : Err(AppFailure('PLAN_LIMIT_REACHED', message ?? 'Plan limit reached'));
}

class LimitChecker {
  const LimitChecker._();

  static int? limitFor(Entitlements entitlements, LimitResource resource) => switch (resource) {
        LimitResource.users => entitlements.maxUsers,
        LimitResource.branches => entitlements.maxBranches,
        LimitResource.warehouses => entitlements.maxWarehouses,
        LimitResource.devices => entitlements.maxDevices,
      };

  /// Checks whether one more [resource] can be created, given the [current]
  /// count. Adding a new item is allowed when `current + 1 <= limit`.
  static LimitCheck canAdd(Entitlements entitlements, LimitResource resource, int current) {
    final limit = limitFor(entitlements, resource);
    if (limit == null) {
      return LimitCheck(allowed: true, resource: resource, current: current, limit: null);
    }
    final allowed = current + 1 <= limit;
    return LimitCheck(
      allowed: allowed,
      resource: resource,
      current: current,
      limit: limit,
      message: allowed ? null : 'Your ${entitlements.planName} plan allows $limit ${resource.name}. Upgrade to add more.',
    );
  }

  static LimitCheck checkCount(Entitlements entitlements, LimitResource resource, int count) {
    final limit = limitFor(entitlements, resource);
    final allowed = limit == null || count <= limit;
    return LimitCheck(
      allowed: allowed,
      resource: resource,
      current: count,
      limit: limit,
      message: allowed ? null : 'Your ${entitlements.planName} plan allows $limit ${resource.name}.',
    );
  }
}
