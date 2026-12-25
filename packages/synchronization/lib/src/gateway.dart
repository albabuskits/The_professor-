import 'operation.dart';

/// Transport abstraction implemented by the Supabase-backed gateway in the apps.
abstract interface class SyncGateway {
  Future<SyncPushResponse> push({
    required String tenantId,
    required List<Map<String, dynamic>> operations,
    required String deviceId,
  });

  Future<SyncPullPage> pull({
    required String tenantId,
    required DateTime? since,
    required String deviceId,
  });
}

class SyncTransportException implements Exception {
  const SyncTransportException(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => 'SyncTransportException(${code ?? 'NETWORK'}): $message';
}
