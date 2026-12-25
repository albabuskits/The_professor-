import 'package:flutter_test/flutter_test.dart';
import 'package:professor_synchronization/professor_synchronization.dart';


void main() {
  test('SyncEngine pushes due operations and records the outcome', () async {
    final gateway = FakeSyncGateway();
    final store = InMemoryOutboxStore();
    final engine = SyncEngine(store: store, gateway: gateway, tenantId: 'tenant', deviceId: 'device');

    await engine.enqueue(
      operationType: 'product.upsert',
      payload: {'id': 'p1', 'sku': 'SKU-1'},
      idempotencyKey: 'op-1',
    );
    final report = await engine.pushPending();
    expect(report.attempted, 1);
    expect(report.applied, 1);
    expect(report.conflicts, 0);
    expect(report.failed, 0);
    expect(gateway.pushed.length, 1);
    expect(gateway.pushed.single['idempotency_key'], 'op-1');
    expect(gateway.pushed.single['operation_type'], 'product.upsert');
    final stored = await store.findByKey('op-1');
    expect(stored?.status, SyncStatus.synced);
  });

  test('SyncPuller pulls incrementally and commits the cursor', () async {
    final gateway = FakeSyncGateway();
    final cursorStore = InMemoryCursorStore();
    final puller = SyncPuller(gateway: gateway, tenantId: 'tenant', deviceId: 'device', cursorStore: cursorStore);
    final page = SyncPullPage(
      serverTime: DateTime.utc(2026, 1, 2),
      tables: {
        'customers': [
          {'id': 'c1', 'code': 'C1', 'name': 'Acme'},
        ],
      },
    );
    gateway.pullPage = page;
    final pulled = await puller.pull();
    expect(pulled.totalRows, 1);
    await puller.commitCursor(pulled);
    final cursor = await cursorStore.read('tenant', 'device');
    expect(cursor, DateTime.utc(2026, 1, 2));
  });
}

class FakeSyncGateway implements SyncGateway {
  final List<Map<String, dynamic>> pushed = [];
  SyncPullPage? pullPage;

  @override
  Future<SyncPushResponse> push({
    required String tenantId,
    required List<Map<String, dynamic>> operations,
    required String deviceId,
  }) async {
    pushed.addAll(operations);
    return SyncPushResponse(
      results: [
        SyncPushItem(
          idempotencyKey: operations.isNotEmpty ? operations.first['idempotency_key'] as String : 'x',
          status: 'applied',
        ),
      ],
      serverTime: DateTime.utc(2026, 1, 1),
    );
  }

  @override
  Future<SyncPullPage> pull({
    required String tenantId,
    required DateTime? since,
    required String deviceId,
  }) async {
    return pullPage ?? const SyncPullPage(serverTime: null, tables: {});
  }
}
