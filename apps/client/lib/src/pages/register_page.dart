import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../providers.dart';
import 'auth_scaffold.dart';

class RegisterPage extends ConsumerStatefulWidget {
  const RegisterPage({super.key});

  @override
  ConsumerState<RegisterPage> createState() => _RegisterPageState();
}

class _RegisterPageState extends ConsumerState<RegisterPage> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  String? _notice;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    setState(() => _notice = null);
    final result = await ref.read(clientSessionProvider.notifier).signUp(
          email: _email.text,
          password: _password.text,
          fullName: _name.text,
        );
    if (!mounted || result == null) return;
    if (result.requiresEmailConfirmation) {
      setState(() => _notice = context.t('auth.email_unconfirmed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(clientSessionProvider);
    final theme = Theme.of(context);
    return AuthScaffold(
      child: AppCard(
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(context.t('auth.register'), style: theme.textTheme.headlineSmall),
              const SizedBox(height: 6),
              Text(
                context.t('auth.onboarding_subtitle'),
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 20),
              if (session.error != null) ...[
                AppBanner(message: session.error!, kind: AppBannerKind.error),
                const SizedBox(height: 14),
              ],
              if (_notice != null) ...[
                AppBanner(message: _notice!, kind: AppBannerKind.info),
                const SizedBox(height: 14),
              ],
              AppTextField(
                label: context.t('auth.full_name'),
                controller: _name,
                prefixIcon: Icons.person_outline_rounded,
                textInputAction: TextInputAction.next,
                enabled: !session.busy,
                validator: (value) {
                  if ((value ?? '').trim().isEmpty) return context.t('common.required');
                  return null;
                },
              ),
              const SizedBox(height: 12),
              AppTextField(
                label: context.t('auth.email'),
                controller: _email,
                prefixIcon: Icons.alternate_email_rounded,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                enabled: !session.busy,
                validator: (value) {
                  final text = (value ?? '').trim();
                  if (text.isEmpty) return context.t('common.required');
                  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(text)) {
                    return context.t('auth.invalid_email');
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              AppTextField(
                label: context.t('auth.password'),
                controller: _password,
                obscure: true,
                prefixIcon: Icons.lock_outline_rounded,
                textInputAction: TextInputAction.next,
                enabled: !session.busy,
                validator: (value) {
                  if (value == null || value.isEmpty) return context.t('common.required');
                  if (value.length < 8) return context.t('auth.password_short');
                  return null;
                },
              ),
              const SizedBox(height: 12),
              AppTextField(
                label: context.t('auth.confirm_password'),
                controller: _confirm,
                obscure: true,
                prefixIcon: Icons.lock_reset_rounded,
                textInputAction: TextInputAction.done,
                enabled: !session.busy,
                onSubmitted: (_) => _submit(),
                validator: (value) {
                  if (value == null || value.isEmpty) return context.t('common.required');
                  if (value != _password.text) return context.t('auth.password_mismatch');
                  return null;
                },
              ),
              const SizedBox(height: 18),
              AppButton(
                label: session.busy ? context.t('common.loading') : context.t('auth.sign_up'),
                icon: Icons.person_add_alt_1_rounded,
                expanded: true,
                loading: session.busy,
                onPressed: session.busy ? null : _submit,
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(context.t('auth.have_account')),
                  TextButton(
                    onPressed: session.busy ? null : () => context.go('/login'),
                    child: Text(context.t('auth.login')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
