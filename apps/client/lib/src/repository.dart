import 'package:supabase_flutter/supabase_flutter.dart';

import 'pages/common.dart';


/// Supabase/PostgREST repository for the signed-in tenant.
class ClientRepository {
  ClientRepository(this._client, this.tenantId);

  final SupabaseClient _client;
  final String tenantId;

  Future<List<Map<String, dynamic>>> _select(
    String table, {
    String columns = '*',
    String orderBy = 'created_at',
    bool ascending = false,
    int? limit,
  }) async {
    var query = _client.from(table).select(columns).eq('tenant_id', tenantId);
    final ordered = query.order(orderBy, ascending: ascending);
    final rows = limit == null ? await ordered : await ordered.limit(limit);
    return rows.map<Map<String, dynamic>>((row) => Map<String, dynamic>.from(row)).toList(growable: false);
  }

  Future<List<Map<String, dynamic>>> products() =>
      _select('products', orderBy: 'name', ascending: true);

  Future<List<Map<String, dynamic>>> warehouses() =>
      _select('warehouses', orderBy: 'name', ascending: true);

  Future<List<Map<String, dynamic>>> customers() =>
      _select('customers', orderBy: 'name', ascending: true);

  Future<List<Map<String, dynamic>>> suppliers() =>
      _select('suppliers', orderBy: 'name', ascending: true);

  Future<List<Map<String, dynamic>>> chartOfAccounts() =>
      _select('chart_of_accounts', orderBy: 'code', ascending: true);

  Future<List<Map<String, dynamic>>> salesInvoices() => _select(
        'sales_invoices',
        columns:
            'id, invoice_no, invoice_type, customer_id, customer_name, invoice_date, due_date, status, '
            'subtotal, discount_total, tax_total, total, paid_amount, balance_due, warehouse_id, notes',
        orderBy: 'invoice_date',
        limit: 200,
      );

  Future<List<Map<String, dynamic>>> purchaseInvoices() => _select(
        'purchase_invoices',
        columns:
            'id, invoice_no, supplier_id, supplier_invoice_no, invoice_date, due_date, status, '
            'subtotal, discount_total, tax_total, total, paid_amount, balance_due, warehouse_id, notes, '
            'suppliers(name)',
        orderBy: 'invoice_date',
        limit: 200,
      );

  Future<List<Map<String, dynamic>>> journalEntries() => _select(
        'journal_entries',
        columns: 'id, entry_no, entry_date, description, reference, source_type, status, total_debit, total_credit, posted_at, created_at',
        orderBy: 'entry_date',
        limit: 200,
      );

  Future<List<Map<String, dynamic>>> expenses() => _select(
        'expenses',
        columns:
            'id, expense_no, expense_date, expense_account_id, payment_account_id, amount, tax_amount, total, '
            'description, payee, reference, status, created_at',
        orderBy: 'expense_date',
        limit: 200,
      );

  Future<List<Map<String, dynamic>>> inventoryMovements() => _select(
        'inventory_movements',
        columns: 'id, warehouse_id, product_id, movement_type, quantity, unit_cost, movement_date, reference_type, notes, created_at',
        orderBy: 'created_at',
        limit: 150,
      );

  Future<List<Map<String, dynamic>>> accountTransfers() => _select(
        'account_transfers',
        columns:
            'id, transfer_no, from_account_id, to_account_id, amount, transfer_date, description, reference, status, created_at',
        orderBy: 'transfer_date',
        limit: 150,
      );

  Future<List<Map<String, dynamic>>> journalLines(String entryId) async {
    final rows = await _client
        .from('journal_entry_lines')
        .select('id, line_no, account_id, description, debit, credit, party_type, party_id')
        .eq('tenant_id', tenantId)
        .eq('entry_id', entryId)
        .order('line_no', ascending: true);
    return rows.map<Map<String, dynamic>>((row) => Map<String, dynamic>.from(row)).toList(growable: false);
  }

  Future<List<Map<String, dynamic>>> accountingPeriods() => _select(
        'accounting_periods',
        columns: 'id, name, start_date, end_date, status, closed_at',
        orderBy: 'start_date',
      );

  Future<void> closeAccountingPeriod(String periodId) async {
    await _client.rpc('close_accounting_period', params: {'p_period_id': periodId});
  }

  Future<void> reopenAccountingPeriod(String periodId, String reason) async {
    await _client.rpc('reopen_accounting_period', params: {
      'p_period_id': periodId,
      'p_reason': reason,
    });
  }

  Future<String> reverseJournalEntry({
    required String entryId,
    required DateTime reversalDate,
    required String reason,
    required String idempotencyKey,
  }) async {
    final raw = await _client.rpc('reverse_journal_entry', params: {
      'p_entry_id': entryId,
      'p_reversal_date': dateOnly(reversalDate),
      'p_reason': reason,
      'p_idempotency_key': idempotencyKey,
    });
    return raw?.toString() ?? '';
  }

  Future<Map<String, dynamic>> createWarehouse({
    required String name,
    required String code,
  }) async {
    final row = await _client
        .from('warehouses')
        .insert({
          'tenant_id': tenantId,
          'name': name,
          'code': code,
        })
        .select()
        .single();
    return Map<String, dynamic>.from(row);
  }

  Future<Map<String, dynamic>> createPaymentAccount({
    required String code,
    required String name,
    required String nameAr,
    required String subtype,
  }) async {
    final row = await _client
        .from('chart_of_accounts')
        .insert({
          'tenant_id': tenantId,
          'code': code,
          'name': name,
          'name_ar': nameAr,
          'account_type': 'asset',
          'subtype': subtype,
        })
        .select()
        .single();
    return Map<String, dynamic>.from(row);
  }

  Future<Map<String, dynamic>> tenantProfile() async {
    final row = await _client.from('tenants').select().eq('id', tenantId).single();
    return Map<String, dynamic>.from(row);
  }

  Future<List<Map<String, dynamic>>> stock() async {
    final raw = await _client.rpc('get_stock', params: {'p_tenant_id': tenantId});
    final list = raw is List ? raw : const <dynamic>[];
    return list
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> dashboard({required DateTime from, required DateTime to}) async {
    final raw = await _client.rpc('get_dashboard', params: {
      'p_tenant_id': tenantId,
      'p_from': dateOnly(from),
      'p_to': dateOnly(to),
    });
    return _asMap(raw);
  }

  Future<Map<String, dynamic>> trialBalance({DateTime? from, DateTime? to}) async {
    final raw = await _client.rpc('get_trial_balance', params: {
      'p_tenant_id': tenantId,
      'p_from': from == null ? null : dateOnly(from),
      'p_to': to == null ? null : dateOnly(to),
    });
    return _asMap(raw);
  }

  Future<Map<String, dynamic>> profitAndLoss({required DateTime from, required DateTime to}) async {
    final raw = await _client.rpc('get_profit_and_loss', params: {
      'p_tenant_id': tenantId,
      'p_from': dateOnly(from),
      'p_to': dateOnly(to),
    });
    return _asMap(raw);
  }

  Future<Map<String, dynamic>> balanceSheet({required DateTime asOf}) async {
    final raw = await _client.rpc('get_balance_sheet', params: {
      'p_tenant_id': tenantId,
      'p_as_of': dateOnly(asOf),
    });
    return _asMap(raw);
  }

  Future<Map<String, dynamic>> generalLedger({
    required String accountId,
    DateTime? from,
    DateTime? to,
  }) async {
    final raw = await _client.rpc('get_general_ledger', params: {
      'p_tenant_id': tenantId,
      'p_account_id': accountId,
      'p_from': from == null ? null : dateOnly(from),
      'p_to': to == null ? null : dateOnly(to),
    });
    return _asMap(raw);
  }

  Future<Map<String, dynamic>> partyStatement({
    required String partyType,
    required String partyId,
    DateTime? from,
    DateTime? to,
  }) async {
    final raw = await _client.rpc('get_party_statement', params: {
      'p_party_type': partyType,
      'p_party_id': partyId,
      'p_from': from == null ? null : dateOnly(from),
      'p_to': to == null ? null : dateOnly(to),
    });
    return _asMap(raw);
  }

  Future<void> adjustStock({
    required String warehouseId,
    required String productId,
    required double quantity,
    required String reason,
    required String idempotencyKey,
    required String movementId,
  }) async {
    await _client.rpc('adjust_stock', params: {
      'p_tenant_id': tenantId,
      'p_warehouse_id': warehouseId,
      'p_product_id': productId,
      'p_quantity': quantity,
      'p_reason': reason,
      'p_idempotency_key': idempotencyKey,
      'p_movement_id': movementId,
    });
  }

  static Map<String, dynamic> _asMap(Object? raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return <String, dynamic>{};
  }
}
