import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_design_system/professor_design_system.dart';

import '../providers.dart';
import '../utils.dart';

class AuditsPage extends ConsumerStatefulWidget {
  const AuditsPage({super.key});

  @override
  ConsumerState<AuditsPage> createState() => _AuditsPageState();
}

class _AuditsPageState extends ConsumerState<AuditsPage> {
  static const int _pageSize = 50;

  final _action = TextEditingController();
  String _actionFilter = '';
  int _offset = 0;

  @override
  void dispose() {
    _action.dispose();
    super.dispose();
  }

  void _applyFilter() {
    setState(() {
      _actionFilter = _action.text.trim();
      _offset = 0;
    });
  }

  InputDecoration _searchDecoration(BuildContext context) {
    return InputDecoration(
      hintText: context.t('admin.action'),
      prefixIcon: const Icon(Icons.filter_alt_rounded, size: 20),
      filled: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = (limit: _pageSize, offset: _offset, action: _actionFilter);
    final logs = ref.watch(auditLogsProvider(query));
    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(auditLogsProvider);
        await ref.read(auditLogsProvider(query).future);
      },
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          AppPageHeader(
            title: context.t('admin.audit_logs'),
            subtitle: context.t('admin.audit_subtitle'),
            actions: [
              AppButton(
                label: context.t('common.refresh'),
                icon: Icons.refresh_rounded,
                variant: AppButtonVariant.secondary,
                onPressed: () => ref.invalidate(auditLogsProvider),
              ),
            ],
          ),
          const SizedBox(height: 16),
          AppCard(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _action,
                    decoration: _searchDecoration(context),
                    onSubmitted: (_) => _applyFilter(),
                  ),
                ),
                const SizedBox(width: 10),
                AppButton(
                  label: context.t('common.apply'),
                  icon: Icons.filter_alt_rounded,
                  onPressed: _applyFilter,
                ),
                if (_actionFilter.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  AppIconAction(
                    icon: Icons.clear_rounded,
                    tooltip: context.t('common.reset'),
                    onPressed: () {
                      _action.clear();
                      setState(() {
                        _actionFilter = '';
                        _offset = 0;
                      });
                    },
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          logs.when(
            data: (data) {
              final items = asMapList(data['items']);
              final total = asInt(data['total'], items.length);
              if (items.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.only(top: 40),
                  child: AppEmptyView(
                    title: context.t('admin.no_audits'),
                    icon: Icons.history_rounded,
                  ),
                );
              }
              final hasPrev = _offset > 0;
              final hasNext = _offset + items.length < total;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8, left: 4, right: 4),
                    child: Text(
                      '${context.t('common.total')}: $total',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  ),
                  for (final log in items) ...[
                    _AuditCard(log: log),
                    const SizedBox(height: 10),
                  ],
                  if (hasPrev || hasNext)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          AppButton(
                            label: context.t('common.back'),
                            icon: Icons.chevron_left_rounded,
                            variant: AppButtonVariant.secondary,
                            onPressed: hasPrev
                                ? () => setState(() => _offset = (_offset - _pageSize).clamp(0, 1 << 30))
                                : null,
                          ),
                          const SizedBox(width: 12),
                          Text('${items.length} / $total', style: Theme.of(context).textTheme.bodySmall),
                          const SizedBox(width: 12),
                          AppButton(
                            label: context.t('common.next'),
                            icon: Icons.chevron_right_rounded,
                            variant: AppButtonVariant.secondary,
                            onPressed: hasNext ? () => setState(() => _offset += _pageSize) : null,
                          ),
                        ],
                      ),
                    ),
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
                onRetry: () => ref.invalidate(auditLogsProvider),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _actionLabel(String action) {
  final parts = action.split('.');
  if (parts.length < 2) return action;
  return '${parts.first} • ${parts.skip(1).join('.')}';
}

class _AuditCard extends StatelessWidget {
  const _AuditCard({required this.log});

  final Map<String, dynamic> log;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final actor = fmtText(log['admin_name']);
    final email = fmtText(log['admin_email'], '');
    final action = fmtText(log['action']);
    final tenant = log['tenant_name'] == null ? null : fmtText(log['tenant_name']);
    final targetType = fmtText(log['target_type'], '');
    final previous = asMap(log['previous_state']);
    final next = asMap(log['new_state']);
    final metadata = asMap(log['metadata']);
    final changed = _changedFields(previous, next);
    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withAlpha(22),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.history_rounded, size: 18, color: theme.colorScheme.primary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_actionLabel(action), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                    const SizedBox(height: 2),
                    Text(
                      email.isEmpty ? actor : '$actor · $email',
                      style: theme.textTheme.bodySmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(fmtDateTime(log['created_at']), style: theme.textTheme.bodySmall),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (tenant != null)
                _Tag(icon: Icons.business_rounded, label: tenant),
              if (targetType.isNotEmpty)
                _Tag(icon: Icons.gps_fixed_rounded, label: targetType),
              if (fmtText(log['target_id'], '').isNotEmpty)
                _Tag(icon: Icons.tag_rounded, label: _shortId(fmtText(log['target_id']))),
            ],
          ),
          if (changed.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final entry in changed.entries.take(6))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Text(
                        '${entry.key}: ${_display(entry.value.$1)} → ${_display(entry.value.$2)}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  if (changed.length > 6)
                    Text('+${changed.length - 6}', style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ],
          if (metadata['reason'] != null && fmtText(metadata['reason'], '').isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '${context.t('admin.reason')}: ${fmtText(metadata['reason'])}',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }

  static Map<String, ({Object? a, Object? b})> _changedFields(Map<String, dynamic> previous, Map<String, dynamic> next) {
    final result = <String, ({Object? a, Object? b})>{};
    const skip = {'updated_at', 'created_at', 'id', 'tenant_id', 'license_key'};
    final keys = <String>{...previous.keys, ...next.keys};
    for (final key in keys) {
      if (skip.contains(key)) continue;
      final a = previous[key];
      final b = next[key];
      if (a?.toString() != b?.toString()) {
        result[key] = (a: a, b: b);
      }
    }
    return result;
  }

  static String _display(Object? value) {
    if (value == null) return '—';
    final text = value.toString();
    if (text.isEmpty) return '—';
    return text.length > 48 ? '${text.substring(0, 45)}…' : text;
  }

  static String _shortId(String id) => id.length > 8 ? id.substring(0, 8) : id;
}

class _Tag extends StatelessWidget {
  const _Tag({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: scheme.onSurfaceVariant),
          const SizedBox(width: 4),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}
