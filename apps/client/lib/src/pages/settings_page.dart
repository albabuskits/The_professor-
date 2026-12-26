import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../providers.dart';
import '../update/version.dart';
import 'common.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  Future<void> _editBusiness(String tenantId, Map<String, dynamic> profile) async {
    final raw = profile['settings'];
    final settings = raw is Map ? Map<String, dynamic>.from(raw) : const <String, dynamic>{};
    final saved = await showAppDialog<bool>(
      context,
      title: context.t('settings.business'),
      builder: (ctx) => _BusinessSettingsForm(tenantId: tenantId, settings: settings),
    );
    if (saved == true && mounted) {
      markTenantDataChanged(ref);
      showAppSnack(context, context.t('settings.settings_saved'), kind: AppBannerKind.success);
    }
  }

  Future<void> _switchBusiness() async {
    await ref.read(clientSessionProvider.notifier).showTenantChooser();
  }

  String _accessMessage(BuildContext context, Map<String, dynamic> ent) {
    final accessMode = asString(ent['access_mode'], 'full');
    if (accessMode == 'full') {
      return ent['in_grace'] == true ? context.t('settings.grace') : context.t('settings.full_access');
    }
    if (accessMode == 'read_only') return context.t('settings.read_only');
    return context.t('settings.blocked');
  }

  AppBannerKind _accessKind(Map<String, dynamic> ent) {
    final accessMode = asString(ent['access_mode'], 'full');
    if (accessMode == 'full') {
      return ent['in_grace'] == true ? AppBannerKind.warning : AppBannerKind.success;
    }
    return accessMode == 'blocked' ? AppBannerKind.error : AppBannerKind.warning;
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(clientSessionProvider);
    final prefs = ref.watch(uiPrefsProvider);
    final tenantId = session.tenantId;
    if (tenantId.isEmpty) return const SizedBox.shrink();
    final arabic = prefs.language == 'ar';
    final theme = Theme.of(context);
    final canManageSettings = session.hasPermission('settings.manage');
    final profileAsync = ref.watch(tenantProfileProvider(tenantId));
    final ent = session.entitlements;

    final planAr = asString(ent['plan_name_ar']);
    final planEn = asString(ent['plan_name']);
    final planCode = asString(ent['plan_code']);
    final planName = arabic && planAr.isNotEmpty
        ? planAr
        : (planEn.isNotEmpty ? planEn : (planCode.isNotEmpty ? planCode : '—'));

    final featuresRaw = ent['features'];
    final features = featuresRaw is Map ? Map<String, dynamic>.from(featuresRaw) : const <String, dynamic>{};
    final featureEntries = features.entries.where((entry) {
      final value = entry.value;
      if (value is bool) return value;
      return value != null && value.toString().isNotEmpty;
    }).toList(growable: false);

    final roleName = session.tenant?.localizedRoleName(arabic) ?? '';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppPageHeader(
            title: context.t('settings.title'),
            actions: [
              AppButton(
                label: context.t('common.refresh'),
                icon: Icons.refresh_rounded,
                variant: AppButtonVariant.secondary,
                onPressed: () => markTenantDataChanged(ref),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // -----------------------------------------------------------------
          // Business profile
          // -----------------------------------------------------------------
          SectionHeader(title: context.t('settings.business')),
          const SizedBox(height: 8),
          profileAsync.when(
            loading: () => const AppCard(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: AppLoadingView(),
            ),
            error: (error, _) => AppErrorView(message: failureText(error), onRetry: () => markTenantDataChanged(ref)),
            data: (profile) {
              final settingsRaw = profile['settings'];
              final settings = settingsRaw is Map ? Map<String, dynamic>.from(settingsRaw) : const <String, dynamic>{};
              final prefix = asString(settings['invoice_prefix']);
              final taxRate = asString(settings['default_tax_rate']);
              final status = asString(profile['status'], 'active');
              return AppCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            asString(profile['name'], session.tenant?.tenantName ?? ''),
                            style: theme.textTheme.titleMedium,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        StatusBadge(
                          status: status,
                          label: status == 'active' ? context.t('common.active') : status,
                        ),
                        if (canManageSettings) ...[
                          const SizedBox(width: 8),
                          AppIconAction(
                            icon: Icons.edit_outlined,
                            tooltip: context.t('common.edit'),
                            onPressed: () => _editBusiness(tenantId, profile),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    InfoRow(
                      label: context.t('common.currency'),
                      value: asString(profile['base_currency'], session.tenant?.baseCurrency ?? ''),
                      icon: Icons.attach_money_rounded,
                    ),
                    InfoRow(
                      label: context.t('common.status'),
                      value: status,
                      icon: Icons.verified_outlined,
                    ),
                    if (asString(profile['timezone']).isNotEmpty)
                      InfoRow(
                        label: context.t('common.timezone'),
                        value: asString(profile['timezone']),
                        icon: Icons.public_rounded,
                      ),
                    if (asString(profile['phone']).isNotEmpty)
                      InfoRow(
                        label: context.t('common.phone'),
                        value: asString(profile['phone']),
                        icon: Icons.phone_outlined,
                      ),
                    if (asString(profile['email']).isNotEmpty)
                      InfoRow(
                        label: context.t('common.email'),
                        value: asString(profile['email']),
                        icon: Icons.alternate_email_rounded,
                      ),
                    if (asString(profile['address']).isNotEmpty)
                      InfoRow(
                        label: context.t('common.address'),
                        value: asString(profile['address']),
                        icon: Icons.location_on_outlined,
                      ),
                    if (taxRate.isNotEmpty)
                      InfoRow(
                        label: context.t('settings.default_tax_rate'),
                        value: '$taxRate%',
                        icon: Icons.percent_rounded,
                      ),
                    if (prefix.isNotEmpty)
                      InfoRow(
                        label: context.t('settings.invoice_prefix'),
                        value: prefix,
                        icon: Icons.receipt_long_rounded,
                      ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 20),
          // -----------------------------------------------------------------
          // Preferences
          // -----------------------------------------------------------------
          SectionHeader(title: context.t('settings.preferences')),
          const SizedBox(height: 8),
          AppCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(context.t('common.language'), style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SegmentedButton<String>(
                    segments: [
                      ButtonSegment<String>(value: 'ar', label: Text(context.t('common.arabic'))),
                      ButtonSegment<String>(value: 'en', label: Text(context.t('common.english'))),
                    ],
                    selected: {prefs.language},
                    showSelectedIcon: false,
                    onSelectionChanged: (selection) {
                      if (selection.isNotEmpty) {
                        ref.read(uiPrefsProvider.notifier).setLanguage(selection.first);
                      }
                    },
                  ),
                ),
                const SizedBox(height: 16),
                Text(context.t('common.theme'), style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SegmentedButton<ThemeMode>(
                    segments: [
                      ButtonSegment<ThemeMode>(value: ThemeMode.system, label: Text(context.t('common.system'))),
                      ButtonSegment<ThemeMode>(value: ThemeMode.light, label: Text(context.t('common.light'))),
                      ButtonSegment<ThemeMode>(value: ThemeMode.dark, label: Text(context.t('common.dark'))),
                    ],
                    selected: {prefs.themeMode},
                    showSelectedIcon: false,
                    onSelectionChanged: (selection) {
                      if (selection.isNotEmpty) {
                        ref.read(uiPrefsProvider.notifier).setThemeMode(selection.first);
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          // -----------------------------------------------------------------
          // Subscription & license
          // -----------------------------------------------------------------
          SectionHeader(title: context.t('settings.billing')),
          const SizedBox(height: 8),
          AppCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppBanner(message: _accessMessage(context, ent), kind: _accessKind(ent)),
                const SizedBox(height: 12),
                InfoRow(
                  label: context.t('settings.plan'),
                  value: planName,
                  icon: Icons.workspace_premium_rounded,
                ),
                InfoRow(
                  label: context.t('settings.license_status'),
                  value: asString(ent['effective_status'], asString(ent['stored_status'], '—')),
                  icon: Icons.verified_user_outlined,
                ),
                InfoRow(
                  label: context.t('settings.expires'),
                  value: ent['expires_at'] == null
                      ? '—'
                      : '${formatDate(ent['expires_at'])}${ent['days_remaining'] != null ? ' (${ent['days_remaining']})' : ''}',
                  icon: Icons.event_busy_rounded,
                ),
                if (ent['in_grace'] == true && ent['grace_until'] != null)
                  InfoRow(
                    label: context.t('settings.grace'),
                    value: formatDate(ent['grace_until']),
                    icon: Icons.hourglass_bottom_rounded,
                    valueColor: AppColors.warning,
                  ),
                const SizedBox(height: 12),
                Text(context.t('settings.limits'), style: theme.textTheme.titleSmall),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _LimitChip(label: context.t('settings.limit_users'), value: asString(ent['max_users'], '—')),
                    _LimitChip(label: context.t('settings.limit_branches'), value: asString(ent['max_branches'], '—')),
                    _LimitChip(
                      label: context.t('settings.limit_warehouses'),
                      value: asString(ent['max_warehouses'], '—'),
                    ),
                    _LimitChip(label: context.t('settings.limit_devices'), value: asString(ent['max_devices'], '—')),
                  ],
                ),
                if (featureEntries.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(context.t('settings.features'), style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final entry in featureEntries)
                        _LimitChip(
                          label: entry.key,
                          value: entry.value is bool ? '✓' : entry.value.toString(),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  context.t('settings.renew_hint'),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          // -----------------------------------------------------------------
          // Account & security
          // -----------------------------------------------------------------
          SectionHeader(title: context.t('settings.security')),
          const SizedBox(height: 8),
          AppCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InfoRow(
                  label: context.t('common.email'),
                  value: session.user?.email ?? '—',
                  icon: Icons.alternate_email_rounded,
                ),
                InfoRow(
                  label: context.t('team.role'),
                  value: roleName.isEmpty ? (session.tenant?.roleKey ?? '—') : roleName,
                  icon: Icons.badge_outlined,
                ),
                InfoRow(
                  label: context.t('tenants.current'),
                  value: session.tenant?.tenantName ?? '—',
                  icon: Icons.apartment_rounded,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    AppButton(
                      label: context.t('settings.switch_business'),
                      icon: Icons.swap_horiz_rounded,
                      variant: AppButtonVariant.secondary,
                      onPressed: _switchBusiness,
                    ),
                    AppButton(
                      label: context.t('auth.logout'),
                      icon: Icons.logout_rounded,
                      variant: AppButtonVariant.secondary,
                      tone: AppButtonTone.danger,
                      onPressed: session.busy ? null : () => ref.read(clientSessionProvider.notifier).signOut(),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          // -----------------------------------------------------------------
          // About
          // -----------------------------------------------------------------
          SectionHeader(title: context.t('settings.about')),
          const SizedBox(height: 8),
          AppCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InfoRow(
                  label: context.t('app_name'),
                  value: context.t('app_tagline'),
                  icon: Icons.school_rounded,
                ),
                InfoRow(
                  label: context.t('settings.version'),
                  value: appVersion,
                  icon: Icons.info_outline_rounded,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

class _LimitChip extends StatelessWidget {
  const _LimitChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withAlpha(120),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Text(
        '$label: $value',
        style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _BusinessSettingsForm extends ConsumerStatefulWidget {
  const _BusinessSettingsForm({required this.tenantId, required this.settings});

  final String tenantId;
  final Map<String, dynamic> settings;

  @override
  ConsumerState<_BusinessSettingsForm> createState() => _BusinessSettingsFormState();
}

class _BusinessSettingsFormState extends ConsumerState<_BusinessSettingsForm> {
  late final TextEditingController _taxRate;
  late final TextEditingController _invoicePrefix;
  late bool _taxInclusive;
  late bool _lowStockAlerts;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _taxRate = TextEditingController(text: asString(widget.settings['default_tax_rate'], '0'));
    _invoicePrefix = TextEditingController(text: asString(widget.settings['invoice_prefix'], 'INV-'));
    _taxInclusive = widget.settings['tax_inclusive'] == true;
    _lowStockAlerts = widget.settings['low_stock_alerts'] != false;
  }

  @override
  void dispose() {
    _taxRate.dispose();
    _invoicePrefix.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final rate = double.tryParse(_taxRate.text.trim());
    if (rate == null || rate < 0 || rate > 100) {
      showAppSnack(context, context.t('common.error'), kind: AppBannerKind.warning);
      return;
    }
    final prefix = _invoicePrefix.text.trim().isEmpty ? 'INV-' : _invoicePrefix.text.trim();
    setState(() => _saving = true);
    try {
      await ref.read(tenantServiceProvider).updateSettings(
        tenantId: widget.tenantId,
        settings: {
          'default_tax_rate': rate,
          'tax_inclusive': _taxInclusive,
          'invoice_prefix': prefix,
          'low_stock_alerts': _lowStockAlerts,
        },
      );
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
                label: context.t('settings.default_tax_rate'),
                controller: _taxRate,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                prefixIcon: Icons.percent_rounded,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: AppTextField(
                label: context.t('settings.invoice_prefix'),
                controller: _invoicePrefix,
                prefixIcon: Icons.receipt_long_rounded,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(context.t('settings.tax_inclusive')),
          value: _taxInclusive,
          onChanged: _saving ? null : (value) => setState(() => _taxInclusive = value),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(context.t('settings.low_stock_alerts')),
          value: _lowStockAlerts,
          onChanged: _saving ? null : (value) => setState(() => _lowStockAlerts = value),
        ),
        const SizedBox(height: 14),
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
                label: context.t('settings.save_settings'),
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
