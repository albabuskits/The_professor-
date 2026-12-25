import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../admin_service.dart';
import '../providers.dart';
import '../utils.dart';
import 'dialogs.dart';

class AdminsPage extends ConsumerWidget {
  const AdminsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final admins = ref.watch(adminsProvider);
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(adminsProvider);
        await ref.read(adminsProvider.future);
      },
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          AppPageHeader(
            title: context.t('admin.admins'),
            subtitle: context.t('admin.admins_subtitle'),
            actions: [
              AppButton(
                label: context.t('admin.add_admin'),
                icon: Icons.person_add_alt_1_rounded,
                onPressed: () => _openEditor(context, ref),
              ),
            ],
          ),
          const SizedBox(height: 16),
          AppBanner(message: context.t('admin.only_billing'), kind: AppBannerKind.info),
          const SizedBox(height: 14),
          admins.when(
            data: (items) {
              if (items.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.only(top: 40),
                  child: AppEmptyView(
                    title: context.t('common.no_data'),
                    icon: Icons.admin_panel_settings_rounded,
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final admin in items) ...[
                    _AdminCard(
                      admin: admin,
                      onEdit: () => _openEditor(context, ref, existing: admin),
                    ),
                    const SizedBox(height: 10),
                  ],
                ],
              );
            },
            loading: () => const Padding(
              padding: EdgeInsets.only(top: 60),
              child: AppLoadingView(),
            ),
            error: (error, _) => Padding(
              padding: const EdgeInsets.only(top: 40),
              child: AppErrorView(
                message: failureFrom(error).message,
                onRetry: () => ref.invalidate(adminsProvider),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openEditor(BuildContext context, WidgetRef ref, {Map<String, dynamic>? existing}) async {
    final result = await showAppDialog<({String email, String role, bool active, String? reason})>(
      context,
      title: existing == null ? context.t('admin.add_admin') : context.t('admin.admin_updated'),
      builder: (ctx) => _AdminEditor(existing: existing),
    );
    if (result == null || !context.mounted) return;
    try {
      await ref.read(adminServiceProvider).setPlatformAdmin(
            email: result.email,
            role: result.role,
            isActive: result.active,
            reason: result.reason,
          );
      if (!context.mounted) return;
      showAppSnack(context, context.t('admin.admin_updated'), kind: AppBannerKind.success);
      ref.invalidate(adminsProvider);
    } catch (error) {
      if (!context.mounted) return;
      showAppSnack(context, failureFrom(error).message, kind: AppBannerKind.error);
    }
  }
}

String _roleLabel(BuildContext context, String role) {
  if (AdminService.adminRoles.contains(role)) return context.t('admin.admin_role.$role');
  return role;
}

class _AdminCard extends StatelessWidget {
  const _AdminCard({required this.admin, required this.onEdit});

  final Map<String, dynamic> admin;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = asBool(admin['is_active'], true);
    final role = fmtText(admin['role'], 'support');
    final name = fmtText(admin['full_name'] ?? admin['email'], '?');
    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: theme.colorScheme.primary.withAlpha(24),
            child: Text(
              name.characters.first.toUpperCase(),
              style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(fmtText(admin['full_name'] ?? admin['email']), style: theme.textTheme.titleSmall),
                const SizedBox(height: 2),
                Text(fmtText(admin['email']), style: theme.textTheme.bodySmall, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    StatusBadge(
                      status: role,
                      label: _roleLabel(context, role),
                    ),
                    StatusBadge(
                      status: active ? 'active' : 'suspended',
                      label: active ? context.t('team.status_active') : context.t('team.status_suspended'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${context.t('admin.created')}: ${fmtDateTime(admin['created_at'])}',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          AppIconAction(
            icon: Icons.edit_rounded,
            tooltip: context.t('common.edit'),
            onPressed: onEdit,
          ),
        ],
      ),
    );
  }
}

class _AdminEditor extends StatefulWidget {
  const _AdminEditor({this.existing});

  final Map<String, dynamic>? existing;

  @override
  State<_AdminEditor> createState() => _AdminEditorState();
}

class _AdminEditorState extends State<_AdminEditor> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _email;
  late final TextEditingController _reason;
  late String _role;
  late bool _active;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _email = TextEditingController(text: fmtText(e?['email'], ''));
    _reason = TextEditingController();
    final role = fmtText(e?['role'], 'admin');
    _role = AdminService.adminRoles.contains(role) ? role : 'admin';
    _active = e == null ? true : asBool(e['is_active'], true);
  }

  @override
  void dispose() {
    _email.dispose();
    _reason.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop((
      email: _email.text.trim(),
      role: _role,
      active: _active,
      reason: _reason.text.trim().isEmpty ? null : _reason.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.existing != null;
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppBanner(
            message: context.t('admin.mfa_required'),
            kind: AppBannerKind.info,
          ),
          const SizedBox(height: 12),
          AppTextField(
            label: context.t('admin.admin_email'),
            controller: _email,
            enabled: !existing,
            keyboardType: TextInputType.emailAddress,
            prefixIcon: Icons.alternate_email_rounded,
            helperText: existing ? 'Email cannot be changed' : 'The user must already have an account',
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
          AppDropdownField<String>(
            label: context.t('admin.admin_role'),
            value: _role,
            items: [
              for (final role in AdminService.adminRoles)
                DropdownMenuItem<String>(value: role, child: Text(context.t('admin.admin_role.$role'))),
            ],
            onChanged: (value) => setState(() => _role = value ?? 'admin'),
          ),
          const SizedBox(height: 10),
          if (existing) ...[
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _active,
              title: Text(context.t('admin.admin_updated')),
              subtitle: Text(_active ? context.t('team.status_active') : context.t('team.status_suspended')),
              onChanged: (value) => setState(() => _active = value),
            ),
            const SizedBox(height: 4),
          ],
          AppTextField(
            label: context.t('admin.reason'),
            controller: _reason,
            maxLines: 2,
            helperText: context.t('common.optional'),
          ),
          if (_role == 'owner') ...[
            const SizedBox(height: 8),
            Text(
              'Owners can manage plans, licenses, tenants and platform admins.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(context.t('common.cancel'))),
              const SizedBox(width: 8),
              AppButton(
                label: context.t('admin.add_admin'),
                icon: Icons.verified_user_rounded,
                onPressed: _submit,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Lightweight helper used in tests to verify role labels exist in both locales.
List<String> adminRoleKeys() => [for (final r in AdminService.adminRoles) 'admin.admin_role.$r'];
