import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:professor_core/professor_core.dart';
import 'package:professor_design_system/professor_design_system.dart';

Widget wrap(Widget child, {Locale locale = const Locale('en'), ThemeMode mode = ThemeMode.light}) {
  return MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: AppTheme.light(),
    darkTheme: AppTheme.dark(),
    themeMode: mode,
    home: Scaffold(body: child),
  );
}

void main() {
  group('AppTheme', () {
    test('light and dark themes are Material 3 with brand palette', () {
      final light = AppTheme.light();
      final dark = AppTheme.dark();
      expect(light.useMaterial3, isTrue);
      expect(dark.useMaterial3, isTrue);
      expect(light.brightness, Brightness.light);
      expect(dark.brightness, Brightness.dark);
      expect(light.textTheme.bodyMedium?.fontFamily, AppTheme.fontFamily);
      expect(light.scaffoldBackgroundColor, AppColors.lightBackground);
      expect(dark.scaffoldBackgroundColor, AppColors.darkBackground);
      expect(light.textTheme.titleLarge?.fontWeight, FontWeight.w700);
    });
  });

  group('AppLocalizations', () {
    test('translates English and Arabic and interpolates params', () {
      const en = AppLocalizations(Locale('en'));
      const ar = AppLocalizations(Locale('ar'));
      expect(en.t('nav.dashboard'), 'Dashboard');
      expect(ar.t('nav.dashboard'), 'لوحة التحكم');
      expect(en.t('dashboard.welcome', params: {'name': 'Ali'}), 'Welcome, Ali');
      expect(ar.t('dashboard.welcome', params: {'name': 'علي'}), 'مرحباً، علي');
      // Falls back to English when an Arabic key is missing, then to the key.
      expect(en.t('missing.key'), 'missing.key');
      expect(ar.isArabic, isTrue);
      expect(en.isArabic, isFalse);
    });

    testWidgets('Arabic locale renders right-to-left and localizes Material', (tester) async {
      await tester.pumpWidget(wrap(Builder(builder: (context) {
        return Text(context.t('app_name'));
      }), locale: const Locale('ar')));
      expect(find.text('البروفيسور'), findsOneWidget);
      expect(Directionality.of(tester.element(find.text('البروفيسور'))), TextDirection.rtl);
      final l10n = AppLocalizations.of(tester.element(find.text('البروفيسور')));
      expect(l10n.isArabic, isTrue);
    });

    test('locale delegate supports en and ar only', () {
      const delegate = AppLocalizations.delegate;
      expect(delegate.isSupported(const Locale('en')), isTrue);
      expect(delegate.isSupported(const Locale('ar')), isTrue);
      expect(delegate.isSupported(const Locale('fr')), isFalse);
    });
  });

  group('Widgets', () {
    testWidgets('StatCard and StatGrid render values responsively', (tester) async {
      await tester.pumpWidget(wrap(
        const SingleChildScrollView(
          child: StatGrid(children: [
            StatCard(title: 'Total Sales', value: 'YER 1,250.00', icon: Icons.sell_rounded),
            StatCard(title: 'Net Profit', value: 'YER 300.00'),
            StatCard(title: 'Receivables', value: 'YER 50.00'),
          ]),
        ),
      ));
      expect(find.text('Total Sales'), findsOneWidget);
      expect(find.text('YER 1,250.00'), findsOneWidget);
      expect(find.byIcon(Icons.sell_rounded), findsOneWidget);
    });

    testWidgets('AppButton shows spinner and blocks taps while loading', (tester) async {
      var taps = 0;
      await tester.pumpWidget(wrap(Column(children: [
        AppButton(label: 'Save', onPressed: () => taps++, loading: true),
        AppButton(label: 'Confirm', onPressed: () => taps++),
      ])));
      await tester.tap(find.text('Save'));
      await tester.pump();
      expect(taps, 0);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(find.text('Confirm'));
      expect(taps, 1);
    });

    testWidgets('AppTextField validates and toggles password visibility', (tester) async {
      final formKey = GlobalKey<FormState>();
      await tester.pumpWidget(wrap(Form(
        key: formKey,
        child: AppTextField(
          label: 'Password',
          obscure: true,
          validator: (v) => (v == null || v.isEmpty) ? 'required' : null,
        ),
      )));
      expect(formKey.currentState!.validate(), isFalse);
      await tester.pump();
      expect(find.text('required'), findsOneWidget);
      expect(tester.widget<EditableText>(find.byType(EditableText)).obscureText, isTrue);
      await tester.tap(find.byType(IconButton));
      await tester.pump();
      expect(tester.widget<EditableText>(find.byType(EditableText)).obscureText, isFalse);
    });

    testWidgets('StatusBadge localizes known statuses', (tester) async {
      await tester.pumpWidget(wrap(const Row(children: [
        StatusBadge(status: 'paid', labelKeyPrefix: 'sales.status'),
        StatusBadge(status: 'suspended', labelKeyPrefix: 'admin.tenant_status'),
        StatusBadge(status: 'custom_state'),
      ])));
      expect(find.text('Paid'), findsOneWidget);
      expect(find.text('Suspended'), findsOneWidget);
      expect(find.text('custom_state'), findsOneWidget);
    });

    testWidgets('MoneyText formats exact amounts with currency', (tester) async {
      await tester.pumpWidget(wrap(const MoneyText('1234.5', currency: Currency.usd)));
      expect(find.text('\$ 1,234.50'), findsOneWidget);
      await tester.pumpWidget(wrap(const MoneyText('1234.5', currency: Currency.yer), locale: const Locale('ar')));
      expect(find.text('1,235 ﷼'), findsOneWidget);
    });

    testWidgets('AppEmptyView and AppErrorView show messages and retry', (tester) async {
      var retried = false;
      await tester.pumpWidget(wrap(Column(children: [
        const AppEmptyView(title: 'No records yet'),
        AppErrorView(message: 'network down', onRetry: () => retried = true),
      ])));
      expect(find.text('No records yet'), findsOneWidget);
      expect(find.text('network down'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      expect(retried, isTrue);
    });

    testWidgets('showConfirmDialog returns true on confirm and false on cancel', (tester) async {
      bool? result;
      await tester.pumpWidget(wrap(Builder(builder: (context) {
        return Center(
          child: AppButton(
            label: 'Open',
            onPressed: () async {
              result = await showConfirmDialog(context, title: 'Delete?', message: 'Are you sure?', destructive: true);
            },
          ),
        );
      })));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Delete?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(result, isFalse);

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });
  });
}
