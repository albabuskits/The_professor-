import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../providers.dart';

class _Destination {
  const _Destination(this.path, this.icon, this.labelKey);

  final String path;
  final IconData icon;
  final String labelKey;
}

const List<_Destination> _destinations = [
  _Destination('/dashboard', Icons.dashboard_rounded, 'nav.dashboard'),
  _Destination('/tenants', Icons.apartment_rounded, 'nav.tenants'),
  _Destination('/plans', Icons.workspace_premium_rounded, 'nav.plans'),
  _Destination('/admins', Icons.admin_panel_settings_rounded, 'nav.admins'),
  _Destination('/audits', Icons.history_rounded, 'nav.audits'),
];

int _selectedIndex(String location) {
  if (location.startsWith('/tenants')) return 1;
  if (location.startsWith('/plans')) return 2;
  if (location.startsWith('/admins')) return 3;
  if (location.startsWith('/audits')) return 4;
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
    final title = context.t(_destinations[index].labelKey);
    final session = ref.watch(adminSessionProvider);

    void go(int i) => context.go(_destinations[i].path);

    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            _Sidebar(index: index, onSelect: go),
            VerticalDivider(width: 1, color: Theme.of(context).colorScheme.outlineVariant),
            Expanded(
              child: Column(
                children: [
                  _TopBar(title: title, email: session.user?.email),
                  Expanded(child: child),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            const AppBrandMark(compact: true, icon: Icons.verified_user_rounded),
            const SizedBox(width: 12),
            Flexible(child: Text(title, overflow: TextOverflow.ellipsis)),
          ],
        ),
        actions: const [_BarActions(compact: true)],
      ),
      body: child,
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: go,
        destinations: [
          for (final d in _destinations)
            NavigationDestination(icon: Icon(d.icon), label: context.t(d.labelKey)),
        ],
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.index, required this.onSelect});

  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: 252,
      color: theme.colorScheme.surface,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: AppBrandMark(icon: Icons.verified_user_rounded),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              context.t('super_admin'),
              style: theme.textTheme.labelSmall?.copyWith(letterSpacing: 1.1, color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 22),
          for (var i = 0; i < _destinations.length; i++) ...[
            _SidebarItem(
              destination: _destinations[i],
              selected: i == index,
              onTap: () => onSelect(i),
            ),
            const SizedBox(height: 4),
          ],
          const Spacer(),
          _SecureNote(),
        ],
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

class _SecureNote extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.verified_user_rounded, size: 18, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.t('admin.mfa_required'),
              style: Theme.of(context).textTheme.bodySmall,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.title, this.email});

  final String title;
  final String? email;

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
          if (email != null)
            Container(
              constraints: const BoxConstraints(maxWidth: 240),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.person_rounded, size: 16, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(email!, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelMedium),
                  ),
                ],
              ),
            ),
          const SizedBox(width: 6),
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
    final session = ref.watch(adminSessionProvider);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (compact && session.user?.email != null)
          PopupMenuButton<String>(
            tooltip: session.user!.email!,
            icon: const Icon(Icons.account_circle_rounded),
            onSelected: (value) {
              if (value == 'signout') ref.read(adminSessionProvider.notifier).signOut();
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
            onPressed: session.busy ? null : () => ref.read(adminSessionProvider.notifier).signOut(),
            icon: const Icon(Icons.logout_rounded),
          ),
        ],
      ],
    );
  }
}

class ForbiddenPage extends ConsumerWidget {
  const ForbiddenPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(adminSessionProvider);
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: AppCard(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const AppBrandMark(icon: Icons.verified_user_rounded),
                  const SizedBox(height: 24),
                  Icon(Icons.gpp_maybe_rounded, size: 52, color: Theme.of(context).colorScheme.error),
                  const SizedBox(height: 14),
                  Text(context.t('admin.forbidden'), style: Theme.of(context).textTheme.headlineSmall, textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  Text(context.t('admin.no_access'), textAlign: TextAlign.center),
                  if (session.user?.email != null) ...[
                    const SizedBox(height: 12),
                    Text(session.user!.email!, style: Theme.of(context).textTheme.labelLarge),
                  ],
                  const SizedBox(height: 22),
                  AppButton(
                    label: context.t('common.retry'),
                    icon: Icons.refresh_rounded,
                    expanded: true,
                    onPressed: () => ref.read(adminSessionProvider.notifier).recheck(),
                  ),
                  const SizedBox(height: 10),
                  AppButton(
                    label: context.t('auth.logout'),
                    variant: AppButtonVariant.secondary,
                    icon: Icons.logout_rounded,
                    expanded: true,
                    onPressed: () => ref.read(adminSessionProvider.notifier).signOut(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
