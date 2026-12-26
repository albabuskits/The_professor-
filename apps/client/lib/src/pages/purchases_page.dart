import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_core/professor_core.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../providers.dart';
import 'common.dart';
import 'invoice_form.dart';
import 'payment_dialog.dart';

const List<String> _filters = ['all', 'draft', 'confirmed', 'partially_paid', 'paid', 'void'];

class PurchasesPage extends ConsumerStatefulWidget {
  const PurchasesPage({super.key});

  @override
  ConsumerState<PurchasesPage> createState() => _PurchasesPageState();
}

class _PurchasesPageState extends ConsumerState<PurchasesPage> {
  final _search = TextEditingController();
  String _query = '';
  String _status = 'all';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _newBill(String tenantId) async {
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    await showInvoiceForm(context, tenantId: tenantId, purchase: true);
  }

  Future<void> _pay(String tenantId, Map<String, dynamic> invoice) async {
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    final synced = await showPaymentDialog(context, tenantId: tenantId, purchase: true, invoice: invoice);
    if (!mounted || synced == null) return;
    showAppSnack(
      context,
      synced ? context.t('purchases.payment_recorded') : context.t('pos.offline_saved'),
      kind: synced ? AppBannerKind.success : AppBannerKind.info,
    );
  }

  Future<void> _exportCsv(List<Map<String, dynamic>> rows) async {
    final currency = ref.read(clientSessionProvider).currency;
    final prefs = ref.read(uiPrefsProvider);
    final arabic = prefs.language == 'ar';
    final buffer = StringBuffer('bill_no,invoice_date,supplier,status,total,paid,balance_due\n');
    for (final row in rows) {
      final name = embeddedName(row['suppliers'], arabic).replaceAll(',', ' ');
      buffer.writeln([
        asString(row['invoice_no']),
        asString(row['invoice_date']),
        name,
        asString(row['status']),
        formatMoney(row['total'], currency, arabic, symbol: false),
        formatMoney(row['paid_amount'], currency, arabic, symbol: false),
        formatMoney(row['balance_due'], currency, arabic, symbol: false),
      ].join(','));
    }
    await Clipboard.setData(ClipboardData(text: buffer.toString()));
    if (!mounted) return;
    showAppSnack(context, context.t('common.copied'), kind: AppBannerKind.success);
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(clientSessionProvider);
    final prefs = ref.watch(uiPrefsProvider);
    final tenantId = session.tenantId;
    if (tenantId.isEmpty) return const SizedBox.shrink();
    final arabic = prefs.language == 'ar';
    final currency = session.currency;
    final async = ref.watch(purchaseInvoicesProvider(tenantId));
    final suppliers = ref.watch(suppliersProvider(tenantId)).valueOrNull ?? const <Map<String, dynamic>>[];
    final supplierNames = {
      for (final s in suppliers) asString(s['id']): localizedRowName(s, arabic),
      for (final s in suppliers) asString(s['name']): localizedRowName(s, arabic),
    };

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppPageHeader(
            title: context.t('purchases.title'),
            actions: [
              AppButton(
                label: context.t('common.refresh'),
                icon: Icons.refresh_rounded,
                variant: AppButtonVariant.secondary,
                onPressed: () => markTenantDataChanged(ref),
              ),
              AppButton(
                label: context.t('purchases.new'),
                icon: Icons.add_rounded,
                onPressed: () => _newBill(tenantId),
              ),
            ],
          ),
          const SizedBox(height: 16),
          async.when(
            loading: () => const Padding(padding: EdgeInsets.symmetric(vertical: 80), child: AppLoadingView()),
            error: (error, _) => AppErrorView(message: failureText(error), onRetry: () => markTenantDataChanged(ref)),
            data: (invoices) {
              final filtered = invoices.where((invoice) {
                if (_status != 'all' && asString(invoice['status']) != _status) return false;
                if (_query.trim().isEmpty) return true;
                final q = _query.toLowerCase();
                final supplier = supplierNames[asString(invoice['supplier_id'])] ??
                    embeddedName(invoice['suppliers'], arabic);
                return asString(invoice['invoice_no']).toLowerCase().contains(q) ||
                    asString(invoice['supplier_invoice_no']).toLowerCase().contains(q) ||
                    supplier.toLowerCase().contains(q);
              }).toList(growable: false);

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 320,
                        child: AppSearchField(
                          hint: context.t('common.search'),
                          controller: _search,
                          onChanged: (value) => setState(() => _query = value),
                        ),
                      ),
                      if (filtered.isNotEmpty)
                        AppButton(
                          label: context.t('common.export_csv'),
                          icon: Icons.copy_rounded,
                          variant: AppButtonVariant.secondary,
                          onPressed: () => _exportCsv(filtered),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final filter in _filters)
                        AppFilterChip(
                          label: filter == 'all'
                              ? context.t('common.all')
                              : context.t('purchases.status.${filter == 'partially_paid' ? 'partial' : filter}'),
                          selected: _status == filter,
                          onSelected: (_) => setState(() => _status = filter),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (filtered.isEmpty)
                    AppCard(
                      padding: const EdgeInsets.symmetric(vertical: 36),
                      child: AppEmptyView(title: context.t('purchases.no_invoices'), icon: Icons.shopping_cart_checkout_rounded),
                    )
                  else
                    AppCard(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        children: [
                          for (var i = 0; i < filtered.length; i++) ...[
                            _PurchaseRow(
                              invoice: filtered[i],
                              supplierName: supplierNames[asString(filtered[i]['supplier_id'])] ??
                                  embeddedName(filtered[i]['suppliers'], arabic),
                              currency: currency,
                              arabic: arabic,
                              canPay: session.canWrite &&
                                  asDouble(filtered[i]['balance_due']) > 0 &&
                                  asString(filtered[i]['supplier_id']).isNotEmpty &&
                                  ['confirmed', 'partially_paid'].contains(asString(filtered[i]['status'])),
                              onPay: () => _pay(tenantId, filtered[i]),
                            ),
                            if (i != filtered.length - 1) const Divider(height: 1),
                          ],
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _PurchaseRow extends StatelessWidget {
  const _PurchaseRow({
    required this.invoice,
    required this.supplierName,
    required this.currency,
    required this.arabic,
    required this.canPay,
    required this.onPay,
  });

  final Map<String, dynamic> invoice;
  final String supplierName;
  final Currency currency;
  final bool arabic;
  final bool canPay;
  final VoidCallback onPay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = asString(invoice['status'], 'draft');
    final number = asString(invoice['invoice_no'], asString(invoice['id']).split('-').first);
    final supplier = supplierName.isEmpty ? context.t('purchases.supplier') : supplierName;
    final supplierInvoice = asString(invoice['supplier_invoice_no']);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppColors.info.withAlpha(22),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.shopping_cart_checkout_rounded, color: AppColors.info, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$number • $supplier',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 3),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(formatDate(invoice['invoice_date']), style: theme.textTheme.bodySmall),
                    if (supplierInvoice.isNotEmpty)
                      Text(supplierInvoice, style: theme.textTheme.bodySmall),
                    StatusBadge(status: status, label: invoiceStatusLabel(context, status, purchase: true)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                formatMoney(invoice['total'], currency, arabic),
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
              if (asDouble(invoice['balance_due']) > 0)
                Text(
                  '${context.t('sales.balance_due')}: ${formatMoney(invoice['balance_due'], currency, arabic)}',
                  style: theme.textTheme.bodySmall?.copyWith(color: AppColors.warning, fontWeight: FontWeight.w600),
                ),
            ],
          ),
          if (canPay) ...[
            const SizedBox(width: 8),
            AppButton(
              label: context.t('purchases.mark_paid'),
              icon: Icons.payments_rounded,
              variant: AppButtonVariant.secondary,
              onPressed: onPay,
            ),
          ],
        ],
      ),
    );
  }
}
