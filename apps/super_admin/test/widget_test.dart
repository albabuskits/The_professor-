import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:professor_authentication/professor_authentication.dart';
import 'package:professor_design_system/professor_design_system.dart';
import 'package:professor_super_admin/src/admin_service.dart';
import 'package:professor_super_admin/src/pages/config_missing_page.dart';
import 'package:professor_super_admin/src/pages/dashboard_page.dart';
import 'package:professor_super_admin/src/pages/login_page.dart';
import 'package:professor_super_admin/src/pages/mfa_page.dart';
import 'package:professor_super_admin/src/pages/plans_page.dart';
import 'package:professor_super_admin/src/providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'fakes.dart';

class _Harness {
  _Harness()
      : gateway = FakeAdminGateway(),
        authGateway = FakeAuthGateway(),
        store = InMemoryKvStore() {
    auth = AuthService(gateway: authGateway, store: store);
    service = AdminService(gateway: gateway, auth: auth);
  }

  final FakeAdminGateway gateway;
  final FakeAuthGateway authGateway;
  final InMemoryKvStore store;
  late final AuthService auth;
  late final AdminService service;

  List<Override> get overrides => [
        secureStoreProvider.overrideWithValue(store),
        authServiceProvider.overrideWithValue(auth),
        adminGatewayProvider.overrideWithValue(gateway),
        adminServiceProvider.overrideWithValue(service),
        supabaseClientProvider.overrideWith((ref) => throw UnimplementedError('No network in tests')),
      ];
}

Widget _app(Widget child, _Harness harness, {List<Override> extra = const []}) {
  return ProviderScope(
    overrides: [...harness.overrides, ...extra],
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.light(),
      home: Scaffold(body: child),
    ),
  );
}

Future<void> _setLargeSurface(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('LoginPage validates empty and malformed input', (tester) async {
    final harness = _Harness();
    await tester.pumpWidget(_app(const LoginPage(), harness));
    await tester.pumpAndSettle();

    expect(find.text('Platform Administration'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('This field is required'), findsNWidgets(2));
    expect(harness.authGateway.user, isNull);

    await tester.enterText(find.byType(TextFormField).at(0), 'not-an-email');
    await tester.enterText(find.byType(TextFormField).at(1), 'secret');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid email address'), findsOneWidget);
    expect(harness.authGateway.user, isNull);
  });

  testWidgets('LoginPage surfaces invalid credentials from the service', (tester) async {
    final harness = _Harness();
    harness.authGateway.signInError = AuthException(
      'Invalid login credentials',
      code: 'invalid_credentials',
      statusCode: '400',
    );
    await tester.pumpWidget(_app(const LoginPage(), harness));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), 'owner@example.com');
    await tester.enterText(find.byType(TextFormField).at(1), 'wrong-password');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    expect(find.text('Invalid email or password'), findsOneWidget);
    final container = ProviderScope.containerOf(tester.element(find.byType(LoginPage)));
    expect(container.read(adminSessionProvider).stage, AdminStage.signedOut);
    expect(container.read(adminSessionProvider).error, isNotNull);
  });

  testWidgets('LoginPage moves to MFA setup when backend requires AAL2 and no factor is enrolled', (tester) async {
    final harness = _Harness();
    harness.gateway.dashboardError = mfaRequired;
    await tester.pumpWidget(_app(const LoginPage(), harness));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), 'owner@example.com');
    await tester.enterText(find.byType(TextFormField).at(1), 'correct horse battery');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    final state = ProviderScope.containerOf(tester.element(find.byType(LoginPage))).read(adminSessionProvider);
    expect(state.stage, AdminStage.mfaSetup);
    expect(state.enrollment?.secret, 'JBSWY3DPEHPK3PXP');
    expect(state.user?.email, 'owner@example.com');
  });

  testWidgets('MfaPage shows enrollment secret and validates the six digit code', (tester) async {
    final harness = _Harness();
    harness.authGateway.user = testUser;
    harness.gateway.dashboardError = mfaRequired;
    await _setLargeSurface(tester);
    await tester.pumpWidget(_app(const MfaPage(), harness));
    await tester.pumpAndSettle();

    expect(find.text('Set up two-factor authentication'), findsOneWidget);
    expect(find.text('JBSWY3DPEHPK3PXP'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), '123');
    await tester.tap(find.widgetWithText(FilledButton, 'Enable 2FA'));
    await tester.pumpAndSettle();
    expect(find.text('Invalid or expired verification code'), findsOneWidget);
    expect(harness.authGateway.verifiedCodes, isEmpty);
  });

  testWidgets('DashboardPage renders live stats from the gateway', (tester) async {
    final harness = _Harness();
    harness.authGateway.user = testUser;
    await tester.pumpWidget(_app(const DashboardPage(), harness));
    await tester.pumpAndSettle();

    expect(find.text('Platform Overview'), findsOneWidget);
    expect(find.text('Businesses'), findsWidgets);
    expect(find.text('Alpha Trading'), findsOneWidget);
    expect(find.text('7'), findsWidgets); // total users
    expect(find.text('license.issued'), findsOneWidget);
  });

  testWidgets('PlansPage renders configured plans and opens the editor', (tester) async {
    final harness = _Harness();
    harness.authGateway.user = testUser;
    await tester.pumpWidget(_app(const PlansPage(), harness));
    await tester.pumpAndSettle();

    expect(find.text('Professional'), findsOneWidget);
    expect(find.text('pro'), findsOneWidget);
    expect(find.textContaining('49.50'), findsOneWidget);
    expect(find.textContaining('Point of Sale'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Save Plan'));
    await tester.pumpAndSettle();
    expect(find.text('Plan Code'), findsOneWidget);
    expect(find.text('Billing Cycle'), findsOneWidget);
  });

  testWidgets('ConfigMissingPage explains the missing build-time configuration', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ConfigMissingPage())));
    await tester.pumpAndSettle();
    expect(find.text('Supabase configuration required'), findsOneWidget);
    expect(find.byType(SelectableText), findsOneWidget);
  });
}
