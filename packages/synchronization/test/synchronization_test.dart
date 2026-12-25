import 'package:professor_core/professor_core.dart';
import 'package:professor_synchronization/professor_synchronization.dart';
import 'package:test/test.dart';

class FakeGateway implements SyncGateway {
  FakeGateway(this.onPush, {this.onPull});

  final Future<SyncPushResponse> Function(List<Map<String, dynamic>> ops) onPush;
  final Future<SyncPullPage> Function(DateTime? since)? onPull;
  int pushCalls = 0;
  DateTime? lastPullSince;
  List<Map<String, dynamic>> lastOps = [];

  @override
  Future<SyncPushResponse> push({
    required String tenantId,
    required List<Map<String, dynamic>> operations,
    required String deviceId,
  }) {
    pushCalls++;
    lastOps = operations;
    return onPush(operations);
  }

  @override
  Future<SyncPullPage> pull({required String tenantId, required DateTime? since, required String deviceId}) async {
    lastPullSince = since;
    return onPull!(since);
  }
}

SyncPushItem item(Map<String, dynamic> json) => SyncPushItem.fromJson(json);

SyncPushItem applied(Map<String, dynamic> op, {Map<String, dynamic>? result}) => SyncPushItem.fromJson({
      'idempotency_key': op['idempotency_key'],
      'status': 'applied',
      'result': result ?? {'id': 'server-1'},
      'duplicate': false,
      'error_code': null,
    });

void main() {
  group('BackoffPolicy', () {
    test('exponential growth and cap', () {
      const policy = BackoffPolicy(base: Duration(seconds: 2), max: Duration(minutes: 15));
      expect(policy.delayFor(1), const Duration(seconds: 2));
      expect(policy.delayFor(2), const Duration(seconds: 4));
      expect(policy.delayFor(3), const Duration(seconds: 8));
      expect(policy.delayFor(20), const Duration(minutes: 15));
      expect(policy.delayFor(0), const Duration(seconds: 2));
    });

    test('jitter stays within bounds and is deterministic', () {
      const policy = BackoffPolicy(base: Duration(seconds: 10), max: Duration(minutes: 5), jitterFraction: 0.25);
      final a = policy.delayFor(2);
      final b = policy.delayFor(2);
      expect(a, b);
      expect(a.inMilliseconds, inInclusiveRange(15000, 25000));
      expect(policy.delayFor(50).inMilliseconds, lessThanOrEqualTo(300000));
    });
  });

  group('SyncEngine', () {
    late FixedClock clock;
    late InMemoryOutboxStore store;

    setUp(() {
      clock = FixedClock(DateTime.utc(2026, 3, 1, 10));
      store = InMemoryOutboxStore();
    });

    tearDown(() => store.dispose());

    test('applies, detects duplicates, conflicts and rejections per operation', () async {
      final gateway = FakeGateway((ops) async => SyncPushResponse(results: [
            applied(ops[0], result: {'id': 'c-1'}),
            item({
              'idempotency_key': ops[1]['idempotency_key'],
              'status': 'duplicate',
              'result': {'id': 'c-2'},
              'duplicate': true,
            }),
            item({
              'idempotency_key': ops[2]['idempotency_key'],
              'status': 'conflict',
              'error_code': 'STALE_WRITE',
              'error_message': 'modified on server',
              'result': {'server_state': {'id': 'p-1', 'name': 'Server Name', 'phone': '777'}},
            }),
            item({
              'idempotency_key': ops[3]['idempotency_key'],
              'status': 'rejected',
              'error_code': 'VALIDATION_FAILED',
              'error_message': 'name is required',
            }),
          ]));
      final engine = SyncEngine(store: store, gateway: gateway, tenantId: 't-1', deviceId: 'd-1', clock: clock);
      final op1 = await engine.enqueue(operationType: SyncOperationType.customerUpsert, payload: {'id': 'c-1', 'name': 'A'});
      final op2 = await engine.enqueue(operationType: SyncOperationType.customerUpsert, payload: {'id': 'c-2', 'name': 'B'});
      final op3 = await engine.enqueue(
        operationType: SyncOperationType.productUpsert,
        payload: {'id': 'p-1', 'name': 'Local Name', 'expected_updated_at': '2026-01-01T00:00:00Z'},
      );
      final op4 = await engine.enqueue(operationType: SyncOperationType.customerUpsert, payload: {'id': 'c-4', 'name': ''});

      final report = await engine.pushPending();
      expect(report.attempted, 4);
      expect(report.applied, 1);
      expect(report.duplicates, 1);
      expect(report.conflicts, 1);
      expect(report.rejected, 1);
      expect(report.failed, 0);

      final saved1 = (await store.findByKey(op1.idempotencyKey))!;
      expect(saved1.status, SyncStatus.synced);
      expect(saved1.serverResult, {'id': 'c-1'});
      final saved2 = (await store.findByKey(op2.idempotencyKey))!;
      expect(saved2.status, SyncStatus.synced);
      final saved3 = (await store.findByKey(op3.idempotencyKey))!;
      expect(saved3.status, SyncStatus.conflict);
      expect(saved3.serverState!['name'], 'Server Name');
      expect(saved3.lastErrorCode, 'STALE_WRITE');
      expect(saved3.payload['name'], 'Local Name', reason: 'local payload never silently overwritten');
      final saved4 = (await store.findByKey(op4.idempotencyKey))!;
      expect(saved4.status, SyncStatus.rejected);
      expect(saved4.lastErrorMessage, 'name is required');

      // Nothing left due: no second network call.
      final second = await engine.pushPending();
      expect(second.attempted, 0);
      expect(gateway.pushCalls, 1);
      expect(gateway.lastOps.map((o) => o.keys.toSet()).expand((e) => e).toSet(), {'idempotency_key', 'operation_type', 'payload'});
    });

    test('retryOperation uses a new idempotency key and rebased payload', () async {
      var call = 0;
      final gateway = FakeGateway((ops) async {
        call++;
        if (call == 1) {
          return SyncPushResponse(results: [
            item({
              'idempotency_key': ops[0]['idempotency_key'],
              'status': 'conflict',
              'error_code': 'STALE_WRITE',
              'result': {'server_state': {'id': 'p-1', 'name': 'Server', 'updated_at': '2026-03-02T00:00:00Z'}},
            })
          ]);
        }
        return SyncPushResponse(results: [applied(ops[0])]);
      });
      final engine = SyncEngine(store: store, gateway: gateway, tenantId: 't-1', deviceId: 'd-1', clock: clock);
      final op = await engine.enqueue(
        operationType: SyncOperationType.productUpsert,
        payload: {'id': 'p-1', 'name': 'Local', 'expected_updated_at': '2026-03-01T00:00:00Z'},
        idempotencyKey: 'product:p-1',
      );
      await engine.pushPending();
      final conflicted = (await store.findByKey(op.idempotencyKey))!;
      expect(conflicted.status, SyncStatus.conflict);

      final retried = await engine.retryOperation(
        conflicted,
        payload: {
          ...conflicted.payload,
          'name': 'Merged',
          'expected_updated_at': conflicted.serverState!['updated_at'],
        },
      );
      expect(retried!.idempotencyKey, 'product:p-1:r1');
      expect(retried.revision, 1);
      expect(retried.baseKey, 'product:p-1');
      expect(await store.findByKey('product:p-1'), isNull);
      final report = await engine.pushPending();
      expect(report.applied, 1);
      expect((await store.findByKey('product:p-1:r1'))!.status, SyncStatus.synced);
      expect(gateway.lastOps.single['idempotency_key'], 'product:p-1:r1');
      expect((gateway.lastOps.single['payload'] as Map)['name'], 'Merged');
      // synced or pending operations cannot be retried again
      expect(await engine.retryOperation((await store.findByKey('product:p-1:r1'))!), isNull);
    });

    test('transport failure backs off and does not lose operations', () async {
      var fail = true;
      final gateway = FakeGateway((ops) async {
        if (fail) throw const SyncTransportException('offline', code: 'OFFLINE');
        return SyncPushResponse(results: [for (final op in ops) applied(op)]);
      });
      final engine = SyncEngine(
        store: store,
        gateway: gateway,
        tenantId: 't-1',
        deviceId: 'd-1',
        clock: clock,
        backoff: const BackoffPolicy(base: Duration(seconds: 5), max: Duration(minutes: 1)),
      );
      await engine.enqueue(operationType: SyncOperationType.expenseConfirm, payload: {'id': 'e-1'});
      await engine.enqueue(operationType: SyncOperationType.expenseConfirm, payload: {'id': 'e-2'});

      final first = await engine.pushPending();
      expect(first.failed, 2);
      expect(first.errorMessage, contains('offline'));
      final all = await store.all();
      expect(all.every((o) => o.status == SyncStatus.pending), isTrue);
      expect(all.every((o) => o.attempts == 1), isTrue);
      expect(all.every((o) => o.nextAttemptAt == clock.now().add(const Duration(seconds: 5))), isTrue);
      // Not due yet: another push does nothing.
      expect((await engine.pushPending()).attempted, 0);

      // After backoff elapses the operations retry with the same keys.
      clock.advance(const Duration(seconds: 6));
      fail = false;
      final second = await engine.pushPending();
      expect(second.applied, 2);
      expect(second.failed, 0);
      final done = await store.all();
      expect(done.every((o) => o.status == SyncStatus.synced), isTrue);
      expect(done.every((o) => o.attempts == 2), isTrue);
    });

    test('missing server result is retried with backoff', () async {
      var first = true;
      final gateway = FakeGateway((ops) async {
        if (first) {
          first = false;
          return const SyncPushResponse(results: []);
        }
        return SyncPushResponse(results: [applied(ops.first)]);
      });
      final engine = SyncEngine(
        store: store,
        gateway: gateway,
        tenantId: 't-1',
        deviceId: 'd-1',
        clock: clock,
        backoff: const BackoffPolicy(base: Duration(seconds: 2)),
      );
      await engine.enqueue(operationType: SyncOperationType.customerUpsert, payload: {'id': 'c-1', 'name': 'X'});
      final r = await engine.pushPending();
      expect(r.failed, 1);
      final op = (await store.all()).single;
      expect(op.lastErrorCode, 'MISSING_RESULT');
      clock.advance(const Duration(seconds: 3));
      final r2 = await engine.pushPending();
      expect(r2.applied, 1);
    });

    test('enqueue validates operation type, de-duplicates keys and batches', () async {
      var batches = 0;
      final gateway = FakeGateway((ops) async {
        batches++;
        return SyncPushResponse(results: [for (final op in ops) applied(op)]);
      });
      final engine = SyncEngine(store: store, gateway: gateway, tenantId: 't-1', deviceId: 'd-1', clock: clock, batchSize: 2);
      expect(
        () => engine.enqueue(operationType: 'payroll.run', payload: const {}),
        throwsArgumentError,
      );
      final a = await engine.enqueue(operationType: SyncOperationType.customerUpsert, payload: {'id': '1', 'name': 'A'}, idempotencyKey: 'k1');
      final again = await engine.enqueue(operationType: SyncOperationType.customerUpsert, payload: {'id': '2', 'name': 'B'}, idempotencyKey: 'k1');
      expect(again.payload['id'], '1');
      expect(a.entityId, '1');
      await engine.enqueue(operationType: SyncOperationType.customerUpsert, payload: {'id': '2', 'name': 'B'});
      await engine.enqueue(operationType: SyncOperationType.customerUpsert, payload: {'id': '3', 'name': 'C'});
      await engine.enqueue(operationType: SyncOperationType.customerUpsert, payload: {'id': '4', 'name': 'D'});
      final report = await engine.pushPending();
      expect(report.applied, 4);
      expect(batches, 2);
      expect((await store.all()).every((o) => o.status == SyncStatus.synced), isTrue);
    });

    test('discard removes an operation', () async {
      final gateway = FakeGateway((ops) async => SyncPushResponse(results: [for (final op in ops) applied(op)]));
      final engine = SyncEngine(store: store, gateway: gateway, tenantId: 't-1', deviceId: 'd-1', clock: clock);
      final op = await engine.enqueue(operationType: SyncOperationType.customerUpsert, payload: {'id': '1', 'name': 'A'});
      await engine.discard(op.idempotencyKey);
      expect(await store.all(), isEmpty);
    });
  });

  group('SyncPuller and SyncPullPage', () {
    test('uses cursor, advances only on commit, parses tables', () async {
      final cursorStore = InMemoryCursorStore();
      final serverTime = DateTime.utc(2026, 3, 1, 12);
      final gateway = FakeGateway(
        (_) async => const SyncPushResponse(results: []),
        onPull: (since) async => SyncPullPage.fromJson({
          'server_time': serverTime.toIso8601String(),
          'tenant': {'id': 't-1', 'name': 'Demo'},
          'customers': [
            {'id': 'c-1', 'name': 'A'},
            {'id': 'c-2', 'name': 'B'},
          ],
          'products': [
            {'id': 'p-1', 'name': 'P'}
          ],
        }),
      );
      final puller = SyncPuller(
        gateway: gateway,
        tenantId: 't-1',
        deviceId: 'd-1',
        cursorStore: cursorStore,
        clock: FixedClock(serverTime),
      );
      final page = await puller.pull();
      expect(gateway.lastPullSince, isNull);
      expect(page.rows('customers').length, 2);
      expect(page.rows('products').single['name'], 'P');
      expect(page.tenant!['name'], 'Demo');
      expect(await cursorStore.read('t-1', 'd-1'), isNull, reason: 'cursor not committed yet');
      await puller.commitCursor(page);
      expect(await cursorStore.read('t-1', 'd-1'), serverTime);

      await puller.pull();
      expect(gateway.lastPullSince, serverTime);
      await puller.pullAndCommit(full: true);
      expect(gateway.lastPullSince, isNull);
      expect(page.totalRows, 3);
    });

    test('fromJson handles empty page', () {
      final page = SyncPullPage.fromJson({'server_time': null});
      expect(page.totalRows, 0);
      expect(page.serverTime, isNull);
    });
  });
}
