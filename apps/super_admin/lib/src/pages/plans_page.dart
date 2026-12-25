import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../admin_service.dart';
import '../providers.dart';
import '../utils.dart';
import 'dialogs.dart';

class PlansPage extends ConsumerWidget {
  const PlansPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plans = ref.watch(plansProvider);
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(plansProvider);
        await ref.read(plansProvider.future);
      },
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          AppPageHeader(
            title: context.t('admin.plans'),
            subtitle: context.t('admin.plans_subtitle'),
            actions: [
              AppButton(
                label: context.t('admin.upsert_plan'),
                icon: Icons.add_rounded,
                onPressed: () => _openPlanDialog(context, ref),
              ),
            ],
          ),
          const SizedBox(height: 16),
          plans.when(
            data: (items) {
              if (items.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.only(top: 40),
                  child: AppEmptyView(
                    title: context.t('admin.no_plans'),
                    icon: Icons.workspace_premium_rounded,
                    action: AppButton(
                      label: context.t('admin.upsert_plan'),
                      icon: Icons.add_rounded,
                      onPressed: () => _openPlanDialog(context, ref),
                    ),
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final plan in items) ...[
                    _PlanCard(
                      plan: plan,
                      onEdit: () => _openPlanDialog(context, ref, existing: plan),
                    ),
                    const SizedBox(height: 12),
                  ],
                ],
              );
            },
            loading: () => const Padding(
              padding: EdgeInsets.only(top: 60),
              child: AppLoadingView(),
            ),
            error: (error, _) => Padding(
              padding: const EdgeInsets.only(top: 40),
              child: AppErrorView(
                message: failureFrom(error).message,
                onRetry: () => ref.invalidate(plansProvider),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openPlanDialog(BuildContext context, WidgetRef ref, {Map<String, dynamic>? existing}) async {
    final plan = await showPlanEditorDialog(context, existing: existing);
    if (plan == null || !context.mounted) return;
    try {
      await ref.read(adminServiceProvider).upsertPlan(plan);
      if (!context.mounted) return;
      showAppSnack(context, context.t('admin.plan_saved'), kind: AppBannerKind.success);
      ref.invalidate(plansProvider);
    } catch (error) {
      if (!context.mounted) return;
      showAppSnack(context, failureFrom(error).message, kind: AppBannerKind.error);
    }
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.plan, required this.onEdit});

  final Map<String, dynamic> plan;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final features = asMap(plan['features']);
    final cycle = fmtText(plan['billing_cycle'], 'monthly');
    final active = asBool(plan['is_active'], true);
    final selfService = asBool(plan['is_self_service']);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(fmtText(plan['name']), style: theme.textTheme.titleMedium),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            fmtText(plan['code']),
                            style: const TextStyle(fontFamily: 'monospace', fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                    if (fmtText(plan['name_ar'], '').isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(fmtText(plan['name_ar']), style: theme.textTheme.bodySmall),
                      ),
                    if (fmtText(plan['description'], '').isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(fmtText(plan['description']), style: theme.textTheme.bodySmall),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${fmtAmount(plan['price'])} ${fmtText(plan['currency'], 'USD')}',
                    style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  Text(context.t('admin.billing_cycle.$cycle'), style: theme.textTheme.bodySmall),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _Chip(
                icon: active ? Icons.check_circle_rounded : Icons.pause_circle_rounded,
                label: active ? context.t('common.active') : context.t('common.inactive'),
                color: active ? AppColors.success : theme.colorScheme.onSurfaceVariant,
              ),
              if (selfService)
                _Chip(
                  icon: Icons.storefront_rounded,
                  label: context.t('admin.self_service'),
                  color: AppColors.info,
                ),
              _Chip(
                icon: Icons.hourglass_top_rounded,
                label: '${context.t('admin.trial_days')}: ${asInt(plan['trial_days'])}',
                color: AppColors.warning,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              _Limit(label: context.t('admin.max_users'), value: limitLabel(plan['max_users'])),
              _Limit(label: context.t('admin.max_branches'), value: limitLabel(plan['max_branches'])),
              _Limit(label: context.t('admin.max_warehouses'), value: limitLabel(plan['max_warehouses'])),
              _Limit(label: context.t('admin.max_devices'), value: limitLabel(plan['max_devices'])),
            ],
          ),
          if (features.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final entry in features.entries)
                  if (asBool(entry.value))
                    Chip(
                      label: Text(_featureLabel(context, entry.key)),
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(Icons.check_rounded, size: 15),
                    ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: AppButton(
              label: context.t('common.edit'),
              icon: Icons.edit_rounded,
              variant: AppButtonVariant.secondary,
              onPressed: onEdit,
            ),
          ),
        ],
      ),
    );
  }

  static String _featureLabel(BuildContext context, String key) {
    switch (key) {
      case 'pos':
        return context.t('admin.feature_pos');
      case 'purchases':
        return context.t('admin.feature_purchases');
      case 'inventory':
        return context.t('admin.feature_inventory');
      case 'reports':
        return context.t('admin.feature_reports');
      case 'multi_branch':
        return context.t('admin.feature_multi_branch');
      case 'api':
        return context.t('admin.feature_api');
      default:
        return key;
    }
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.label, required this.color});

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withAlpha(20),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
        ],
      ),
    );
  }
}

class _Limit extends StatelessWidget {
  const _Limit({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(width: 6),
        Text(value, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Plan editor dialog
// ---------------------------------------------------------------------------
Future<Map<String, dynamic>?> showPlanEditorDialog(BuildContext context, {Map<String, dynamic>? existing}) {
  return showAppDialog<Map<String, dynamic>>(
    context,
    title: existing == null ? context.t('admin.upsert_plan') : context.t('admin.edit_plan'),
    builder: (ctx) => _PlanEditor(existing: existing),
  );
}

class _PlanEditor extends StatefulWidget {
  const _PlanEditor({this.existing});

  final Map<String, dynamic>? existing;

  @override
  State<_PlanEditor> createState() => _PlanEditorState();
}

class _PlanEditorState extends State<_PlanEditor> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _code;
  late final TextEditingController _name;
  late final TextEditingController _nameAr;
  late final TextEditingController _description;
  late final TextEditingController _price;
  late final TextEditingController _trialDays;
  late final TextEditingController _maxUsers;
  late final TextEditingController _maxBranches;
  late final TextEditingController _maxWarehouses;
  late final TextEditingController _maxDevices;
  late final TextEditingController _sortOrder;
  late String _currency;
  late String _billingCycle;
  late bool _isActive;
  late bool _isSelfService;
  late Map<String, bool> _features;
  String? _error;
  final bool _saving = false;

  static const List<String> _currencies = ['USD', 'YER', 'SAR'];
  static const List<String> _featureKeys = ['pos', 'purchases', 'inventory', 'reports', 'multi_branch', 'api'];

  static String _numText(Object? value) {
    if (value == null) return '';
    if (value is num) {
      return value == value.roundToDouble() ? value.toInt().toString() : value.toString();
    }
    final text = value.toString().trim();
    if (text.isEmpty) return '';
    final parsed = double.tryParse(text);
    if (parsed != null && parsed == parsed.roundToDouble() && !text.contains('.')) return parsed.toInt().toString();
    return text;
  }

  @override
  void initState() {
    super.initState();
    final e = widget.existing ?? const <String, dynamic>{};
    _code = TextEditingController(text: fmtText(e['code'], ''));
    _name = TextEditingController(text: fmtText(e['name'], ''));
    _nameAr = TextEditingController(text: fmtText(e['name_ar'], ''));
    _description = TextEditingController(text: fmtText(e['description'], ''));
    _price = TextEditingController(text: _numText(e['price']));
    _trialDays = TextEditingController(text: e['trial_days'] == null ? '0' : asInt(e['trial_days']).toString());
    _maxUsers = TextEditingController(text: _numText(e['max_users']));
    _maxBranches = TextEditingController(text: _numText(e['max_branches']));
    _maxWarehouses = TextEditingController(text: _numText(e['max_warehouses']));
    _maxDevices = TextEditingController(text: _numText(e['max_devices']));
    _sortOrder = TextEditingController(text: e['sort_order'] == null ? '0' : asInt(e['sort_order']).toString());
    final currency = fmtText(e['currency'], 'USD');
    _currency = _currencies.contains(currency) ? currency : _currencies.first;
    final cycle = fmtText(e['billing_cycle'], 'monthly');
    _billingCycle = AdminService.billingCycles.contains(cycle) ? cycle : AdminService.billingCycles.first;
    _isActive = asBool(e['is_active'], true);
    _isSelfService = asBool(e['is_self_service']);
    final rawFeatures = asMap(e['features']);
    _features = {
      for (final key in _featureKeys) key: asBool(rawFeatures[key]),
      for (final entry in rawFeatures.entries)
        if (!_featureKeys.contains(entry.key)) entry.key: asBool(entry.value),
    };
  }

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    _nameAr.dispose();
    _description.dispose();
    _price.dispose();
    _trialDays.dispose();
    _maxUsers.dispose();
    _maxBranches.dispose();
    _maxWarehouses.dispose();
    _maxDevices.dispose();
    _sortOrder.dispose();
    super.dispose();
  }

  int? _optionalInt(TextEditingController c) {
    final text = normalizeDigits(c.text).trim();
    if (text.isEmpty) return null;
    final value = int.tryParse(text);
    if (value == null || value < 0) throw const FormatException();
    return value;
  }

  void _submit() {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    try {
      final price = parseDecimalInput(_price.text) ?? 0;
      if (price < 0) throw const FormatException();
      final trialDays = int.tryParse(normalizeDigits(_trialDays.text).trim()) ?? 0;
      if (trialDays < 0) throw const FormatException();
      final sortOrder = int.tryParse(normalizeDigits(_sortOrder.text).trim()) ?? 0;
      final plan = <String, dynamic>{
        'code': normalizeDigits(_code.text).trim().toLowerCase(),
        'name': _name.text.trim(),
        'name_ar': _nameAr.text.trim(),
        'description': _description.text.trim(),
        'price': price,
        'currency': _currency,
        'billing_cycle': _billingCycle,
        'trial_days': trialDays,
        'max_users': _optionalInt(_maxUsers),
        'max_branches': _optionalInt(_maxBranches),
        'max_warehouses': _optionalInt(_maxWarehouses),
        'max_devices': _optionalInt(_maxDevices),
        'features': _features,
        'is_active': _isActive,
        'is_self_service': _isSelfService,
        'sort_order': sortOrder,
      };
      Navigator.of(context).pop(plan);
    } on FormatException {
      setState(() => _error = 'Numeric fields must be whole numbers (0 or more); price must be a number.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final existing = widget.existing != null;
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (existing)
            AppBanner(
              message: context.t('admin.plans_subtitle'),
              kind: AppBannerKind.info,
            ),
          if (existing) const SizedBox(height: 12),
          if (_error != null) ...[
            AppBanner(message: _error!, kind: AppBannerKind.error),
            const SizedBox(height: 12),
          ],
          AppTextField(
            label: context.t('admin.plan_code'),
            controller: _code,
            enabled: !existing,
            hint: 'starter',
            helperText: 'a-z, 0-9, _',
            validator: (value) {
              final text = normalizeDigits(value ?? '').trim().toLowerCase();
              if (text.isEmpty) return context.t('common.required');
              if (!RegExp(AdminService.planCodePattern).hasMatch(text)) {
                return 'Use lowercase letters, digits and underscores only';
              }
              return null;
            },
          ),
          const SizedBox(height: 12),
          AppTextField(
            label: context.t('common.name'),
            controller: _name,
            validator: (value) {
              if ((value ?? '').trim().isEmpty) return context.t('common.required');
              return null;
            },
          ),
          const SizedBox(height: 12),
          AppTextField(label: context.t('common.name_ar'), controller: _nameAr),
          const SizedBox(height: 12),
          AppTextField(label: context.t('common.description'), controller: _description, maxLines: 2),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: AppTextField(
                  label: context.t('admin.price'),
                  controller: _price,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  validator: (value) {
                    final text = (value ?? '').trim();
                    if (text.isEmpty) return null;
                    final parsed = parseDecimalInput(text);
                    if (parsed == null || parsed < 0) return 'Enter a valid amount';
                    return null;
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: AppDropdownField<String>(
                  label: context.t('common.currency'),
                  value: _currency,
                  items: [
                    for (final c in _currencies) DropdownMenuItem<String>(value: c, child: Text(c)),
                  ],
                  onChanged: (value) => setState(() => _currency = value ?? _currencies.first),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          AppDropdownField<String>(
            label: context.t('admin.billing_cycle'),
            value: _billingCycle,
            items: [
              for (final cycle in AdminService.billingCycles)
                DropdownMenuItem<String>(
                  value: cycle,
                  child: Text(context.t('admin.billing_cycle.$cycle')),
                ),
            ],
            onChanged: (value) => setState(() => _billingCycle = value ?? _billingCycle),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: AppTextField(
                  label: context.t('admin.trial_days'),
                  controller: _trialDays,
                  keyboardType: TextInputType.number,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppTextField(
                  label: 'Sort order',
                  controller: _sortOrder,
                  keyboardType: TextInputType.number,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text('${context.t('admin.unlimited')} — leave empty', style: theme.textTheme.bodySmall),
          const SizedBox(height: 6),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _num(_maxUsers, context.t('admin.max_users')),
              _num(_maxBranches, context.t('admin.max_branches')),
              _num(_maxWarehouses, context.t('admin.max_warehouses')),
              _num(_maxDevices, context.t('admin.max_devices')),
            ],
          ),
          const SizedBox(height: 14),
          Text(context.t('admin.features'), style: theme.textTheme.labelLarge),
          const SizedBox(height: 4),
          for (final key in _features.keys)
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _features[key] ?? false,
              title: Text(_PlanCard._featureLabel(context, key)),
              onChanged: (value) => setState(() => _features[key] = value ?? false),
            ),
          const SizedBox(height: 4),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            value: _isActive,
            title: Text(context.t('common.status')),
            subtitle: Text(_isActive ? context.t('common.active') : context.t('common.inactive')),
            onChanged: (value) => setState(() => _isActive = value),
          ),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            value: _isSelfService,
            title: Text(context.t('admin.self_service')),
            onChanged: (value) => setState(() => _isSelfService = value),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(onPressed: _saving ? null : () => Navigator.of(context).pop(), child: Text(context.t('common.cancel'))),
              const SizedBox(width: 8),
              AppButton(
                label: context.t('admin.upsert_plan'),
                icon: Icons.save_rounded,
                loading: _saving,
                onPressed: _saving ? null : _submit,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _num(TextEditingController controller, String label) {
    return SizedBox(
      width: 154,
      child: AppTextField(label: label, controller: controller, keyboardType: TextInputType.number),
    );
  }
}
