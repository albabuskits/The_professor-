import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../providers.dart';
import 'common.dart';

enum _DashboardRange { today, week, month, quarter, year }

class DashboardPage extends ConsumerStatefulWidget {
  const DashboardPage({super.key});

  @override
  ConsumerState<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends ConsumerState<DashboardPage> {
  _DashboardRange _range = _DashboardRange.month;

  ({DateTime from, DateTime to}) _resolve(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    switch (_range) {
      case _DashboardRange.today:
        return (from: today, to: today);
      case _DashboardRange.week:
        return (from: today.subtract(Duration(days: today.weekday - 1)), to: today);
      case _DashboardRange.month:
        return (from: DateTime(today.year, today.month, 1), to: today);
      case _DashboardRange.quarter:
        final startMonth = ((today.month - 1) ~/ 3) * 3 + 1;
        return (from: DateTime(today.year, startMonth, 1), to: today);
      case _DashboardRange.year:
        return (from: DateTime(today.year, 1, 1), to: today);
    }
  }

  String _label(BuildContext context, _DashboardRange range) {
    switch (range) {
      case _DashboardRange.today:
        return context.t('dashboard.today');
      case _DashboardRange.week:
        return context.t('dashboard.this_week');
      case _DashboardRange.month:
        return context.t('dashboard.this_month');
      case _DashboardRange.quarter:
        return context.t('dashboard.this_quarter');
      case _DashboardRange.year:
        return context.t('dashboard.this_year');
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(clientSessionProvider);
    final prefs = ref.watch(uiPrefsProvider);
    final tenantId = session.tenantId;
    if (tenantId.isEmpty) return const SizedBox.shrink();
    final arabic = prefs.language == 'ar';
    final currency = session.currency;
    final range = _resolve(DateTime.now());
    final query = (tenantId: tenantId, from: range.from, to: range.to);
    final dashboard = ref.watch(dashboardProvider(query));

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppPageHeader(
            title: context.t('dashboard.title'),
            subtitle: context.t('dashboard.subtitle'),
            actions: [
              AppButton(
                label: context.t('common.refresh'),
                icon: Icons.refresh_rounded,
                variant: AppButtonVariant.secondary,
                onPressed: () => markTenantDataChanged(ref),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in _DashboardRange.values)
                ChoiceChip(
                  label: Text(_label(context, preset)),
                  selected: _range == preset,
                  onSelected: (_) => setState(() => _range = preset),
                ),
            ],
          ),
          if (session.error != null) ...[
            const SizedBox(height: 12),
            AppBanner(message: session.error!, kind: AppBannerKind.warning),
          ],
          const SizedBox(height: 16),
          dashboard.when(
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: 80),
              child: AppLoadingView(),
            ),
            error: (error, _) => AppErrorView(
              message: failureText(error),
              onRetry: () => markTenantDataChanged(ref),
            ),
            data: (data) {
              final recent = asListOfMaps(data['recent_transactions']);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  StatGrid(
                    children: [
                      StatCard(
                        title: context.t('dashboard.sales'),
                        value: formatMoney(data['total_sales'], currency, arabic),
                        icon: Icons.trending_up_rounded,
                        accent: AppColors.indigo,
                      ),
                      StatCard(
                        title: context.t('dashboard.purchases'),
                        value: formatMoney(data['total_purchases'], currency, arabic),
                        icon: Icons.shopping_cart_checkout_rounded,
                        accent: AppColors.info,
                      ),
                      StatCard(
                        title: context.t('dashboard.expenses'),
                        value: formatMoney(data['total_expenses'], currency, arabic),
                        icon: Icons.payments_outlined,
                        accent: AppColors.warning,
                      ),
                      StatCard(
                        title: context.t('dashboard.net_profit'),
                        value: formatMoney(data['net_profit'], currency, arabic),
                        icon: Icons.account_balance_rounded,
                        accent: AppColors.success,
                      ),
                      StatCard(
                        title: context.t('dashboard.receivables'),
                        value: formatMoney(data['outstanding_receivables'], currency, arabic),
                        icon: Icons.call_received_rounded,
                        accent: AppColors.info,
                      ),
                      StatCard(
                        title: context.t('dashboard.payables'),
                        value: formatMoney(data['outstanding_payables'], currency, arabic),
                        icon: Icons.call_made_rounded,
                        accent: AppColors.danger,
                      ),
                      StatCard(
                        title: context.t('dashboard.cash'),
                        value: formatMoney(data['cash_balance'], currency, arabic),
                        icon: Icons.wallet_rounded,
                        accent: AppColors.gold,
                      ),
                      StatCard(
                        title: context.t('dashboard.inventory_value'),
                        value: formatMoney(data['inventory_valuation'], currency, arabic),
                        icon: Icons.inventory_2_rounded,
                        accent: AppColors.navyLight,
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  AppCard(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SectionHeader(
                          title: context.t('accounting.journal'),
                          subtitle: '${context.t('common.from')} ${formatDate(range.from)} ${context.t('common.to')} ${formatDate(range.to)}',
                          trailing: StatusBadge(
                            status: 'posted',
                            label: context.t('accounting.title'),
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (recent.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 24),
                            child: AppEmptyView(
                              title: context.t('accounting.no_entries'),
                              icon: Icons.menu_book_rounded,
                            ),
                          )
                        else
                          for (final entry in recent)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(Icons.receipt_long_rounded, color: Theme.of(context).colorScheme.primary),
                              title: Text(
                                asString(entry['description'], asString(entry['entry_no'])),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '${asString(entry['entry_no'])} • ${formatDate(entry['entry_date'])}',
                              ),
                              trailing: Text(
                                formatMoney(entry['total_debit'], currency, arabic),
                                style: Theme.of(context).textTheme.labelLarge,
                              ),
                            ),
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
