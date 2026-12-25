import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../providers.dart';
import '../utils.dart';
import 'dialogs.dart';

class TenantsPage extends ConsumerStatefulWidget {
  const TenantsPage({super.key});

  @override
  ConsumerState<TenantsPage> createState() => _TenantsPageState();
}

class _TenantsPageState extends ConsumerState<TenantsPage> {
  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';
  String _status = '';

  static const List<String> _statusFilters = ['', 'active', 'suspended', 'cancelled'];

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      setState(() => _query = value.trim());
    });
  }

  Future<void> _updateStatus(Map<String, dynamic> tenant, String status) async {
    final id = tenant['id']?.toString() ?? '';
    final name = fmtText(tenant['name']);
    final activating = status == 'active';
    final reason = await showReasonDialog(
      context,
      title: activating ? context.t('admin.activate_tenant') : context.t('admin.suspend_tenant'),
      hint: name,
      required: !activating,
    );
    if (reason == null || !mounted) return;
    try {
      await ref.read(adminServiceProvider).updateTenantStatus(
            tenantId: id,
            status: status,
            reason: reason.isEmpty ? null : reason,
          );
      if (!mounted) return;
      showAppSnack(context, context.t('common.saved'), kind: AppBannerKind.success);
      invalidateAdminData(ref, tenantId: id);
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, failureFrom(error).message, kind: AppBannerKind.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = (search: _query, status: _status);
    final tenants = ref.watch(tenantListProvider(query));
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(tenantListProvider);
        await ref.read(tenantListProvider(query).future);
      },
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          AppPageHeader(
            title: context.t('admin.tenants'),
            subtitle: context.t('admin.tenants_subtitle'),
            actions: [
              AppButton(
                label: context.t('common.refresh'),
                icon: Icons.refresh_rounded,
                variant: AppButtonVariant.secondary,
                onPressed: () => ref.invalidate(tenantListProvider),
              ),
            ],
          ),
          const SizedBox(height: 16),
          AppCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppSearchField(
                  hint: context.t('admin.search_tenants'),
                  controller: _search,
                  onChanged: _onSearchChanged,
                  onSubmitted: (value) {
                    _debounce?.cancel();
                    setState(() => _query = value.trim());
                  },
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final status in _statusFilters)
                      AppFilterChip(
                        label: status.isEmpty ? context.t('common.all') : context.t('admin.tenant_status.$status'),
                        selected: _status == status,
                        onSelected: (_) => setState(() => _status = status),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          tenants.when(
            data: (data) {
              final items = asMapList(data['items']);
              final total = asInt(data['total'], items.length);
              if (items.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.only(top: 40),
                  child: AppEmptyView(
                    title: context.t('admin.no_tenants'),
                    icon: Icons.business_rounded,
                    action: (_query.isNotEmpty || _status.isNotEmpty)
                        ? TextButton(
                            onPressed: () {
                              _search.clear();
                              setState(() {
                                _query = '';
                                _status = '';
                              });
                            },
                            child: Text(context.t('common.reset')),
                          )
                        : null,
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8, left: 4, right: 4),
                    child: Text(
                      '${context.t('common.total')}: $total',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  for (final tenant in items) ...[
                    _TenantCard(
                      tenant: tenant,
                      onOpen: () {
                        final id = tenant['id']?.toString();
                        if (id != null) context.go('/tenants/$id');
                      },
                      onSuspend: tenant['status'] == 'suspended' ? null : () => _updateStatus(tenant, 'suspended'),
                      onActivate: tenant['status'] == 'active' ? null : () => _updateStatus(tenant, 'active'),
                    ),
                    const SizedBox(height: 10),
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
                onRetry: () => ref.invalidate(tenantListProvider),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TenantCard extends StatelessWidget {
  const _TenantCard({
    required this.tenant,
    required this.onOpen,
    this.onSuspend,
    this.onActivate,
  });

  final Map<String, dynamic> tenant;
  final VoidCallback onOpen;
  final VoidCallback? onSuspend;
  final VoidCallback? onActivate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ent = asMap(tenant['entitlements']);
    final status = fmtText(tenant['status'], 'active');
    final licStatus = ent['effective_status']?.toString();
    return AppCard(
      onTap: onOpen,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: theme.colorScheme.primary.withAlpha(24),
                child: Text(
                  fmtText(tenant['name'], '?').characters.first.toUpperCase(),
                  style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w800, fontSize: 18),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      fmtText(tenant['name']),
                      style: theme.textTheme.titleMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${fmtText(tenant['slug'])} • ${fmtText(tenant['contact_email'] ?? tenant['email'])}',
                      style: theme.textTheme.bodySmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                alignment: WrapAlignment.end,
                children: [
                  StatusBadge(status: status, labelKeyPrefix: 'admin.tenant_status'),
                  if (licStatus != null) StatusBadge(status: licStatus, labelKeyPrefix: 'admin.license_status'),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              _Meta(icon: Icons.workspace_premium_rounded, text: fmtText(ent['plan_code'] ?? ent['plan_name'])),
              _Meta(icon: Icons.people_alt_rounded, text: '${context.t('admin.members')}: ${asInt(tenant['member_count'])}'),
              _Meta(
                icon: Icons.event_rounded,
                text: '${context.t('admin.expires_at')}: ${fmtDate(ent['expires_at'])}',
              ),
              _Meta(icon: Icons.public_rounded, text: '${fmtText(tenant['base_currency'])} • ${fmtText(tenant['country_code'])}'),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              TextButton.icon(
                onPressed: onOpen,
                icon: const Icon(Icons.open_in_new_rounded, size: 17),
                label: Text(context.t('common.details')),
              ),
              const Spacer(),
              if (onActivate != null)
                TextButton.icon(
                  onPressed: onActivate,
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text(context.t('admin.activate_tenant')),
                ),
              if (onSuspend != null)
                TextButton.icon(
                  onPressed: onSuspend,
                  style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
                  icon: const Icon(Icons.pause_rounded, size: 18),
                  label: Text(context.t('admin.suspend_tenant')),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 5),
        Text(text, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color)),
      ],
    );
  }
}
