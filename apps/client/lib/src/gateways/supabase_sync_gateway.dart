import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:professor_synchronization/professor_synchronization.dart';

/// Supabase-backed [SyncGateway] for the `sync_push` / `sync_pull` RPCs.
class SupabaseSyncGateway implements SyncGateway {
  SupabaseSyncGateway(this._client);

  final SupabaseClient _client;

  @override
  Future<SyncPushResponse> push({
    required String tenantId,
    required List<Map<String, dynamic>> operations,
    required String deviceId,
  }) async {
    final raw = await _client.rpc(
      'sync_push',
      params: {
        'p_tenant_id': tenantId,
        'p_operations': operations,
        'p_device_id': deviceId,
      },
    );
    if (raw is Map<String, dynamic>) return SyncPushResponse.fromJson(raw);
    if (raw is Map) return SyncPushResponse.fromJson(Map<String, dynamic>.from(raw));
    throw const SyncTransportException('Unexpected sync_push response');
  }

  @override
  Future<SyncPullPage> pull({
    required String tenantId,
    required DateTime? since,
    required String deviceId,
  }) async {
    final params = <String, dynamic>{
      'p_tenant_id': tenantId,
      'p_device_id': deviceId,
    };
    if (since != null) {
      params['p_since'] = since.toUtc().toIso8601String();
    }
    final raw = await _client.rpc('sync_pull', params: params);
    if (raw is Map<String, dynamic>) return SyncPullPage.fromJson(raw);
    if (raw is Map) return SyncPullPage.fromJson(Map<String, dynamic>.from(raw));
    throw const SyncTransportException('Unexpected sync_pull response');
  }
}
