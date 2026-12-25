import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:professor_core/professor_core.dart';

/// Maps Supabase / PostgREST / Edge Function errors into stable [AppFailure]
/// codes shared by the UI, synchronization package and SQL backend.
class ErrorMapper {
  const ErrorMapper._();

  static AppFailure map(Object error) {
    if (error is AppFailure) return error;
    if (error is AuthException) return _fromAuth(error);
    if (error is PostgrestException) return _fromPostgrest(error);
    if (error is FunctionException) return _fromFunction(error);
    if (error is StorageException) return _fromStorage(error);
    final text = error.toString();
    if (text.contains('SocketException') ||
        text.contains('Failed host lookup') ||
        text.contains('ClientException') ||
        text.contains('Connection closed') ||
        text.contains('XMLHttpRequest error')) {
      return AppFailure('NETWORK_ERROR', 'No internet connection or the server is unreachable', details: text);
    }
    if (text.contains('TimeoutException')) {
      return AppFailure('TIMEOUT', 'The request timed out. Please try again', details: text);
    }
    return AppFailure('UNKNOWN', text);
  }

  static AppFailure _fromAuth(AuthException error) {
    final code = (error.code ?? '').toLowerCase();
    final status = int.tryParse(error.statusCode ?? '');
    if (code == 'invalid_credentials' || code == 'invalid_grant' || code == 'invalid_login_credentials') {
      return AppFailure('INVALID_CREDENTIALS', 'Invalid email or password', details: error.message, statusCode: status);
    }
    if (code == 'email_not_confirmed') {
      return AppFailure('EMAIL_NOT_CONFIRMED', 'Please confirm your email address before signing in', details: error.message, statusCode: status);
    }
    if (code == 'weak_password') {
      return AppFailure('WEAK_PASSWORD', 'Password is too weak', details: error.message, statusCode: status);
    }
    if (code == 'user_already_exists' || code == 'email_exists') {
      return AppFailure('EMAIL_IN_USE', 'An account with this email already exists', details: error.message, statusCode: status);
    }
    if (code == 'over_request_rate_limit' || code == 'over_email_send_rate_limit' || status == 429) {
      return AppFailure('RATE_LIMITED', 'Too many attempts. Please wait and try again', details: error.message, statusCode: status);
    }
    if (code.contains('mfa') || code == 'invalid_code' || code == 'totp_code_invalid') {
      return AppFailure('MFA_INVALID', 'Invalid or expired verification code', details: error.message, statusCode: status);
    }
    if (code == 'session_expired' || code == 'refresh_token_not_found' || code == 'bad_jwt') {
      return AppFailure('SESSION_EXPIRED', 'Your session has expired. Please sign in again', details: error.message, statusCode: status);
    }
    if (code == 'email_address_invalid' || code == 'validation_failed') {
      return AppFailure('VALIDATION_FAILED', error.message, details: code, statusCode: status);
    }
    if (status != null && status >= 500) {
      return AppFailure('SERVICE_UNAVAILABLE', 'The authentication service is temporarily unavailable', details: error.message, statusCode: status);
    }
    return AppFailure('AUTH_ERROR', error.message, details: code.isEmpty ? null : code, statusCode: status);
  }

  static AppFailure _fromFunction(FunctionException error) {
    final status = error.status;
    final details = error.details;
    final message = details is Map && details['message'] != null
        ? details['message'].toString()
        : details?.toString() ?? error.reasonPhrase ?? 'Edge function failed';
    if (status == 401 || status == 403) {
      return AppFailure('PERMISSION_DENIED', message, details: details, statusCode: status);
    }
    if (status == 429) {
      return AppFailure('RATE_LIMITED', message, details: details, statusCode: status);
    }
    return AppFailure('FUNCTION_ERROR', message, details: details, statusCode: status);
  }

  static AppFailure _fromStorage(StorageException error) {
    final status = int.tryParse(error.statusCode ?? '');
    return AppFailure('STORAGE_ERROR', error.message, details: error.error, statusCode: status);
  }

  static AppFailure _fromPostgrest(PostgrestException error) {
    final code = error.code ?? '';
    final message = error.message;
    final lower = message.toLowerCase();
    if (code == '42501' || lower.contains('permission denied') || lower.contains('not a member') || lower.contains('not allowed')) {
      return AppFailure('PERMISSION_DENIED', message, details: error.details, statusCode: 403);
    }
    if (lower.contains('read-only') ||
        lower.contains('read only') ||
        lower.contains('license') ||
        lower.contains('subscription') ||
        lower.contains('plan limit')) {
      return AppFailure('LICENSE_RESTRICTED', message, details: error.details);
    }
    if (code == 'PGRST116') {
      return AppFailure('NOT_FOUND', message, details: error.details, statusCode: 404);
    }
    if (code == 'P0002' || code == '22P02') {
      return AppFailure('NOT_FOUND', message, details: error.details, statusCode: 404);
    }
    if (code == '23505') {
      return AppFailure('DUPLICATE', message, details: error.details);
    }
    if (code == '23503') {
      return AppFailure('IN_USE', message, details: error.details);
    }
    if (code == '22023' || code == '23514' || code == '22007' || code == '22003') {
      return AppFailure('VALIDATION_FAILED', message, details: error.details);
    }
    if (code == 'P0001') {
      return AppFailure('BUSINESS_RULE_VIOLATION', message, details: error.details);
    }
    if (code == '28000' || code == 'PGRST301' || code == 'PGRST302') {
      return AppFailure('SESSION_EXPIRED', 'Please sign in again', details: error.details, statusCode: 401);
    }
    if (code.startsWith('08') || code.startsWith('53') || code.startsWith('57')) {
      return AppFailure('SERVICE_UNAVAILABLE', message, details: error.details, statusCode: 503);
    }
    return AppFailure('DATABASE_ERROR', message, details: error.details);
  }
}
