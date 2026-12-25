import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:professor_database/professor_database.dart';
import 'package:professor_synchronization/professor_synchronization.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DriftOutboxStore', () {
    late AppDatabase db;
    late DriftOutboxStore store;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      store = DriftOutboxStore(db);
    });

    tearDown(() => db.close());

    SyncOperation op(String key, {SyncStatus status = SyncStatus.pending, DateTime? next, int attempts = 0, DateTime? created}) =>
        SyncOperation(
          idempotencyKey: key,
          operationType: SyncOperationType.customerUpsert,
          payload: {'id': 'c-$key', 'name': 'Customer $key'},
          createdAt: created ?? DateTime.utc(2026, 3, 1, 10),
          status: status,
          attempts: attempts,
          nextAttemptAt: next,
          lastErrorCode: 'NETWORK_ERROR',
          lastErrorMessage: 'offline',
          serverState: const {'id': 'srv', 'name': 'Server'},
          serverResult: const {'ok': true},
        );

    test('saves, finds, lists pending due operations ordered by creation', () async {
      await store.save(op('b', created: DateTime.utc(2026, 3, 1, 10, 2)));
      await store.save(op('a', created: DateTime.utc(2026, 3, 1, 10, 1)));
      await store.save(op('future', next: DateTime.utc(2026, 3, 1, 10, 30)));
      await store.save(op('done', status: SyncStatus.synced));
      await store.save(op('conflict', status: SyncStatus.conflict));

      final due = await store.pending(now: DateTime.utc(2026, 3, 1, 10, 10));
      expect(due.map((o) => o.idempotencyKey).toList(), ['a', 'b']);
      expect(due.first.payload['name'], 'Customer a');
      expect(due.first.lastErrorCode, 'NETWORK_ERROR');
      expect(due.first.serverState!['name'], 'Server');
      expect(due.first.serverResult!['ok'], true);

      final limited = await store.pending(now: DateTime.utc(2026, 3, 1, 10, 10), limit: 1);
      expect(limited.single.idempotencyKey, 'a');

      final later = await store.pending(now: DateTime.utc(2026, 3, 1, 10, 31));
      expect(later.map((o) => o.idempotencyKey), containsAll(['a', 'b', 'future']));
      expect(await store.all(), hasLength(5));
    });

    test('saves batches, clears retry fields and deletes', () async {
      await store.saveAll([op('a'), op('b')]);
      final a = (await store.findByKey('a'))!;
      await store.save(a.copyWith(
        status: SyncStatus.synced,
        attempts: 2,
        clearNextAttempt: true,
        clearError: true,
        serverResult: const {'id': 'srv-a'},
      ));
      final saved = (await store.findByKey('a'))!;
      expect(saved.status, SyncStatus.synced);
      expect(saved.attempts, 2);
      expect(saved.nextAttemptAt, isNull);
      expect(saved.lastErrorCode, isNull);
      expect(saved.lastErrorMessage, isNull);
      expect(saved.serverResult!['id'], 'srv-a');

      await store.delete('b');
      expect(await store.findByKey('b'), isNull);
      expect((await store.all()).map((o) => o.idempotencyKey), ['a']);
    });

    test('reports conflicts without losing the local payload', () async {
      await store.save(op('c'));
      final saved = (await store.findByKey('c'))!;
      await store.save(saved.copyWith(
        status: SyncStatus.conflict,
        attempts: 1,
        clearNextAttempt: true,
        serverState: const {'id': 'c', 'name': 'Server Changed'},
      ));
      final conflicted = (await store.findByKey('c'))!;
      expect(conflicted.hasUnresolvedConflict, isTrue);
      expect(conflicted.payload['name'], 'Customer c');
      expect(conflicted.serverState!['name'], 'Server Changed');
      expect(await store.pending(now: DateTime.utc(2026, 3, 2)), isEmpty);
    });
  });

  group('DriftPullCursorStore and preferences', () {
    late AppDatabase db;

    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    test('stores pull cursors per tenant and device', () async {
      final cursors = DriftPullCursorStore(db);
      final t1 = DateTime.utc(2026, 3, 1, 12);
      expect(await cursors.read('t-1', 'd-1'), isNull);
      await cursors.write('t-1', 'd-1', t1);
      await cursors.write('t-1', 'd-2', DateTime.utc(2026, 3, 2));
      expect(await cursors.read('t-1', 'd-1'), t1);
      expect(await cursors.read('t-1', 'd-2'), DateTime.utc(2026, 3, 2));
      expect(await cursors.read('t-2', 'd-1'), isNull);

      final t2 = DateTime.utc(2026, 3, 5);
      await cursors.write('t-1', 'd-1', t2);
      expect(await cursors.read('t-1', 'd-1'), t2);
    });

    test('persists language, theme and active tenant preferences', () async {
      expect(await db.readPreference('language'), isNull);
      await db.writePreference('language', 'ar');
      await db.writePreference('theme', 'dark');
      await db.writePreference('language', 'en');
      expect(await db.readPreference('language'), 'en');
      expect(await db.readPreference('theme'), 'dark');
    });
  });

  group('DriftServerMirror', () {
    late AppDatabase db;
    late DriftServerMirror mirror;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      mirror = DriftServerMirror(db);
    });

    tearDown(() => db.close());

    test('applies incremental pull rows and upserts existing records', () async {
      final page = SyncPullPage.fromJson({
        'server_time': '2026-03-01T12:00:00Z',
        'tenant': {'id': 't-1', 'name': 'Demo Store'},
        'customers': [
          {'id': 'c-1', 'code': 'CUS-1', 'name': 'Ali', 'phone': '777000111', 'is_active': true, 'opening_balance': 12.5, 'updated_at': '2026-03-01T10:00:00Z'},
          {'id': 'c-2', 'code': 'CUS-2', 'name': 'Sara', 'is_active': false},
        ],
        'suppliers': [
          {'id': 's-1', 'code': 'SUP-1', 'name': 'Supplier', 'opening_balance': '150.0000'},
        ],
        'products': [
          {'id': 'p-1', 'sku': 'SKU-1', 'name': 'Widget', 'name_ar': 'أداة', 'barcode': '123456', 'selling_price': '25.0000', 'tax_rate': '5', 'track_inventory': true},
        ],
        'warehouses': [
          {'id': 'w-1', 'code': 'WH-1', 'name': 'Main', 'is_default': true},
        ],
        'chart_of_accounts': [
          {'id': 'a-1', 'code': '1100', 'name': 'Cash', 'name_ar': 'الصندوق', 'account_type': 'asset', 'system_key': 'cash'},
        ],
        'sales_invoices': [
          {'id': 'i-1', 'invoice_no': 'INV-1', 'status': 'paid', 'total': '199.5000', 'paid_amount': 199.5, 'balance_due': '0.0000', 'invoice_date': '2026-03-01', 'customer_id': 'c-1'},
        ],
        'sales_invoice_items': [
          {'id': 'ii-1', 'invoice_id': 'i-1', 'line_no': 1, 'description': 'Widget', 'quantity': '2.0000', 'unit_price': '100.0000', 'discount_amount': '10', 'tax_rate': '5', 'tax_amount': '9.5', 'line_total': '199.5'},
        ],
        'purchase_invoices': [
          {'id': 'pi-1', 'invoice_no': 'PUR-1', 'status': 'confirmed', 'total': '50.0000', 'supplier_id': 's-1'},
        ],
        'purchase_invoice_items': [
          {'id': 'pii-1', 'invoice_id': 'pi-1', 'line_no': 1, 'description': 'Stock', 'quantity': '2', 'unit_price': '25'},
        ],
        'payments': [
          {'id': 'pay-1', 'payment_no': 'PAY-1', 'payment_type': 'receipt', 'party_type': 'customer', 'amount': '199.5', 'method': 'cash'},
        ],
        'expenses': [
          {'id': 'e-1', 'expense_no': 'EXP-1', 'amount': '20.0000', 'tax_amount': '0.0000', 'total': '20.0000', 'description': 'Rent', 'status': 'posted'},
        ],
        'account_transfers': [
          {'id': 'tr-1', 'transfer_no': 'TR-1', 'from_account_id': 'a-cash', 'to_account_id': 'a-bank', 'amount': '100.0000', 'status': 'posted'},
        ],
        'journal_entries': [
          {'id': 'je-1', 'entry_no': 'JE-1', 'entry_date': '2026-03-01', 'description': 'Opening', 'status': 'posted', 'total_debit': '1000.0000', 'total_credit': '1000.0000', 'source_type': 'manual'},
        ],
        'journal_entry_lines': [
          {'id': 'jl-1', 'entry_id': 'je-1', 'line_no': 1, 'account_id': 'a-1', 'debit': '1000.0000', 'credit': '0.0000'},
        ],
        'inventory_movements': [
          {'id': 'im-1', 'warehouse_id': 'w-1', 'product_id': 'p-1', 'movement_type': 'sale', 'quantity': '-2.0000', 'unit_cost': '25.0000', 'movement_date': '2026-03-01'},
        ],
        'sales_returns': [
          {'id': 'sr-1', 'return_no': 'SR-1'}
        ],
        'fiscal_years': [
          {'id': 'fy-1', 'name': 'FY2026'}
        ],
      });

      // Unknown tables are parsed but ignored by the mirror.
      expect(await mirror.applyPull(page), 16);
      expect(await mirror.customerCount(), 2);

      final customers = await db.select(db.cachedCustomers).get();
      final ali = customers.firstWhere((c) => c.id == 'c-1');
      expect(ali.name, 'Ali');
      expect(ali.openingBalance, '12.5000');
      expect(ali.isActive, isTrue);
      final sara = customers.firstWhere((c) => c.id == 'c-2');
      expect(sara.isActive, isFalse);
      expect(sara.openingBalance, '0.0000');

      final product = (await db.select(db.cachedProducts).get()).single;
      expect(product.nameAr, 'أداة');
      expect(product.sellingPrice, '25.0000');
      expect(product.taxRate, '5.0000');

      final invoice = (await db.select(db.cachedSalesInvoices).get()).single;
      expect(invoice.total, '199.5000');
      expect(invoice.balanceDue, '0.0000');
      expect(invoice.invoiceDate, DateTime(2026, 3, 1));
      final item = (await db.select(db.cachedSalesInvoiceItems).get()).single;
      expect(item.quantity, '2.0000');
      expect(item.taxAmount, '9.5000');

      final line = (await db.select(db.cachedJournalLines).get()).single;
      expect(line.debit, '1000.0000');
      final movement = (await db.select(db.cachedInventoryMovements).get()).single;
      expect(movement.quantity, '-2.0000');
      expect((await db.select(db.cachedExpenses).get()).single.total, '20.0000');
      expect((await db.select(db.cachedPayments).get()).single.amount, '199.5000');
      expect((await db.select(db.cachedAccountTransfers).get()).single.amount, '100.0000');

      // Re-pulling an updated server row updates in place (no duplicates).
      await mirror.applyPull(SyncPullPage.fromJson({
        'customers': [
          {'id': 'c-1', 'code': 'CUS-1', 'name': 'Ali Updated', 'is_active': true, 'opening_balance': '20.0000'},
        ],
      }));
      expect(await mirror.customerCount(), 2);
      final updated = (await (db.select(db.cachedCustomers)..where((t) => t.id.equals('c-1'))).getSingle());
      expect(updated.name, 'Ali Updated');
      expect(updated.openingBalance, '20.0000');
    });

    test('clearTenantMirror removes mirrored rows but keeps preferences', () async {
      await mirror.applyPull(SyncPullPage.fromJson({
        'customers': [
          {'id': 'c-1', 'name': 'Ali'}
        ],
        'products': [
          {'id': 'p-1', 'name': 'Widget'}
        ],
      }));
      await db.writePreference('language', 'ar');
      await db.clearTenantMirror();
      expect(await db.select(db.cachedCustomers).get(), isEmpty);
      expect(await db.select(db.cachedProducts).get(), isEmpty);
      expect(await db.readPreference('language'), 'ar');
    });
  });
}
