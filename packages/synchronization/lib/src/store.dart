import 'dart:async';

import 'operation.dart';

/// Persistent outbox storage. The Drift database implements this in
/// `packages/database`; tests use [InMemoryOutboxStore].
abstract interface class OutboxStore {
  /// Pending operations that are due at [now], oldest first.
  Future<List<SyncOperation>> pending({required DateTime now, int limit = 50});

  Future<void> save(SyncOperation operation);
  Future<void> saveAll(List<SyncOperation> operations);
  Future<void> delete(String idempotencyKey);
  Future<SyncOperation?> findByKey(String idempotencyKey);
  Future<List<SyncOperation>> all();
  Stream<List<SyncOperation>> watchAll();
}

class InMemoryOutboxStore implements OutboxStore {
  final Map<String, SyncOperation> _operations = {};
  final StreamController<List<SyncOperation>> _controller = StreamController<List<SyncOperation>>.broadcast();

  @override
  Future<List<SyncOperation>> pending({required DateTime now, int limit = 50}) async {
    final due = _operations.values.where((op) => op.isPending && op.isDue(now)).toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return due.take(limit).toList(growable: false);
  }

  @override
  Future<void> save(SyncOperation operation) async {
    _operations[operation.idempotencyKey] = operation;
    _emit();
  }

  @override
  Future<void> saveAll(List<SyncOperation> operations) async {
    for (final op in operations) {
      _operations[op.idempotencyKey] = op;
    }
    _emit();
  }

  @override
  Future<void> delete(String idempotencyKey) async {
    _operations.remove(idempotencyKey);
    _emit();
  }

  @override
  Future<SyncOperation?> findByKey(String idempotencyKey) async => _operations[idempotencyKey];

  @override
  Future<List<SyncOperation>> all() async {
    final list = _operations.values.toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return list;
  }

  @override
  Stream<List<SyncOperation>> watchAll() async* {
    yield await all();
    yield* _controller.stream;
  }

  void _emit() {
    if (!_controller.isClosed) {
      final list = _operations.values.toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      _controller.add(List.unmodifiable(list));
    }
  }

  Future<void> dispose() => _controller.close();
}

/// Stores the last successful pull cursor per device. Implemented in Drift.
abstract interface class PullCursorStore {
  Future<DateTime?> read(String tenantId, String deviceId);
  Future<void> write(String tenantId, String deviceId, DateTime cursor);
}

class InMemoryCursorStore implements PullCursorStore {
  final Map<String, DateTime> _cursors = {};

  @override
  Future<DateTime?> read(String tenantId, String deviceId) async => _cursors['$tenantId|$deviceId'];

  @override
  Future<void> write(String tenantId, String deviceId, DateTime cursor) async {
    _cursors['$tenantId|$deviceId'] = cursor;
  }
}
