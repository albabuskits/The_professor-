import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_authentication/professor_authentication.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../providers.dart';
import 'common.dart';

String _roleLabel(BuildContext context, String key, String name, String nameAr, bool arabic) {
  final translationKey = 'team.role_$key';
  final translated = context.t(translationKey);
  if (translated != translationKey) return translated;
  if (arabic && nameAr.isNotEmpty) return nameAr;
  return name.isNotEmpty ? name : key;
}

String _memberStatusLabel(BuildContext context, String status) {
  switch (status) {
    case 'invited':
      return context.t('team.status_invited');
    case 'suspended':
      return context.t('team.status_suspended');
    case 'active':
    default:
      return context.t('team.status_active');
  }
}

class TeamPage extends ConsumerStatefulWidget {
  const TeamPage({super.key});

  @override
  ConsumerState<TeamPage> createState() => _TeamPageState();
}

class _TeamPageState extends ConsumerState<TeamPage> {
  List<TeamMember> _members = const [];
  List<TenantRole> _roles = const [];
  bool _loading = true;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final tenantId = ref.read(clientSessionProvider).tenantId;
    if (tenantId.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final service = ref.read(tenantServiceProvider);
      final members = await service.listMembers(tenantId);
      final roles = await service.listRoles(tenantId);
      if (!mounted) return;
      setState(() {
        _members = members;
        _roles = roles;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = failureText(error);
        _loading = false;
      });
    }
  }

  Future<void> _invite(String tenantId, List<TenantRole> roles) async {
    final invited = await showAppDialog<bool>(
      context,
      title: context.t('team.invite'),
      builder: (ctx) => _InviteDialog(tenantId: tenantId, roles: roles),
    );
    if (invited == true && mounted) {
      showAppSnack(context, context.t('team.invited'), kind: AppBannerKind.success);
      await _load();
    }
  }

  Future<void> _changeRole(TeamMember member, List<TenantRole> roles) async {
    final updated = await showAppDialog<bool>(
      context,
      title: context.t('team.role'),
      builder: (ctx) => _ChangeRoleDialog(member: member, roles: roles),
    );
    if (updated == true && mounted) {
      showAppSnack(context, context.t('team.updated'), kind: AppBannerKind.success);
      await _load();
    }
  }

  Future<void> _toggleStatus(TeamMember member) async {
    if (_busy) return;
    final suspend = member.isActive;
    final confirmed = await showConfirmDialog(
      context,
      title: context.t(suspend ? 'team.suspend' : 'team.activate'),
      message: '${member.displayName} • ${context.t(suspend ? 'team.suspend' : 'team.activate')}',
      confirmLabel: context.t(suspend ? 'team.suspend' : 'team.activate'),
      destructive: suspend,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(tenantServiceProvider).updateMember(
            memberId: member.memberId,
            status: suspend ? 'suspended' : 'active',
          );
      if (!mounted) return;
      setState(() => _busy = false);
      showAppSnack(context, context.t('team.updated'), kind: AppBannerKind.success);
      await _load();
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppSnack(context, failureText(error), kind: AppBannerKind.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(clientSessionProvider);
    final prefs = ref.watch(uiPrefsProvider);
    final tenantId = session.tenantId;
    if (tenantId.isEmpty) return const SizedBox.shrink();
    final arabic = prefs.language == 'ar';
    final canManage = session.hasPermission('users.manage');

    Widget body;
    if (_loading) {
      body = const Padding(padding: EdgeInsets.symmetric(vertical: 80), child: AppLoadingView());
    } else if (_error != null) {
      body = AppErrorView(message: _error!, onRetry: _load);
    } else if (_members.isEmpty) {
      body = AppCard(
        padding: const EdgeInsets.symmetric(vertical: 36),
        child: AppEmptyView(
          title: context.t('team.no_members'),
          icon: Icons.groups_rounded,
          action: canManage
              ? AppButton(
                  label: context.t('team.invite'),
                  icon: Icons.person_add_alt_1_rounded,
                  onPressed: () => _invite(tenantId, _roles),
                )
              : null,
        ),
      );
    } else {
      body = AppCard(
        padding: const EdgeInsets.all(8),
        child: Column(
          children: [
            for (var i = 0; i < _members.length; i++) ...[
              _MemberRow(
                member: _members[i],
                arabic: arabic,
                canManage: canManage &&
                    !_members[i].isOwner &&
                    _members[i].userId != session.user?.id &&
                    !_busy,
                onChangeRole: () => _changeRole(_members[i], _roles),
                onToggleStatus: () => _toggleStatus(_members[i]),
              ),
              if (i != _members.length - 1) const Divider(height: 1),
            ],
          ],
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppPageHeader(
            title: context.t('team.title'),
            actions: [
              AppButton(
                label: context.t('common.refresh'),
                icon: Icons.refresh_rounded,
                variant: AppButtonVariant.secondary,
                onPressed: _loading ? null : _load,
              ),
              if (canManage)
                AppButton(
                  label: context.t('team.invite'),
                  icon: Icons.person_add_alt_1_rounded,
                  onPressed: () => _invite(tenantId, _roles),
                ),
            ],
          ),
          if (!canManage) ...[
            const SizedBox(height: 12),
            AppBanner(message: context.t('settings.read_only'), kind: AppBannerKind.info),
          ],
          const SizedBox(height: 16),
          body,
        ],
      ),
    );
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({
    required this.member,
    required this.arabic,
    required this.canManage,
    required this.onChangeRole,
    required this.onToggleStatus,
  });

  final TeamMember member;
  final bool arabic;
  final bool canManage;
  final VoidCallback onChangeRole;
  final VoidCallback onToggleStatus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = member.displayName;
    final email = member.email ?? '';
    final contact = [
      if (email.isNotEmpty) email,
      if (member.joinedAt != null) formatDate(member.joinedAt),
    ].join(' • ');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Row(
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: AppColors.indigo.withAlpha(24),
            child: Text(
              name.trim().isEmpty ? '?' : name.trim().substring(0, 1).toUpperCase(),
              style: const TextStyle(color: AppColors.indigo, fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                if (contact.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    contact,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    StatusBadge(
                      status: member.roleKey == 'owner' ? 'active' : 'open',
                      label: _roleLabel(context, member.roleKey, member.roleName, member.roleNameAr, arabic),
                    ),
                    if (member.status != 'active')
                      StatusBadge(status: member.status, label: _memberStatusLabel(context, member.status)),
                  ],
                ),
              ],
            ),
          ),
          if (canManage) ...[
            const SizedBox(width: 6),
            AppIconAction(
              icon: Icons.manage_accounts_outlined,
              tooltip: context.t('team.role'),
              onPressed: onChangeRole,
            ),
            AppIconAction(
              icon: member.isActive ? Icons.pause_circle_outline_rounded : Icons.play_circle_outline_rounded,
              tooltip: context.t(member.isActive ? 'team.suspend' : 'team.activate'),
              color: member.isActive ? AppColors.danger : AppColors.success,
              onPressed: member.isInvited ? null : onToggleStatus,
            ),
          ],
        ],
      ),
    );
  }
}

class _InviteDialog extends ConsumerStatefulWidget {
  const _InviteDialog({required this.tenantId, required this.roles});

  final String tenantId;
  final List<TenantRole> roles;

  @override
  ConsumerState<_InviteDialog> createState() => _InviteDialogState();
}

class _InviteDialogState extends ConsumerState<_InviteDialog> {
  final _email = TextEditingController();
  String? _roleKey;
  bool _saving = false;

  List<TenantRole> get _assignable =>
      widget.roles.where((role) => role.key != 'owner').toList(growable: false);

  @override
  void initState() {
    super.initState();
    final assignable = _assignable;
    if (assignable.isNotEmpty) {
      final preferred = assignable.where((role) => role.key == 'viewer').toList();
      _roleKey = (preferred.isNotEmpty ? preferred.first : assignable.first).key;
    }
  }

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final email = _email.text.trim();
    final roleKey = _roleKey;
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email) || roleKey == null || roleKey.isEmpty) {
      showAppSnack(context, context.t('common.required'), kind: AppBannerKind.warning);
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(tenantServiceProvider).inviteMember(
            tenantId: widget.tenantId,
            email: email,
            roleKey: roleKey,
          );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, failureText(error), kind: AppBannerKind.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(uiPrefsProvider);
    final arabic = prefs.language == 'ar';
    final assignable = _assignable;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppTextField(
          label: context.t('team.email'),
          controller: _email,
          prefixIcon: Icons.alternate_email_rounded,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 12),
        AppDropdownField<String>(
          label: context.t('team.role'),
          value: _roleKey,
          icon: Icons.badge_outlined,
          items: [
            for (final role in assignable)
              DropdownMenuItem(
                value: role.key,
                child: Text(
                  _roleLabel(context, role.key, role.name, role.nameAr, arabic),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (value) => setState(() => _roleKey = value),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: AppButton(
                label: context.t('common.cancel'),
                variant: AppButtonVariant.secondary,
                onPressed: _saving ? null : () => Navigator.of(context).pop(),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: AppButton(
                label: context.t('team.invite'),
                icon: Icons.send_rounded,
                loading: _saving,
                expanded: true,
                onPressed: _saving ? null : _save,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ChangeRoleDialog extends ConsumerStatefulWidget {
  const _ChangeRoleDialog({required this.member, required this.roles});

  final TeamMember member;
  final List<TenantRole> roles;

  @override
  ConsumerState<_ChangeRoleDialog> createState() => _ChangeRoleDialogState();
}

class _ChangeRoleDialogState extends ConsumerState<_ChangeRoleDialog> {
  late String? _roleKey;
  bool _saving = false;

  List<TenantRole> get _assignable =>
      widget.roles.where((role) => role.key != 'owner').toList(growable: false);

  @override
  void initState() {
    super.initState();
    final current = widget.member.roleKey;
    _roleKey = _assignable.any((role) => role.key == current) ? current : null;
  }

  Future<void> _save() async {
    if (_saving) return;
    final roleKey = _roleKey;
    if (roleKey == null || roleKey.isEmpty) {
      showAppSnack(context, context.t('common.required'), kind: AppBannerKind.warning);
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(tenantServiceProvider).updateMember(
            memberId: widget.member.memberId,
            roleKey: roleKey,
          );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppSnack(context, failureText(error), kind: AppBannerKind.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(uiPrefsProvider);
    final arabic = prefs.language == 'ar';
    final assignable = _assignable;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppBanner(message: widget.member.displayName, kind: AppBannerKind.info),
        const SizedBox(height: 12),
        AppDropdownField<String>(
          label: context.t('team.role'),
          value: assignable.any((role) => role.key == _roleKey) ? _roleKey : null,
          icon: Icons.badge_outlined,
          items: [
            for (final role in assignable)
              DropdownMenuItem(
                value: role.key,
                child: Text(
                  _roleLabel(context, role.key, role.name, role.nameAr, arabic),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (value) => setState(() => _roleKey = value),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: AppButton(
                label: context.t('common.cancel'),
                variant: AppButtonVariant.secondary,
                onPressed: _saving ? null : () => Navigator.of(context).pop(),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: AppButton(
                label: context.t('common.save'),
                icon: Icons.check_rounded,
                loading: _saving,
                expanded: true,
                onPressed: _saving ? null : _save,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
