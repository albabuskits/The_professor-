import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_core/professor_core.dart';
import 'package:professor_design_system/professor_design_system.dart';
import 'package:professor_synchronization/professor_synchronization.dart';

import '../providers.dart';
import 'common.dart';

class CustomersPage extends StatelessWidget {
  const CustomersPage({super.key});

  @override
  Widget build(BuildContext context) => const _PartiesPage(purchase: false);
}

class SuppliersPage extends StatelessWidget {
  const SuppliersPage({super.key});

  @override
  Widget build(BuildContext context) => const _PartiesPage(purchase: true);
}

class _PartiesPage extends ConsumerStatefulWidget {
  const _PartiesPage({required this.purchase});

  final bool purchase;

  @override
  ConsumerState<_PartiesPage> createState() => _PartiesPageState();
}

class _PartiesPageState extends ConsumerState<_PartiesPage> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _edit(String tenantId, Map<String, dynamic>? party) async {
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    final synced = await showPartyForm(context, tenantId: tenantId, purchase: widget.purchase, party: party);
    if (!mounted || synced == null) return;
    showAppSnack(
      context,
      synced ? context.t('common.saved') : context.t('pos.offline_saved'),
      kind: synced ? AppBannerKind.success : AppBannerKind.info,
    );
  }

  Future<void> _statement(String tenantId, Map<String, dynamic> party) async {
    await showPartyStatement(context, tenantId: tenantId, purchase: widget.purchase, party: party);
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(clientSessionProvider);
    final prefs = ref.watch(uiPrefsProvider);
    final tenantId = session.tenantId;
    if (tenantId.isEmpty) return const SizedBox.shrink();
    final arabic = prefs.language == 'ar';
    final currency = session.currency;
    final purchase = widget.purchase;
    final async = ref.watch(purchase ? suppliersProvider(tenantId) : customersProvider(tenantId));

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppPageHeader(
            title: context.t(purchase ? 'party.suppliers' : 'party.customers'),
            actions: [
              AppButton(
                label: context.t('common.refresh'),
                icon: Icons.refresh_rounded,
                variant: AppButtonVariant.secondary,
                onPressed: () => markTenantDataChanged(ref),
              ),
              AppButton(
                label: context.t(purchase ? 'party.new_supplier' : 'party.new_customer'),
                icon: Icons.person_add_alt_1_rounded,
                onPressed: () => _edit(tenantId, null),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: 380,
            child: AppSearchField(
              hint: context.t('common.search'),
              controller: _search,
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          const SizedBox(height: 14),
          async.when(
            loading: () => const Padding(padding: EdgeInsets.symmetric(vertical: 80), child: AppLoadingView()),
            error: (error, _) => AppErrorView(message: failureText(error), onRetry: () => markTenantDataChanged(ref)),
            data: (rows) {
              final filtered = rows.where((row) {
                if (_query.trim().isEmpty) return true;
                final q = _query.toLowerCase();
                return asString(row['name']).toLowerCase().contains(q) ||
                    asString(row['code']).toLowerCase().contains(q) ||
                    asString(row['phone']).toLowerCase().contains(q) ||
                    asString(row['email']).toLowerCase().contains(q);
              }).toList(growable: false);
              if (filtered.isEmpty) {
                return AppCard(
                  padding: const EdgeInsets.symmetric(vertical: 36),
                  child: AppEmptyView(
                    title: context.t(purchase ? 'party.no_suppliers' : 'party.no_customers'),
                    icon: purchase ? Icons.local_shipping_rounded : Icons.people_alt_rounded,
                  ),
                );
              }
              return AppCard(
                padding: const EdgeInsets.all(8),
                child: Column(
                  children: [
                    for (var i = 0; i < filtered.length; i++) ...[
                      _PartyRow(
                        party: filtered[i],
                        purchase: purchase,
                        arabic: arabic,
                        currency: currency,
                        canEdit: session.canWrite,
                        onEdit: () => _edit(tenantId, filtered[i]),
                        onStatement: () => _statement(tenantId, filtered[i]),
                      ),
                      if (i != filtered.length - 1) const Divider(height: 1),
                    ],
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _PartyRow extends StatelessWidget {
  const _PartyRow({
    required this.party,
    required this.purchase,
    required this.arabic,
    required this.currency,
    required this.canEdit,
    required this.onEdit,
    required this.onStatement,
  });

  final Map<String, dynamic> party;
  final bool purchase;
  final bool arabic;
  final Currency currency;
  final bool canEdit;
  final VoidCallback onEdit;
  final VoidCallback onStatement;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = party['is_active'] != false;
    final contact = [
      asString(party['phone']),
      asString(party['city']),
      asString(party['email']),
    ].where((part) => part.isNotEmpty).join(' • ');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Row(
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: (purchase ? AppColors.info : AppColors.indigo).withAlpha(24),
            child: Text(
              localizedRowName(party, arabic).isEmpty ? '?' : localizedRowName(party, arabic).substring(0, 1),
              style: TextStyle(
                color: purchase ? AppColors.info : AppColors.indigo,
                fontWeight: FontWeight.w800,
              ),
            ),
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
                        localizedRowName(party, arabic),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (!active) StatusBadge(status: 'inactive', label: context.t('common.inactive')),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    if (asString(party['code']).isNotEmpty) asString(party['code']),
                    if (contact.isNotEmpty) contact,
                  ].join(' • '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                formatMoney(party['opening_balance'], currency, arabic),
                style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              Text(context.t('party.opening_balance'), style: theme.textTheme.labelSmall),
            ],
          ),
          const SizedBox(width: 4),
          AppIconAction(
            icon: Icons.receipt_long_rounded,
            tooltip: context.t('party.statement'),
            onPressed: onStatement,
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

Future<bool?> showPartyForm(
  BuildContext context, {
  required String tenantId,
  required bool purchase,
  Map<String, dynamic>? party,
}) {
  final editing = party != null;
  final titleKey = purchase
      ? (editing ? 'party.edit_supplier' : 'party.new_supplier')
      : (editing ? 'party.edit_customer' : 'party.new_customer');
  return showAppDialog<bool>(
    context,
    title: context.t(titleKey),
    builder: (ctx) => _PartyForm(tenantId: tenantId, purchase: purchase, party: party),
  );
}

class _PartyForm extends ConsumerStatefulWidget {
  const _PartyForm({required this.tenantId, required this.purchase, this.party});

  final String tenantId;
  final bool purchase;
  final Map<String, dynamic>? party;

  @override
  ConsumerState<_PartyForm> createState() => _PartyFormState();
}

class _PartyFormState extends ConsumerState<_PartyForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _email;
  late final TextEditingController _city;
  late final TextEditingController _address;
  late final TextEditingController _tax;
  late final TextEditingController _notes;
  bool _active = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final party = widget.party;
    _name = TextEditingController(text: asString(party?['name']));
    _phone = TextEditingController(text: asString(party?['phone']));
    _email = TextEditingController(text: asString(party?['email']));
    _city = TextEditingController(text: asString(party?['city']));
    _address = TextEditingController(text: asString(party?['address']));
    _tax = TextEditingController(text: asString(party?['tax_number']));
    _notes = TextEditingController(text: asString(party?['notes']));
    _active = party?['is_active'] != false;
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _email.dispose();
    _city.dispose();
    _address.dispose();
    _tax.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    final existing = widget.party;
    final id = existing == null ? Uuid.v4() : asString(existing['id']);
    final payload = <String, dynamic>{
      'id': id,
      'name': _name.text.trim(),
      'phone': _nullIfEmpty(_phone.text),
      'email': _nullIfEmpty(_email.text),
      'city': _nullIfEmpty(_city.text),
      'address': _nullIfEmpty(_address.text),
      'tax_number': _nullIfEmpty(_tax.text),
      'notes': _nullIfEmpty(_notes.text),
      'is_active': _active,
    };
    if (existing != null) {
      payload['expected_updated_at'] = existing['updated_at'];
    }
    setState(() => _saving = true);
    final synced = await enqueueAndSync(
      ref,
      tenantId: widget.tenantId,
      operationType: widget.purchase ? SyncOperationType.supplierUpsert : SyncOperationType.customerUpsert,
      payload: payload,
      idempotencyKey: newSyncKey(widget.purchase ? 'supplier' : 'customer'),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.of(context).pop(synced);
  }

  static String? _nullIfEmpty(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppTextField(
            label: context.t('common.name'),
            controller: _name,
            prefixIcon: Icons.badge_outlined,
            textInputAction: TextInputAction.next,
            validator: (value) {
              if ((value ?? '').trim().isEmpty) return context.t('common.required');
              return null;
            },
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: AppTextField(
                  label: context.t('common.phone'),
                  controller: _phone,
                  prefixIcon: Icons.phone_outlined,
                  keyboardType: TextInputType.phone,
                  textInputAction: TextInputAction.next,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AppTextField(
                  label: context.t('common.email'),
                  controller: _email,
                  prefixIcon: Icons.alternate_email_rounded,
                  keyboardType: TextInputType.emailAddress,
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
                  label: context.t('common.city'),
                  controller: _city,
                  prefixIcon: Icons.location_city_rounded,
                  textInputAction: TextInputAction.next,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AppTextField(
                  label: context.t('party.tax_number'),
                  controller: _tax,
                  prefixIcon: Icons.numbers_rounded,
                  textInputAction: TextInputAction.next,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          AppTextField(
            label: context.t('common.address'),
            controller: _address,
            prefixIcon: Icons.location_on_outlined,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 12),
          AppTextField(
            label: context.t('common.notes'),
            controller: _notes,
            maxLines: 2,
            prefixIcon: Icons.notes_rounded,
          ),
          const SizedBox(height: 6),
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

Future<void> showPartyStatement(
  BuildContext context, {
  required String tenantId,
  required bool purchase,
  required Map<String, dynamic> party,
}) {
  return showAppDialog<void>(
    context,
    title: context.t('party.statement_for'),
    maxWidth: 760,
    builder: (ctx) => _StatementView(tenantId: tenantId, purchase: purchase, party: party),
  );
}

class _StatementView extends ConsumerStatefulWidget {
  const _StatementView({required this.tenantId, required this.purchase, required this.party});

  final String tenantId;
  final bool purchase;
  final Map<String, dynamic> party;

  @override
  ConsumerState<_StatementView> createState() => _StatementViewState();
}

class _StatementViewState extends ConsumerState<_StatementView> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await ref.read(clientRepositoryProvider(widget.tenantId)).partyStatement(
            partyType: widget.purchase ? 'supplier' : 'customer',
            partyId: asString(widget.party['id']),
          );
      if (mounted) setState(() => _data = result);
    } catch (error) {
      if (mounted) setState(() => _error = failureText(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(clientSessionProvider);
    final prefs = ref.watch(uiPrefsProvider);
    final arabic = prefs.language == 'ar';
    final currency = session.currency;
    final theme = Theme.of(context);
    if (_loading) return const AppLoadingView();
    if (_error != null) return AppErrorView(message: _error!, onRetry: _load);
    final data = _data ?? const <String, dynamic>{};
    final lines = asListOfMaps(data['lines']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(localizedRowName(widget.party, arabic), style: theme.textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text(
                    '${context.t('party.opening_balance')}: ${formatMoney(data['opening_balance'], currency, arabic)}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            StatusBadge(
              status: 'posted',
              label: formatMoney(data['closing_balance'], currency, arabic),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (lines.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: AppEmptyView(title: context.t('party.no_statement'), icon: Icons.receipt_long_rounded),
          )
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingRowHeight: 40,
              dataRowMinHeight: 40,
              dataRowMaxHeight: 56,
              columns: [
                DataColumn(label: Text(context.t('common.date'))),
                DataColumn(label: Text(context.t('common.reference'))),
                DataColumn(label: Text(context.t('accounting.description'))),
                DataColumn(label: Text(context.t('accounting.debit')), numeric: true),
                DataColumn(label: Text(context.t('accounting.credit')), numeric: true),
                DataColumn(label: Text(context.t('party.balance')), numeric: true),
              ],
              rows: [
                for (final line in lines)
                  DataRow(cells: [
                    DataCell(Text(formatDate(line['entry_date']))),
                    DataCell(Text(asString(line['entry_no']))),
                    DataCell(Text(
                      asString(line['entry_description'], asString(line['reference'])),
                      overflow: TextOverflow.ellipsis,
                    )),
                    DataCell(Text(formatMoney(line['debit'], currency, arabic, symbol: false))),
                    DataCell(Text(formatMoney(line['credit'], currency, arabic, symbol: false))),
                    DataCell(Text(formatMoney(line['running_balance'], currency, arabic, symbol: false))),
                  ]),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            AppButton(
              label: context.t('common.close'),
              variant: AppButtonVariant.secondary,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ],
    );
  }
}
