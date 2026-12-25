import 'package:professor_core/professor_core.dart';

/// Operation types understood by the backend `app.sync_apply_operation`.
class SyncOperationType {
  const SyncOperationType._();

  static const customerUpsert = 'customer.upsert';
  static const supplierUpsert = 'supplier.upsert';
  static const productUpsert = 'product.upsert';
  static const salesInvoiceConfirm = 'sales_invoice.confirm';
  static const purchaseInvoiceConfirm = 'purchase_invoice.confirm';
  static const customerPaymentCreate = 'customer_payment.create';
  static const supplierPaymentCreate = 'supplier_payment.create';
  static const expenseConfirm = 'expense.confirm';
  static const accountTransferConfirm = 'account_transfer.confirm';
  static const journalEntryPost = 'journal_entry.post';

  static const all = {
    customerUpsert,
    supplierUpsert,
    productUpsert,
    salesInvoiceConfirm,
    purchaseInvoiceConfirm,
    customerPaymentCreate,
    supplierPaymentCreate,
    expenseConfirm,
    accountTransferConfirm,
    journalEntryPost,
  };
}

enum SyncStatus {
  pending,
  synced,
  conflict,
  rejected;

  static SyncStatus parse(Object? value) {
    for (final s in SyncStatus.values) {
      if (s.name == value) return s;
    }
    return SyncStatus.pending;
  }
}

/// A local outbox entry. The same `idempotencyKey` is sent on every retry so a
/// lost response can never double-post a document on the server.
class SyncOperation {
  const SyncOperation({
    required this.idempotencyKey,
    required this.operationType,
    required this.payload,
    required this.createdAt,
    this.entityId,
    this.status = SyncStatus.pending,
    this.attempts = 0,
    this.nextAttemptAt,
    this.lastErrorCode,
    this.lastErrorMessage,
    this.serverState,
    this.serverResult,
    this.revision = 0,
  });

  final String idempotencyKey;
  final String operationType;
  final Map<String, dynamic> payload;
  final DateTime createdAt;
  final String? entityId;
  final SyncStatus status;
  final int attempts;
  final DateTime? nextAttemptAt;
  final String? lastErrorCode;
  final String? lastErrorMessage;

  /// Authoritative server row returned on conflict (never overwritten silently).
  final Map<String, dynamic>? serverState;
  final Map<String, dynamic>? serverResult;
  final int revision;

  /// Base key without the retry revision suffix.
  String get baseKey {
    final marker = idempotencyKey.lastIndexOf(':r');
    if (marker <= 0) return idempotencyKey;
    final suffix = idempotencyKey.substring(marker + 2);
    return int.tryParse(suffix) == null ? idempotencyKey : idempotencyKey.substring(0, marker);
  }

  bool get isPending => status == SyncStatus.pending;
  bool get hasUnresolvedConflict => status == SyncStatus.conflict;

  bool isDue(DateTime now) => nextAttemptAt == null || !nextAttemptAt!.isAfter(now);

  Map<String, dynamic> toPushJson() => {
        'idempotency_key': idempotencyKey,
        'operation_type': operationType,
        'payload': payload,
      };

  SyncOperation copyWith({
    String? idempotencyKey,
    Map<String, dynamic>? payload,
    SyncStatus? status,
    int? attempts,
    bool clearNextAttempt = false,
    DateTime? nextAttemptAt,
    String? lastErrorCode,
    bool clearError = false,
    String? lastErrorMessage,
    Map<String, dynamic>? serverState,
    bool clearServerState = false,
    Map<String, dynamic>? serverResult,
    int? revision,
  }) =>
      SyncOperation(
        idempotencyKey: idempotencyKey ?? this.idempotencyKey,
        operationType: operationType,
        payload: payload ?? this.payload,
        createdAt: createdAt,
        entityId: entityId,
        status: status ?? this.status,
        attempts: attempts ?? this.attempts,
        nextAttemptAt: clearNextAttempt ? null : (nextAttemptAt ?? this.nextAttemptAt),
        lastErrorCode: clearError ? null : (lastErrorCode ?? this.lastErrorCode),
        lastErrorMessage: clearError ? null : (lastErrorMessage ?? this.lastErrorMessage),
        serverState: clearServerState ? null : (serverState ?? this.serverState),
        serverResult: serverResult ?? this.serverResult,
        revision: revision ?? this.revision,
      );
}

class SyncPushItem {
  const SyncPushItem({
    required this.idempotencyKey,
    required this.status,
    this.operationType,
    this.errorCode,
    this.errorMessage,
    this.result,
    this.duplicate = false,
  });

  final String idempotencyKey;
  final String status;
  final String? operationType;
  final String? errorCode;
  final String? errorMessage;
  final Map<String, dynamic>? result;
  final bool duplicate;

  bool get isApplied => status == 'applied' || status == 'duplicate';
  bool get isConflict => status == 'conflict';
  bool get isRejected => status == 'rejected';

  Map<String, dynamic>? get serverState =>
      (result != null && result!['server_state'] is Map) ? Map<String, dynamic>.from(result!['server_state'] as Map) : null;

  factory SyncPushItem.fromJson(Map<String, dynamic> json) {
    final rawResult = json['result'];
    return SyncPushItem(
      idempotencyKey: (json['idempotency_key'] ?? '').toString(),
      status: (json['status'] ?? 'rejected').toString(),
      operationType: json['operation_type']?.toString(),
      errorCode: json['error_code']?.toString(),
      errorMessage: json['error_message']?.toString(),
      result: rawResult is Map ? Map<String, dynamic>.from(rawResult) : null,
      duplicate: json['duplicate'] == true,
    );
  }
}

class SyncPushResponse {
  const SyncPushResponse({required this.results, this.serverTime});

  final List<SyncPushItem> results;
  final DateTime? serverTime;

  factory SyncPushResponse.fromJson(Map<String, dynamic> json) {
    final list = json['results'] is List ? json['results'] as List : const [];
    return SyncPushResponse(
      results: list.whereType<Map<Object?, Object?>>().map((e) => SyncPushItem.fromJson(Map<String, dynamic>.from(e))).toList(growable: false),
      serverTime: json['server_time'] == null ? null : DateTime.tryParse(json['server_time'].toString()),
    );
  }
}

/// Result of an incremental `sync_pull`, keeping tables as raw rows so the
/// Drift mirror can upsert them without losing unknown columns.
class SyncPullPage {
  const SyncPullPage({required this.serverTime, required this.tables, this.tenant});

  final DateTime? serverTime;
  final Map<String, List<Map<String, dynamic>>> tables;
  final Map<String, dynamic>? tenant;

  List<Map<String, dynamic>> rows(String table) => tables[table] ?? const [];

  int get totalRows => tables.values.fold(0, (sum, rows) => sum + rows.length);

  factory SyncPullPage.fromJson(Map<String, dynamic> json) {
    final tables = <String, List<Map<String, dynamic>>>{};
    Map<String, dynamic>? tenant;
    for (final entry in json.entries) {
      if (entry.key == 'server_time') continue;
      if (entry.key == 'tenant') {
        if (entry.value is Map) tenant = Map<String, dynamic>.from(entry.value as Map);
        continue;
      }
      if (entry.value is List) {
        tables[entry.key] = (entry.value as List)
            .whereType<Map<Object?, Object?>>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(growable: false);
      }
    }
    return SyncPullPage(
      serverTime: json['server_time'] == null ? null : DateTime.tryParse(json['server_time'].toString()),
      tables: tables,
      tenant: tenant,
    );
  }
}

String newSyncKey(String prefix) => '$prefix:${Uuid.v4()}';
