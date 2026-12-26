import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_core/professor_core.dart';
import 'package:professor_design_system/professor_design_system.dart';
import 'package:professor_synchronization/professor_synchronization.dart';

import '../providers.dart';
import 'common.dart';

class _CartLine {
  _CartLine(this.product);
  final Map<String, dynamic> product;
  double quantity = 1;

  String get name => asString(product['name']);
  double get price => asDouble(product['selling_price']);
  double get taxRate => asDouble(product['tax_rate']);
}

class PosPage extends ConsumerStatefulWidget {
  const PosPage({super.key});

  @override
  ConsumerState<PosPage> createState() => _PosPageState();
}

class _PosPageState extends ConsumerState<PosPage> {
  final _search = TextEditingController();
  final List<_CartLine> _cart = [];
  String _query = '';
  String? _accountId;
  String? _warehouseId;
  bool _submitting = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _addProduct(Map<String, dynamic> product) {
    final id = asString(product['id']);
    final existing = _cart.where((line) => asString(line.product['id']) == id).toList();
    setState(() {
      if (existing.isNotEmpty) {
        existing.first.quantity += 1;
      } else {
        _cart.add(_CartLine(product));
      }
    });
  }

  void _bump(_CartLine line, double delta) {
    setState(() {
      line.quantity += delta;
      if (line.quantity <= 0) _cart.remove(line);
    });
  }

  double _subtotal() => _cart.fold(0, (sum, line) => sum + line.quantity * line.price);

  double _tax() => _cart.fold(0, (sum, line) => sum + line.quantity * line.price * line.taxRate / 100);

  double _total() => _subtotal() + _tax();

  List<Map<String, dynamic>> _paymentAccounts(List<Map<String, dynamic>> accounts) {
    final assets = accounts.where((a) => asString(a['account_type']) == 'asset' && a['is_group'] != true).toList();
    final cashBank = assets.where((a) {
      final subtype = asString(a['subtype']).toLowerCase();
      return subtype == 'cash' || subtype == 'bank';
    }).toList();
    return cashBank.isNotEmpty ? cashBank : assets;
  }

  String _accountLabel(Map<String, dynamic> account, bool arabic) {
    final name = localizedRowName(account, arabic);
    return '${asString(account['code'])} • $name';
  }

  Future<void> _checkout(String tenantId, bool arabic, Currency currency) async {
    if (_submitting) return;
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    if (_cart.isEmpty) {
      showAppSnack(context, context.t('pos.cart_empty'), kind: AppBannerKind.warning);
      return;
    }
    if (_accountId == null || _warehouseId == null) {
      showAppSnack(context, context.t('common.required'), kind: AppBannerKind.warning);
      return;
    }
    setState(() => _submitting = true);
    final invoiceId = Uuid.v4();
    final now = DateTime.now();
    final payload = <String, dynamic>{
      'id': invoiceId,
      'invoice_type': 'pos',
      'invoice_date': dateOnly(now),
      'warehouse_id': _warehouseId,
      'customer_name': context.t('pos.walk_in'),
      'items': [
        for (var i = 0; i < _cart.length; i++)
          {
            'id': Uuid.v4(),
            'line_no': i + 1,
            'product_id': _cart[i].product['id'],
            'description': _cart[i].name,
            'quantity': _cart[i].quantity,
            'unit_price': _cart[i].price,
            'discount_amount': 0,
            'tax_rate': _cart[i].taxRate,
            'warehouse_id': _warehouseId,
          },
      ],
      'payments': [
        {
          'id': Uuid.v4(),
          'amount': _total(),
          'account_id': _accountId,
          'payment_date': dateOnly(now),
          'method': 'cash',
        },
      ],
    };
    final synced = await enqueueAndSync(
      ref,
      tenantId: tenantId,
      operationType: SyncOperationType.salesInvoiceConfirm,
      payload: payload,
      idempotencyKey: 'pos-$invoiceId',
    );
    if (!mounted) return;
    setState(() {
      _submitting = false;
      _cart.clear();
    });
    showAppSnack(
      context,
      synced ? context.t('common.success') : context.t('pos.offline_saved'),
      kind: synced ? AppBannerKind.success : AppBannerKind.info,
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(clientSessionProvider);
    final prefs = ref.watch(uiPrefsProvider);
    final tenantId = session.tenantId;
    if (tenantId.isEmpty) return const SizedBox.shrink();
    final arabic = prefs.language == 'ar';
    final currency = session.currency;
    final products = ref.watch(productsProvider(tenantId));
    final accounts = ref.watch(accountsProvider(tenantId));
    final warehouses = ref.watch(warehousesProvider(tenantId));
    final stock = ref.watch(stockProvider(tenantId));

    final stockByProduct = <String, double>{};
    for (final row in stock.valueOrNull ?? const <Map<String, dynamic>>[]) {
      final id = asString(row['product_id']);
      stockByProduct[id] = (stockByProduct[id] ?? 0) + asDouble(row['quantity']);
    }

    final paymentAccounts = _paymentAccounts(accounts.valueOrNull ?? const []);
    if (_accountId == null && paymentAccounts.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _accountId == null) {
          setState(() => _accountId = asString(paymentAccounts.first['id']));
        }
      });
    }
    final whList = warehouses.valueOrNull ?? const <Map<String, dynamic>>[];
    if (_warehouseId == null && whList.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _warehouseId == null) {
          final preferred = whList.firstWhere((w) => w['is_default'] == true, orElse: () => whList.first);
          setState(() => _warehouseId = asString(preferred['id']));
        }
      });
    }

    final filtered = (products.valueOrNull ?? const <Map<String, dynamic>>[]).where((p) {
      if (_query.trim().isEmpty) return true;
      final q = _query.toLowerCase();
      return asString(p['name']).toLowerCase().contains(q) ||
          asString(p['name_ar']).toLowerCase().contains(q) ||
          asString(p['sku']).toLowerCase().contains(q) ||
          asString(p['barcode']).toLowerCase().contains(q);
    }).toList(growable: false);

    final productPanel = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSearchField(
          hint: context.t('pos.search_product'),
          controller: _search,
          onChanged: (value) => setState(() => _query = value),
        ),
        const SizedBox(height: 12),
        if (products.hasError)
          AppErrorView(message: failureText(products.error!), onRetry: () => markTenantDataChanged(ref))
        else if (products.isLoading && products.valueOrNull == null)
          const AppLoadingView()
        else if (filtered.isEmpty)
          AppEmptyView(title: context.t('pos.product_not_found'), icon: Icons.qr_code_scanner_rounded)
        else
          LayoutBuilder(
            builder: (context, constraints) {
              const minWidth = 190.0;
              final columns = (constraints.maxWidth / minWidth).floor().clamp(1, 4).toInt();
              final width = (constraints.maxWidth - 12 * (columns - 1)) / columns;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final product in filtered)
                    SizedBox(
                      width: width,
                      child: _ProductTile(
                        product: product,
                        currency: currency,
                        arabic: arabic,
                        stock: stockByProduct[asString(product['id'])],
                        onTap: () => _addProduct(product),
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );

    final cartPanel = AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(context.t('pos.cart'), style: Theme.of(context).textTheme.titleLarge)),
              if (_cart.isNotEmpty)
                AppIconAction(
                  icon: Icons.delete_sweep_rounded,
                  tooltip: context.t('pos.clear'),
                  onPressed: () => setState(_cart.clear),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (_cart.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: AppEmptyView(
                title: context.t('pos.cart_empty'),
                icon: Icons.shopping_cart_outlined,
              ),
            )
          else
            for (final line in _cart)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(line.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text(
                            formatMoney(line.price, currency, arabic),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => _bump(line, -1),
                      icon: const Icon(Icons.remove_circle_outline_rounded, size: 20),
                      visualDensity: VisualDensity.compact,
                    ),
                    SizedBox(
                      width: 28,
                      child: Text(
                        line.quantity.toStringAsFixed(line.quantity == line.quantity.roundToDouble() ? 0 : 2),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    IconButton(
                      onPressed: () => _bump(line, 1),
                      icon: const Icon(Icons.add_circle_outline_rounded, size: 20),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ),
          const Divider(),
          _totalRow(context, context.t('common.subtotal'), formatMoney(_subtotal(), currency, arabic)),
          _totalRow(context, context.t('common.tax'), formatMoney(_tax(), currency, arabic)),
          _totalRow(context, context.t('common.total'), formatMoney(_total(), currency, arabic), bold: true),
          const SizedBox(height: 12),
          if (paymentAccounts.isNotEmpty)
            AppDropdownField<String>(
              label: context.t('pos.payment'),
              value: _accountId,
              icon: Icons.account_balance_wallet_rounded,
              items: [
                for (final account in paymentAccounts)
                  DropdownMenuItem(value: asString(account['id']), child: Text(_accountLabel(account, arabic), overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (value) => setState(() => _accountId = value),
            )
          else
            AppBanner(message: context.t('finance.new_account'), kind: AppBannerKind.warning),
          const SizedBox(height: 10),
          if (whList.length > 1)
            AppDropdownField<String>(
              label: context.t('sales.warehouse'),
              value: _warehouseId,
              icon: Icons.warehouse_rounded,
              items: [
                for (final warehouse in whList)
                  DropdownMenuItem(value: asString(warehouse['id']), child: Text(asString(warehouse['name']))),
              ],
              onChanged: (value) => setState(() => _warehouseId = value),
            ),
          const SizedBox(height: 12),
          AppButton(
            label: context.t('pos.complete_sale'),
            icon: Icons.point_of_sale_rounded,
            expanded: true,
            loading: _submitting,
            onPressed: _submitting || _cart.isEmpty || !session.canWrite ? null : () => _checkout(tenantId, arabic, currency),
          ),
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;
        final productScroll = SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20, 20, wide ? 0 : 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppPageHeader(title: context.t('pos.title'), subtitle: context.t('pos.subtitle')),
              const SizedBox(height: 14),
              productPanel,
            ],
          ),
        );
        if (!wide) {
          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppPageHeader(title: context.t('pos.title'), subtitle: context.t('pos.subtitle')),
                const SizedBox(height: 14),
                cartPanel,
                const SizedBox(height: 16),
                productPanel,
              ],
            ),
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: productScroll),
            SizedBox(
              width: 380,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 20, 20, 24),
                child: cartPanel,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _totalRow(BuildContext context, String label, String value, {bool bold = false}) {
    final style = Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: bold ? FontWeight.w800 : FontWeight.w500);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(value, style: style),
        ],
      ),
    );
  }
}

class _ProductTile extends StatelessWidget {
  const _ProductTile({
    required this.product,
    required this.currency,
    required this.arabic,
    required this.stock,
    required this.onTap,
  });

  final Map<String, dynamic> product;
  final Currency currency;
  final bool arabic;
  final double? stock;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = localizedRowName(product, arabic);
    return AppCard(
      padding: const EdgeInsets.all(12),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withAlpha(22),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.inventory_2_rounded, size: 18, color: theme.colorScheme.primary),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            formatMoney(product['selling_price'], currency, arabic),
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            asString(product['sku']),
            style: theme.textTheme.bodySmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (product['track_inventory'] == true && stock != null) ...[
            const SizedBox(height: 6),
            Text(
              stock! > 0
                  ? context.t('pos.in_stock', params: {'qty': stock!.toStringAsFixed(0)})
                  : context.t('pos.out_of_stock'),
              style: theme.textTheme.labelSmall?.copyWith(
                color: stock! > 0 ? AppColors.success : AppColors.danger,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
