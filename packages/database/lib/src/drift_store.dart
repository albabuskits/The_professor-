import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:professor_synchronization/professor_synchronization.dart';

import 'app_database.dart';

Map<String, dynamic>? _decodeMap(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  } catch (_) {
    return null;
  }
}

/// Drift-backed outbox implementation used by [SyncEngine] on devices.
class DriftOutboxStore implements OutboxStore {
  DriftOutboxStore(this.db);

  final AppDatabase db;

  SyncOperation _toOperation(OutboxEntry row) => SyncOperation(
        idempotencyKey: row.idempotencyKey,
        operationType: row.operationType,
        payload: _decodeMap(row.payload) ?? <String, dynamic>{},
        createdAt: row.createdAt,
        entityId: row.entityId,
        status: SyncStatus.parse(row.status),
        attempts: row.attempts,
        nextAttemptAt: row.nextAttemptAt,
        lastErrorCode: row.lastErrorCode,
        lastErrorMessage: row.lastErrorMessage,
        serverState: _decodeMap(row.serverState),
        serverResult: _decodeMap(row.serverResult),
        revision: row.revision,
      );

  OutboxEntriesCompanion _toCompanion(SyncOperation op) => OutboxEntriesCompanion(
        idempotencyKey: Value(op.idempotencyKey),
        operationType: Value(op.operationType),
        payload: Value(jsonEncode(op.payload)),
        entityId: Value(op.entityId),
        status: Value(op.status.name),
        attempts: Value(op.attempts),
        nextAttemptAt: Value(op.nextAttemptAt),
        lastErrorCode: Value(op.lastErrorCode),
        lastErrorMessage: Value(op.lastErrorMessage),
        serverState: Value(op.serverState == null ? null : jsonEncode(op.serverState)),
        serverResult: Value(op.serverResult == null ? null : jsonEncode(op.serverResult)),
        revision: Value(op.revision),
        createdAt: Value(op.createdAt),
      );

  @override
  Future<List<SyncOperation>> pending({required DateTime now, int limit = 50}) async {
    final query = db.select(db.outboxEntries)
      ..where((t) => t.status.equals(SyncStatus.pending.name))
      ..orderBy([(t) => OrderingTerm(expression: t.createdAt)]);
    final rows = await query.get();
    return rows
        .where((r) => r.nextAttemptAt == null || !r.nextAttemptAt!.isAfter(now))
        .take(limit)
        .map(_toOperation)
        .toList(growable: false);
  }

  @override
  Future<void> save(SyncOperation operation) async {
    await db.into(db.outboxEntries).insertOnConflictUpdate(_toCompanion(operation));
  }

  @override
  Future<void> saveAll(List<SyncOperation> operations) async {
    await db.batch((batch) {
      batch.insertAllOnConflictUpdate(db.outboxEntries, operations.map(_toCompanion).toList(growable: false));
    });
  }

  @override
  Future<void> delete(String idempotencyKey) async {
    await (db.delete(db.outboxEntries)..where((t) => t.idempotencyKey.equals(idempotencyKey))).go();
  }

  @override
  Future<SyncOperation?> findByKey(String idempotencyKey) async {
    final row = await (db.select(db.outboxEntries)..where((t) => t.idempotencyKey.equals(idempotencyKey))).getSingleOrNull();
    return row == null ? null : _toOperation(row);
  }

  @override
  Future<List<SyncOperation>> all() async {
    final rows = await (db.select(db.outboxEntries)..orderBy([(t) => OrderingTerm(expression: t.createdAt)])).get();
    return rows.map(_toOperation).toList(growable: false);
  }

  @override
  Stream<List<SyncOperation>> watchAll() {
    final query = db.select(db.outboxEntries)..orderBy([(t) => OrderingTerm(expression: t.createdAt)]);
    return query.watch().map((rows) => rows.map(_toOperation).toList(growable: false));
  }
}

/// Persists pull cursors per tenant+device in the local `sync_state` table.
class DriftPullCursorStore implements PullCursorStore {
  DriftPullCursorStore(this.db);

  final AppDatabase db;

  @override
  Future<DateTime?> read(String tenantId, String deviceId) async {
    final row = await (db.select(db.syncStates)
          ..where((t) => t.tenantId.equals(tenantId) & t.deviceId.equals(deviceId)))
        .getSingleOrNull();
    return row?.lastCursor?.toUtc();
  }

  @override
  Future<void> write(String tenantId, String deviceId, DateTime cursor) async {
    final existing = await (db.select(db.syncStates)
          ..where((t) => t.tenantId.equals(tenantId) & t.deviceId.equals(deviceId)))
        .getSingleOrNull();
    await db.into(db.syncStates).insertOnConflictUpdate(SyncStatesCompanion(
          tenantId: Value(tenantId),
          deviceId: Value(deviceId),
          lastCursor: Value(cursor),
          lastPulledAt: Value(DateTime.now()),
          lastPushedAt: Value(existing?.lastPushedAt),
        ));
  }
}
