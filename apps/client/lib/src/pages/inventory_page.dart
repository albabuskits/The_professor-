import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_core/professor_core.dart';
import 'package:professor_design_system/professor_design_system.dart';
import 'package:professor_synchronization/professor_synchronization.dart';

import '../providers.dart';
import 'common.dart';

enum _InventoryTab { products, stock, movements, warehouses }

class InventoryPage extends ConsumerStatefulWidget {
  const InventoryPage({super.key});

  @override
  ConsumerState<InventoryPage> createState() => _InventoryPageState();
}

class _InventoryPageState extends ConsumerState<InventoryPage> {
  final _search = TextEditingController();
  String _query = '';
  _InventoryTab _tab = _InventoryTab.products;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _editProduct(String tenantId, Map<String, dynamic>? product) async {
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    final synced = await showProductForm(context, tenantId: tenantId, product: product);
    if (!mounted || synced == null) return;
    showAppSnack(
      context,
      synced ? context.t('common.saved') : context.t('pos.offline_saved'),
      kind: synced ? AppBannerKind.success : AppBannerKind.info,
    );
  }

  Future<void> _adjustStock(String tenantId) async {
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    final done = await showAdjustStockDialog(context, tenantId: tenantId);
    if (!mounted || done != true) return;
    showAppSnack(context, context.t('inventory.adjust_done'), kind: AppBannerKind.success);
  }

  Future<void> _newWarehouse(String tenantId) async {
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    final saved = await showAppDialog<bool>(
      context,
      title: context.t('inventory.new_warehouse'),
      builder: (ctx) => _WarehouseForm(tenantId: tenantId),
    );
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
    final productsAsync = ref.watch(productsProvider(tenantId));
    final warehousesAsync = ref.watch(warehousesProvider(tenantId));
    final stockAsync = ref.watch(stockProvider(tenantId));
    final movementsAsync = ref.watch(inventoryMovementsProvider(tenantId));

    final products = productsAsync.valueOrNull ?? const <Map<String, dynamic>>[];
    final warehouses = warehousesAsync.valueOrNull ?? const <Map<String, dynamic>>[];
    final stock = stockAsync.valueOrNull ?? const <Map<String, dynamic>>[];
    final movements = movementsAsync.valueOrNull ?? const <Map<String, dynamic>>[];
    final productById = {for (final p in products) asString(p['id']): p};
    final warehouseById = {for (final w in warehouses) asString(w['id']): w};
    final stockByProduct = <String, double>{};
    for (final row in stock) {
      final id = asString(row['product_id']);
      stockByProduct[id] = (stockByProduct[id] ?? 0) + asDouble(row['quantity']);
    }

    final q = _query.trim().toLowerCase();
    final filteredProducts = products.where((p) {
      if (q.isEmpty) return true;
      return asString(p['name']).toLowerCase().contains(q) ||
          asString(p['name_ar']).toLowerCase().contains(q) ||
          asString(p['sku']).toLowerCase().contains(q) ||
          asString(p['barcode']).toLowerCase().contains(q);
    }).toList(growable: false);

    final filteredStock = stock.where((row) {
      if (q.isEmpty) return true;
      final product = productById[asString(row['product_id'])];
      final warehouse = warehouseById[asString(row['warehouse_id'])];
      final name = localizedRowName(product ?? const {}, arabic, key: 'name', arKey: 'name_ar').toLowerCase();
      final sku = asString(product?['sku']).toLowerCase();
      final wh = asString(warehouse?['name']).toLowerCase();
      return name.contains(q) || sku.contains(q) || wh.contains(q);
    }).toList(growable: false);

    final filteredMovements = movements.where((row) {
      if (q.isEmpty) return true;
      final product = productById[asString(row['product_id'])];
      final warehouse = warehouseById[asString(row['warehouse_id'])];
      final text = '${asString(product?['name'])} ${asString(product?['sku'])} ${asString(warehouse?['name'])} ${asString(row['notes'])}';
      return text.toLowerCase().contains(q);
    }).toList(growable: false);

    Widget body;
    switch (_tab) {
      case _InventoryTab.products:
        body = _asyncWrapper(
          productsAsync,
          child: filteredProducts.isEmpty
              ? AppEmptyView(
                  title: context.t('common.no_data'),
                  icon: Icons.inventory_2_rounded,
                  action: AppButton(
                    label: context.t('inventory.new_product'),
                    icon: Icons.add_rounded,
                    onPressed: () => _editProduct(tenantId, null),
                  ),
                )
              : _cardList([
                  for (final product in filteredProducts)
                    _ProductRow(
                      product: product,
                      arabic: arabic,
                      currency: currency,
                      stock: stockByProduct[asString(product['id'])],
                      canEdit: session.canWrite,
                      onEdit: () => _editProduct(tenantId, product),
                    ),
                ]),
        );
      case _InventoryTab.stock:
        body = _asyncWrapper(
          stockAsync,
          child: filteredStock.isEmpty
              ? AppEmptyView(title: context.t('common.no_data'), icon: Icons.warehouse_rounded)
              : _cardList([
                  for (final row in filteredStock)
                    _SimpleRow(
                      icon: Icons.inventory_2_rounded,
                      color: AppColors.info,
                      title: localizedRowName(productById[asString(row['product_id'])] ?? const {}, arabic),
                      subtitle: asString(warehouseById[asString(row['warehouse_id'])]?['name']),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (asDouble(row['quantity']) <=
                              asDouble(productById[asString(row['product_id'])]?['reorder_level']))
                            Padding(
                              padding: const EdgeInsetsDirectional.only(end: 8),
                              child: StatusBadge(status: 'trial', label: context.t('inventory.low_stock')),
                            ),
                          Text(
                            asDouble(row['quantity']).toStringAsFixed(2),
                            style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                          ),
                        ],
                      ),
                    ),
                ]),
        );
      case _InventoryTab.movements:
        body = _asyncWrapper(
          movementsAsync,
          child: filteredMovements.isEmpty
              ? AppEmptyView(title: context.t('common.no_data'), icon: Icons.swap_vert_rounded)
              : _cardList([
                  for (final movement in filteredMovements)
                    _MovementRow(
                      movement: movement,
                      productName: localizedRowName(productById[asString(movement['product_id'])] ?? const {}, arabic),
                      warehouseName: asString(warehouseById[asString(movement['warehouse_id'])]?['name']),
                    ),
                ]),
        );
      case _InventoryTab.warehouses:
        body = _asyncWrapper(
          warehousesAsync,
          child: warehouses.isEmpty
              ? AppEmptyView(
                  title: context.t('common.no_data'),
                  icon: Icons.warehouse_rounded,
                  action: AppButton(
                    label: context.t('inventory.new_warehouse'),
                    icon: Icons.add_rounded,
                    onPressed: () => _newWarehouse(tenantId),
                  ),
                )
              : _cardList([
                  for (final warehouse in warehouses)
                    _SimpleRow(
                      icon: Icons.warehouse_rounded,
                      color: AppColors.indigo,
                      title: asString(warehouse['name']),
                      subtitle: asString(warehouse['code']),
                      trailing: warehouse['is_default'] == true
                          ? StatusBadge(status: 'active', label: context.t('tenants.current'))
                          : null,
                    ),
                ]),
        );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppPageHeader(
            title: context.t('inventory.title'),
            actions: [
              AppButton(
                label: context.t('inventory.adjust_stock'),
                icon: Icons.tune_rounded,
                variant: AppButtonVariant.secondary,
                onPressed: () => _adjustStock(tenantId),
              ),
              AppButton(
                label: context.t('inventory.new_product'),
                icon: Icons.add_rounded,
                onPressed: () => _editProduct(tenantId, null),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final tab in _InventoryTab.values)
                AppFilterChip(
                  label: context.t(switch (tab) {
                    _InventoryTab.products => 'inventory.products',
                    _InventoryTab.stock => 'inventory.stock',
                    _InventoryTab.movements => 'inventory.movements',
                    _InventoryTab.warehouses => 'inventory.warehouses',
                  }),
                  selected: _tab == tab,
                  onSelected: (_) => setState(() => _tab = tab),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 360,
                child: AppSearchField(
                  hint: context.t('common.search'),
                  controller: _search,
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
              if (_tab == _InventoryTab.warehouses)
                AppButton(
                  label: context.t('inventory.new_warehouse'),
                  icon: Icons.add_rounded,
                  variant: AppButtonVariant.secondary,
                  onPressed: () => _newWarehouse(tenantId),
                ),
            ],
          ),
          const SizedBox(height: 14),
          body,
        ],
      ),
    );
  }

  Widget _asyncWrapper(AsyncValue<Object?> async, {required Widget child}) {
    return async.when(
      loading: () => const Padding(padding: EdgeInsets.symmetric(vertical: 80), child: AppLoadingView()),
      error: (error, _) => AppErrorView(message: failureText(error), onRetry: () => markTenantDataChanged(ref)),
      data: (_) => AppCard(padding: const EdgeInsets.all(8), child: child),
    );
  }

  Widget _cardList(List<Widget> rows) {
    return Column(
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          rows[i],
          if (i != rows.length - 1) const Divider(height: 1),
        ],
      ],
    );
  }
}

class _ProductRow extends StatelessWidget {
  const _ProductRow({
    required this.product,
    required this.arabic,
    required this.currency,
    required this.stock,
    required this.canEdit,
    required this.onEdit,
  });

  final Map<String, dynamic> product;
  final bool arabic;
  final Currency currency;
  final double? stock;
  final bool canEdit;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = product['is_active'] != false;
    final track = product['track_inventory'] != false;
    final qty = stock ?? 0;
    final reorder = asDouble(product['reorder_level']);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withAlpha(22),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(Icons.inventory_2_rounded, color: theme.colorScheme.primary, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        localizedRowName(product, arabic),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (!active) StatusBadge(status: 'inactive', label: context.t('common.inactive')),
                    if (track && qty <= reorder) ...[
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    if (asString(product['sku']).isNotEmpty) asString(product['sku']),
                    formatMoney(product['selling_price'], currency, arabic),
                    if (track) '${context.t('inventory.stock_qty')}: ${qty.toStringAsFixed(2)}',
                  ].join(' • '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          if (canEdit)
            AppIconAction(
              icon: Icons.edit_outlined,
              tooltip: context.t('common.edit'),
              onPressed: onEdit,
            ),
        ],
      ),
    );
  }
}

class _SimpleRow extends StatelessWidget {
  const _SimpleRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(color: color.withAlpha(22), borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                if (subtitle.isNotEmpty)
                  Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
  }
}

class _MovementRow extends StatelessWidget {
  const _MovementRow({required this.movement, required this.productName, required this.warehouseName});

  final Map<String, dynamic> movement;
  final String productName;
  final String warehouseName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final qty = asDouble(movement['quantity']);
    final type = asString(movement['movement_type']);
    final label = context.t('inventory.movement.$type');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: (qty >= 0 ? AppColors.success : AppColors.warning).withAlpha(22),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              qty >= 0 ? Icons.south_west_rounded : Icons.north_east_rounded,
              color: qty >= 0 ? AppColors.success : AppColors.warning,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  productName.isEmpty ? context.t('inventory.products') : productName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    label == 'inventory.movement.$type' ? type : label,
                    formatDate(movement['movement_date']),
                    if (warehouseName.isNotEmpty) warehouseName,
                    if (asString(movement['notes']).isNotEmpty) asString(movement['notes']),
                  ].join(' • '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${qty >= 0 ? '+' : ''}${qty.toStringAsFixed(2)}',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: qty >= 0 ? AppColors.success : AppColors.warning,
            ),
          ),
        ],
      ),
    );
  }
}

Future<bool?> showProductForm(
  BuildContext context, {
  required String tenantId,
  Map<String, dynamic>? product,
}) {
  return showAppDialog<bool>(
    context,
    title: context.t(product == null ? 'inventory.new_product' : 'common.edit'),
    maxWidth: 680,
    builder: (ctx) => _ProductForm(tenantId: tenantId, product: product),
  );
}

class _ProductForm extends ConsumerStatefulWidget {
  const _ProductForm({required this.tenantId, this.product});

  final String tenantId;
  final Map<String, dynamic>? product;

  @override
  ConsumerState<_ProductForm> createState() => _ProductFormState();
}

class _ProductFormState extends ConsumerState<_ProductForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _nameAr;
  late final TextEditingController _sku;
  late final TextEditingController _barcode;
  late final TextEditingController _purchasePrice;
  late final TextEditingController _sellingPrice;
  late final TextEditingController _taxRate;
  late final TextEditingController _reorderLevel;
  bool _trackInventory = true;
  bool _active = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final p = widget.product;
    _name = TextEditingController(text: asString(p?['name']));
    _nameAr = TextEditingController(text: asString(p?['name_ar']));
    _sku = TextEditingController(text: asString(p?['sku']));
    _barcode = TextEditingController(text: asString(p?['barcode']));
    _purchasePrice = TextEditingController(text: asString(p?['purchase_price'], '0'));
    _sellingPrice = TextEditingController(text: asString(p?['selling_price'], '0'));
    _taxRate = TextEditingController(text: asString(p?['tax_rate'], '0'));
    _reorderLevel = TextEditingController(text: asString(p?['reorder_level'], '0'));
    _trackInventory = p?['track_inventory'] != false;
    _active = p?['is_active'] != false;
  }

  @override
  void dispose() {
    _name.dispose();
    _nameAr.dispose();
    _sku.dispose();
    _barcode.dispose();
    _purchasePrice.dispose();
    _sellingPrice.dispose();
    _taxRate.dispose();
    _reorderLevel.dispose();
    super.dispose();
  }

  double _num(TextEditingController controller) => double.tryParse(controller.text.trim()) ?? 0;

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    final existing = widget.product;
    final id = existing == null ? Uuid.v4() : asString(existing['id']);
    final sku = _sku.text.trim().isEmpty ? 'PRD-${id.split('-').first.toUpperCase()}' : _sku.text.trim();
    final payload = <String, dynamic>{
      'id': id,
      'name': _name.text.trim(),
      'name_ar': _nameAr.text.trim(),
      'sku': sku,
      'barcode': _barcode.text.trim().isEmpty ? null : _barcode.text.trim(),
      'purchase_price': _num(_purchasePrice),
      'selling_price': _num(_sellingPrice),
      'tax_rate': _num(_taxRate),
      'track_inventory': _trackInventory,
      'reorder_level': _num(_reorderLevel),
      'is_active': _active,
    };
    if (existing != null) payload['expected_updated_at'] = existing['updated_at'];
    setState(() => _saving = true);
    final synced = await enqueueAndSync(
      ref,
      tenantId: widget.tenantId,
      operationType: SyncOperationType.productUpsert,
      payload: payload,
      idempotencyKey: newSyncKey('product'),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.of(context).pop(synced);
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: AppTextField(
                  label: context.t('common.name'),
                  controller: _name,
                  prefixIcon: Icons.label_outline_rounded,
                  textInputAction: TextInputAction.next,
                  validator: (value) => (value ?? '').trim().isEmpty ? context.t('common.required') : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AppTextField(
                  label: context.t('common.name_ar'),
                  controller: _nameAr,
                  textDirection: TextDirection.rtl,
                  textInputAction: TextInputAction.next,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: AppTextField(
                  label: '${context.t('inventory.sku')} (${context.t('common.optional')})',
                  controller: _sku,
                  prefixIcon: Icons.qr_code_2_rounded,
                  textInputAction: TextInputAction.next,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AppTextField(
                  label: '${context.t('inventory.barcode')} (${context.t('common.optional')})',
                  controller: _barcode,
                  prefixIcon: Icons.qr_code_scanner_rounded,
                  textInputAction: TextInputAction.next,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: AppTextField(
                  label: context.t('inventory.purchase_price'),
                  controller: _purchasePrice,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  prefixIcon: Icons.shopping_cart_outlined,
                  textInputAction: TextInputAction.next,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AppTextField(
                  label: context.t('inventory.selling_price'),
                  controller: _sellingPrice,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  prefixIcon: Icons.sell_outlined,
                  textInputAction: TextInputAction.next,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: AppTextField(
                  label: context.t('sales.tax_rate'),
                  controller: _taxRate,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  prefixIcon: Icons.percent_rounded,
                  textInputAction: TextInputAction.next,
                  validator: (value) {
                    final parsed = double.tryParse((value ?? '').trim());
                    if (parsed == null || parsed < 0 || parsed > 100) return context.t('common.error');
                    return null;
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AppTextField(
                  label: context.t('inventory.reorder_level'),
                  controller: _reorderLevel,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  prefixIcon: Icons.low_priority_rounded,
                  textInputAction: TextInputAction.done,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.t('inventory.track_inventory')),
            value: _trackInventory,
            onChanged: _saving ? null : (value) => setState(() => _trackInventory = value),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.t('common.active')),
            value: _active,
            onChanged: _saving ? null : (value) => setState(() => _active = value),
          ),
          const SizedBox(height: 10),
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
      ),
    );
  }
}

Future<bool?> showAdjustStockDialog(BuildContext context, {required String tenantId}) {
  return showAppDialog<bool>(
    context,
    title: context.t('inventory.adjust_stock'),
    builder: (ctx) => _AdjustStockForm(tenantId: tenantId),
  );
}

class _AdjustStockForm extends ConsumerStatefulWidget {
  const _AdjustStockForm({required this.tenantId});

  final String tenantId;

  @override
  ConsumerState<_AdjustStockForm> createState() => _AdjustStockFormState();
}

class _AdjustStockFormState extends ConsumerState<_AdjustStockForm> {
  final _quantity = TextEditingController();
  final _reason = TextEditingController();
  String? _warehouseId;
  String? _productId;
  bool _saving = false;

  @override
  void dispose() {
    _quantity.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    final quantity = double.tryParse(_quantity.text.trim());
    if (_warehouseId == null || _productId == null || quantity == null || quantity == 0 || _reason.text.trim().isEmpty) {
      showAppSnack(context, context.t('common.required'), kind: AppBannerKind.warning);
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(clientRepositoryProvider(widget.tenantId)).adjustStock(
            warehouseId: _warehouseId!,
            productId: _productId!,
            quantity: quantity,
            reason: _reason.text.trim(),
            idempotencyKey: newSyncKey('adjust'),
            movementId: Uuid.v4(),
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
    final prefs = ref.watch(uiPrefsProvider);
    final arabic = prefs.language == 'ar';
    final products = ref.watch(productsProvider(widget.tenantId)).valueOrNull ?? const <Map<String, dynamic>>[];
    final warehouses = ref.watch(warehousesProvider(widget.tenantId)).valueOrNull ?? const <Map<String, dynamic>>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppDropdownField<String>(
          label: context.t('sales.warehouse'),
          value: _warehouseId,
          icon: Icons.warehouse_rounded,
          items: [
            for (final warehouse in warehouses)
              DropdownMenuItem(value: asString(warehouse['id']), child: Text(asString(warehouse['name']), overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (value) => setState(() => _warehouseId = value),
        ),
        const SizedBox(height: 12),
        AppDropdownField<String>(
          label: context.t('sales.product'),
          value: _productId,
          icon: Icons.inventory_2_rounded,
          items: [
            for (final product in products)
              DropdownMenuItem(
                value: asString(product['id']),
                child: Text(localizedRowName(product, arabic), overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (value) => setState(() => _productId = value),
        ),
        const SizedBox(height: 12),
        AppTextField(
          label: context.t('inventory.adjust_qty'),
          controller: _quantity,
          keyboardType: const TextInputType.numberWithOptions(signed: true, decimal: true),
          prefixIcon: Icons.exposure_rounded,
        ),
        const SizedBox(height: 12),
        AppTextField(
          label: context.t('inventory.reason'),
          controller: _reason,
          prefixIcon: Icons.notes_rounded,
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

class _WarehouseForm extends ConsumerStatefulWidget {
  const _WarehouseForm({required this.tenantId});

  final String tenantId;

  @override
  ConsumerState<_WarehouseForm> createState() => _WarehouseFormState();
}

class _WarehouseFormState extends ConsumerState<_WarehouseForm> {
  final _name = TextEditingController();
  final _code = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final code = _code.text.trim().toUpperCase();
    if (name.isEmpty || !RegExp(r'^[A-Za-z0-9._-]{1,20}$').hasMatch(code)) {
      showAppSnack(context, context.t('common.required'), kind: AppBannerKind.warning);
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(clientRepositoryProvider(widget.tenantId)).createWarehouse(name: name, code: code);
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
        AppTextField(label: context.t('common.name'), controller: _name, prefixIcon: Icons.warehouse_rounded),
        const SizedBox(height: 12),
        AppTextField(label: context.t('common.code'), controller: _code, prefixIcon: Icons.tag_rounded),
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
