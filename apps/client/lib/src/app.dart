import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:professor_design_system/professor_design_system.dart';

import 'pages/accounting_page.dart';
import 'pages/dashboard_page.dart';
import 'pages/finance_page.dart';
import 'pages/inventory_page.dart';
import 'pages/login_page.dart';
import 'pages/parties_page.dart';
import 'pages/pos_page.dart';
import 'pages/purchases_page.dart';
import 'pages/register_page.dart';
import 'pages/reports_page.dart';
import 'pages/sales_page.dart';
import 'pages/settings_page.dart';
import 'pages/shell.dart';
import 'pages/sync_page.dart';
import 'pages/team_page.dart';
import 'pages/tenants_page.dart';
import 'providers.dart';
import 'update/update_prompt.dart';

class _RouterRefresh extends ChangeNotifier {
  void refresh() => notifyListeners();
}

/// Root widget of the client app: bilingual Material 3 shell with auth gate,
/// tenant onboarding and tenant-scoped feature routes.
class ProfessorClientApp extends ConsumerStatefulWidget {
  const ProfessorClientApp({super.key});

  @override
  ConsumerState<ProfessorClientApp> createState() => _ProfessorClientAppState();
}

class _ProfessorClientAppState extends ConsumerState<ProfessorClientApp> {
  late final _RouterRefresh _refresh;
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    _refresh = _RouterRefresh();
    _router = GoRouter(
      initialLocation: '/',
      refreshListenable: _refresh,
      redirect: (context, state) {
        final session = ref.read(clientSessionProvider);
        final location = state.uri.path;
        switch (session.stage) {
          case ClientStage.loading:
            return location == '/' ? null : '/';
          case ClientStage.signedOut:
            return location == '/login' || location == '/register' ? null : '/login';
          case ClientStage.chooseTenant:
            return location == '/tenants' ? null : '/tenants';
          case ClientStage.ready:
            if (location == '/' || location == '/login' || location == '/register') {
              return '/dashboard';
            }
            return null;
        }
      },
      routes: [
        GoRoute(path: '/', builder: (context, state) => const _SplashPage()),
        GoRoute(path: '/login', builder: (context, state) => const LoginPage()),
        GoRoute(path: '/register', builder: (context, state) => const RegisterPage()),
        GoRoute(path: '/tenants', builder: (context, state) => const TenantsPage()),
        GoRoute(
          path: '/dashboard',
          builder: (context, state) => AppShell(location: state.uri.path, child: const DashboardPage()),
        ),
        GoRoute(
          path: '/pos',
          builder: (context, state) => AppShell(location: state.uri.path, child: const PosPage()),
        ),
        GoRoute(
          path: '/sales',
          builder: (context, state) => AppShell(location: state.uri.path, child: const SalesPage()),
        ),
        GoRoute(
          path: '/purchases',
          builder: (context, state) => AppShell(location: state.uri.path, child: const PurchasesPage()),
        ),
        GoRoute(
          path: '/inventory',
          builder: (context, state) => AppShell(location: state.uri.path, child: const InventoryPage()),
        ),
        GoRoute(
          path: '/customers',
          builder: (context, state) => AppShell(location: state.uri.path, child: const CustomersPage()),
        ),
        GoRoute(
          path: '/suppliers',
          builder: (context, state) => AppShell(location: state.uri.path, child: const SuppliersPage()),
        ),
        GoRoute(
          path: '/finance',
          builder: (context, state) => AppShell(location: state.uri.path, child: const FinancePage()),
        ),
        GoRoute(
          path: '/accounting',
          builder: (context, state) => AppShell(location: state.uri.path, child: const AccountingPage()),
        ),
        GoRoute(
          path: '/reports',
          builder: (context, state) => AppShell(location: state.uri.path, child: const ReportsPage()),
        ),
        GoRoute(
          path: '/team',
          builder: (context, state) => AppShell(location: state.uri.path, child: const TeamPage()),
        ),
        GoRoute(
          path: '/sync',
          builder: (context, state) => AppShell(location: state.uri.path, child: const SyncPage()),
        ),
        GoRoute(
          path: '/settings',
          builder: (context, state) => AppShell(location: state.uri.path, child: const SettingsPage()),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _router.dispose();
    _refresh.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<ClientSessionState>(clientSessionProvider, (_, __) => _refresh.refresh());
    final prefs = ref.watch(uiPrefsProvider);
    return MaterialApp.router(
      title: 'The Professor — Client',
      debugShowCheckedModeBanner: false,
      routerConfig: _router,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: prefs.themeMode,
      locale: Locale(prefs.language),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
    );
  }
}

class _SplashPage extends StatelessWidget {
  const _SplashPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: const [
          Center(child: AppLoadingView()),
          UpdatePromptWidget(),
        ],
      ),
    );
  }
}
