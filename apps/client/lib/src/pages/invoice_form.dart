import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_core/professor_core.dart';
import 'package:professor_design_system/professor_design_system.dart';
import 'package:professor_synchronization/professor_synchronization.dart';

import '../providers.dart';
import 'common.dart';

class _InvoiceLine {
  _InvoiceLine(this.uid);
  final String uid;
  String productId = '';
  String description = '';
  double quantity = 1;
  double price = 0;
  double taxRate = 0;

  double get net => quantity * price;
  double get tax => net * taxRate / 100;
  double get total => net + tax;
}

Future<bool?> showInvoiceForm(
  BuildContext context, {
  required String tenantId,
  required bool purchase,
}) {
  return showAppDialog<bool>(
    context,
    title: context.t(purchase ? 'purchases.new' : 'sales.new'),
    maxWidth: 720,
    builder: (ctx) => InvoiceForm(tenantId: tenantId, purchase: purchase),
  );
}

class InvoiceForm extends ConsumerStatefulWidget {
  const InvoiceForm({super.key, required this.tenantId, required this.purchase});

  final String tenantId;
  final bool purchase;

  @override
  ConsumerState<InvoiceForm> createState() => _InvoiceFormState();
}

class _InvoiceFormState extends ConsumerState<InvoiceForm> {
  final _notes = TextEditingController();
  final List<_InvoiceLine> _lines = [_InvoiceLine(Uuid.v4())];
  String? _partyId;
  String? _warehouseId;
  DateTime _date = DateTime.now();
  bool _saving = false;

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  double get _subtotal => _lines.fold(0, (sum, line) => sum + line.net);
  double get _tax => _lines.fold(0, (sum, line) => sum + line.tax);
  double get _total => _subtotal + _tax;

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
    if (_warehouseId == null && !widget.purchase) {
      showAppSnack(context, context.t('common.warehouse_required'), kind: AppBannerKind.warning);
      return;
    }
    if (_warehouseId == null) {
      showAppSnack(context, context.t('common.required'), kind: AppBannerKind.warning);
      return;
    }
    if (widget.purchase && (_partyId == null || _partyId!.isEmpty)) {
      showAppSnack(context, context.t('common.required'), kind: AppBannerKind.warning);
      return;
    }
    final validLines = _lines.where((line) => line.productId.isNotEmpty && line.quantity > 0).toList(growable: false);
    if (validLines.isEmpty) {
      showAppSnack(context, context.t('sales.add_item'), kind: AppBannerKind.warning);
      return;
    }
    setState(() => _saving = true);
    final documentId = Uuid.v4();
    final items = <Map<String, dynamic>>[];
    for (var i = 0; i < validLines.length; i++) {
      final line = validLines[i];
      items.add({
        'id': Uuid.v4(),
        'line_no': i + 1,
        'product_id': line.productId,
        'description': line.description,
        'quantity': line.quantity,
        'unit_price': line.price,
        'discount_amount': 0,
        'tax_rate': line.taxRate,
        'warehouse_id': _warehouseId,
      });
    }
    final payload = <String, dynamic>{
      'id': documentId,
      'invoice_date': dateOnly(_date),
      'warehouse_id': _warehouseId,
      'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      'items': items,
    };
    if (widget.purchase) {
      payload['supplier_id'] = _partyId;
    } else if (_partyId != null && _partyId!.isNotEmpty) {
      payload['customer_id'] = _partyId;
    }
    final synced = await enqueueAndSync(
      ref,
      tenantId: widget.tenantId,
      operationType: widget.purchase ? SyncOperationType.purchaseInvoiceConfirm : SyncOperationType.salesInvoiceConfirm,
      payload: payload,
      idempotencyKey: 'invoice-$documentId',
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
    final currency = session.currency;
    final products = ref.watch(productsProvider(widget.tenantId)).valueOrNull ?? const <Map<String, dynamic>>[];
    final warehouses = ref.watch(warehousesProvider(widget.tenantId)).valueOrNull ?? const <Map<String, dynamic>>[];
    final parties = widget.purchase
        ? (ref.watch(suppliersProvider(widget.tenantId)).valueOrNull ?? const <Map<String, dynamic>>[])
        : (ref.watch(customersProvider(widget.tenantId)).valueOrNull ?? const <Map<String, dynamic>>[]);
    if (_warehouseId == null && warehouses.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _warehouseId == null && warehouses.isNotEmpty) {
          final preferred = warehouses.firstWhere((w) => w['is_default'] == true, orElse: () => warehouses.first);
          setState(() => _warehouseId = asString(preferred['id']));
        }
      });
    }

    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!session.canWrite) ...[
          AppBanner(message: context.t('settings.read_only'), kind: AppBannerKind.warning),
          const SizedBox(height: 12),
        ],
        if (widget.purchase) ...[
          AppDropdownField<String>(
            label: context.t('purchases.supplier'),
            value: _partyId,
            icon: Icons.local_shipping_rounded,
            items: [
              for (final party in parties)
                DropdownMenuItem(value: asString(party['id']), child: Text(localizedRowName(party, arabic))),
            ],
            onChanged: (value) => setState(() => _partyId = value),
            validator: (value) => value == null || value.isEmpty ? context.t('common.required') : null,
          ),
        ] else ...[
          AppDropdownField<String>(
            label: context.t('sales.customer'),
            value: _partyId ?? '',
            icon: Icons.person_rounded,
            items: [
              DropdownMenuItem(value: '', child: Text(context.t('sales.walk_in'))),
              for (final party in parties)
                DropdownMenuItem(value: asString(party['id']), child: Text(localizedRowName(party, arabic))),
            ],
            onChanged: (value) => setState(() => _partyId = value),
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: AppDropdownField<String>(
                label: context.t('sales.warehouse'),
                value: _warehouseId,
                icon: Icons.warehouse_rounded,
                items: [
                  for (final warehouse in warehouses)
                    DropdownMenuItem(value: asString(warehouse['id']), child: Text(asString(warehouse['name']))),
                ],
                onChanged: (value) => setState(() => _warehouseId = value),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AppTextField(
                label: context.t('sales.invoice_date'),
                readOnly: true,
                onTap: _pickDate,
                controller: TextEditingController(text: formatDate(_date)),
                prefixIcon: Icons.event_rounded,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        SectionHeader(
          title: context.t('sales.items'),
          trailing: TextButton.icon(
            onPressed: () => setState(() => _lines.add(_InvoiceLine(Uuid.v4()))),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(context.t('sales.add_item')),
          ),
        ),
        const SizedBox(height: 6),
        for (final line in _lines)
          Padding(
            key: ValueKey(line.uid),
            padding: const EdgeInsets.only(bottom: 10),
            child: _LineEditor(
              line: line,
              products: products,
              arabic: arabic,
              currency: currency,
              purchase: widget.purchase,
              onProductChanged: (product) {
                setState(() {
                  line.productId = asString(product['id']);
                  line.description = localizedRowName(product, arabic);
                  line.price = asDouble(product[widget.purchase ? 'purchase_price' : 'selling_price']);
                  line.taxRate = asDouble(product['tax_rate']);
                });
              },
              onChanged: () => setState(() {}),
              onRemove: _lines.length == 1
                  ? null
                  : () => setState(() => _lines.removeWhere((item) => item.uid == line.uid)),
            ),
          ),
        const SizedBox(height: 8),
        AppCard(
          padding: const EdgeInsets.all(14),
          color: theme.colorScheme.surfaceContainerHighest,
          child: Column(
            children: [
              _totalRow(context, context.t('common.subtotal'), formatMoney(_subtotal, currency, arabic)),
              _totalRow(context, context.t('common.tax'), formatMoney(_tax, currency, arabic)),
              _totalRow(context, context.t('common.total'), formatMoney(_total, currency, arabic), bold: true),
            ],
          ),
        ),
        const SizedBox(height: 12),
        AppTextField(
          label: context.t('common.notes'),
          controller: _notes,
          maxLines: 2,
          prefixIcon: Icons.notes_rounded,
        ),
        const SizedBox(height: 16),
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
                label: widget.purchase ? context.t('purchases.save_confirm') : context.t('sales.save_confirm'),
                icon: Icons.check_circle_outline_rounded,
                expanded: true,
                loading: _saving,
                onPressed: _saving ? null : _save,
              ),
            ),
          ],
        ),
      ],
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

class _LineEditor extends StatelessWidget {
  const _LineEditor({
    required this.line,
    required this.products,
    required this.arabic,
    required this.currency,
    required this.purchase,
    required this.onProductChanged,
    required this.onChanged,
    required this.onRemove,
  });

  final _InvoiceLine line;
  final List<Map<String, dynamic>> products;
  final bool arabic;
  final Currency currency;
  final bool purchase;
  final ValueChanged<Map<String, dynamic>> onProductChanged;
  final VoidCallback onChanged;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final selected = line.productId.isEmpty ? null : line.productId;
    return AppCard(
      padding: const EdgeInsets.all(10),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: AppDropdownField<String>(
                  label: context.t('sales.product'),
                  value: selected,
                  items: [
                    for (final product in products)
                      DropdownMenuItem(
                        value: asString(product['id']),
                        child: Text(localizedRowName(product, arabic), overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    final product = products.firstWhere((p) => asString(p['id']) == value);
                    onProductChanged(product);
                  },
                ),
              ),
              const SizedBox(width: 8),
              if (onRemove != null)
                AppIconAction(
                  icon: Icons.delete_outline_rounded,
                  tooltip: context.t('common.delete'),
                  color: Theme.of(context).colorScheme.error,
                  onPressed: onRemove,
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  key: ValueKey('${line.uid}-qty'),
                  initialValue: line.quantity.toString(),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: context.t('common.quantity')),
                  onChanged: (value) {
                    line.quantity = double.tryParse(value) ?? 0;
                    onChanged();
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  key: ValueKey('${line.uid}-price-${line.productId}'),
                  initialValue: line.price.toString(),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: context.t('common.price')),
                  onChanged: (value) {
                    line.price = double.tryParse(value) ?? 0;
                    onChanged();
                  },
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 78,
                child: TextFormField(
                  key: ValueKey('${line.uid}-tax-${line.productId}'),
                  initialValue: line.taxRate.toString(),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: context.t('sales.tax_rate')),
                  onChanged: (value) {
                    line.taxRate = double.tryParse(value) ?? 0;
                    onChanged();
                  },
                ),
              ),
            ],
          ),
          if (selected != null) ...[
            const SizedBox(height: 6),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Text(
                formatMoney(line.total, currency, arabic),
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
