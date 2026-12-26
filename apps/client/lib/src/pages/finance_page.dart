import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_core/professor_core.dart';
import 'package:professor_design_system/professor_design_system.dart';
import 'package:professor_synchronization/professor_synchronization.dart';

import '../providers.dart';
import 'common.dart';

enum _FinanceTab { accounts, expenses, transfers }

class FinancePage extends ConsumerStatefulWidget {
  const FinancePage({super.key});

  @override
  ConsumerState<FinancePage> createState() => _FinancePageState();
}

class _FinancePageState extends ConsumerState<FinancePage> {
  _FinanceTab _tab = _FinanceTab.accounts;

  Future<void> _newExpense(String tenantId) async {
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    final synced = await showExpenseDialog(context, tenantId: tenantId);
    if (!mounted || synced == null) return;
    showAppSnack(
      context,
      synced ? context.t('finance.expense_confirmed') : context.t('pos.offline_saved'),
      kind: synced ? AppBannerKind.success : AppBannerKind.info,
    );
  }

  Future<void> _newTransfer(String tenantId) async {
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    final synced = await showTransferDialog(context, tenantId: tenantId);
    if (!mounted || synced == null) return;
    showAppSnack(
      context,
      synced ? context.t('finance.transfer_done') : context.t('pos.offline_saved'),
      kind: synced ? AppBannerKind.success : AppBannerKind.info,
    );
  }

  Future<void> _newAccount(String tenantId) async {
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    final saved = await showNewAccountDialog(context, tenantId: tenantId);
    if (!mounted || saved != true) return;
    showAppSnack(context, context.t('common.saved'), kind: AppBannerKind.success);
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
    final accountById = {for (final a in accounts) asString(a['id']): a};

    Widget body;
    switch (_tab) {
      case _FinanceTab.accounts:
        final balanceAsync = ref.watch(balanceSheetProvider((tenantId: tenantId, asOf: DateTime.now())));
        final accountsAsync = ref.watch(accountsProvider(tenantId));
        body = balanceAsync.when(
          loading: () => const Padding(padding: EdgeInsets.symmetric(vertical: 80), child: AppLoadingView()),
          error: (error, _) => AppErrorView(message: failureText(error), onRetry: () => markTenantDataChanged(ref)),
          data: (sheet) => accountsAsync.when(
            loading: () => const Padding(padding: EdgeInsets.symmetric(vertical: 80), child: AppLoadingView()),
            error: (error, _) => AppErrorView(message: failureText(error), onRetry: () => markTenantDataChanged(ref)),
            data: (allAccounts) {
              final balances = <String, double>{};
              for (final asset in asListOfMaps(sheet['assets'])) {
                balances[asString(asset['account_id'])] = asDouble(asset['balance']);
              }
              final paymentAccounts = paymentAccountsFrom(allAccounts);
              if (paymentAccounts.isEmpty) {
                return AppCard(
                  padding: const EdgeInsets.symmetric(vertical: 36),
                  child: AppEmptyView(
                    title: context.t('finance.new_account'),
                    icon: Icons.account_balance_wallet_rounded,
                    action: AppButton(
                      label: context.t('common.add'),
                      icon: Icons.add_rounded,
                      onPressed: () => _newAccount(tenantId),
                    ),
                  ),
                );
              }
              return AppCard(
                padding: const EdgeInsets.all(8),
                child: Column(
                  children: [
                    for (var i = 0; i < paymentAccounts.length; i++) ...[
                      _AccountRow(
                        account: paymentAccounts[i],
                        balance: balances[asString(paymentAccounts[i]['id'])] ?? 0,
                        arabic: arabic,
                        currency: currency,
                      ),
                      if (i != paymentAccounts.length - 1) const Divider(height: 1),
                    ],
                  ],
                ),
              );
            },
          ),
        );
      case _FinanceTab.expenses:
        final expensesAsync = ref.watch(expensesProvider(tenantId));
        body = expensesAsync.when(
          loading: () => const Padding(padding: EdgeInsets.symmetric(vertical: 80), child: AppLoadingView()),
          error: (error, _) => AppErrorView(message: failureText(error), onRetry: () => markTenantDataChanged(ref)),
          data: (expenses) {
            if (expenses.isEmpty) {
              return AppCard(
                padding: const EdgeInsets.symmetric(vertical: 36),
                child: AppEmptyView(
                  title: context.t('common.no_data'),
                  icon: Icons.payments_outlined,
                  action: AppButton(
                    label: context.t('finance.new_expense'),
                    icon: Icons.add_rounded,
                    onPressed: () => _newExpense(tenantId),
                  ),
                ),
              );
            }
            return AppCard(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  for (var i = 0; i < expenses.length; i++) ...[
                    _ExpenseRow(
                      expense: expenses[i],
                      arabic: arabic,
                      currency: currency,
                      accountName: localizedRowName(
                        accountById[asString(expenses[i]['expense_account_id'])] ?? const {},
                        arabic,
                      ),
                    ),
                    if (i != expenses.length - 1) const Divider(height: 1),
                  ],
                ],
              ),
            );
          },
        );
      case _FinanceTab.transfers:
        final transfersAsync = ref.watch(accountTransfersProvider(tenantId));
        body = transfersAsync.when(
          loading: () => const Padding(padding: EdgeInsets.symmetric(vertical: 80), child: AppLoadingView()),
          error: (error, _) => AppErrorView(message: failureText(error), onRetry: () => markTenantDataChanged(ref)),
          data: (transfers) {
            if (transfers.isEmpty) {
              return AppCard(
                padding: const EdgeInsets.symmetric(vertical: 36),
                child: AppEmptyView(
                  title: context.t('common.no_data'),
                  icon: Icons.swap_horiz_rounded,
                  action: AppButton(
                    label: context.t('finance.new_transfer'),
                    icon: Icons.add_rounded,
                    onPressed: () => _newTransfer(tenantId),
                  ),
                ),
              );
            }
            return AppCard(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  for (var i = 0; i < transfers.length; i++) ...[
                    _TransferRow(
                      transfer: transfers[i],
                      arabic: arabic,
                      currency: currency,
                      fromName: localizedRowName(accountById[asString(transfers[i]['from_account_id'])] ?? const {}, arabic),
                      toName: localizedRowName(accountById[asString(transfers[i]['to_account_id'])] ?? const {}, arabic),
                    ),
                    if (i != transfers.length - 1) const Divider(height: 1),
                  ],
                ],
              ),
            );
          },
        );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppPageHeader(
            title: context.t('finance.title'),
            actions: [
              AppButton(
                label: context.t('finance.new_account'),
                icon: Icons.account_balance_wallet_rounded,
                variant: AppButtonVariant.secondary,
                onPressed: () => _newAccount(tenantId),
              ),
              AppButton(
                label: context.t('finance.new_expense'),
                icon: Icons.payments_outlined,
                variant: AppButtonVariant.secondary,
                onPressed: () => _newExpense(tenantId),
              ),
              AppButton(
                label: context.t('finance.new_transfer'),
                icon: Icons.swap_horiz_rounded,
                onPressed: () => _newTransfer(tenantId),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final tab in _FinanceTab.values)
                AppFilterChip(
                  label: context.t(switch (tab) {
                    _FinanceTab.accounts => 'finance.accounts',
                    _FinanceTab.expenses => 'finance.expenses',
                    _FinanceTab.transfers => 'finance.transfers',
                  }),
                  selected: _tab == tab,
                  onSelected: (_) => setState(() => _tab = tab),
                ),
            ],
          ),
          const SizedBox(height: 14),
          body,
        ],
      ),
    );
  }
}

class _AccountRow extends StatelessWidget {
  const _AccountRow({
    required this.account,
    required this.balance,
    required this.arabic,
    required this.currency,
  });

  final Map<String, dynamic> account;
  final double balance;
  final bool arabic;
  final Currency currency;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subtype = asString(account['subtype']).toLowerCase();
    final isBank = subtype == 'bank';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: (isBank ? AppColors.info : AppColors.success).withAlpha(22),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(isBank ? Icons.account_balance_rounded : Icons.payments_rounded, color: isBank ? AppColors.info : AppColors.success, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  localizedRowName(account, arabic),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                Text(
                  '${asString(account['code'])} • ${context.t(isBank ? 'finance.bank_account' : 'finance.cash_account')}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            formatMoney(balance, currency, arabic),
            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

class _ExpenseRow extends StatelessWidget {
  const _ExpenseRow({
    required this.expense,
    required this.arabic,
    required this.currency,
    required this.accountName,
  });

  final Map<String, dynamic> expense;
  final bool arabic;
  final Currency currency;
  final String accountName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = asString(expense['status'], 'draft');
    final statusLabel = switch (status) {
      'confirmed' => context.t('finance.expense_status.posted'),
      'draft' => context.t('finance.expense_status.draft'),
      _ => context.t('sales.status.void'),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(color: AppColors.warning.withAlpha(22), borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.payments_outlined, color: AppColors.warning, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  asString(expense['description'], asString(expense['expense_no'])),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(formatDate(expense['expense_date']), style: theme.textTheme.bodySmall),
                    if (accountName.isNotEmpty) Text(accountName, style: theme.textTheme.bodySmall),
                    if (asString(expense['payee']).isNotEmpty) Text(asString(expense['payee']), style: theme.textTheme.bodySmall),
                    StatusBadge(status: status == 'confirmed' ? 'confirmed' : status, label: statusLabel),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            formatMoney(expense['total'], currency, arabic),
            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

class _TransferRow extends StatelessWidget {
  const _TransferRow({
    required this.transfer,
    required this.arabic,
    required this.currency,
    required this.fromName,
    required this.toName,
  });

  final Map<String, dynamic> transfer;
  final bool arabic;
  final Currency currency;
  final String fromName;
  final String toName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = asString(transfer['status'], 'draft');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(color: AppColors.indigo.withAlpha(22), borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.swap_horiz_rounded, color: AppColors.indigo, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$fromName → $toName',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(formatDate(transfer['transfer_date']), style: theme.textTheme.bodySmall),
                    if (asString(transfer['description']).isNotEmpty)
                      Text(asString(transfer['description']), style: theme.textTheme.bodySmall),
                    StatusBadge(
                      status: status,
                      label: status == 'confirmed'
                          ? context.t('purchases.status.confirmed')
                          : context.t('sales.status.$status'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            formatMoney(transfer['amount'], currency, arabic),
            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

Future<bool?> showExpenseDialog(BuildContext context, {required String tenantId}) {
  return showAppDialog<bool>(
    context,
    title: context.t('finance.new_expense'),
    builder: (ctx) => _ExpenseForm(tenantId: tenantId),
  );
}

class _ExpenseForm extends ConsumerStatefulWidget {
  const _ExpenseForm({required this.tenantId});

  final String tenantId;

  @override
  ConsumerState<_ExpenseForm> createState() => _ExpenseFormState();
}

class _ExpenseFormState extends ConsumerState<_ExpenseForm> {
  final _amount = TextEditingController();
  final _tax = TextEditingController(text: '0');
  final _description = TextEditingController();
  final _payee = TextEditingController();
  final _reference = TextEditingController();
  String? _expenseAccountId;
  String? _paymentAccountId;
  DateTime _date = DateTime.now();
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    _tax.dispose();
    _description.dispose();
    _payee.dispose();
    _reference.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  Future<void> _save() async {
    if (_saving) return;
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    final amount = double.tryParse(_amount.text.trim());
    final tax = double.tryParse(_tax.text.trim()) ?? 0;
    if (amount == null || amount <= 0 || _expenseAccountId == null || _paymentAccountId == null || _description.text.trim().isEmpty) {
      showAppSnack(context, context.t('common.required'), kind: AppBannerKind.warning);
      return;
    }
    setState(() => _saving = true);
    final id = Uuid.v4();
    final synced = await enqueueAndSync(
      ref,
      tenantId: widget.tenantId,
      operationType: SyncOperationType.expenseConfirm,
      payload: {
        'id': id,
        'expense_date': dateOnly(_date),
        'expense_account_id': _expenseAccountId,
        'payment_account_id': _paymentAccountId,
        'amount': amount,
        'tax_amount': tax,
        'description': _description.text.trim(),
        if (_payee.text.trim().isNotEmpty) 'payee': _payee.text.trim(),
        if (_reference.text.trim().isNotEmpty) 'reference': _reference.text.trim(),
      },
      idempotencyKey: 'expense-$id',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.of(context).pop(synced);
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(uiPrefsProvider);
    final arabic = prefs.language == 'ar';
    final accounts = ref.watch(accountsProvider(widget.tenantId)).valueOrNull ?? const <Map<String, dynamic>>[];
    final expenseAccounts = expenseAccountsFrom(accounts);
    final payAccounts = paymentAccountsFrom(accounts);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppDropdownField<String>(
          label: context.t('finance.expense_account'),
          value: _expenseAccountId,
          icon: Icons.category_outlined,
          items: [
            for (final account in expenseAccounts)
              DropdownMenuItem(
                value: asString(account['id']),
                child: Text('${asString(account['code'])} • ${localizedRowName(account, arabic)}', overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (value) => setState(() => _expenseAccountId = value),
        ),
        const SizedBox(height: 12),
        AppDropdownField<String>(
          label: context.t('finance.payment_account'),
          value: _paymentAccountId,
          icon: Icons.account_balance_wallet_rounded,
          items: [
            for (final account in payAccounts)
              DropdownMenuItem(
                value: asString(account['id']),
                child: Text('${asString(account['code'])} • ${localizedRowName(account, arabic)}', overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (value) => setState(() => _paymentAccountId = value),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: AppTextField(
                label: context.t('common.amount'),
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                prefixIcon: Icons.payments_rounded,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AppTextField(
                label: context.t('common.tax'),
                controller: _tax,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                prefixIcon: Icons.percent_rounded,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: AppTextField(
                label: context.t('common.date'),
                controller: TextEditingController(text: formatDate(_date)),
                readOnly: true,
                prefixIcon: Icons.event_rounded,
                onTap: _pickDate,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AppTextField(
                label: '${context.t('finance.payee')} (${context.t('common.optional')})',
                controller: _payee,
                prefixIcon: Icons.person_outline_rounded,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        AppTextField(
          label: context.t('common.description'),
          controller: _description,
          prefixIcon: Icons.notes_rounded,
        ),
        const SizedBox(height: 12),
        AppTextField(
          label: '${context.t('common.reference')} (${context.t('common.optional')})',
          controller: _reference,
          prefixIcon: Icons.tag_rounded,
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: AppButton(
                label: context.t('common.cancel'),
                variant: AppButtonVariant.secondary,
                onPressed: _saving ? null : () => Navigator.of(context).pop(),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: AppButton(
                label: context.t('finance.confirm_expense'),
                icon: Icons.check_rounded,
                loading: _saving,
                expanded: true,
                onPressed: _saving ? null : _save,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

Future<bool?> showTransferDialog(BuildContext context, {required String tenantId}) {
  return showAppDialog<bool>(
    context,
    title: context.t('finance.new_transfer'),
    builder: (ctx) => _TransferForm(tenantId: tenantId),
  );
}

class _TransferForm extends ConsumerStatefulWidget {
  const _TransferForm({required this.tenantId});

  final String tenantId;

  @override
  ConsumerState<_TransferForm> createState() => _TransferFormState();
}

class _TransferFormState extends ConsumerState<_TransferForm> {
  final _amount = TextEditingController();
  final _description = TextEditingController();
  final _reference = TextEditingController();
  String? _fromId;
  String? _toId;
  DateTime _date = DateTime.now();
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    _description.dispose();
    _reference.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  Future<void> _save() async {
    if (_saving) return;
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    final amount = double.tryParse(_amount.text.trim());
    if (amount == null || amount <= 0 || _fromId == null || _toId == null || _fromId == _toId) {
      showAppSnack(context, context.t('common.required'), kind: AppBannerKind.warning);
      return;
    }
    setState(() => _saving = true);
    final id = Uuid.v4();
    final synced = await enqueueAndSync(
      ref,
      tenantId: widget.tenantId,
      operationType: SyncOperationType.accountTransferConfirm,
      payload: {
        'id': id,
        'from_account_id': _fromId,
        'to_account_id': _toId,
        'amount': amount,
        'transfer_date': dateOnly(_date),
        if (_description.text.trim().isNotEmpty) 'description': _description.text.trim(),
        if (_reference.text.trim().isNotEmpty) 'reference': _reference.text.trim(),
      },
      idempotencyKey: 'transfer-$id',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.of(context).pop(synced);
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(uiPrefsProvider);
    final arabic = prefs.language == 'ar';
    final accounts = ref.watch(accountsProvider(widget.tenantId)).valueOrNull ?? const <Map<String, dynamic>>[];
    final payAccounts = paymentAccountsFrom(accounts);
    Widget dropdown({required String label, required String? value, required ValueChanged<String?> onChanged}) {
      return AppDropdownField<String>(
        label: label,
        value: value,
        icon: Icons.account_balance_wallet_rounded,
        items: [
          for (final account in payAccounts)
            DropdownMenuItem(
              value: asString(account['id']),
              child: Text('${asString(account['code'])} • ${localizedRowName(account, arabic)}', overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: onChanged,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        dropdown(label: context.t('finance.from_account'), value: _fromId, onChanged: (value) => setState(() => _fromId = value)),
        const SizedBox(height: 12),
        dropdown(label: context.t('finance.to_account'), value: _toId, onChanged: (value) => setState(() => _toId = value)),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: AppTextField(
                label: context.t('common.amount'),
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                prefixIcon: Icons.payments_rounded,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AppTextField(
                label: context.t('common.date'),
                controller: TextEditingController(text: formatDate(_date)),
                readOnly: true,
                prefixIcon: Icons.event_rounded,
                onTap: _pickDate,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        AppTextField(
          label: '${context.t('common.description')} (${context.t('common.optional')})',
          controller: _description,
          prefixIcon: Icons.notes_rounded,
        ),
        const SizedBox(height: 12),
        AppTextField(
          label: '${context.t('common.reference')} (${context.t('common.optional')})',
          controller: _reference,
          prefixIcon: Icons.tag_rounded,
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: AppButton(
                label: context.t('common.cancel'),
                variant: AppButtonVariant.secondary,
                onPressed: _saving ? null : () => Navigator.of(context).pop(),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: AppButton(
                label: context.t('finance.complete_transfer'),
                icon: Icons.check_rounded,
                loading: _saving,
                expanded: true,
                onPressed: _saving ? null : _save,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

Future<bool?> showNewAccountDialog(BuildContext context, {required String tenantId}) {
  return showAppDialog<bool>(
    context,
    title: context.t('finance.new_account'),
    builder: (ctx) => _NewAccountForm(tenantId: tenantId),
  );
}

class _NewAccountForm extends ConsumerStatefulWidget {
  const _NewAccountForm({required this.tenantId});

  final String tenantId;

  @override
  ConsumerState<_NewAccountForm> createState() => _NewAccountFormState();
}

class _NewAccountFormState extends ConsumerState<_NewAccountForm> {
  final _code = TextEditingController();
  final _name = TextEditingController();
  final _nameAr = TextEditingController();
  String _subtype = 'cash';
  bool _saving = false;

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    _nameAr.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final code = _code.text.trim();
    final name = _name.text.trim();
    if (!RegExp(r'^[0-9A-Za-z._-]{1,20}$').hasMatch(code) || name.isEmpty) {
      showAppSnack(context, context.t('common.required'), kind: AppBannerKind.warning);
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(clientRepositoryProvider(widget.tenantId)).createPaymentAccount(
            code: code,
            name: name,
            nameAr: _nameAr.text.trim(),
            subtype: _subtype,
          );
      markTenantDataChanged(ref);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, failureText(error), kind: AppBannerKind.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: AppTextField(
                label: context.t('common.code'),
                controller: _code,
                prefixIcon: Icons.tag_rounded,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AppDropdownField<String>(
                label: context.t('finance.account_type'),
                value: _subtype,
                icon: Icons.category_outlined,
                items: [
                  DropdownMenuItem(value: 'cash', child: Text(context.t('finance.cash_account'))),
                  DropdownMenuItem(value: 'bank', child: Text(context.t('finance.bank_account'))),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _subtype = value);
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: AppTextField(
                label: context.t('common.name'),
                controller: _name,
                prefixIcon: Icons.label_outline_rounded,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AppTextField(
                label: context.t('common.name_ar'),
                controller: _nameAr,
                textDirection: TextDirection.rtl,
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: AppButton(
                label: context.t('common.cancel'),
                variant: AppButtonVariant.secondary,
                onPressed: _saving ? null : () => Navigator.of(context).pop(),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: AppButton(
                label: context.t('common.save'),
                icon: Icons.check_rounded,
                loading: _saving,
                expanded: true,
                onPressed: _saving ? null : _save,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
