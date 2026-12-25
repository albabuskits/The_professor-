/// Stable failure codes shared between SQL, Edge Functions, sync and Dart.
class AppFailure implements Exception {
  const AppFailure(this.code, this.message, {this.details, this.statusCode});

  final String code;
  final String message;
  final Object? details;
  final int? statusCode;

  bool get isPermissionDenied => code == 'PERMISSION_DENIED' || code == '42501';
  bool get isLicenseRestricted => code == 'LICENSE_RESTRICTED';
  bool get isValidation => code == 'VALIDATION_FAILED' || code == '22023' || code == '23514';
  bool get isConflict => code == 'CONFLICT' || code == 'STALE_WRITE' || code == 'IDEMPOTENCY_KEY_REUSED';

  @override
  String toString() => 'AppFailure($code): $message${details == null ? '' : ' — $details'}';
}

/// A tiny sealed Result type used by pure business logic.
sealed class Result<T> {
  const Result();

  bool get isOk => this is Ok<T>;
  bool get isErr => this is Err<T>;

  T? get valueOrNull => switch (this) {
        Ok<T>(:final value) => value,
        Err<T>() => null,
      };

  AppFailure? get failureOrNull => switch (this) {
        Ok<T>() => null,
        Err<T>(:final failure) => failure,
      };

  R when<R>({
    required R Function(T value) ok,
    required R Function(AppFailure failure) err,
  }) =>
      switch (this) {
        Ok<T>(:final value) => ok(value),
        Err<T>(:final failure) => err(failure),
      };

  Result<R> map<R>(R Function(T value) transform) => switch (this) {
        Ok<T>(:final value) => Ok(transform(value)),
        Err<T>(:final failure) => Err(failure),
      };
}

class Ok<T> extends Result<T> {
  const Ok(this.value);
  final T value;
}

class Err<T> extends Result<T> {
  const Err(this.failure);
  final AppFailure failure;
}
