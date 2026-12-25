import 'package:drift/drift.dart';
import 'package:professor_synchronization/professor_synchronization.dart';

import 'app_database.dart';

String _s(Object? v) => v?.toString() ?? '';
String? _ns(Object? v) => v == null ? null : v.toString();
String _money(Object? v) {
  if (v == null) return '0.0000';
  if (v is num) return v.toStringAsFixed(4);
  final parsed = double.tryParse(v.toString());
  return parsed == null ? v.toString() : parsed.toStringAsFixed(4);
}

int _i(Object? v, [int fallback = 0]) {
  if (v == null) return fallback;
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString()) ?? fallback;
}

bool _b(Object? v, [bool fallback = false]) {
  if (v == null) return fallback;
  if (v is bool) return v;
  if (v is num) return v != 0;
  final text = v.toString().toLowerCase();
  return text == 'true' || text == 't' || text == '1';
}

DateTime? _d(Object? v) {
  if (v == null) return null;
  final text = v.toString();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text)?.toLocal();
}

/// Applies incremental `sync_pull` pages to the local Drift mirror. Only rows
/// returned by the server are touched; nothing is ever deleted implicitly.
class DriftServerMirror {
  DriftServerMirror(this.db);

  final AppDatabase db;

  /// Upserts every row of [page] in a single local transaction and returns the
  /// number of rows written.
  Future<int> applyPull(SyncPullPage page) async {
    var written = 0;
    await db.transaction(() async {
      for (final r in page.rows('customers')) {
        await db.into(db.cachedCustomers).insertOnConflictUpdate(CachedCustomersCompanion(
              id: Value(_s(r['id'])),
              code: Value(_s(r['code'])),
              name: Value(_s(r['name'])),
              phone: Value(_ns(r['phone'])),
              email: Value(_ns(r['email'])),
              address: Value(_ns(r['address'])),
              city: Value(_ns(r['city'])),
              taxNumber: Value(_ns(r['tax_number'])),
              notes: Value(_ns(r['notes'])),
              isActive: Value(_b(r['is_active'], true)),
              openingBalance: Value(_money(r['opening_balance'])),
              updatedAt: Value(_d(r['updated_at'])),
              createdAt: Value(_d(r['created_at'])),
            ));
        written++;
      }
      for (final r in page.rows('suppliers')) {
        await db.into(db.cachedSuppliers).insertOnConflictUpdate(CachedSuppliersCompanion(
              id: Value(_s(r['id'])),
              code: Value(_s(r['code'])),
              name: Value(_s(r['name'])),
              phone: Value(_ns(r['phone'])),
              email: Value(_ns(r['email'])),
              address: Value(_ns(r['address'])),
              city: Value(_ns(r['city'])),
              taxNumber: Value(_ns(r['tax_number'])),
              notes: Value(_ns(r['notes'])),
              isActive: Value(_b(r['is_active'], true)),
              openingBalance: Value(_money(r['opening_balance'])),
              updatedAt: Value(_d(r['updated_at'])),
              createdAt: Value(_d(r['created_at'])),
            ));
        written++;
      }
      for (final r in page.rows('products')) {
        await db.into(db.cachedProducts).insertOnConflictUpdate(CachedProductsCompanion(
              id: Value(_s(r['id'])),
              sku: Value(_s(r['sku'])),
              barcode: Value(_ns(r['barcode'])),
              name: Value(_s(r['name'])),
              nameAr: Value(_s(r['name_ar'])),
              description: Value(_ns(r['description'])),
              categoryId: Value(_ns(r['category_id'])),
              unitId: Value(_ns(r['unit_id'])),
              purchasePrice: Value(_money(r['purchase_price'])),
              sellingPrice: Value(_money(r['selling_price'])),
              averageCost: Value(_money(r['average_cost'])),
              taxRate: Value(_money(r['tax_rate'])),
              trackInventory: Value(_b(r['track_inventory'], true)),
              reorderLevel: Value(_money(r['reorder_level'])),
              isActive: Value(_b(r['is_active'], true)),
              updatedAt: Value(_d(r['updated_at'])),
              createdAt: Value(_d(r['created_at'])),
            ));
        written++;
      }
      for (final r in page.rows('warehouses')) {
        await db.into(db.cachedWarehouses).insertOnConflictUpdate(CachedWarehousesCompanion(
              id: Value(_s(r['id'])),
              branchId: Value(_ns(r['branch_id'])),
              code: Value(_s(r['code'])),
              name: Value(_s(r['name'])),
              address: Value(_ns(r['address'])),
              isDefault: Value(_b(r['is_default'])),
              isActive: Value(_b(r['is_active'], true)),
              updatedAt: Value(_d(r['updated_at'])),
            ));
        written++;
      }
      for (final r in page.rows('chart_of_accounts')) {
        await db.into(db.cachedChartOfAccounts).insertOnConflictUpdate(CachedChartOfAccountsCompanion(
              id: Value(_s(r['id'])),
              code: Value(_s(r['code'])),
              name: Value(_s(r['name'])),
              nameAr: Value(_s(r['name_ar'])),
              accountType: Value(_s(r['account_type'])),
              subtype: Value(_ns(r['subtype'])),
              systemKey: Value(_ns(r['system_key'])),
              parentId: Value(_ns(r['parent_id'])),
              isGroup: Value(_b(r['is_group'])),
              isSystem: Value(_b(r['is_system'])),
              isActive: Value(_b(r['is_active'], true)),
              currency: Value(_ns(r['currency'])),
              updatedAt: Value(_d(r['updated_at'])),
            ));
        written++;
      }
      for (final r in page.rows('sales_invoices')) {
        await db.into(db.cachedSalesInvoices).insertOnConflictUpdate(CachedSalesInvoicesCompanion(
              id: Value(_s(r['id'])),
              invoiceNo: Value(_s(r['invoice_no'])),
              invoiceType: Value(_s(r['invoice_type'])),
              customerId: Value(_ns(r['customer_id'])),
              customerName: Value(_ns(r['customer_name'])),
              warehouseId: Value(_ns(r['warehouse_id'])),
              invoiceDate: Value(_d(r['invoice_date'])),
              dueDate: Value(_d(r['due_date'])),
              status: Value(_s(r['status'])),
              subtotal: Value(_money(r['subtotal'])),
              discountTotal: Value(_money(r['discount_total'])),
              taxTotal: Value(_money(r['tax_total'])),
              total: Value(_money(r['total'])),
              paidAmount: Value(_money(r['paid_amount'])),
              balanceDue: Value(_money(r['balance_due'])),
              costTotal: Value(_money(r['cost_total'])),
              notes: Value(_ns(r['notes'])),
              currency: Value(_s(r['currency'])),
              updatedAt: Value(_d(r['updated_at'])),
              createdAt: Value(_d(r['created_at'])),
            ));
        written++;
      }
      for (final r in page.rows('sales_invoice_items')) {
        await db.into(db.cachedSalesInvoiceItems).insertOnConflictUpdate(CachedSalesInvoiceItemsCompanion(
              id: Value(_s(r['id'])),
              invoiceId: Value(_s(r['invoice_id'])),
              lineNo: Value(_i(r['line_no'], 1)),
              productId: Value(_ns(r['product_id'])),
              description: Value(_s(r['description'])),
              quantity: Value(_money(r['quantity'])),
              unitPrice: Value(_money(r['unit_price'])),
              discountAmount: Value(_money(r['discount_amount'])),
              taxRate: Value(_money(r['tax_rate'])),
              taxAmount: Value(_money(r['tax_amount'])),
              lineTotal: Value(_money(r['line_total'])),
              unitCost: Value(_money(r['unit_cost'])),
              warehouseId: Value(_ns(r['warehouse_id'])),
            ));
        written++;
      }
      for (final r in page.rows('purchase_invoices')) {
        await db.into(db.cachedPurchaseInvoices).insertOnConflictUpdate(CachedPurchaseInvoicesCompanion(
              id: Value(_s(r['id'])),
              invoiceNo: Value(_s(r['invoice_no'])),
              supplierId: Value(_ns(r['supplier_id'])),
              warehouseId: Value(_ns(r['warehouse_id'])),
              invoiceDate: Value(_d(r['invoice_date'])),
              dueDate: Value(_d(r['due_date'])),
              status: Value(_s(r['status'])),
              subtotal: Value(_money(r['subtotal'])),
              discountTotal: Value(_money(r['discount_total'])),
              taxTotal: Value(_money(r['tax_total'])),
              total: Value(_money(r['total'])),
              paidAmount: Value(_money(r['paid_amount'])),
              balanceDue: Value(_money(r['balance_due'])),
              notes: Value(_ns(r['notes'])),
              updatedAt: Value(_d(r['updated_at'])),
              createdAt: Value(_d(r['created_at'])),
            ));
        written++;
      }
      for (final r in page.rows('purchase_invoice_items')) {
        await db.into(db.cachedPurchaseInvoiceItems).insertOnConflictUpdate(CachedPurchaseInvoiceItemsCompanion(
              id: Value(_s(r['id'])),
              invoiceId: Value(_s(r['invoice_id'])),
              lineNo: Value(_i(r['line_no'], 1)),
              productId: Value(_ns(r['product_id'])),
              description: Value(_s(r['description'])),
              quantity: Value(_money(r['quantity'])),
              unitPrice: Value(_money(r['unit_price'])),
              discountAmount: Value(_money(r['discount_amount'])),
              taxRate: Value(_money(r['tax_rate'])),
              taxAmount: Value(_money(r['tax_amount'])),
              lineTotal: Value(_money(r['line_total'])),
            ));
        written++;
      }
      for (final r in page.rows('payments')) {
        await db.into(db.cachedPayments).insertOnConflictUpdate(CachedPaymentsCompanion(
              id: Value(_s(r['id'])),
              paymentNo: Value(_s(r['payment_no'])),
              paymentType: Value(_s(r['payment_type'])),
              partyType: Value(_s(r['party_type'])),
              partyId: Value(_ns(r['party_id'])),
              salesInvoiceId: Value(_ns(r['sales_invoice_id'])),
              purchaseInvoiceId: Value(_ns(r['purchase_invoice_id'])),
              accountId: Value(_ns(r['account_id'])),
              amount: Value(_money(r['amount'])),
              paymentDate: Value(_d(r['payment_date'])),
              method: Value(_s(r['method'])),
              reference: Value(_ns(r['reference'])),
              notes: Value(_ns(r['notes'])),
              createdAt: Value(_d(r['created_at'])),
            ));
        written++;
      }
      for (final r in page.rows('expenses')) {
        await db.into(db.cachedExpenses).insertOnConflictUpdate(CachedExpensesCompanion(
              id: Value(_s(r['id'])),
              expenseNo: Value(_s(r['expense_no'])),
              expenseDate: Value(_d(r['expense_date'])),
              expenseAccountId: Value(_ns(r['expense_account_id'])),
              paymentAccountId: Value(_ns(r['payment_account_id'])),
              amount: Value(_money(r['amount'])),
              taxAmount: Value(_money(r['tax_amount'])),
              total: Value(_money(r['total'])),
              description: Value(_s(r['description'])),
              payee: Value(_ns(r['payee'])),
              reference: Value(_ns(r['reference'])),
              status: Value(_s(r['status'])),
              updatedAt: Value(_d(r['updated_at'])),
              createdAt: Value(_d(r['created_at'])),
            ));
        written++;
      }
      for (final r in page.rows('account_transfers')) {
        await db.into(db.cachedAccountTransfers).insertOnConflictUpdate(CachedAccountTransfersCompanion(
              id: Value(_s(r['id'])),
              transferNo: Value(_s(r['transfer_no'])),
              fromAccountId: Value(_ns(r['from_account_id'])),
              toAccountId: Value(_ns(r['to_account_id'])),
              amount: Value(_money(r['amount'])),
              transferDate: Value(_d(r['transfer_date'])),
              description: Value(_ns(r['description'])),
              reference: Value(_ns(r['reference'])),
              status: Value(_s(r['status'])),
              createdAt: Value(_d(r['created_at'])),
            ));
        written++;
      }
      for (final r in page.rows('journal_entries')) {
        await db.into(db.cachedJournalEntries).insertOnConflictUpdate(CachedJournalEntriesCompanion(
              id: Value(_s(r['id'])),
              entryNo: Value(_s(r['entry_no'])),
              entryDate: Value(_d(r['entry_date'])),
              description: Value(_s(r['description'])),
              reference: Value(_ns(r['reference'])),
              sourceType: Value(_s(r['source_type'])),
              sourceId: Value(_ns(r['source_id'])),
              status: Value(_s(r['status'])),
              totalDebit: Value(_money(r['total_debit'])),
              totalCredit: Value(_money(r['total_credit'])),
              postedAt: Value(_d(r['posted_at'])),
              createdAt: Value(_d(r['created_at'])),
            ));
        written++;
      }
      for (final r in page.rows('journal_entry_lines')) {
        await db.into(db.cachedJournalLines).insertOnConflictUpdate(CachedJournalLinesCompanion(
              id: Value(_s(r['id'])),
              entryId: Value(_s(r['entry_id'])),
              lineNo: Value(_i(r['line_no'], 1)),
              accountId: Value(_ns(r['account_id'])),
              description: Value(_ns(r['description'])),
              debit: Value(_money(r['debit'])),
              credit: Value(_money(r['credit'])),
              partyType: Value(_ns(r['party_type'])),
              partyId: Value(_ns(r['party_id'])),
            ));
        written++;
      }
      for (final r in page.rows('inventory_movements')) {
        await db.into(db.cachedInventoryMovements).insertOnConflictUpdate(CachedInventoryMovementsCompanion(
              id: Value(_s(r['id'])),
              warehouseId: Value(_ns(r['warehouse_id'])),
              productId: Value(_ns(r['product_id'])),
              movementType: Value(_s(r['movement_type'])),
              quantity: Value(_money(r['quantity'])),
              unitCost: Value(_money(r['unit_cost'])),
              movementDate: Value(_d(r['movement_date'])),
              referenceType: Value(_ns(r['reference_type'])),
              referenceId: Value(_ns(r['reference_id'])),
              notes: Value(_ns(r['notes'])),
              createdAt: Value(_d(r['created_at'])),
            ));
        written++;
      }
    });
    return written;
  }

  Future<int> customerCount() async => (await db.select(db.cachedCustomers).get()).length;
}
