import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../providers.dart';
import '../utils.dart';

class DashboardPage extends ConsumerWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(dashboardStatsProvider);
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(dashboardStatsProvider);
        await ref.read(dashboardStatsProvider.future);
      },
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          AppPageHeader(
            title: context.t('admin.dashboard'),
            subtitle: context.t('app_name'),
            actions: [
              AppButton(
                label: context.t('common.refresh'),
                icon: Icons.refresh_rounded,
                variant: AppButtonVariant.secondary,
                onPressed: () => ref.invalidate(dashboardStatsProvider),
              ),
            ],
          ),
          const SizedBox(height: 18),
          stats.when(
            data: (data) => _DashboardBody(stats: data),
            loading: () => const Padding(
              padding: EdgeInsets.only(top: 80),
              child: AppLoadingView(),
            ),
            error: (error, _) => Padding(
              padding: const EdgeInsets.only(top: 60),
              child: AppErrorView(
                message: failureFrom(error).message,
                onRetry: () => ref.invalidate(dashboardStatsProvider),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DashboardBody extends StatelessWidget {
  const _DashboardBody({required this.stats});

  final Map<String, dynamic> stats;

  @override
  Widget build(BuildContext context) {
    final revenue = asMap(stats['subscription_revenue_monthly']);
    final recentTenants = asMapList(stats['recent_tenants']);
    final recentActivity = asMapList(stats['recent_admin_activity']);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StatGrid(
          children: [
            StatCard(
              title: context.t('admin.total_tenants'),
              value: '${asInt(stats['total_businesses'])}',
              icon: Icons.business_rounded,
              accent: AppColors.indigo,
              subtitle: '${context.t('admin.active_tenants')}: ${asInt(stats['active_businesses'])}',
            ),
            StatCard(
              title: context.t('admin.active_licenses'),
              value: '${asInt(stats['active_subscriptions'])}',
              icon: Icons.verified_rounded,
              accent: AppColors.success,
              subtitle: '+${asInt(stats['new_businesses_30d'])} / 30d',
            ),
            StatCard(
              title: context.t('admin.trial_tenants'),
              value: '${asInt(stats['trial_accounts'])}',
              icon: Icons.hourglass_top_rounded,
              accent: AppColors.warning,
            ),
            StatCard(
              title: context.t('admin.suspended_tenants'),
              value: '${asInt(stats['suspended_businesses'])}',
              icon: Icons.pause_circle_rounded,
              accent: AppColors.danger,
            ),
            StatCard(
              title: context.t('admin.expiring_soon'),
              value: '${asInt(stats['expiring_soon'])}',
              icon: Icons.timer_rounded,
              accent: AppColors.warning,
              subtitle: context.t('admin.expired_licenses') + ': ${asInt(stats['expired_subscriptions'])}',
            ),
            StatCard(
              title: context.t('admin.total_users'),
              value: '${asInt(stats['total_users'])}',
              icon: Icons.group_rounded,
              accent: AppColors.info,
              subtitle: '+${asInt(stats['new_users_30d'])} / 30d',
            ),
          ],
        ),
        const SizedBox(height: 20),
        LayoutBuilder(builder: (context, constraints) {
          final wide = constraints.maxWidth >= 900;
          final revenueCard = _RevenueCard(revenue: revenue);
          final activityCard = _RecentActivityCard(items: recentActivity);
          if (wide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: revenueCard),
                const SizedBox(width: 16),
                Expanded(flex: 2, child: activityCard),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              activityCard,
              const SizedBox(height: 16),
              revenueCard,
            ],
          );
        }),
        const SizedBox(height: 20),
        AppCard(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionHeader(
                title: context.t('admin.tenants'),
                subtitle: context.t('admin.tenants_subtitle'),
                padding: EdgeInsets.zero,
                trailing: TextButton(
                  onPressed: () => context.go('/tenants'),
                  child: Text(context.t('common.view')),
                ),
              ),
              const SizedBox(height: 8),
              if (recentTenants.isEmpty)
                AppEmptyView(title: context.t('admin.no_tenants'), icon: Icons.business_rounded)
              else
                for (var i = 0; i < recentTenants.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  _RecentTenantRow(tenant: recentTenants[i]),
                ],
            ],
          ),
        ),
      ],
    );
  }
}

class _RevenueCard extends StatelessWidget {
  const _RevenueCard({required this.revenue});

  final Map<String, dynamic> revenue;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(context.t('admin.mrr'), style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          if (revenue.isEmpty)
            Text(context.t('common.no_data'), style: Theme.of(context).textTheme.bodyMedium)
          else
            for (final entry in revenue.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: InfoRow(
                  label: entry.key,
                  value: fmtNumber(asDouble(entry.value)),
                  icon: Icons.payments_rounded,
                ),
              ),
          const SizedBox(height: 4),
          Text(
            context.t('admin.only_billing'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _RecentActivityCard extends StatelessWidget {
  const _RecentActivityCard({required this.items});

  final List<Map<String, dynamic>> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeader(
            title: context.t('admin.audit_logs'),
            subtitle: context.t('admin.audit_subtitle'),
            padding: EdgeInsets.zero,
          ),
          const SizedBox(height: 6),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(context.t('admin.no_audits'), textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
            )
          else
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary.withAlpha(22),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Icon(Icons.history_rounded, size: 16, color: theme.colorScheme.primary),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(fmtText(items[i]['action']), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                          const SizedBox(height: 2),
                          Text(
                            '${fmtText(items[i]['admin_name'])} • ${fmtDateTime(items[i]['created_at'])}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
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

class _RecentTenantRow extends StatelessWidget {
  const _RecentTenantRow({required this.tenant});

  final Map<String, dynamic> tenant;

  @override
  Widget build(BuildContext context) {
    final id = tenant['id']?.toString();
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
      onTap: id == null ? null : () => context.go('/tenants/$id'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: theme.colorScheme.primary.withAlpha(24),
              child: Text(
                fmtText(tenant['name'], '?').characters.first.toUpperCase(),
                style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(fmtText(tenant['name']), style: const TextStyle(fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis),
                  Text(
                    '${fmtText(tenant['slug'])} • ${fmtText(tenant['plan_code'])}',
                    style: theme.textTheme.bodySmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Wrap(
              spacing: 6,
              children: [
                StatusBadge(status: fmtText(tenant['status'], 'active'), labelKeyPrefix: 'admin.tenant_status'),
                if (tenant['license_status'] != null)
                  StatusBadge(status: fmtText(tenant['license_status']), labelKeyPrefix: 'admin.license_status'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
