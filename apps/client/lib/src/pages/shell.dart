import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../providers.dart';

class _Destination {
  const _Destination(this.path, this.icon, this.labelKey, {this.mobilePrimary = false});

  final String path;
  final IconData icon;
  final String labelKey;
  final bool mobilePrimary;
}

const List<_Destination> _destinations = [
  _Destination('/dashboard', Icons.dashboard_rounded, 'nav.dashboard', mobilePrimary: true),
  _Destination('/finance', Icons.account_balance_wallet_rounded, 'nav.finance', mobilePrimary: true),
  _Destination('/accounting', Icons.menu_book_rounded, 'nav.accounting', mobilePrimary: true),
  _Destination('/pos', Icons.point_of_sale_rounded, 'nav.pos', mobilePrimary: true),
  _Destination('/sales', Icons.receipt_long_rounded, 'nav.sales', mobilePrimary: true),
  _Destination('/purchases', Icons.storefront_rounded, 'nav.purchases'),
  _Destination('/inventory', Icons.warehouse_rounded, 'nav.inventory', mobilePrimary: true),
  _Destination('/customers', Icons.people_alt_rounded, 'nav.customers'),
  _Destination('/suppliers', Icons.local_shipping_rounded, 'nav.suppliers'),
  _Destination('/reports', Icons.bar_chart_rounded, 'nav.reports', mobilePrimary: true),
  _Destination('/team', Icons.groups_rounded, 'nav.team'),
  _Destination('/sync', Icons.cloud_sync_rounded, 'nav.sync'),
  _Destination('/settings', Icons.settings_rounded, 'nav.settings'),
];

int _selectedIndex(String location) {
  for (var i = 0; i < _destinations.length; i++) {
    if (location == _destinations[i].path || location.startsWith('${_destinations[i].path}/')) return i;
  }
  return 0;
}

class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final index = _selectedIndex(location);
    final wide = MediaQuery.sizeOf(context).width >= 960;
    final session = ref.watch(clientSessionProvider);
    final title = context.t(_destinations[index].labelKey);
    final accessBlocked = session.tenant != null && session.accessMode != 'full';

    final body = Column(
      children: [
        if (accessBlocked)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: AppBanner(
              message: context.t(session.accessMode == 'read_only' ? 'settings.read_only' : 'settings.blocked'),
              kind: AppBannerKind.warning,
            ),
          ),
        Expanded(child: child),
      ],
    );

    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            _Sidebar(index: index, onSelect: (i) => context.go(_destinations[i].path)),
            VerticalDivider(width: 1, color: Theme.of(context).colorScheme.outlineVariant),
            Expanded(
              child: Column(
                children: [
                  _TopBar(title: title),
                  Expanded(child: body),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final primary = _destinations.where((d) => d.mobilePrimary).toList(growable: false);
    final primaryIndex = primary.indexWhere((d) => d.path == _destinations[index].path);
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 4,
        title: Row(
          children: [
            const AppBrandMark(compact: true),
            const SizedBox(width: 10),
            Flexible(child: Text(title, overflow: TextOverflow.ellipsis)),
          ],
        ),
        actions: const [_BarActions(compact: true)],
      ),
      drawer: _AppDrawer(index: index, onSelect: (i) {
        Navigator.of(context).maybePop();
        context.go(_destinations[i].path);
      }),
      body: body,
      bottomNavigationBar: NavigationBar(
        selectedIndex: primaryIndex < 0 ? 0 : primaryIndex,
        onDestinationSelected: (i) => context.go(primary[i].path),
        destinations: [
          for (final d in primary)
            NavigationDestination(icon: Icon(d.icon), label: context.t(d.labelKey)),
        ],
      ),
    );
  }
}

class _Sidebar extends ConsumerWidget {
  const _Sidebar({required this.index, required this.onSelect});

  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final prefs = ref.watch(uiPrefsProvider);
    final session = ref.watch(clientSessionProvider);
    final tenant = session.tenant;
    return Container(
      width: 258,
      color: theme.colorScheme.surface,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 20, 18, 10),
            child: const AppBrandMark(),
          ),
          if (tenant != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => context.go('/tenants'),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.apartment_rounded, size: 20, color: theme.colorScheme.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tenant.tenantName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              tenant.localizedRoleName(prefs.language == 'ar'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.swap_horiz_rounded, size: 18, color: theme.colorScheme.onSurfaceVariant),
                    ],
                  ),
                ),
              ),
            ),
          const SizedBox(height: 10),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              itemCount: _destinations.length,
              separatorBuilder: (_, __) => const SizedBox(height: 3),
              itemBuilder: (context, i) => _SidebarItem(
                destination: _destinations[i],
                selected: i == index,
                onTap: () => onSelect(i),
              ),
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    session.user?.email ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                IconButton(
                  tooltip: context.t('auth.logout'),
                  onPressed: () => ref.read(clientSessionProvider.notifier).signOut(),
                  icon: const Icon(Icons.logout_rounded, size: 20),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AppDrawer extends ConsumerWidget {
  const _AppDrawer({required this.index, required this.onSelect});

  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(clientSessionProvider);
    final tenant = session.tenant;
    return Drawer(
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
              child: const AppBrandMark(),
            ),
            if (tenant != null)
              ListTile(
                leading: const Icon(Icons.apartment_rounded),
                title: Text(tenant.tenantName, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(tenant.baseCurrency),
                trailing: const Icon(Icons.swap_horiz_rounded),
                onTap: () {
                  Navigator.of(context).maybePop();
                  context.go('/tenants');
                },
              ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 6),
                children: [
                  for (var i = 0; i < _destinations.length; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                      child: _SidebarItem(
                        destination: _destinations[i],
                        selected: i == index,
                        onTap: () => onSelect(i),
                      ),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.logout_rounded),
              title: Text(context.t('auth.logout')),
              onTap: () {
                Navigator.of(context).maybePop();
                ref.read(clientSessionProvider.notifier).signOut();
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({required this.destination, required this.selected, required this.onTap});

  final _Destination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected ? scheme.primary.withAlpha(24) : Colors.transparent,
      borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            children: [
              Icon(destination.icon, size: 20, color: selected ? scheme.primary : scheme.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  context.t(destination.labelKey),
                  style: TextStyle(
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? scheme.primary : scheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(
        children: [
          Expanded(child: Text(title, style: Theme.of(context).textTheme.titleLarge, overflow: TextOverflow.ellipsis)),
          const _BarActions(),
        ],
      ),
    );
  }
}

class _BarActions extends ConsumerWidget {
  const _BarActions({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(uiPrefsProvider);
    final session = ref.watch(clientSessionProvider);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (compact)
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: (value) {
              if (value == 'signout') ref.read(clientSessionProvider.notifier).signOut();
            },
            itemBuilder: (ctx) => [
              PopupMenuItem<String>(enabled: false, child: Text(session.user?.email ?? '')),
              PopupMenuItem<String>(
                value: 'signout',
                child: Row(
                  children: [
                    const Icon(Icons.logout_rounded, size: 18),
                    const SizedBox(width: 8),
                    Text(ctx.t('auth.logout')),
                  ],
                ),
              ),
            ],
          )
        else ...[
          IconButton(
            tooltip: context.t('common.language'),
            onPressed: () => ref.read(uiPrefsProvider.notifier).toggleLanguage(),
            icon: Text(
              prefs.language == 'ar' ? 'EN' : 'ع',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
            ),
          ),
          IconButton(
            tooltip: context.t('common.theme'),
            onPressed: () => ref.read(uiPrefsProvider.notifier).toggleTheme(Theme.of(context).brightness),
            icon: Icon(Theme.of(context).brightness == Brightness.dark ? Icons.light_mode_rounded : Icons.dark_mode_rounded),
          ),
          IconButton(
            tooltip: context.t('auth.logout'),
            onPressed: session.busy ? null : () => ref.read(clientSessionProvider.notifier).signOut(),
            icon: const Icon(Icons.logout_rounded),
          ),
        ],
      ],
    );
  }
}
