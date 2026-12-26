import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_design_system/professor_design_system.dart';
import 'package:professor_synchronization/professor_synchronization.dart';

import '../providers.dart';
import 'common.dart';

String _pretty(Object? value) {
  if (value == null) return '—';
  try {
    return JsonEncoder.withIndent('  ').convert(value);
  } catch (_) {
    return value.toString();
  }
}

String _syncStatusLabel(BuildContext context, String status) {
  final key = 'sync.status.$status';
  final translated = context.t(key);
  return translated == key ? status : translated;
}

class SyncPage extends ConsumerStatefulWidget {
  const SyncPage({super.key});

  @override
  ConsumerState<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends ConsumerState<SyncPage> {
  bool _syncing = false;
  String? _lastMessage;
  AppBannerKind _lastKind = AppBannerKind.info;
  DateTime? _lastSync;

  Future<void> _syncNow(String tenantId) async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _lastMessage = null;
    });
    try {
      final controller = ref.read(syncControllerProvider(tenantId));
      final report = await controller.pushPending();
      String? pullError;
      try {
        await controller.pullOnce();
      } catch (error) {
        pullError = failureText(error);
      }
      markTenantDataChanged(ref);
      if (!mounted) return;
      final unresolved = report.conflicts + report.rejected + report.failed;
      setState(() {
        _syncing = false;
        _lastSync = DateTime.now();
        if (report.errorMessage != null) {
          _lastKind = AppBannerKind.error;
          _lastMessage = context.t('sync.failed', params: {'error': report.errorMessage!});
        } else if (pullError != null) {
          _lastKind = AppBannerKind.warning;
          _lastMessage = context.t('sync.failed', params: {'error': pullError});
        } else if (unresolved > 0) {
          _lastKind = AppBannerKind.warning;
          _lastMessage = context.t('sync.conflict_count', params: {'count': '$unresolved'});
        } else {
          _lastKind = AppBannerKind.success;
          _lastMessage = context.t('sync.success');
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _syncing = false;
        _lastKind = AppBannerKind.error;
        _lastMessage = context.t('sync.failed', params: {'error': failureText(error)});
      });
    }
  }

  Future<void> _fullRefresh(String tenantId) async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _lastMessage = null;
    });
    try {
      final controller = ref.read(syncControllerProvider(tenantId));
      final page = await controller.puller.pull(full: true);
      if (page.totalRows > 0 || page.tenant != null) {
        await controller.mirror.applyPull(page);
      }
      await controller.puller.commitCursor(page);
      markTenantDataChanged(ref);
      if (!mounted) return;
      setState(() {
        _syncing = false;
        _lastSync = DateTime.now();
        _lastKind = AppBannerKind.success;
        _lastMessage = context.t('sync.success');
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _syncing = false;
        _lastKind = AppBannerKind.error;
        _lastMessage = context.t('sync.failed', params: {'error': failureText(error)});
      });
    }
  }

  Future<void> _openConflict(String tenantId, SyncOperation operation) async {
    final result = await showAppDialog<String>(
      context,
      title: context.t('sync.resolve_conflict'),
      maxWidth: 720,
      builder: (ctx) => _ConflictDialog(tenantId: tenantId, operation: operation),
    );
    if (!mounted || result == null) return;
    if (result == 'resolved') {
      showAppSnack(context, context.t('sync.resolved'), kind: AppBannerKind.success);
    } else if (result == 'discarded') {
      showAppSnack(context, context.t('common.deleted'), kind: AppBannerKind.info);
    } else if (result == 'queued') {
      showAppSnack(context, context.t('pos.offline_saved'), kind: AppBannerKind.info);
    }
  }

  Future<void> _discard(String tenantId, SyncOperation operation) async {
    final confirmed = await showConfirmDialog(
      context,
      title: context.t('sync.discard_mine'),
      message: '${operation.operationType} • ${operation.idempotencyKey}',
      confirmLabel: context.t('sync.discard_mine'),
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      await ref.read(syncControllerProvider(tenantId)).engine.discard(operation.idempotencyKey);
      markTenantDataChanged(ref);
      if (!mounted) return;
      showAppSnack(context, context.t('sync.resolved'), kind: AppBannerKind.info);
    } catch (error) {
      if (!mounted) return;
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
    final deviceId = ref.watch(deviceIdProvider);
    final outbox = ref.watch(outboxProvider);
    final operations = outbox.valueOrNull ?? const <SyncOperation>[];
    final pending = operations.where((op) => op.status == SyncStatus.pending).length;
    final conflicts = operations.where((op) => op.status == SyncStatus.conflict).length;
    final rejected = operations.where((op) => op.status == SyncStatus.rejected).length;
    final synced = operations.where((op) => op.status == SyncStatus.synced).length;

    final sorted = [...operations]..sort((a, b) {
        int rank(SyncStatus status) {
          switch (status) {
            case SyncStatus.conflict:
              return 0;
            case SyncStatus.pending:
              return 1;
            case SyncStatus.rejected:
              return 2;
            case SyncStatus.synced:
              return 3;
          }
        }

        final byRank = rank(a.status).compareTo(rank(b.status));
        if (byRank != 0) return byRank;
        return b.createdAt.compareTo(a.createdAt);
      });

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppPageHeader(
            title: context.t('sync.title'),
            subtitle: context.t('sync.subtitle'),
            actions: [
              AppButton(
                label: context.t('sync.full_sync'),
                icon: Icons.cloud_download_rounded,
                variant: AppButtonVariant.secondary,
                onPressed: _syncing ? null : () => _fullRefresh(tenantId),
              ),
              AppButton(
                label: _syncing ? context.t('sync.syncing') : context.t('sync.sync_now'),
                icon: Icons.cloud_sync_rounded,
                loading: _syncing,
                onPressed: _syncing ? null : () => _syncNow(tenantId),
              ),
            ],
          ),
          const SizedBox(height: 16),
          StatGrid(
            children: [
              StatCard(
                title: context.t('sync.pending'),
                value: '$pending',
                icon: Icons.schedule_send_rounded,
                accent: AppColors.warning,
              ),
              StatCard(
                title: context.t('sync.conflicts'),
                value: '$conflicts',
                icon: Icons.report_problem_rounded,
                accent: AppColors.danger,
              ),
              StatCard(
                title: context.t('sync.synced'),
                value: '$synced',
                icon: Icons.cloud_done_rounded,
                accent: AppColors.success,
              ),
              StatCard(
                title: context.t('sync.status.rejected'),
                value: '$rejected',
                icon: Icons.block_rounded,
                accent: AppColors.indigo,
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (_lastMessage != null) ...[
            AppBanner(message: _lastMessage!, kind: _lastKind),
            const SizedBox(height: 12),
          ],
          if (conflicts > 0) ...[
            AppBanner(
              message: context.t('sync.conflict_count', params: {'count': '$conflicts'}),
              kind: AppBannerKind.warning,
            ),
            const SizedBox(height: 12),
          ],
          AppCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InfoRow(
                  label: context.t('sync.last_sync'),
                  value: _lastSync == null
                      ? context.t('sync.never')
                      : '${formatDate(_lastSync!)} ${_lastSync!.hour.toString().padLeft(2, '0')}:${_lastSync!.minute.toString().padLeft(2, '0')}',
                  icon: Icons.schedule_rounded,
                ),
                InfoRow(
                  label: context.t('sync.device_id'),
                  value: deviceId,
                  icon: Icons.phone_android_rounded,
                ),
                InfoRow(
                  label: context.t('common.currency'),
                  value: '${session.currency.code} • ${arabic ? 'العربية' : 'English'}',
                  icon: Icons.language_rounded,
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          if (outbox.isLoading)
            const Padding(padding: EdgeInsets.symmetric(vertical: 60), child: AppLoadingView())
          else if (outbox.hasError)
            AppErrorView(message: failureText(outbox.error!), onRetry: () => ref.invalidate(outboxProvider))
          else if (sorted.isEmpty)
            AppCard(
              padding: const EdgeInsets.symmetric(vertical: 36),
              child: AppEmptyView(
                title: context.t('sync.up_to_date'),
                message: context.t('sync.no_operations'),
                icon: Icons.cloud_done_rounded,
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SectionHeader(title: context.t('sync.title')),
                for (final operation in sorted)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _OperationCard(
                      operation: operation,
                      arabic: arabic,
                      onResolve: () => _openConflict(tenantId, operation),
                      onDiscard: () => _discard(tenantId, operation),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _OperationCard extends StatelessWidget {
  const _OperationCard({
    required this.operation,
    required this.arabic,
    required this.onResolve,
    required this.onDiscard,
  });

  final SyncOperation operation;
  final bool arabic;
  final VoidCallback onResolve;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = operation.status.name;
    final createdAt = operation.createdAt;
    final stamp = '${formatDate(createdAt)} ${createdAt.hour.toString().padLeft(2, '0')}:${createdAt.minute.toString().padLeft(2, '0')}';
    final isConflict = operation.status == SyncStatus.conflict;
    final isRejected = operation.status == SyncStatus.rejected;
    final error = asString(operation.lastErrorMessage);
    final entityId = asString(operation.entityId, asString(operation.payload['id']));
    return AppCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: StatusBadge.colorFor(status).withAlpha(24),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  isConflict
                      ? Icons.report_problem_rounded
                      : isRejected
                          ? Icons.block_rounded
                          : operation.status == SyncStatus.synced
                              ? Icons.cloud_done_rounded
                              : Icons.schedule_send_rounded,
                  color: StatusBadge.colorFor(status),
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      operation.operationType,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        StatusBadge(status: status, label: _syncStatusLabel(context, status)),
                        Text(stamp, style: theme.textTheme.bodySmall),
                        if (operation.attempts > 0)
                          Text('${context.t('common.retry')} ×${operation.attempts}', style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ],
                ),
              ),
              if (isConflict)
                AppButton(
                  label: context.t('sync.resolve_conflict'),
                  icon: Icons.rule_rounded,
                  variant: AppButtonVariant.secondary,
                  onPressed: onResolve,
                )
              else if (isRejected)
                AppIconAction(
                  icon: Icons.delete_outline_rounded,
                  tooltip: context.t('sync.discard_mine'),
                  color: AppColors.danger,
                  onPressed: onDiscard,
                ),
            ],
          ),
          if (entityId.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('${context.t('common.reference')}: $entityId', style: theme.textTheme.bodySmall),
          ],
          if (error.isNotEmpty) ...[
            const SizedBox(height: 8),
            AppBanner(message: error, kind: isConflict ? AppBannerKind.warning : AppBannerKind.error),
          ],
        ],
      ),
    );
  }
}

class _ConflictDialog extends ConsumerStatefulWidget {
  const _ConflictDialog({required this.tenantId, required this.operation});

  final String tenantId;
  final SyncOperation operation;

  @override
  ConsumerState<_ConflictDialog> createState() => _ConflictDialogState();
}

class _ConflictDialogState extends ConsumerState<_ConflictDialog> {
  bool _busy = false;
  String? _error;

  Future<void> _keepMine() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final controller = ref.read(syncControllerProvider(widget.tenantId));
      final payload = Map<String, dynamic>.from(widget.operation.payload);
      final server = widget.operation.serverState;
      if (server != null && server['updated_at'] != null && payload.containsKey('expected_updated_at')) {
        payload['expected_updated_at'] = server['updated_at'];
      }
      await controller.engine.retryOperation(widget.operation, payload: payload);
      final report = await controller.pushPending();
      markTenantDataChanged(ref);
      if (!mounted) return;
      Navigator.of(context).pop(report.isClean ? 'resolved' : 'queued');
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = failureText(error);
      });
    }
  }

  Future<void> _discard() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final controller = ref.read(syncControllerProvider(widget.tenantId));
      await controller.engine.discard(widget.operation.idempotencyKey);
      markTenantDataChanged(ref);
      if (!mounted) return;
      Navigator.of(context).pop('discarded');
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = failureText(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final op = widget.operation;
    final server = op.serverState;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppBanner(message: context.t('sync.conflict_explanation'), kind: AppBannerKind.warning),
        const SizedBox(height: 12),
        Text(
          '${op.operationType} • ${op.idempotencyKey}',
          style: theme.textTheme.bodySmall,
        ),
        if (asString(op.lastErrorMessage).isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            asString(op.lastErrorMessage),
            style: theme.textTheme.bodySmall?.copyWith(color: AppColors.danger, fontWeight: FontWeight.w600),
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 10),
          AppBanner(message: _error!, kind: AppBannerKind.error),
        ],
        const SizedBox(height: 14),
        SectionHeader(title: context.t('sync.server_version')),
        const SizedBox(height: 6),
        _CodeBlock(text: _pretty(server)),
        const SizedBox(height: 14),
        SectionHeader(title: context.t('sync.local_changes')),
        const SizedBox(height: 6),
        _CodeBlock(text: _pretty(op.payload)),
        const SizedBox(height: 18),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          alignment: WrapAlignment.end,
          children: [
            AppButton(
              label: context.t('sync.discard_mine'),
              icon: Icons.delete_outline_rounded,
              variant: AppButtonVariant.secondary,
              tone: AppButtonTone.danger,
              onPressed: _busy ? null : _discard,
            ),
            AppButton(
              label: context.t('sync.keep_mine'),
              icon: Icons.refresh_rounded,
              loading: _busy,
              onPressed: _busy ? null : _keepMine,
            ),
          ],
        ),
      ],
    );
  }
}

class _CodeBlock extends StatelessWidget {
  const _CodeBlock({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withAlpha(120),
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SelectableText(
          text,
          style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace', height: 1.4),
        ),
      ),
    );
  }
}
