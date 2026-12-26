import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_core/professor_core.dart';
import 'package:professor_design_system/professor_design_system.dart';
import 'package:professor_synchronization/professor_synchronization.dart';

import '../providers.dart';
import 'common.dart';

const List<String> _methods = ['cash', 'bank_transfer', 'card', 'wallet'];

String paymentMethodLabel(BuildContext context, String method) {
  switch (method) {
    case 'bank_transfer':
      return context.t('common.bank');
    case 'card':
      return context.t('common.card');
    case 'wallet':
      return context.t('common.mobile');
    case 'cash':
    default:
      return context.t('common.cash');
  }
}

/// Records a customer receipt or supplier payment against an invoice using the
/// offline outbox (`customer_payment.create` / `supplier_payment.create`).
Future<bool?> showPaymentDialog(
  BuildContext context, {
  required String tenantId,
  required bool purchase,
  required Map<String, dynamic> invoice,
}) {
  return showAppDialog<bool>(
    context,
    title: context.t(purchase ? 'purchases.mark_paid' : 'sales.mark_paid'),
    builder: (ctx) => PaymentDialog(tenantId: tenantId, purchase: purchase, invoice: invoice),
  );
}

class PaymentDialog extends ConsumerStatefulWidget {
  const PaymentDialog({
    super.key,
    required this.tenantId,
    required this.purchase,
    required this.invoice,
  });

  final String tenantId;
  final bool purchase;
  final Map<String, dynamic> invoice;

  @override
  ConsumerState<PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends ConsumerState<PaymentDialog> {
  late final TextEditingController _amount;
  final _reference = TextEditingController();
  String? _accountId;
  String _method = 'cash';
  DateTime _date = DateTime.now();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final due = asDouble(widget.invoice['balance_due']);
    final total = asDouble(widget.invoice['total']);
    _amount = TextEditingController(text: (due > 0 ? due : total).toStringAsFixed(2));
  }

  @override
  void dispose() {
    _amount.dispose();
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
    if (amount == null || amount <= 0) {
      showAppSnack(context, context.t('common.required'), kind: AppBannerKind.warning);
      return;
    }
    if (_accountId == null || _accountId!.isEmpty) {
      showAppSnack(context, context.t('common.required'), kind: AppBannerKind.warning);
      return;
    }
    final partyId = asString(widget.invoice[widget.purchase ? 'supplier_id' : 'customer_id']);
    if (partyId.isEmpty) {
      showAppSnack(context, context.t('common.required'), kind: AppBannerKind.warning);
      return;
    }
    setState(() => _saving = true);
    final paymentId = Uuid.v4();
    final payload = <String, dynamic>{
      'id': paymentId,
      (widget.purchase ? 'supplier_id' : 'customer_id'): partyId,
      'amount': amount,
      'account_id': _accountId,
      'payment_date': dateOnly(_date),
      (widget.purchase ? 'purchase_invoice_id' : 'sales_invoice_id'): asString(widget.invoice['id']),
      'method': _method,
      if (_reference.text.trim().isNotEmpty) 'reference': _reference.text.trim(),
    };
    final synced = await enqueueAndSync(
      ref,
      tenantId: widget.tenantId,
      operationType: widget.purchase ? SyncOperationType.supplierPaymentCreate : SyncOperationType.customerPaymentCreate,
      payload: payload,
      idempotencyKey: 'payment-$paymentId',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.of(context).pop(synced);
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(clientSessionProvider);
    final prefs = ref.watch(uiPrefsProvider);
    final arabic = prefs.language == 'ar';
    final accounts = paymentAccountsFrom(
      ref.watch(accountsProvider(widget.tenantId)).valueOrNull ?? const <Map<String, dynamic>>[],
    );
    final invoiceNo = asString(widget.invoice['invoice_no']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (invoiceNo.isNotEmpty)
          AppBanner(
            message: context.t('sales.payment_for', params: {'no': invoiceNo}),
            kind: AppBannerKind.info,
          ),
        if (invoiceNo.isNotEmpty) const SizedBox(height: 12),
        AppTextField(
          label: context.t('common.amount'),
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          prefixIcon: Icons.payments_rounded,
          helperText: '${context.t('sales.balance_due')}: ${formatMoney(widget.invoice['balance_due'], session.currency, arabic)}',
        ),
        const SizedBox(height: 12),
        AppDropdownField<String>(
          label: context.t('finance.payment_account'),
          value: _accountId,
          icon: Icons.account_balance_wallet_rounded,
          items: [
            for (final account in accounts)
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
        if (accounts.isEmpty) ...[
          const SizedBox(height: 8),
          AppBanner(message: context.t('finance.new_account'), kind: AppBannerKind.warning),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: AppDropdownField<String>(
                label: context.t('common.method'),
                value: _method,
                icon: Icons.swap_horiz_rounded,
                items: [
                  for (final method in _methods)
                    DropdownMenuItem(value: method, child: Text(paymentMethodLabel(context, method))),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _method = value);
                },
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
