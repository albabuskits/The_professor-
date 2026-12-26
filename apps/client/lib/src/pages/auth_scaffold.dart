import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../providers.dart';

/// Shared premium auth layout: brand hero panel on wide screens, compact
/// header on mobile, with language and theme toggles always reachable.
class AuthScaffold extends ConsumerWidget {
  const AuthScaffold({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(uiPrefsProvider);
    final isWide = MediaQuery.sizeOf(context).width >= 980;
    final form = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (!isWide) const AppBrandMark(compact: true),
            const Spacer(),
            IconButton(
              tooltip: context.t('common.language'),
              onPressed: () => ref.read(uiPrefsProvider.notifier).toggleLanguage(),
              icon: Text(
                prefs.language == 'ar' ? 'EN' : 'ع',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
              ),
            ),
            IconButton(
              tooltip: context.t('common.theme'),
              onPressed: () => ref.read(uiPrefsProvider.notifier).toggleTheme(Theme.of(context).brightness),
              icon: Icon(Theme.of(context).brightness == Brightness.dark ? Icons.light_mode_rounded : Icons.dark_mode_rounded),
            ),
          ],
        ),
        const SizedBox(height: 12),
        child,
      ],
    );

    if (!isWide) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: form),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      body: Row(
        children: [
          const Expanded(flex: 5, child: _HeroPanel()),
          Expanded(
            flex: 4,
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(32),
                child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 430), child: form),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroPanel extends StatelessWidget {
  const _HeroPanel();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.navy, Color(0xFF16295A), AppColors.navyLight],
        ),
      ),
      padding: const EdgeInsets.all(48),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AppBrandMark(light: true),
          const Spacer(),
          Text(
            context.t('app_tagline'),
            style: const TextStyle(color: Colors.white, fontSize: 40, fontWeight: FontWeight.w800, height: 1.15),
          ),
          const SizedBox(height: 14),
          Text(
            context.t('auth.login_subtitle'),
            style: const TextStyle(color: Color(0xFFC7D2EE), fontSize: 17, height: 1.5),
          ),
          const SizedBox(height: 28),
          _heroPoint(context, Icons.account_balance_rounded, context.t('auth.feature_1')),
          _heroPoint(context, Icons.point_of_sale_rounded, context.t('auth.feature_2')),
          _heroPoint(context, Icons.cloud_sync_rounded, context.t('auth.feature_3')),
          _heroPoint(context, Icons.translate_rounded, context.t('auth.feature_4')),
          const Spacer(),
          const Text(
            'THE PROFESSOR • Business Client',
            style: TextStyle(color: Color(0xFF8EA0C9), fontSize: 12, letterSpacing: 1.2, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  Widget _heroPoint(BuildContext context, IconData icon, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.white.withAlpha(20),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: AppColors.goldSoft, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Text(text, style: const TextStyle(color: Color(0xFFDDE6FA), fontSize: 14, height: 1.4)),
            ),
          ),
        ],
      ),
    );
  }
}
