import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../providers.dart';
import 'auth_scaffold.dart';

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();

  @override
  void initState() {
    super.initState();
    _prefill();
  }

  Future<void> _prefill() async {
    try {
      final email = await ref.read(authServiceProvider).rememberedEmail();
      if (!mounted || email == null) return;
      if (_email.text.isEmpty) _email.text = email;
    } catch (_) {
      // Remembered email is a convenience only.
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    await ref.read(clientSessionProvider.notifier).signIn(
          email: _email.text,
          password: _password.text,
        );
  }

  Future<void> _forgotPassword() async {
    final email = _email.text.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      showAppSnack(context, context.t('auth.invalid_email'), kind: AppBannerKind.warning);
      return;
    }
    try {
      await ref.read(authServiceProvider).resetPassword(email);
      if (!mounted) return;
      showAppSnack(context, context.t('auth.reset_sent'), kind: AppBannerKind.success);
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, failureText(error), kind: AppBannerKind.error);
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
              Text(context.t('auth.welcome'), style: theme.textTheme.headlineSmall),
              const SizedBox(height: 6),
              Text(
                context.t('auth.login_subtitle'),
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 20),
              if (session.error != null) ...[
                AppBanner(message: session.error!, kind: AppBannerKind.error),
                const SizedBox(height: 14),
              ],
              AppTextField(
                label: context.t('auth.email'),
                controller: _email,
                hint: 'name@example.com',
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
                textInputAction: TextInputAction.done,
                enabled: !session.busy,
                onSubmitted: (_) => _submit(),
                validator: (value) {
                  if (value == null || value.isEmpty) return context.t('common.required');
                  return null;
                },
              ),
              const SizedBox(height: 6),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  onPressed: session.busy ? null : _forgotPassword,
                  child: Text(context.t('auth.forgot')),
                ),
              ),
              const SizedBox(height: 8),
              AppButton(
                label: session.busy ? context.t('common.loading') : context.t('auth.sign_in'),
                icon: Icons.login_rounded,
                expanded: true,
                loading: session.busy,
                onPressed: session.busy ? null : _submit,
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(context.t('auth.no_account')),
                  TextButton(
                    onPressed: session.busy ? null : () => context.go('/register'),
                    child: Text(context.t('auth.register')),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              AppBanner(
                message: context.t('auth.feature_3'),
                kind: AppBannerKind.info,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
