import 'package:drift/drift.dart';

part 'app_database.g.dart';

// ---------------------------------------------------------------------------
// Offline outbox / sync metadata / preferences
// ---------------------------------------------------------------------------
class OutboxEntries extends Table {
  TextColumn get idempotencyKey => text()();
  TextColumn get operationType => text()();
  TextColumn get payload => text()();
  TextColumn get entityId => text().nullable()();
  TextColumn get status => text().withDefault(const Constant('pending'))();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  DateTimeColumn get nextAttemptAt => dateTime().nullable()();
  TextColumn get lastErrorCode => text().nullable()();
  TextColumn get lastErrorMessage => text().nullable()();
  TextColumn get serverState => text().nullable()();
  TextColumn get serverResult => text().nullable()();
  IntColumn get revision => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {idempotencyKey};
}

class SyncStates extends Table {
  TextColumn get tenantId => text()();
  TextColumn get deviceId => text()();
  DateTimeColumn get lastPulledAt => dateTime().nullable()();
  DateTimeColumn get lastPushedAt => dateTime().nullable()();
  DateTimeColumn get lastCursor => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {tenantId, deviceId};
}

class AppPreferences extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

// ---------------------------------------------------------------------------
// Mirrored server read models (money stored as exact TEXT '0.0000')
// ---------------------------------------------------------------------------
class CachedCustomers extends Table {
  TextColumn get id => text()();
  TextColumn get code => text().withDefault(const Constant(''))();
  TextColumn get name => text().withDefault(const Constant(''))();
  TextColumn get phone => text().nullable()();
  TextColumn get email => text().nullable()();
  TextColumn get address => text().nullable()();
  TextColumn get city => text().nullable()();
  TextColumn get taxNumber => text().nullable()();
  TextColumn get notes => text().nullable()();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  TextColumn get openingBalance => text().withDefault(const Constant('0.0000'))();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class CachedSuppliers extends Table {
  TextColumn get id => text()();
  TextColumn get code => text().withDefault(const Constant(''))();
  TextColumn get name => text().withDefault(const Constant(''))();
  TextColumn get phone => text().nullable()();
  TextColumn get email => text().nullable()();
  TextColumn get address => text().nullable()();
  TextColumn get city => text().nullable()();
  TextColumn get taxNumber => text().nullable()();
  TextColumn get notes => text().nullable()();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  TextColumn get openingBalance => text().withDefault(const Constant('0.0000'))();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class CachedProducts extends Table {
  TextColumn get id => text()();
  TextColumn get sku => text().withDefault(const Constant(''))();
  TextColumn get barcode => text().nullable()();
  TextColumn get name => text().withDefault(const Constant(''))();
  TextColumn get nameAr => text().withDefault(const Constant(''))();
  TextColumn get description => text().nullable()();
  TextColumn get categoryId => text().nullable()();
  TextColumn get unitId => text().nullable()();
  TextColumn get purchasePrice => text().withDefault(const Constant('0.0000'))();
  TextColumn get sellingPrice => text().withDefault(const Constant('0.0000'))();
  TextColumn get averageCost => text().withDefault(const Constant('0.0000'))();
  TextColumn get taxRate => text().withDefault(const Constant('0.0000'))();
  BoolColumn get trackInventory => boolean().withDefault(const Constant(true))();
  TextColumn get reorderLevel => text().withDefault(const Constant('0.0000'))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class CachedWarehouses extends Table {
  TextColumn get id => text()();
  TextColumn get branchId => text().nullable()();
  TextColumn get code => text().withDefault(const Constant(''))();
  TextColumn get name => text().withDefault(const Constant(''))();
  TextColumn get address => text().nullable()();
  BoolColumn get isDefault => boolean().withDefault(const Constant(false))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  DateTimeColumn get updatedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class CachedChartOfAccounts extends Table {
  TextColumn get id => text()();
  TextColumn get code => text().withDefault(const Constant(''))();
  TextColumn get name => text().withDefault(const Constant(''))();
  TextColumn get nameAr => text().withDefault(const Constant(''))();
  TextColumn get accountType => text().withDefault(const Constant('asset'))();
  TextColumn get subtype => text().nullable()();
  TextColumn get systemKey => text().nullable()();
  TextColumn get parentId => text().nullable()();
  BoolColumn get isGroup => boolean().withDefault(const Constant(false))();
  BoolColumn get isSystem => boolean().withDefault(const Constant(false))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  TextColumn get currency => text().nullable()();
  DateTimeColumn get updatedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class CachedSalesInvoices extends Table {
  TextColumn get id => text()();
  TextColumn get invoiceNo => text().withDefault(const Constant(''))();
  TextColumn get invoiceType => text().withDefault(const Constant('invoice'))();
  TextColumn get customerId => text().nullable()();
  TextColumn get customerName => text().nullable()();
  TextColumn get warehouseId => text().nullable()();
  DateTimeColumn get invoiceDate => dateTime().nullable()();
  DateTimeColumn get dueDate => dateTime().nullable()();
  TextColumn get status => text().withDefault(const Constant('draft'))();
  TextColumn get subtotal => text().withDefault(const Constant('0.0000'))();
  TextColumn get discountTotal => text().withDefault(const Constant('0.0000'))();
  TextColumn get taxTotal => text().withDefault(const Constant('0.0000'))();
  TextColumn get total => text().withDefault(const Constant('0.0000'))();
  TextColumn get paidAmount => text().withDefault(const Constant('0.0000'))();
  TextColumn get balanceDue => text().withDefault(const Constant('0.0000'))();
  TextColumn get costTotal => text().withDefault(const Constant('0.0000'))();
  TextColumn get notes => text().nullable()();
  TextColumn get currency => text().withDefault(const Constant('YER'))();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class CachedSalesInvoiceItems extends Table {
  TextColumn get id => text()();
  TextColumn get invoiceId => text().withDefault(const Constant(''))();
  IntColumn get lineNo => integer().withDefault(const Constant(1))();
  TextColumn get productId => text().nullable()();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get quantity => text().withDefault(const Constant('1.0000'))();
  TextColumn get unitPrice => text().withDefault(const Constant('0.0000'))();
  TextColumn get discountAmount => text().withDefault(const Constant('0.0000'))();
  TextColumn get taxRate => text().withDefault(const Constant('0.0000'))();
  TextColumn get taxAmount => text().withDefault(const Constant('0.0000'))();
  TextColumn get lineTotal => text().withDefault(const Constant('0.0000'))();
  TextColumn get unitCost => text().withDefault(const Constant('0.0000'))();
  TextColumn get warehouseId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class CachedPurchaseInvoices extends Table {
  TextColumn get id => text()();
  TextColumn get invoiceNo => text().withDefault(const Constant(''))();
  TextColumn get supplierId => text().nullable()();
  TextColumn get warehouseId => text().nullable()();
  DateTimeColumn get invoiceDate => dateTime().nullable()();
  DateTimeColumn get dueDate => dateTime().nullable()();
  TextColumn get status => text().withDefault(const Constant('draft'))();
  TextColumn get subtotal => text().withDefault(const Constant('0.0000'))();
  TextColumn get discountTotal => text().withDefault(const Constant('0.0000'))();
  TextColumn get taxTotal => text().withDefault(const Constant('0.0000'))();
  TextColumn get total => text().withDefault(const Constant('0.0000'))();
  TextColumn get paidAmount => text().withDefault(const Constant('0.0000'))();
  TextColumn get balanceDue => text().withDefault(const Constant('0.0000'))();
  TextColumn get notes => text().nullable()();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class CachedPurchaseInvoiceItems extends Table {
  TextColumn get id => text()();
  TextColumn get invoiceId => text().withDefault(const Constant(''))();
  IntColumn get lineNo => integer().withDefault(const Constant(1))();
  TextColumn get productId => text().nullable()();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get quantity => text().withDefault(const Constant('1.0000'))();
  TextColumn get unitPrice => text().withDefault(const Constant('0.0000'))();
  TextColumn get discountAmount => text().withDefault(const Constant('0.0000'))();
  TextColumn get taxRate => text().withDefault(const Constant('0.0000'))();
  TextColumn get taxAmount => text().withDefault(const Constant('0.0000'))();
  TextColumn get lineTotal => text().withDefault(const Constant('0.0000'))();

  @override
  Set<Column> get primaryKey => {id};
}

class CachedPayments extends Table {
  TextColumn get id => text()();
  TextColumn get paymentNo => text().withDefault(const Constant(''))();
  TextColumn get paymentType => text().withDefault(const Constant('receipt'))();
  TextColumn get partyType => text().withDefault(const Constant('customer'))();
  TextColumn get partyId => text().nullable()();
  TextColumn get salesInvoiceId => text().nullable()();
  TextColumn get purchaseInvoiceId => text().nullable()();
  TextColumn get accountId => text().nullable()();
  TextColumn get amount => text().withDefault(const Constant('0.0000'))();
  DateTimeColumn get paymentDate => dateTime().nullable()();
  TextColumn get method => text().withDefault(const Constant('cash'))();
  TextColumn get reference => text().nullable()();
  TextColumn get notes => text().nullable()();
  DateTimeColumn get createdAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class CachedExpenses extends Table {
  TextColumn get id => text()();
  TextColumn get expenseNo => text().withDefault(const Constant(''))();
  DateTimeColumn get expenseDate => dateTime().nullable()();
  TextColumn get expenseAccountId => text().nullable()();
  TextColumn get paymentAccountId => text().nullable()();
  TextColumn get amount => text().withDefault(const Constant('0.0000'))();
  TextColumn get taxAmount => text().withDefault(const Constant('0.0000'))();
  TextColumn get total => text().withDefault(const Constant('0.0000'))();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get payee => text().nullable()();
  TextColumn get reference => text().nullable()();
  TextColumn get status => text().withDefault(const Constant('draft'))();
  DateTimeColumn get updatedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class CachedAccountTransfers extends Table {
  TextColumn get id => text()();
  TextColumn get transferNo => text().withDefault(const Constant(''))();
  TextColumn get fromAccountId => text().nullable()();
  TextColumn get toAccountId => text().nullable()();
  TextColumn get amount => text().withDefault(const Constant('0.0000'))();
  DateTimeColumn get transferDate => dateTime().nullable()();
  TextColumn get description => text().nullable()();
  TextColumn get reference => text().nullable()();
  TextColumn get status => text().withDefault(const Constant('draft'))();
  DateTimeColumn get createdAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class CachedJournalEntries extends Table {
  TextColumn get id => text()();
  TextColumn get entryNo => text().withDefault(const Constant(''))();
  DateTimeColumn get entryDate => dateTime().nullable()();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get reference => text().nullable()();
  TextColumn get sourceType => text().withDefault(const Constant('manual'))();
  TextColumn get sourceId => text().nullable()();
  TextColumn get status => text().withDefault(const Constant('draft'))();
  TextColumn get totalDebit => text().withDefault(const Constant('0.0000'))();
  TextColumn get totalCredit => text().withDefault(const Constant('0.0000'))();
  DateTimeColumn get postedAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class CachedJournalLines extends Table {
  TextColumn get id => text()();
  TextColumn get entryId => text().withDefault(const Constant(''))();
  IntColumn get lineNo => integer().withDefault(const Constant(1))();
  TextColumn get accountId => text().nullable()();
  TextColumn get description => text().nullable()();
  TextColumn get debit => text().withDefault(const Constant('0.0000'))();
  TextColumn get credit => text().withDefault(const Constant('0.0000'))();
  TextColumn get partyType => text().nullable()();
  TextColumn get partyId => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class CachedInventoryMovements extends Table {
  TextColumn get id => text()();
  TextColumn get warehouseId => text().nullable()();
  TextColumn get productId => text().nullable()();
  TextColumn get movementType => text().withDefault(const Constant(''))();
  TextColumn get quantity => text().withDefault(const Constant('0.0000'))();
  TextColumn get unitCost => text().withDefault(const Constant('0.0000'))();
  DateTimeColumn get movementDate => dateTime().nullable()();
  TextColumn get referenceType => text().nullable()();
  TextColumn get referenceId => text().nullable()();
  TextColumn get notes => text().nullable()();
  DateTimeColumn get createdAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(
  tables: [
    OutboxEntries,
    SyncStates,
    AppPreferences,
    CachedCustomers,
    CachedSuppliers,
    CachedProducts,
    CachedWarehouses,
    CachedChartOfAccounts,
    CachedSalesInvoices,
    CachedSalesInvoiceItems,
    CachedPurchaseInvoices,
    CachedPurchaseInvoiceItems,
    CachedPayments,
    CachedExpenses,
    CachedAccountTransfers,
    CachedJournalEntries,
    CachedJournalLines,
    CachedInventoryMovements,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async => m.createAll(),
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
        },
      );

  Future<String?> readPreference(String key) async {
    final row = await (select(appPreferences)..where((t) => t.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> writePreference(String key, String value) async {
    await into(appPreferences).insertOnConflictUpdate(AppPreferencesCompanion(key: Value(key), value: Value(value)));
  }

  Future<void> clearTenantMirror() async {
    await transaction(() async {
      await delete(cachedSalesInvoiceItems).go();
      await delete(cachedSalesInvoices).go();
      await delete(cachedPurchaseInvoiceItems).go();
      await delete(cachedPurchaseInvoices).go();
      await delete(cachedPayments).go();
      await delete(cachedExpenses).go();
      await delete(cachedAccountTransfers).go();
      await delete(cachedJournalLines).go();
      await delete(cachedJournalEntries).go();
      await delete(cachedInventoryMovements).go();
      await delete(cachedCustomers).go();
      await delete(cachedSuppliers).go();
      await delete(cachedProducts).go();
      await delete(cachedWarehouses).go();
      await delete(cachedChartOfAccounts).go();
    });
  }
}
