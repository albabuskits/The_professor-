import 'package:professor_core/professor_core.dart';

import 'backoff.dart';
import 'gateway.dart';
import 'operation.dart';
import 'store.dart';

class SyncRunReport {
  const SyncRunReport({
    this.attempted = 0,
    this.applied = 0,
    this.duplicates = 0,
    this.conflicts = 0,
    this.rejected = 0,
    this.failed = 0,
    this.errorMessage,
  });

  final int attempted;
  final int applied;
  final int duplicates;
  final int conflicts;
  final int rejected;
  final int failed;
  final String? errorMessage;

  bool get hasWork => attempted > 0;
  bool get isClean => failed == 0 && conflicts == 0 && rejected == 0;
  int get succeeded => applied + duplicates;

  SyncRunReport merge(SyncRunReport other) => SyncRunReport(
        attempted: attempted + other.attempted,
        applied: applied + other.applied,
        duplicates: duplicates + other.duplicates,
        conflicts: conflicts + other.conflicts,
        rejected: rejected + other.rejected,
        failed: failed + other.failed,
        errorMessage: other.errorMessage ?? errorMessage,
      );
}

/// Drives the outbox: selects due pending operations, pushes them in batches
/// and records the authoritative outcome of every operation.
class SyncEngine {
  SyncEngine({
    required this.store,
    required this.gateway,
    required this.tenantId,
    required this.deviceId,
    AppClock clock = const SystemClock(),
    BackoffPolicy backoff = const BackoffPolicy(),
    this.batchSize = 50,
    this.maxBatchSize = 100,
  })  : clock = clock,
        backoff = backoff;

  final OutboxStore store;
  final SyncGateway gateway;
  final String tenantId;
  final String deviceId;
  final AppClock clock;
  final BackoffPolicy backoff;
  final int batchSize;
  final int maxBatchSize;

  Future<SyncOperation> enqueue({
    required String operationType,
    required Map<String, dynamic> payload,
    String? entityId,
    String? idempotencyKey,
    DateTime? createdAt,
  }) async {
    if (!SyncOperationType.all.contains(operationType)) {
      throw ArgumentError.value(operationType, 'operationType', 'Unsupported sync operation type');
    }
    final key = idempotencyKey ?? newSyncKey(operationType);
    final existing = await store.findByKey(key);
    if (existing != null) return existing;
    final op = SyncOperation(
      idempotencyKey: key,
      operationType: operationType,
      payload: Map<String, dynamic>.unmodifiable(payload),
      createdAt: createdAt ?? clock.now(),
      entityId: entityId ?? (payload['id']?.toString()),
    );
    await store.save(op);
    return op;
  }

  /// Pushes all currently due operations, one batch at a time, until no due
  /// pending operations remain or a transport error occurs.
  Future<SyncRunReport> pushPending() async {
    var total = const SyncRunReport();
    final limit = batchSize <= 0 ? 1 : (batchSize > maxBatchSize ? maxBatchSize : batchSize);
    while (true) {
      final now = clock.now();
      final due = await store.pending(now: now, limit: limit);
      if (due.isEmpty) break;
      final report = await _pushBatch(due, now);
      total = total.merge(report);
      if (report.errorMessage != null) break;
      // Operations that failed with backoff remain pending but not due; avoid
      // a tight loop if the store returned them anyway.
      if (report.failed == due.length) break;
    }
    return total;
  }

  Future<SyncRunReport> _pushBatch(List<SyncOperation> due, DateTime now) async {
    SyncPushResponse response;
    try {
      response = await gateway.push(
        tenantId: tenantId,
        operations: due.map((op) => op.toPushJson()).toList(growable: false),
        deviceId: deviceId,
      );
    } catch (e) {
      final updated = <SyncOperation>[];
      for (final op in due) {
        final attempts = op.attempts + 1;
        updated.add(op.copyWith(
          attempts: attempts,
          nextAttemptAt: now.add(backoff.delayFor(attempts)),
          lastErrorCode: 'NETWORK_ERROR',
          lastErrorMessage: e.toString(),
        ));
      }
      await store.saveAll(updated);
      return SyncRunReport(attempted: due.length, failed: due.length, errorMessage: e.toString());
    }

    final byKey = {for (final item in response.results) item.idempotencyKey: item};
    var applied = 0, duplicates = 0, conflicts = 0, rejected = 0, failed = 0;
    final updated = <SyncOperation>[];
    for (final op in due) {
      final item = byKey[op.idempotencyKey];
      if (item == null) {
        final attempts = op.attempts + 1;
        updated.add(op.copyWith(
          attempts: attempts,
          nextAttemptAt: now.add(backoff.delayFor(attempts)),
          lastErrorCode: 'MISSING_RESULT',
          lastErrorMessage: 'The server response did not include this operation',
        ));
        failed++;
        continue;
      }
      if (item.isApplied) {
        if (item.status == 'duplicate' || item.duplicate) {
          duplicates++;
        } else {
          applied++;
        }
        updated.add(op.copyWith(
          status: SyncStatus.synced,
          attempts: op.attempts + 1,
          clearNextAttempt: true,
          clearError: true,
          serverResult: item.result,
          clearServerState: true,
        ));
      } else if (item.isConflict) {
        conflicts++;
        updated.add(op.copyWith(
          status: SyncStatus.conflict,
          attempts: op.attempts + 1,
          clearNextAttempt: true,
          lastErrorCode: item.errorCode ?? 'CONFLICT',
          lastErrorMessage: item.errorMessage ?? 'The record changed on the server',
          serverState: item.serverState,
        ));
      } else {
        rejected++;
        updated.add(op.copyWith(
          status: SyncStatus.rejected,
          attempts: op.attempts + 1,
          clearNextAttempt: true,
          lastErrorCode: item.errorCode ?? 'REJECTED',
          lastErrorMessage: item.errorMessage ?? 'The server rejected this operation',
        ));
      }
    }
    await store.saveAll(updated);
    return SyncRunReport(
      attempted: due.length,
      applied: applied,
      duplicates: duplicates,
      conflicts: conflicts,
      rejected: rejected,
      failed: failed,
    );
  }

  /// Re-attempts a conflicted or rejected operation with a **new** idempotency
  /// key (the server recorded the original key as conflict/rejected) while
  /// keeping the base key for traceability. The caller supplies the merged
  /// payload or edits after reviewing `serverState`.
  Future<SyncOperation?> retryOperation(
    SyncOperation operation, {
    Map<String, dynamic>? payload,
    String? idempotencyKey,
  }) async {
    if (operation.status == SyncStatus.synced || operation.status == SyncStatus.pending) {
      return null;
    }
    final revision = operation.revision + 1;
    final key = idempotencyKey ?? '${operation.baseKey}:r$revision';
    final retried = SyncOperation(
      idempotencyKey: key,
      operationType: operation.operationType,
      payload: Map<String, dynamic>.unmodifiable(payload ?? operation.payload),
      createdAt: clock.now(),
      entityId: operation.entityId,
      revision: revision,
    );
    await store.delete(operation.idempotencyKey);
    await store.save(retried);
    return retried;
  }

  /// Marks a rejected operation as permanently discarded (user cancelled).
  Future<void> discard(String idempotencyKey) => store.delete(idempotencyKey);
}

/// Pulls incremental changes and updates the persisted cursor.
class SyncPuller {
  SyncPuller({
    required this.gateway,
    required this.tenantId,
    required this.deviceId,
    required this.cursorStore,
    AppClock clock = const SystemClock(),
  }) : clock = clock;

  final SyncGateway gateway;
  final String tenantId;
  final String deviceId;
  final PullCursorStore cursorStore;
  final AppClock clock;

  /// Pulls changes since the stored cursor (or [full] to reset). The cursor is
  /// only advanced after the page is returned to the caller, so a failed local
  /// apply can safely re-pull the same range.
  Future<SyncPullPage> pull({bool full = false, DateTime? sinceOverride}) async {
    final since = sinceOverride ?? (full ? null : await cursorStore.read(tenantId, deviceId));
    final page = await gateway.pull(tenantId: tenantId, since: since, deviceId: deviceId);
    return page;
  }

  Future<void> commitCursor(SyncPullPage page) async {
    final cursor = page.serverTime ?? clock.now();
    await cursorStore.write(tenantId, deviceId, cursor);
  }

  Future<SyncPullPage> pullAndCommit({bool full = false}) async {
    final page = await pull(full: full);
    await commitCursor(page);
    return page;
  }
}
