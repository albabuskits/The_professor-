import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:professor_authentication/professor_authentication.dart';
import 'package:professor_database/professor_database.dart';
import 'package:professor_synchronization/professor_synchronization.dart';

import 'gateways/supabase_sync_gateway.dart';
import 'sync/sync_controller.dart';

/// Build-time Supabase configuration (`--dart-define=...`).
final supabaseConfigProvider = Provider<SupabaseConfig>((ref) => SupabaseConfig.fromEnvironment);

final supabaseClientProvider = Provider<SupabaseClient>((ref) => Supabase.instance.client);

final secureStoreProvider = Provider<SecureKvStore>((ref) => FlutterSecureKvStore());

final authServiceProvider = Provider<AuthService>((ref) {
  final client = ref.watch(supabaseClientProvider);
  return AuthService(gateway: SupabaseAuthGateway(client), store: ref.watch(secureStoreProvider));
});

final databaseProvider = Provider<AppDatabase>((ref) => openAppDatabase(name: 'professor_local'));

final outboxStoreProvider = Provider<OutboxStore>((ref) => DriftOutboxStore(ref.watch(databaseProvider)));

final cursorStoreProvider = Provider<PullCursorStore>((ref) => DriftPullCursorStore(ref.watch(databaseProvider)));

final syncGatewayProvider = Provider<SyncGateway>((ref) => SupabaseSyncGateway(ref.watch(supabaseClientProvider)));

// Placeholder tenant/device identifiers; the real values are selected after
// tenant registration. They are overridden in tests.
const kTenantId = '00000000-0000-0000-0000-000000000000';
const kDeviceId = '00000000-0000-0000-0000-000000000000';

final syncEngineProvider = Provider<SyncEngine>((ref) => SyncEngine(
      store: ref.watch(outboxStoreProvider),
      gateway: ref.watch(syncGatewayProvider),
      tenantId: kTenantId,
      deviceId: kDeviceId,
    ));

final syncPullerProvider = Provider<SyncPuller>((ref) => SyncPuller(
      gateway: ref.watch(syncGatewayProvider),
      tenantId: kTenantId,
      deviceId: kDeviceId,
      cursorStore: ref.watch(cursorStoreProvider),
    ));

final syncMirrorProvider = Provider<DriftServerMirror>((ref) => DriftServerMirror(ref.watch(databaseProvider)));

final syncControllerProvider = Provider<SyncController>((ref) => SyncController(
      engine: ref.watch(syncEngineProvider),
      puller: ref.watch(syncPullerProvider),
      mirror: ref.watch(syncMirrorProvider),
    ));
