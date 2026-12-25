import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../providers.dart';
import 'auth_scaffold.dart';

/// TOTP step-up (AAL2) and first-time authenticator enrollment.
class MfaPage extends ConsumerStatefulWidget {
  const MfaPage({super.key});

  @override
  ConsumerState<MfaPage> createState() => _MfaPageState();
}

class _MfaPageState extends ConsumerState<MfaPage> {
  final _formKey = GlobalKey<FormState>();
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit(bool setup) async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    final notifier = ref.read(adminSessionProvider.notifier);
    if (setup) {
      await notifier.confirmSetup(_code.text);
    } else {
      await notifier.verifyMfa(_code.text);
    }
    if (!mounted) return;
    if (ref.read(adminSessionProvider).stage == AdminStage.mfaChallenge && ref.read(adminSessionProvider).error == null) {
      _code.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(adminSessionProvider);
    final theme = Theme.of(context);
    final setup = session.stage == AdminStage.mfaSetup;
    final enrollment = session.enrollment;
    return AuthScaffold(
      child: AppCard(
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary.withAlpha(24),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.shield_rounded, color: theme.colorScheme.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      setup ? context.t('auth.mfa_setup') : context.t('auth.mfa_title'),
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                setup ? context.t('admin.mfa_required') : context.t('auth.mfa_subtitle'),
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              if (session.user?.email != null) ...[
                const SizedBox(height: 8),
                InfoRow(label: context.t('auth.email'), value: session.user!.email!, icon: Icons.alternate_email_rounded),
              ],
              const SizedBox(height: 16),
              if (session.error != null) ...[
                AppBanner(message: session.error!, kind: AppBannerKind.error),
                const SizedBox(height: 14),
              ],
              if (setup) ...[
                if (enrollment == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else ...[
                  Text(context.t('auth.mfa_secret'), style: theme.textTheme.labelLarge),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                      border: Border.all(color: theme.colorScheme.outlineVariant),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: SelectableText(
                            enrollment.secret,
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(fontFamily: 'monospace', fontSize: 16, fontWeight: FontWeight.w700, letterSpacing: 1.2),
                          ),
                        ),
                        IconButton(
                          tooltip: context.t('common.copy'),
                          icon: const Icon(Icons.copy_rounded, size: 20),
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(text: enrollment.secret));
                            if (!context.mounted) return;
                            showAppSnack(context, context.t('common.copied'), kind: AppBannerKind.success);
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'otpauth://totp/The%20Professor:${session.user?.email ?? 'admin'}?secret=${enrollment.secret}&issuer=The%20Professor',
                    style: theme.textTheme.bodySmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 16),
                ],
              ] else if (session.factors.isNotEmpty) ...[
                InfoRow(
                  label: context.t('auth.mfa_title'),
                  value: session.factors.first.label,
                  icon: Icons.phonelink_lock_rounded,
                ),
                const SizedBox(height: 14),
              ],
              AppTextField(
                label: context.t('auth.mfa_code'),
                controller: _code,
                prefixIcon: Icons.pin_rounded,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                enabled: !session.busy && (!setup || enrollment != null),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9\s]'))],
                onSubmitted: (_) => _submit(setup),
                validator: (value) {
                  final digits = (value ?? '').replaceAll(RegExp(r'\s+'), '');
                  if (!RegExp(r'^\d{6}$').hasMatch(digits)) return context.t('auth.mfa_invalid');
                  return null;
                },
              ),
              const SizedBox(height: 16),
              AppButton(
                label: setup ? context.t('auth.mfa_enable') : context.t('auth.mfa_verify'),
                icon: Icons.verified_user_rounded,
                expanded: true,
                loading: session.busy,
                onPressed: session.busy || (setup && enrollment == null) ? null : () => _submit(setup),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (setup)
                    TextButton(
                      onPressed: session.busy ? null : () => ref.read(adminSessionProvider.notifier).restartSetup(),
                      child: Text(context.t('common.reset')),
                    )
                  else
                    const SizedBox.shrink(),
                  TextButton(
                    onPressed: session.busy ? null : () => ref.read(adminSessionProvider.notifier).signOut(),
                    child: Text(context.t('auth.logout')),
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
