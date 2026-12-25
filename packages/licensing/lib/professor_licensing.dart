/// The Professor licensing domain: plans, licences, entitlement evaluation and
/// limit checks. The client uses this for UI gating only — the database
/// re-evaluates everything server-side on each request.
library;

export 'src/entitlements.dart';
export 'src/evaluator.dart';
export 'src/limits.dart';
export 'src/models.dart';
