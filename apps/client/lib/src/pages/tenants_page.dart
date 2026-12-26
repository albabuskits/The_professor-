import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:professor_authentication/professor_authentication.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../providers.dart';

/// Tenant chooser, pending invitations and first-business onboarding.
class TenantsPage extends ConsumerStatefulWidget {
  const TenantsPage({super.key});

  @override
  ConsumerState<TenantsPage> createState() => _TenantsPageState();
}

class _TenantsPageState extends ConsumerState<TenantsPage> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _country = TextEditingController(text: 'YE');
  final _currency = TextEditingController(text: 'YER');
  final _timezone = TextEditingController(text: 'Asia/Aden');

  @override
  void dispose() {
    _name.dispose();
    _country.dispose();
    _currency.dispose();
    _timezone.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    final created = await ref.read(clientSessionProvider.notifier).registerTenant(
          businessName: _name.text,
          countryCode: _country.text.trim().toUpperCase(),
          baseCurrency: _currency.text.trim().toUpperCase(),
          timezone: _timezone.text.trim(),
        );
    if (!mounted) return;
    if (created != null) {
      _name.clear();
      showAppSnack(context, context.t('auth.account_created'), kind: AppBannerKind.success);
      if (ref.read(clientSessionProvider).stage == ClientStage.ready) {
        context.go('/dashboard');
      }
    }
  }

  Future<void> _open(TenantMembership membership) async {
    await ref.read(clientSessionProvider.notifier).selectTenant(membership);
    if (!mounted) return;
    if (ref.read(clientSessionProvider).stage == ClientStage.ready) {
      context.go('/dashboard');
    }
  }

  Future<void> _accept(TenantMembership invitation) async {
    final accepted = await ref.read(clientSessionProvider.notifier).acceptInvitation(invitation.memberId);
    if (!mounted || !accepted) return;
    showAppSnack(context, context.t('common.success'), kind: AppBannerKind.success);
    if (ref.read(clientSessionProvider).stage == ClientStage.ready) {
      context.go('/dashboard');
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(clientSessionProvider);
    final prefs = ref.watch(uiPrefsProvider);
    final theme = Theme.of(context);
    final canGoBack = session.stage == ClientStage.ready && session.tenant != null;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const AppBrandMark(compact: true),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          context.t('tenants.title'),
                          style: theme.textTheme.titleLarge,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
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
                        onPressed: () => ref.read(uiPrefsProvider.notifier).toggleTheme(theme.brightness),
                        icon: Icon(theme.brightness == Brightness.dark ? Icons.light_mode_rounded : Icons.dark_mode_rounded),
                      ),
                      IconButton(
                        tooltip: context.t('auth.logout'),
                        onPressed: session.busy ? null : () => ref.read(clientSessionProvider.notifier).signOut(),
                        icon: const Icon(Icons.logout_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    context.t('tenants.subtitle'),
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 16),
                  if (canGoBack) ...[
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        onPressed: () => context.go('/dashboard'),
                        icon: const Icon(Icons.arrow_back_rounded, size: 18),
                        label: Text(context.t('tenants.back')),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (session.error != null) ...[
                    AppBanner(message: session.error!, kind: AppBannerKind.error),
                    const SizedBox(height: 12),
                  ],
                  if (session.memberships.isNotEmpty) ...[
                    SectionHeader(title: context.t('tenants.your_businesses')),
                    const SizedBox(height: 10),
                    for (final membership in session.memberships) ...[
                      _MembershipCard(
                        membership: membership,
                        selected: membership.tenantId == session.tenant?.tenantId,
                        busy: session.busy,
                        arabic: prefs.language == 'ar',
                        onOpen: () => _open(membership),
                      ),
                      const SizedBox(height: 10),
                    ],
                    const SizedBox(height: 12),
                  ] else ...[
                    AppBanner(message: context.t('auth.no_tenant'), kind: AppBannerKind.info),
                    const SizedBox(height: 14),
                  ],
                  if (session.invitations.isNotEmpty) ...[
                    SectionHeader(title: context.t('team.pending_invitations')),
                    const SizedBox(height: 10),
                    for (final invitation in session.invitations) ...[
                      AppCard(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: [
                            Icon(Icons.mail_outline_rounded, color: theme.colorScheme.primary),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(invitation.tenantName, style: theme.textTheme.titleMedium),
                                  const SizedBox(height: 2),
                                  Text(
                                    invitation.localizedRoleName(prefs.language == 'ar'),
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            AppButton(
                              label: context.t('team.accept'),
                              onPressed: session.busy ? null : () => _accept(invitation),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    const SizedBox(height: 12),
                  ],
                  const SizedBox(height: 8),
                  AppCard(
                    padding: const EdgeInsets.all(20),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(context.t('auth.create_business'), style: theme.textTheme.titleLarge),
                          const SizedBox(height: 4),
                          Text(
                            context.t('auth.onboarding_subtitle'),
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 16),
                          AppTextField(
                            label: context.t('auth.business_name'),
                            controller: _name,
                            prefixIcon: Icons.storefront_rounded,
                            enabled: !session.busy,
                            textInputAction: TextInputAction.next,
                            validator: (value) {
                              final text = (value ?? '').trim();
                              if (text.isEmpty) return context.t('common.required');
                              if (text.length < 2) return context.t('common.required');
                              return null;
                            },
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: AppTextField(
                                  label: context.t('auth.country'),
                                  controller: _country,
                                  prefixIcon: Icons.public_rounded,
                                  enabled: !session.busy,
                                  textInputAction: TextInputAction.next,
                                  validator: (value) {
                                    final text = (value ?? '').trim().toUpperCase();
                                    if (!RegExp(r'^[A-Z]{2}$').hasMatch(text)) {
                                      return context.t('common.required');
                                    }
                                    return null;
                                  },
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: AppTextField(
                                  label: context.t('auth.base_currency'),
                                  controller: _currency,
                                  prefixIcon: Icons.currency_exchange_rounded,
                                  enabled: !session.busy,
                                  textInputAction: TextInputAction.next,
                                  validator: (value) {
                                    final text = (value ?? '').trim().toUpperCase();
                                    if (!RegExp(r'^[A-Z]{3}$').hasMatch(text)) {
                                      return context.t('common.required');
                                    }
                                    return null;
                                  },
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          AppTextField(
                            label: context.t('auth.timezone'),
                            controller: _timezone,
                            prefixIcon: Icons.schedule_rounded,
                            enabled: !session.busy,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _create(),
                            validator: (value) {
                              if ((value ?? '').trim().isEmpty) return context.t('common.required');
                              return null;
                            },
                          ),
                          const SizedBox(height: 18),
                          AppButton(
                            label: session.busy ? context.t('common.loading') : context.t('auth.create_business'),
                            icon: Icons.add_business_rounded,
                            expanded: true,
                            loading: session.busy,
                            onPressed: session.busy ? null : _create,
                          ),
                        ],
                      ),
                    ),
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

class _MembershipCard extends StatelessWidget {
  const _MembershipCard({
    required this.membership,
    required this.selected,
    required this.busy,
    required this.arabic,
    required this.onOpen,
  });

  final TenantMembership membership;
  final bool selected;
  final bool busy;
  final bool arabic;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      padding: const EdgeInsets.all(14),
      borderColor: selected ? theme.colorScheme.primary : null,
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withAlpha(24),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(Icons.apartment_rounded, color: theme.colorScheme.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        membership.tenantName,
                        style: theme.textTheme.titleMedium,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (selected) ...[
                      const SizedBox(width: 8),
                      StatusBadge(status: 'active', label: context.t('tenants.current')),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${membership.localizedRoleName(arabic)} • ${membership.baseCurrency}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          AppButton(
            label: context.t('tenants.open'),
            variant: selected ? AppButtonVariant.secondary : AppButtonVariant.primary,
            onPressed: busy ? null : onOpen,
          ),
        ],
      ),
    );
  }
}
