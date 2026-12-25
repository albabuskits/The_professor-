import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:professor_design_system/professor_design_system.dart';

import 'pages/admins_page.dart';
import 'pages/audits_page.dart';
import 'pages/dashboard_page.dart';
import 'update/update_prompt.dart';
import 'pages/login_page.dart';
import 'pages/mfa_page.dart';
import 'pages/plans_page.dart';
import 'pages/shell.dart';
import 'pages/tenant_detail_page.dart';
import 'pages/tenants_page.dart';
import 'providers.dart';

class _RouterRefresh extends ChangeNotifier {
  void refresh() => notifyListeners();
}

class SuperAdminApp extends ConsumerStatefulWidget {
  const SuperAdminApp({super.key});

  @override
  ConsumerState<SuperAdminApp> createState() => _SuperAdminAppState();
}

class _SuperAdminAppState extends ConsumerState<SuperAdminApp> {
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
        final stage = ref.read(adminSessionProvider).stage;
        final location = state.uri.path;
        switch (stage) {
          case AdminStage.loading:
            return location == '/' ? null : '/';
          case AdminStage.signedOut:
            return location == '/login' ? null : '/login';
          case AdminStage.mfaChallenge:
          case AdminStage.mfaSetup:
            return location == '/mfa' ? null : '/mfa';
          case AdminStage.forbidden:
            return location == '/forbidden' ? null : '/forbidden';
          case AdminStage.authorized:
            if (location == '/' || location == '/login' || location == '/mfa' || location == '/forbidden') {
              return '/dashboard';
            }
            return null;
        }
      },
      routes: [
        GoRoute(path: '/', builder: (context, state) => const _SplashPage()),
        GoRoute(path: '/login', builder: (context, state) => const LoginPage()),
        GoRoute(path: '/mfa', builder: (context, state) => const MfaPage()),
        GoRoute(path: '/forbidden', builder: (context, state) => const ForbiddenPage()),
        GoRoute(
          path: '/dashboard',
          builder: (context, state) => AppShell(location: state.uri.path, child: const DashboardPage()),
        ),
        GoRoute(
          path: '/tenants',
          builder: (context, state) => AppShell(location: state.uri.path, child: const TenantsPage()),
        ),
        GoRoute(
          path: '/tenants/:id',
          builder: (context, state) => AppShell(
            location: state.uri.path,
            child: TenantDetailPage(tenantId: state.pathParameters['id'] ?? ''),
          ),
        ),
        GoRoute(
          path: '/plans',
          builder: (context, state) => AppShell(location: state.uri.path, child: const PlansPage()),
        ),
        GoRoute(
          path: '/admins',
          builder: (context, state) => AppShell(location: state.uri.path, child: const AdminsPage()),
        ),
        GoRoute(
          path: '/audits',
          builder: (context, state) => AppShell(location: state.uri.path, child: const AuditsPage()),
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
    ref.listen<AdminSessionState>(adminSessionProvider, (_, __) => _refresh.refresh());
    final prefs = ref.watch(uiPrefsProvider);
    final locale = Locale(prefs.language);
    return MaterialApp.router(
      title: 'The Professor — Super Admin',
      debugShowCheckedModeBanner: false,
      routerConfig: _router,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: prefs.themeMode,
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) => Directionality(
        textDirection: prefs.language == 'ar' ? TextDirection.rtl : TextDirection.ltr,
        child: child ?? const SizedBox.shrink(),
      ),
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
