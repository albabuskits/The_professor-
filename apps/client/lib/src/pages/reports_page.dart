import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_core/professor_core.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../providers.dart';
import 'common.dart';

enum _ReportTab { trialBalance, profitLoss, balanceSheet, generalLedger, partyStatement }

class ReportsPage extends ConsumerStatefulWidget {
  const ReportsPage({super.key});

  @override
  ConsumerState<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends ConsumerState<ReportsPage> {
  _ReportTab _tab = _ReportTab.trialBalance;
  late DateTime _from;
  late DateTime _to;
  String? _accountId;
  String _partyType = 'customer';
  String? _partyId;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _to = DateTime(now.year, now.month, now.day);
    _from = DateTime(now.year, now.month, 1);
  }

  Future<void> _pickDate({required bool isFrom}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: isFrom ? _from : _to,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isFrom) {
        _from = picked;
        if (_to.isBefore(_from)) _to = _from;
      } else {
        _to = picked;
        if (_from.isAfter(_to)) _from = _to;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(clientSessionProvider);
    final prefs = ref.watch(uiPrefsProvider);
    final tenantId = session.tenantId;
    if (tenantId.isEmpty) return const SizedBox.shrink();
    final arabic = prefs.language == 'ar';
    final currency = session.currency;
    final accounts = ref.watch(accountsProvider(tenantId)).valueOrNull ?? const <Map<String, dynamic>>[];
    final postableAccounts = accounts
        .where((a) => a['is_group'] != true && a['is_active'] != false)
        .toList(growable: false);
    final customers = ref.watch(customersProvider(tenantId)).valueOrNull ?? const <Map<String, dynamic>>[];
    final suppliers = ref.watch(suppliersProvider(tenantId)).valueOrNull ?? const <Map<String, dynamic>>[];
    final parties = _partyType == 'customer' ? customers : suppliers;

    final showPeriod = _tab != _ReportTab.partyStatement;
    final periodControls = showPeriod
        ? Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              AppButton(
                label: '${context.t('common.from')}: ${formatDate(_from)}',
                icon: Icons.event_rounded,
                variant: AppButtonVariant.secondary,
                onPressed: () => _pickDate(isFrom: true),
              ),
              AppButton(
                label: _tab == _ReportTab.balanceSheet
                    ? '${context.t('reports.as_of')}: ${formatDate(_to)}'
                    : '${context.t('common.to')}: ${formatDate(_to)}',
                icon: Icons.event_available_rounded,
                variant: AppButtonVariant.secondary,
                onPressed: () => _pickDate(isFrom: false),
              ),
            ],
          )
        : const SizedBox.shrink();

    final query = (tenantId: tenantId, from: _from, to: _to);
    final periodQuery = (tenantId: tenantId, from: _from, to: _to);

    Widget content;
    switch (_tab) {
      case _ReportTab.trialBalance:
        content = ref.watch(trialBalanceProvider(periodQuery)).when(
              loading: () => const _Loading(),
              error: (error, _) => AppErrorView(message: failureText(error), onRetry: () => markTenantDataChanged(ref)),
              data: (data) => _trialBalanceView(data, currency, arabic),
            );
      case _ReportTab.profitLoss:
        content = ref.watch(profitLossProvider(query)).when(
              loading: () => const _Loading(),
              error: (error, _) => AppErrorView(message: failureText(error), onRetry: () => markTenantDataChanged(ref)),
              data: (data) => _profitLossView(data, currency, arabic),
            );
      case _ReportTab.balanceSheet:
        content = ref.watch(balanceSheetProvider((tenantId: tenantId, asOf: _to))).when(
              loading: () => const _Loading(),
              error: (error, _) => AppErrorView(message: failureText(error), onRetry: () => markTenantDataChanged(ref)),
              data: (data) => _balanceSheetView(data, currency, arabic),
            );
      case _ReportTab.generalLedger:
        final effectiveAccount = _accountId ?? (postableAccounts.isEmpty ? null : asString(postableAccounts.first['id']));
        content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 420,
              child: AppDropdownField<String>(
                label: context.t('reports.account'),
                value: effectiveAccount,
                icon: Icons.account_tree_rounded,
                items: [
                  for (final account in postableAccounts)
                    DropdownMenuItem(
                      value: asString(account['id']),
                      child: Text(
                        '${asString(account['code'])} • ${localizedRowName(account, arabic)}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) => setState(() => _accountId = value),
              ),
            ),
            const SizedBox(height: 12),
            if (effectiveAccount == null)
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: 36),
                child: AppEmptyView(title: context.t('common.no_data'), icon: Icons.account_tree_rounded),
              )
            else
              ref.watch(generalLedgerProvider((tenantId: tenantId, accountId: effectiveAccount, from: _from, to: _to))).when(
                    loading: () => const _Loading(),
                    error: (error, _) => AppErrorView(message: failureText(error), onRetry: () => markTenantDataChanged(ref)),
                    data: (data) => _ledgerView(data, currency, arabic),
                  ),
          ],
        );
      case _ReportTab.partyStatement:
        final effectiveParty = _partyId != null && parties.any((p) => asString(p['id']) == _partyId)
            ? _partyId
            : (parties.isEmpty ? null : asString(parties.first['id']));
        content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                SizedBox(
                  width: 200,
                  child: AppDropdownField<String>(
                    label: context.t('common.filter'),
                    value: _partyType,
                    icon: Icons.people_alt_rounded,
                    items: [
                      DropdownMenuItem(value: 'customer', child: Text(context.t('party.customers'))),
                      DropdownMenuItem(value: 'supplier', child: Text(context.t('party.suppliers'))),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setState(() {
                          _partyType = value;
                          _partyId = null;
                        });
                      }
                    },
                  ),
                ),
                SizedBox(
                  width: 320,
                  child: AppDropdownField<String>(
                    label: context.t(_partyType == 'customer' ? 'sales.customer' : 'purchases.supplier'),
                    value: effectiveParty,
                    icon: Icons.person_outline_rounded,
                    items: [
                      for (final party in parties)
                        DropdownMenuItem(
                          value: asString(party['id']),
                          child: Text(localizedRowName(party, arabic), overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (value) => setState(() => _partyId = value),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (effectiveParty == null)
              AppCard(
                padding: const EdgeInsets.symmetric(vertical: 36),
                child: AppEmptyView(
                  title: context.t(_partyType == 'customer' ? 'party.no_customers' : 'party.no_suppliers'),
                  icon: Icons.people_alt_rounded,
                ),
              )
            else
              ref.watch(partyStatementProvider((
                tenantId: tenantId,
                partyType: _partyType,
                partyId: effectiveParty,
                from: null,
                to: null,
              ))).when(
                    loading: () => const _Loading(),
                    error: (error, _) => AppErrorView(message: failureText(error), onRetry: () => markTenantDataChanged(ref)),
                    data: (data) => _partyStatementView(data, currency, arabic),
                  ),
          ],
        );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppPageHeader(
            title: context.t('reports.title'),
            subtitle: context.t('reports.subtitle'),
            actions: [
              AppButton(
                label: context.t('common.refresh'),
                icon: Icons.refresh_rounded,
                variant: AppButtonVariant.secondary,
                onPressed: () => markTenantDataChanged(ref),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final tab in _ReportTab.values)
                AppFilterChip(
                  label: context.t(switch (tab) {
                    _ReportTab.trialBalance => 'reports.trial_balance',
                    _ReportTab.profitLoss => 'reports.profit_loss',
                    _ReportTab.balanceSheet => 'reports.balance_sheet',
                    _ReportTab.generalLedger => 'reports.general_ledger',
                    _ReportTab.partyStatement => 'reports.party_statement',
                  }),
                  selected: _tab == tab,
                  onSelected: (_) => setState(() => _tab = tab),
                ),
            ],
          ),
          if (showPeriod) ...[
            const SizedBox(height: 12),
            periodControls,
          ],
          const SizedBox(height: 16),
          content,
        ],
      ),
    );
  }

  Widget _trialBalanceView(Map<String, dynamic> data, Currency currency, bool arabic) {
    final rows = asListOfMaps(data['rows']);
    final balanced = data['balanced'] == true;
    if (rows.isEmpty) {
      return AppCard(
        padding: const EdgeInsets.symmetric(vertical: 36),
        child: AppEmptyView(title: context.t('reports.no_movements'), icon: Icons.table_chart_rounded),
      );
    }
    return AppCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingRowHeight: 42,
              dataRowMinHeight: 40,
              dataRowMaxHeight: 52,
              columns: [
                DataColumn(label: Text(context.t('common.code'))),
                DataColumn(label: Text(context.t('reports.account'))),
                DataColumn(label: Text(context.t('accounting.debit')), numeric: true),
                DataColumn(label: Text(context.t('accounting.credit')), numeric: true),
              ],
              rows: [
                for (final row in rows)
                  DataRow(cells: [
                    DataCell(Text(asString(row['code']))),
                    DataCell(Text(localizedRowName(row, arabic))),
                    DataCell(Text(formatMoney(row['debit'], currency, arabic, symbol: false))),
                    DataCell(Text(formatMoney(row['credit'], currency, arabic, symbol: false))),
                  ]),
              ],
            ),
          ),
          const Divider(height: 20),
          _totalLine(context.t('common.total'), formatMoney(data['total_debit'], currency, arabic)),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: AppBanner(
              message: balanced ? context.t('reports.balanced') : context.t('accounting.unbalanced'),
              kind: balanced ? AppBannerKind.success : AppBannerKind.warning,
            ),
          ),
        ],
      ),
    );
  }

  Widget _profitLossView(Map<String, dynamic> data, Currency currency, bool arabic) {
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _statementSection(context.t('reports.revenue'), asListOfMaps(data['revenue']), data['total_revenue'], currency, arabic),
          const Divider(height: 24),
          _statementSection(
            context.t('accounting.type.cost_of_goods_sold'),
            asListOfMaps(data['cost_of_goods_sold']),
            data['total_cost_of_goods_sold'],
            currency,
            arabic,
          ),
          const SizedBox(height: 8),
          _totalLine(context.t('dashboard.gross_profit'), formatMoney(data['gross_profit'], currency, arabic), bold: true),
          const Divider(height: 24),
          _statementSection(
            context.t('reports.expenses'),
            asListOfMaps(data['operating_expenses']),
            data['total_operating_expenses'],
            currency,
            arabic,
          ),
          const Divider(height: 20),
          _totalLine(context.t('reports.net_profit'), formatMoney(data['net_profit'], currency, arabic), bold: true, emphasize: true),
        ],
      ),
    );
  }

  Widget _balanceSheetView(Map<String, dynamic> data, Currency currency, bool arabic) {
    final balanced = data['balanced'] == true;
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _statementSection(context.t('reports.assets'), asListOfMaps(data['assets']), data['total_assets'], currency, arabic, balanceKey: 'balance'),
          const SizedBox(height: 8),
          _totalLine(context.t('reports.total_assets'), formatMoney(data['total_assets'], currency, arabic), bold: true),
          const Divider(height: 24),
          _statementSection(
            context.t('reports.liabilities'),
            asListOfMaps(data['liabilities']),
            data['total_liabilities'],
            currency,
            arabic,
            balanceKey: 'balance',
          ),
          const Divider(height: 24),
          _statementSection(
            context.t('reports.equity'),
            asListOfMaps(data['equity']),
            data['total_equity'],
            currency,
            arabic,
            balanceKey: 'balance',
            extraLine: (
              context.t('reports.net_profit'),
              formatMoney(data['current_earnings'], currency, arabic),
            ),
          ),
          const Divider(height: 20),
          _totalLine(context.t('reports.liabilities_and_equity'), formatMoney(data['total_liabilities_and_equity'], currency, arabic), bold: true),
          const SizedBox(height: 10),
          AppBanner(
            message: balanced ? context.t('reports.balanced') : context.t('accounting.unbalanced'),
            kind: balanced ? AppBannerKind.success : AppBannerKind.warning,
          ),
        ],
      ),
    );
  }

  Widget _ledgerView(Map<String, dynamic> data, Currency currency, bool arabic) {
    final lines = asListOfMaps(data['lines']);
    final account = data['account'] is Map ? Map<String, dynamic>.from(data['account'] as Map) : const <String, dynamic>{};
    return AppCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${asString(account['code'])} • ${localizedRowName(account, arabic)}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Text(
                '${context.t('party.opening_balance')}: ${formatMoney(data['opening_balance'], currency, arabic)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (lines.isEmpty)
            AppEmptyView(title: context.t('reports.no_movements'), icon: Icons.receipt_long_rounded)
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowHeight: 40,
                dataRowMinHeight: 40,
                dataRowMaxHeight: 52,
                columns: [
                  DataColumn(label: Text(context.t('common.date'))),
                  DataColumn(label: Text(context.t('accounting.entry_no'))),
                  DataColumn(label: Text(context.t('common.description'))),
                  DataColumn(label: Text(context.t('accounting.debit')), numeric: true),
                  DataColumn(label: Text(context.t('accounting.credit')), numeric: true),
                  DataColumn(label: Text(context.t('party.balance')), numeric: true),
                ],
                rows: [
                  for (final line in lines)
                    DataRow(cells: [
                      DataCell(Text(formatDate(line['entry_date']))),
                      DataCell(Text(asString(line['entry_no']))),
                      DataCell(Text(asString(line['description'], asString(line['entry_description'])), overflow: TextOverflow.ellipsis)),
                      DataCell(Text(formatMoney(line['debit'], currency, arabic, symbol: false))),
                      DataCell(Text(formatMoney(line['credit'], currency, arabic, symbol: false))),
                      DataCell(Text(formatMoney(line['running_balance'], currency, arabic, symbol: false))),
                    ]),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _partyStatementView(Map<String, dynamic> data, Currency currency, bool arabic) {
    final lines = asListOfMaps(data['lines']);
    return AppCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  asString(data['party_name'], context.t('party.statement_for')),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Text(
                '${context.t('party.opening_balance')}: ${formatMoney(data['opening_balance'], currency, arabic)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (lines.isEmpty)
            AppEmptyView(title: context.t('party.no_statement'), icon: Icons.receipt_long_rounded)
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowHeight: 40,
                dataRowMinHeight: 40,
                dataRowMaxHeight: 52,
                columns: [
                  DataColumn(label: Text(context.t('common.date'))),
                  DataColumn(label: Text(context.t('common.reference'))),
                  DataColumn(label: Text(context.t('common.description'))),
                  DataColumn(label: Text(context.t('accounting.debit')), numeric: true),
                  DataColumn(label: Text(context.t('accounting.credit')), numeric: true),
                  DataColumn(label: Text(context.t('party.balance')), numeric: true),
                ],
                rows: [
                  for (final line in lines)
                    DataRow(cells: [
                      DataCell(Text(formatDate(line['entry_date']))),
                      DataCell(Text(asString(line['entry_no']))),
                      DataCell(Text(asString(line['entry_description'], asString(line['reference'])), overflow: TextOverflow.ellipsis)),
                      DataCell(Text(formatMoney(line['debit'], currency, arabic, symbol: false))),
                      DataCell(Text(formatMoney(line['credit'], currency, arabic, symbol: false))),
                      DataCell(Text(formatMoney(line['running_balance'], currency, arabic, symbol: false))),
                    ]),
                ],
              ),
            ),
          const Divider(height: 20),
          _totalLine(
            context.t('party.balance'),
            formatMoney(data['closing_balance'], currency, arabic),
            bold: true,
            emphasize: true,
          ),
        ],
      ),
    );
  }

  Widget _statementSection(
    String title,
    List<Map<String, dynamic>> rows,
    Object? total,
    Currency currency,
    bool arabic, {
    String balanceKey = 'amount',
    (String, String)? extraLine,
  }) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        if (rows.isEmpty && extraLine == null)
          Text(context.t('common.no_data'), style: theme.textTheme.bodySmall)
        else ...[
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${asString(row['code'])} • ${localizedRowName(row, arabic)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    formatMoney(row[balanceKey], currency, arabic),
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
          if (extraLine != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(child: Text(extraLine.$1, style: theme.textTheme.bodyMedium)),
                  Text(extraLine.$2, style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
          const SizedBox(height: 6),
          _totalLine(context.t('common.total'), formatMoney(total, currency, arabic), bold: true),
        ],
      ],
    );
  }

  Widget _totalLine(String label, String value, {bool bold = false, bool emphasize = false}) {
    final theme = Theme.of(context);
    final color = emphasize ? theme.colorScheme.primary : null;
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
              color: color,
            ),
          ),
        ),
        Text(
          value,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const Padding(padding: EdgeInsets.symmetric(vertical: 80), child: AppLoadingView());
}
