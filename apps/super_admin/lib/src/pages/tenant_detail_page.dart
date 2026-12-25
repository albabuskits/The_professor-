import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../providers.dart';
import '../utils.dart';
import 'dialogs.dart';
import 'license_dialogs.dart';

class TenantDetailPage extends ConsumerWidget {
  const TenantDetailPage({super.key, required this.tenantId});

  final String tenantId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detail = ref.watch(tenantDetailProvider(tenantId));
    return detail.when(
      data: (data) => _TenantDetailBody(tenantId: tenantId, data: data),
      loading: () => const AppLoadingView(),
      error: (error, _) => Center(
        child: AppErrorView(
          message: failureFrom(error).message,
          onRetry: () => ref.invalidate(tenantDetailProvider(tenantId)),
        ),
      ),
    );
  }
}

class _TenantDetailBody extends ConsumerStatefulWidget {
  const _TenantDetailBody({required this.tenantId, required this.data});

  final String tenantId;
  final Map<String, dynamic> data;

  @override
  ConsumerState<_TenantDetailBody> createState() => _TenantDetailBodyState();
}

class _TenantDetailBodyState extends ConsumerState<_TenantDetailBody> {
  bool _working = false;

  String get _tenantId => widget.tenantId;

  Future<void> _run(Future<void> Function() action, String successMessage) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      await action();
      if (!mounted) return;
      setState(() => _working = false);
      showAppSnack(context, successMessage, kind: AppBannerKind.success);
      invalidateAdminData(ref, tenantId: _tenantId);
    } catch (error) {
      if (!mounted) return;
      setState(() => _working = false);
      showAppSnack(context, failureFrom(error).message, kind: AppBannerKind.error);
    }
  }

  String _accessLabel(BuildContext context, String mode) {
    switch (mode) {
      case 'full':
        return context.t('settings.full_access');
      case 'read_only':
        return context.t('settings.read_only');
      case 'blocked':
        return context.t('settings.blocked');
      default:
        return mode;
    }
  }

  Future<List<Map<String, dynamic>>> _plans() async {
    try {
      return await ref.read(plansProvider.future);
    } catch (_) {
      return const [];
    }
  }

  String? _planCodeFor(Map<String, dynamic> license, List<Map<String, dynamic>> plans) {
    final planId = license['plan_id']?.toString();
    for (final plan in plans) {
      if (plan['id']?.toString() == planId) return plan['code']?.toString();
    }
    return null;
  }

  Future<void> _changeStatus(String status) async {
    final tenant = asMap(widget.data['tenant']);
    final name = fmtText(tenant['name']);
    String? reason;
    if (status == 'active') {
      final ok = await showConfirmDialog(
        context,
        title: context.t('admin.activate_tenant'),
        message: name,
        confirmLabel: context.t('admin.activate_tenant'),
      );
      if (!ok) return;
    } else {
      reason = await showReasonDialog(
        context,
        title: context.t('admin.suspend_tenant'),
        hint: name,
        required: true,
      );
      if (reason == null) return;
    }
    await _run(
      () => ref.read(adminServiceProvider).updateTenantStatus(tenantId: _tenantId, status: status, reason: reason),
      context.t('common.saved'),
    );
  }

  Future<void> _deleteTenant() async {
    final tenant = asMap(widget.data['tenant']);
    final name = fmtText(tenant['name']);
    final input = await showDialog<({String confirmName, String reason})>(
      context: context,
      builder: (ctx) => _DeleteTenantDialog(tenantName: name),
    );
    if (input == null || !mounted) return;
    if (_working) return;
    setState(() => _working = true);
    try {
      await ref.read(adminServiceProvider).deleteTenant(
            tenantId: _tenantId,
            confirmName: input.confirmName,
            reason: input.reason,
          );
      if (!mounted) return;
      setState(() => _working = false);
      showAppSnack(context, context.t('common.deleted'), kind: AppBannerKind.success);
      invalidateAdminData(ref, tenantId: _tenantId);
      context.go('/tenants');
    } catch (error) {
      if (!mounted) return;
      setState(() => _working = false);
      showAppSnack(context, failureFrom(error).message, kind: AppBannerKind.error);
    }
  }

  Future<void> _issueLicense() async {
    final plans = await _plans();
    if (!mounted) return;
    final ent = asMap(widget.data['entitlements']);
    final input = await showIssueLicenseDialog(
      context,
      plans: plans,
      initialPlanCode: ent['plan_code']?.toString(),
    );
    if (input == null) return;
    await _run(
      () => ref.read(adminServiceProvider).issueLicense(
            tenantId: _tenantId,
            planCode: input.planCode,
            licenseType: input.licenseType,
            startsAt: input.startsAt,
            expiresAt: input.expiresAt,
            graceDays: input.graceDays,
            maxUsers: input.maxUsers,
            maxBranches: input.maxBranches,
            maxWarehouses: input.maxWarehouses,
            maxDevices: input.maxDevices,
            autoRenew: input.autoRenew,
            notes: input.notes,
            supersede: input.supersede,
          ),
      context.t('admin.license_issued'),
    );
  }

  Future<void> _extendLicense(Map<String, dynamic> license) async {
    final input = await showExtendLicenseDialog(context, currentExpiry: parseDate(license['expires_at']));
    if (input == null) return;
    await _run(
      () => ref.read(adminServiceProvider).extendLicense(
            licenseId: fmtText(license['id'], ''),
            days: input.days,
            newExpiresAt: input.newExpiresAt,
          ),
      context.t('admin.license_updated'),
    );
  }

  Future<void> _renewLicense(Map<String, dynamic> license) async {
    final ok = await showConfirmDialog(
      context,
      title: context.t('admin.renew_license'),
      message: fmtText(license['license_key']),
      confirmLabel: context.t('admin.renew_license'),
    );
    if (!ok) return;
    await _run(
      () => ref.read(adminServiceProvider).renewLicense(licenseId: fmtText(license['id'], '')),
      context.t('admin.license_updated'),
    );
  }

  Future<void> _changePlan(Map<String, dynamic> license) async {
    final plans = await _plans();
    if (!mounted) return;
    final code = await showPlanPickerDialog(
      context,
      plans: plans,
      currentPlanCode: _planCodeFor(license, plans),
    );
    if (code == null || code.isEmpty) return;
    await _run(
      () => ref.read(adminServiceProvider).changePlan(licenseId: fmtText(license['id'], ''), planCode: code),
      context.t('admin.license_updated'),
    );
  }

  Future<void> _editLicense(Map<String, dynamic> license) async {
    final changes = await showUpdateLicenseDialog(context, license);
    if (changes == null) return;
    await _run(
      () => ref.read(adminServiceProvider).updateLicense(licenseId: fmtText(license['id'], ''), changes: changes),
      context.t('admin.license_updated'),
    );
  }

  Future<void> _suspendLicense(Map<String, dynamic> license) async {
    final reason = await showReasonDialog(
      context,
      title: context.t('admin.suspend_license'),
      hint: fmtText(license['license_key']),
      required: false,
    );
    if (reason == null) return;
    await _run(
      () => ref.read(adminServiceProvider).suspendLicense(
            licenseId: fmtText(license['id'], ''),
            reason: reason.isEmpty ? null : reason,
          ),
      context.t('admin.license_updated'),
    );
  }

  Future<void> _reactivateLicense(Map<String, dynamic> license) async {
    await _run(
      () => ref.read(adminServiceProvider).reactivateLicense(licenseId: fmtText(license['id'], '')),
      context.t('admin.license_updated'),
    );
  }

  Future<void> _cancelLicense(Map<String, dynamic> license) async {
    final reason = await showReasonDialog(
      context,
      title: context.t('admin.cancel_license'),
      hint: fmtText(license['license_key']),
      required: true,
    );
    if (reason == null) return;
    await _run(
      () => ref.read(adminServiceProvider).cancelLicense(
            licenseId: fmtText(license['id'], ''),
            reason: reason,
          ),
      context.t('admin.license_updated'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final tenant = asMap(data['tenant']);
    final ent = asMap(data['entitlements']);
    final members = asMapList(data['members']);
    final licenses = asMapList(data['licenses']);
    final counts = asMap(data['counts']);
    final plans = ref.watch(plansProvider).asData?.value ?? const <Map<String, dynamic>>[];
    final name = fmtText(tenant['name'], '?');
    final status = fmtText(tenant['status'], 'active');
    final accessMode = fmtText(ent['access_mode'], 'blocked');
    final effective = ent['effective_status']?.toString();
    final isWide = MediaQuery.sizeOf(context).width >= 1100;

    final overview = _OverviewCard(
      tenant: tenant,
      counts: counts,
      accessLabel: _accessLabel(context, accessMode),
      effectiveStatus: effective,
      working: _working,
      onActivate: status == 'active' ? null : () => _changeStatus('active'),
      onSuspend: status == 'suspended' ? null : () => _changeStatus('suspended'),
      onDelete: _deleteTenant,
    );

    final entitlements = _EntitlementsCard(ent: ent, accessLabel: _accessLabel(context, accessMode));

    final membersCard = _MembersCard(members: members);

    final licensesSection = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          title: context.t('admin.licenses'),
          trailing: AppButton(
            label: context.t('admin.issue_license'),
            icon: Icons.add_rounded,
            onPressed: _working ? null : _issueLicense,
          ),
        ),
        if (licenses.isEmpty)
          AppCard(
            child: AppEmptyView(title: context.t('admin.no_plans'), icon: Icons.key_off_rounded),
          )
        else
          for (final license in licenses) ...[
            _LicenseCard(
              license: license,
              planLabel: _planLabel(license, plans),
              working: _working,
              onExtend: () => _extendLicense(license),
              onRenew: () => _renewLicense(license),
              onChangePlan: () => _changePlan(license),
              onEdit: () => _editLicense(license),
              onSuspend: () => _suspendLicense(license),
              onReactivate: () => _reactivateLicense(license),
              onCancel: () => _cancelLicense(license),
            ),
            const SizedBox(height: 12),
          ],
      ],
    );

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(tenantDetailProvider(_tenantId));
        await ref.read(tenantDetailProvider(_tenantId).future);
      },
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: () => context.go('/tenants'),
              icon: const Icon(Icons.arrow_back_rounded, size: 18),
              label: Text(context.t('admin.tenants')),
            ),
          ),
          AppPageHeader(
            title: name,
            subtitle: fmtText(tenant['slug']),
            actions: [
              AppButton(
                label: context.t('common.refresh'),
                icon: Icons.refresh_rounded,
                variant: AppButtonVariant.secondary,
                onPressed: () => ref.invalidate(tenantDetailProvider(_tenantId)),
              ),
              const SizedBox(width: 8),
              AppButton(
                label: context.t('admin.issue_license'),
                icon: Icons.vpn_key_rounded,
                onPressed: _working ? null : _issueLicense,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              StatusBadge(status: status, labelKeyPrefix: 'admin.tenant_status'),
              if (effective != null) StatusBadge(status: effective, labelKeyPrefix: 'admin.license_status'),
              if (ent['license_type'] != null)
                StatusBadge(
                  status: fmtText(ent['license_type']),
                  labelKeyPrefix: 'admin.license_type',
                  label: context.t('admin.license_type.${fmtText(ent['license_type'])}'),
                ),
              StatusBadge(status: accessMode, label: _accessLabel(context, accessMode)),
            ],
          ),
          const SizedBox(height: 18),
          if (isWide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 5,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      overview,
                      const SizedBox(height: 16),
                      licensesSection,
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  flex: 4,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      entitlements,
                      const SizedBox(height: 16),
                      membersCard,
                    ],
                  ),
                ),
              ],
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                overview,
                const SizedBox(height: 16),
                entitlements,
                const SizedBox(height: 16),
                licensesSection,
                const SizedBox(height: 16),
                membersCard,
              ],
            ),
        ],
      ),
    );
  }

  String _planLabel(Map<String, dynamic> license, List<Map<String, dynamic>> plans) {
    final planId = license['plan_id']?.toString();
    for (final plan in plans) {
      if (plan['id']?.toString() == planId) return '${fmtText(plan['name'])} (${fmtText(plan['code'])})';
    }
    final ent = asMap(widget.data['entitlements']);
    if (ent['license_id']?.toString() == license['id']?.toString()) {
      return '${fmtText(ent['plan_name'])} (${fmtText(ent['plan_code'])})';
    }
    return '—';
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({
    required this.tenant,
    required this.counts,
    required this.accessLabel,
    required this.effectiveStatus,
    required this.working,
    this.onActivate,
    this.onSuspend,
    required this.onDelete,
  });

  final Map<String, dynamic> tenant;
  final Map<String, dynamic> counts;
  final String accessLabel;
  final String? effectiveStatus;
  final bool working;
  final VoidCallback? onActivate;
  final VoidCallback? onSuspend;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeader(
            title: context.t('admin.tenant_details'),
            padding: EdgeInsets.zero,
            trailing: StatusBadge(status: fmtText(tenant['status'], 'active'), labelKeyPrefix: 'admin.tenant_status'),
          ),
          const SizedBox(height: 10),
          InfoRow(label: context.t('common.name'), value: fmtText(tenant['name']), icon: Icons.business_rounded),
          InfoRow(label: 'Slug', value: fmtText(tenant['slug']), icon: Icons.link_rounded),
          InfoRow(label: context.t('auth.email'), value: fmtText(tenant['email'] ?? tenant['contact_email']), icon: Icons.alternate_email_rounded),
          InfoRow(label: context.t('common.phone'), value: fmtText(tenant['phone']), icon: Icons.phone_rounded),
          InfoRow(
            label: context.t('common.currency'),
            value: '${fmtText(tenant['base_currency'])} • ${fmtText(tenant['country_code'])}',
            icon: Icons.public_rounded,
          ),
          InfoRow(label: context.t('auth.timezone'), value: fmtText(tenant['timezone']), icon: Icons.schedule_rounded),
          InfoRow(label: context.t('admin.created'), value: fmtDateTime(tenant['created_at']), icon: Icons.event_rounded),
          InfoRow(label: context.t('settings.access_mode'), value: accessLabel, icon: Icons.lock_open_rounded),
          if (effectiveStatus != null)
            InfoRow(label: context.t('settings.license_status'), value: effectiveStatus!, icon: Icons.verified_rounded),
          if (tenant['suspension_reason'] != null)
            InfoRow(
              label: context.t('admin.reason'),
              value: fmtText(tenant['suspension_reason']),
              icon: Icons.info_outline_rounded,
              valueColor: theme.colorScheme.error,
            ),
          const Divider(height: 24),
          Text(context.t('admin.counts'), style: theme.textTheme.labelLarge),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _CountChip(icon: Icons.people_alt_rounded, label: context.t('nav.customers'), value: asInt(counts['customers'])),
              _CountChip(icon: Icons.local_shipping_rounded, label: context.t('nav.suppliers'), value: asInt(counts['suppliers'])),
              _CountChip(icon: Icons.inventory_2_rounded, label: context.t('inventory.products'), value: asInt(counts['products'])),
              _CountChip(icon: Icons.receipt_long_rounded, label: context.t('nav.sales'), value: asInt(counts['sales_invoices'])),
              _CountChip(icon: Icons.menu_book_rounded, label: context.t('accounting.journal'), value: asInt(counts['journal_entries'])),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (onActivate != null)
                AppButton(
                  label: context.t('admin.activate_tenant'),
                  icon: Icons.play_arrow_rounded,
                  variant: AppButtonVariant.secondary,
                  onPressed: working ? null : onActivate,
                ),
              if (onSuspend != null)
                AppButton(
                  label: context.t('admin.suspend_tenant'),
                  icon: Icons.pause_rounded,
                  variant: AppButtonVariant.secondary,
                  onPressed: working ? null : onSuspend,
                ),
              AppButton(
                label: context.t('admin.delete_tenant'),
                icon: Icons.delete_forever_rounded,
                tone: AppButtonTone.danger,
                variant: AppButtonVariant.secondary,
                onPressed: working ? null : onDelete,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CountChip extends StatelessWidget {
  const _CountChip({required this.icon, required this.label, required this.value});

  final IconData icon;
  final String label;
  final int value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Text('$label: ', style: Theme.of(context).textTheme.bodySmall),
          Text('$value', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
        ],
      ),
    );
  }
}

class _EntitlementsCard extends StatelessWidget {
  const _EntitlementsCard({required this.ent, required this.accessLabel});

  final Map<String, dynamic> ent;
  final String accessLabel;

  @override
  Widget build(BuildContext context) {
    final features = asMap(ent['features']);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeader(title: context.t('settings.license_status'), padding: EdgeInsets.zero),
          const SizedBox(height: 10),
          InfoRow(
            label: context.t('admin.plan'),
            value: '${fmtText(ent['plan_name'])} (${fmtText(ent['plan_code'])})',
            icon: Icons.workspace_premium_rounded,
          ),
          InfoRow(label: context.t('settings.access_mode'), value: accessLabel, icon: Icons.lock_open_rounded),
          InfoRow(label: context.t('admin.starts_at'), value: fmtDate(ent['starts_at']), icon: Icons.event_rounded),
          InfoRow(label: context.t('admin.expires_at'), value: fmtDate(ent['expires_at']), icon: Icons.event_busy_rounded),
          InfoRow(label: context.t('admin.grace_days'), value: fmtDate(ent['grace_until']), icon: Icons.hourglass_bottom_rounded),
          InfoRow(
            label: context.t('admin.days'),
            value: ent['days_remaining'] == null ? '—' : '${asInt(ent['days_remaining'])}',
            icon: Icons.timelapse_rounded,
          ),
          InfoRow(label: 'Grace', value: asBool(ent['in_grace']) ? 'Yes' : 'No', icon: Icons.hourglass_empty_rounded),
          if (ent['reason'] != null)
            InfoRow(label: context.t('admin.reason'), value: fmtText(ent['reason']), icon: Icons.info_outline_rounded),
          const Divider(height: 20),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _LimitChip(label: context.t('admin.max_users'), value: limitLabel(ent['max_users'])),
              _LimitChip(label: context.t('admin.max_branches'), value: limitLabel(ent['max_branches'])),
              _LimitChip(label: context.t('admin.max_warehouses'), value: limitLabel(ent['max_warehouses'])),
              _LimitChip(label: context.t('admin.max_devices'), value: limitLabel(ent['max_devices'])),
            ],
          ),
          if (features.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(context.t('admin.features'), style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final entry in features.entries)
                  if (asBool(entry.value))
                    Chip(
                      label: Text(_featureLabel(context, entry.key)),
                      visualDensity: VisualDensity.compact,
                    ),
              ],
            ),
          ],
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

class _LimitChip extends StatelessWidget {
  const _LimitChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
      ),
      child: Text('$label: $value', style: Theme.of(context).textTheme.bodySmall),
    );
  }
}

class _MembersCard extends StatelessWidget {
  const _MembersCard({required this.members});

  final List<Map<String, dynamic>> members;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeader(
            title: context.t('admin.members'),
            subtitle: '${members.length}',
            padding: EdgeInsets.zero,
          ),
          const SizedBox(height: 8),
          if (members.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Text(context.t('team.no_members'), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
            )
          else
            for (var i = 0; i < members.length; i++) ...[
              if (i > 0) const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 9),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: theme.colorScheme.primary.withAlpha(24),
                      child: Text(
                        fmtText(members[i]['full_name'] ?? members[i]['email'], '?').characters.first.toUpperCase(),
                        style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w700, fontSize: 12),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            fmtText(members[i]['full_name'] ?? members[i]['email']),
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '${fmtText(members[i]['email'])} • ${fmtText(members[i]['role_key'])}',
                            style: theme.textTheme.bodySmall,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    StatusBadge(
                      status: fmtText(members[i]['status'], 'active'),
                      label: context.t('team.status_${fmtText(members[i]['status'], 'active')}'),
                    ),
                  ],
                ),
              ),
            ],
        ],
      ),
    );
  }
}

class _LicenseCard extends StatelessWidget {
  const _LicenseCard({
    required this.license,
    required this.planLabel,
    required this.working,
    required this.onExtend,
    required this.onRenew,
    required this.onChangePlan,
    required this.onEdit,
    required this.onSuspend,
    required this.onReactivate,
    required this.onCancel,
  });

  final Map<String, dynamic> license;
  final String planLabel;
  final bool working;
  final VoidCallback onExtend;
  final VoidCallback onRenew;
  final VoidCallback onChangePlan;
  final VoidCallback onEdit;
  final VoidCallback onSuspend;
  final VoidCallback onReactivate;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final status = fmtText(license['status'], 'active');
    final licenseType = fmtText(license['license_type'], 'paid');
    final cancelled = status == 'cancelled';
    final suspended = status == 'suspended';
    final theme = Theme.of(context);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(
                      fmtText(license['license_key']),
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                    const SizedBox(height: 3),
                    Text(planLabel, style: theme.textTheme.bodySmall, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  StatusBadge(status: status, labelKeyPrefix: 'admin.license_status'),
                  StatusBadge(
                    status: licenseType,
                    label: context.t('admin.license_type.$licenseType'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 18,
            runSpacing: 6,
            children: [
              _MetaText(label: context.t('admin.starts_at'), value: fmtDate(license['starts_at'])),
              _MetaText(label: context.t('admin.expires_at'), value: fmtDate(license['expires_at'])),
              _MetaText(label: context.t('admin.grace_days'), value: '${asInt(license['grace_days'])}'),
              _MetaText(label: context.t('admin.max_users'), value: limitLabel(license['max_users'])),
              _MetaText(label: context.t('admin.max_branches'), value: limitLabel(license['max_branches'])),
              _MetaText(label: context.t('admin.max_warehouses'), value: limitLabel(license['max_warehouses'])),
              _MetaText(label: context.t('admin.max_devices'), value: limitLabel(license['max_devices'])),
              _MetaText(label: context.t('admin.auto_renew'), value: asBool(license['auto_renew']) ? 'Yes' : 'No'),
            ],
          ),
          if (fmtText(license['notes'], '').isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(fmtText(license['notes']), style: theme.textTheme.bodySmall),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!cancelled) ...[
                AppButton(
                  label: context.t('admin.extend_license'),
                  variant: AppButtonVariant.secondary,
                  onPressed: working ? null : onExtend,
                ),
                AppButton(
                  label: context.t('admin.renew_license'),
                  variant: AppButtonVariant.secondary,
                  onPressed: working ? null : onRenew,
                ),
                AppButton(
                  label: context.t('admin.change_plan'),
                  variant: AppButtonVariant.secondary,
                  onPressed: working ? null : onChangePlan,
                ),
                AppButton(
                  label: context.t('common.edit'),
                  variant: AppButtonVariant.secondary,
                  onPressed: working ? null : onEdit,
                ),
                if (!suspended)
                  AppButton(
                    label: context.t('admin.suspend_license'),
                    variant: AppButtonVariant.secondary,
                    onPressed: working ? null : onSuspend,
                  )
                else
                  AppButton(
                    label: context.t('admin.reactivate_license'),
                    variant: AppButtonVariant.secondary,
                    onPressed: working ? null : onReactivate,
                  ),
                AppButton(
                  label: context.t('admin.cancel_license'),
                  variant: AppButtonVariant.secondary,
                  tone: AppButtonTone.danger,
                  onPressed: working ? null : onCancel,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _MetaText extends StatelessWidget {
  const _MetaText({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: theme.textTheme.bodySmall),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
      ],
    );
  }
}

class _DeleteTenantDialog extends StatefulWidget {
  const _DeleteTenantDialog({required this.tenantName});

  final String tenantName;

  @override
  State<_DeleteTenantDialog> createState() => _DeleteTenantDialogState();
}

class _DeleteTenantDialogState extends State<_DeleteTenantDialog> {
  final _confirm = TextEditingController();
  final _reason = TextEditingController();

  @override
  void dispose() {
    _confirm.dispose();
    _reason.dispose();
    super.dispose();
  }

  bool get _valid => _confirm.text.trim() == widget.tenantName && _reason.text.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.radiusLg)),
      title: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: scheme.error),
          const SizedBox(width: 8),
          Expanded(child: Text(context.t('admin.delete_tenant'))),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppBanner(message: '${context.t('admin.delete_confirm')}: ${widget.tenantName}', kind: AppBannerKind.warning),
              const SizedBox(height: 14),
              AppTextField(
                label: widget.tenantName,
                controller: _confirm,
                autofocus: true,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              AppTextField(
                label: context.t('admin.reason'),
                controller: _reason,
                maxLines: 3,
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.t('common.cancel'))),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: scheme.error),
          onPressed: _valid
              ? () => Navigator.of(context).pop((confirmName: _confirm.text.trim(), reason: _reason.text.trim()))
              : null,
          child: Text(context.t('admin.delete_tenant')),
        ),
      ],
    );
  }
}
