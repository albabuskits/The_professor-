import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_core/professor_core.dart';
import 'package:professor_design_system/professor_design_system.dart';
import 'package:professor_synchronization/professor_synchronization.dart';

import '../providers.dart';
import 'common.dart';

enum _AccountingTab { journal, chart, periods }

class AccountingPage extends ConsumerStatefulWidget {
  const AccountingPage({super.key});

  @override
  ConsumerState<AccountingPage> createState() => _AccountingPageState();
}

class _AccountingPageState extends ConsumerState<AccountingPage> {
  final _search = TextEditingController();
  String _query = '';
  String _accountType = 'all';
  _AccountingTab _tab = _AccountingTab.journal;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _newJournal(String tenantId) async {
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    final synced = await showJournalDialog(context, tenantId: tenantId);
    if (!mounted || synced == null) return;
    showAppSnack(
      context,
      synced ? context.t('accounting.entry_posted') : context.t('pos.offline_saved'),
      kind: synced ? AppBannerKind.success : AppBannerKind.info,
    );
  }

  Future<void> _reverse(String tenantId, Map<String, dynamic> entry) async {
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    final reversed = await showReverseDialog(context, tenantId: tenantId, entry: entry);
    if (!mounted || reversed != true) return;
    showAppSnack(context, context.t('accounting.reversed'), kind: AppBannerKind.success);
  }

  Future<void> _closePeriod(String tenantId, Map<String, dynamic> period) async {
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    final name = asString(period['name']);
    final confirmed = await showConfirmDialog(
      context,
      title: context.t('accounting.close_period'),
      message: context.t('accounting.close_period_confirm', params: {'name': name}),
      confirmLabel: context.t('accounting.close_period'),
    );
    if (!confirmed || !mounted) return;
    try {
      await ref.read(clientRepositoryProvider(tenantId)).closeAccountingPeriod(asString(period['id']));
      markTenantDataChanged(ref);
      if (!mounted) return;
      showAppSnack(context, context.t('accounting.period_closed'), kind: AppBannerKind.success);
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, failureText(error), kind: AppBannerKind.error);
    }
  }

  Future<void> _reopenPeriod(String tenantId, Map<String, dynamic> period) async {
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    final reason = await showReasonDialog(
      context,
      title: context.t('accounting.reopen_period'),
      label: context.t('accounting.reverse_reason'),
    );
    if (reason == null || !mounted) return;
    try {
      await ref.read(clientRepositoryProvider(tenantId)).reopenAccountingPeriod(asString(period['id']), reason);
      markTenantDataChanged(ref);
      if (!mounted) return;
      showAppSnack(context, context.t('accounting.period_reopened'), kind: AppBannerKind.success);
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
    final currency = session.currency;
    final q = _query.trim().toLowerCase();

    Widget body;
    switch (_tab) {
      case _AccountingTab.journal:
        final entriesAsync = ref.watch(journalEntriesProvider(tenantId));
        final accounts = ref.watch(accountsProvider(tenantId)).valueOrNull ?? const <Map<String, dynamic>>[];
        final accountById = {for (final a in accounts) asString(a['id']): a};
        body = entriesAsync.when(
          loading: () => const Padding(padding: EdgeInsets.symmetric(vertical: 80), child: AppLoadingView()),
          error: (error, _) => AppErrorView(message: failureText(error), onRetry: () => markTenantDataChanged(ref)),
          data: (entries) {
            final filtered = entries.where((entry) {
              if (q.isEmpty) return true;
              return asString(entry['entry_no']).toLowerCase().contains(q) ||
                  asString(entry['description']).toLowerCase().contains(q) ||
                  asString(entry['reference']).toLowerCase().contains(q);
            }).toList(growable: false);
            if (filtered.isEmpty) {
              return AppCard(
                padding: const EdgeInsets.symmetric(vertical: 36),
                child: AppEmptyView(
                  title: context.t('accounting.no_entries'),
                  icon: Icons.menu_book_rounded,
                  action: AppButton(
                    label: context.t('accounting.new_journal'),
                    icon: Icons.add_rounded,
                    onPressed: () => _newJournal(tenantId),
                  ),
                ),
              );
            }
            return Column(
              children: [
                for (final entry in filtered)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _JournalEntryCard(
                      tenantId: tenantId,
                      entry: entry,
                      currency: currency,
                      arabic: arabic,
                      accountById: accountById,
                      canReverse: session.canWrite &&
                          asString(entry['status']) == 'posted' &&
                          session.hasPermission('accounting.reverse'),
                      onReverse: () => _reverse(tenantId, entry),
                    ),
                  ),
              ],
            );
          },
        );
      case _AccountingTab.chart:
        final accountsAsync = ref.watch(accountsProvider(tenantId));
        body = accountsAsync.when(
          loading: () => const Padding(padding: EdgeInsets.symmetric(vertical: 80), child: AppLoadingView()),
          error: (error, _) => AppErrorView(message: failureText(error), onRetry: () => markTenantDataChanged(ref)),
          data: (accounts) {
            final filtered = accounts.where((account) {
              if (_accountType != 'all' && asString(account['account_type']) != _accountType) return false;
              if (q.isEmpty) return true;
              return asString(account['code']).toLowerCase().contains(q) ||
                  asString(account['name']).toLowerCase().contains(q) ||
                  asString(account['name_ar']).toLowerCase().contains(q);
            }).toList(growable: false);
            if (filtered.isEmpty) {
              return AppCard(
                padding: const EdgeInsets.symmetric(vertical: 36),
                child: AppEmptyView(title: context.t('common.no_results'), icon: Icons.account_tree_rounded),
              );
            }
            final grouped = <String, List<Map<String, dynamic>>>{};
            for (final account in filtered) {
              grouped.putIfAbsent(asString(account['account_type']), () => []).add(account);
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final type in const ['asset', 'liability', 'equity', 'revenue', 'expense'])
                  if (grouped[type] != null) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6, top: 4),
                      child: SectionHeader(title: _accountTypeLabel(context, type)),
                    ),
                    AppCard(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        children: [
                          for (var i = 0; i < grouped[type]!.length; i++) ...[
                            _AccountLine(account: grouped[type]![i], arabic: arabic),
                            if (i != grouped[type]!.length - 1) const Divider(height: 1),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
              ],
            );
          },
        );
      case _AccountingTab.periods:
        final periodsAsync = ref.watch(accountingPeriodsProvider(tenantId));
        body = periodsAsync.when(
          loading: () => const Padding(padding: EdgeInsets.symmetric(vertical: 80), child: AppLoadingView()),
          error: (error, _) => AppErrorView(message: failureText(error), onRetry: () => markTenantDataChanged(ref)),
          data: (periods) {
            if (periods.isEmpty) {
              return AppCard(
                padding: const EdgeInsets.symmetric(vertical: 36),
                child: AppEmptyView(title: context.t('common.no_data'), icon: Icons.event_note_rounded),
              );
            }
            return AppCard(
              padding: const EdgeInsets.all(8),
              child: Column(
                children: [
                  for (var i = 0; i < periods.length; i++) ...[
                    _PeriodRow(
                      period: periods[i],
                      canManage: session.canWrite && session.hasPermission('accounting.close_period'),
                      onClose: () => _closePeriod(tenantId, periods[i]),
                      onReopen: () => _reopenPeriod(tenantId, periods[i]),
                    ),
                    if (i != periods.length - 1) const Divider(height: 1),
                  ],
                ],
              ),
            );
          },
        );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppPageHeader(
            title: context.t('accounting.title'),
            actions: [
              AppButton(
                label: context.t('common.refresh'),
                icon: Icons.refresh_rounded,
                variant: AppButtonVariant.secondary,
                onPressed: () => markTenantDataChanged(ref),
              ),
              if (_tab == _AccountingTab.journal)
                AppButton(
                  label: context.t('accounting.new_journal'),
                  icon: Icons.add_rounded,
                  onPressed: () => _newJournal(tenantId),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final tab in _AccountingTab.values)
                AppFilterChip(
                  label: context.t(switch (tab) {
                    _AccountingTab.journal => 'accounting.journal',
                    _AccountingTab.chart => 'accounting.chart',
                    _AccountingTab.periods => 'accounting.periods',
                  }),
                  selected: _tab == tab,
                  onSelected: (_) => setState(() => _tab = tab),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 340,
                child: AppSearchField(
                  hint: context.t('common.search'),
                  controller: _search,
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
              if (_tab == _AccountingTab.chart)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final type in const ['all', 'asset', 'liability', 'equity', 'revenue', 'expense'])
                      AppFilterChip(
                        label: _accountTypeLabel(context, type),
                        selected: _accountType == type,
                        onSelected: (_) => setState(() => _accountType = type),
                      ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 14),
          body,
        ],
      ),
    );
  }

  static String _accountTypeLabel(BuildContext context, String type) => context.t('accounting.type.$type');
}

class _JournalEntryCard extends ConsumerStatefulWidget {
  const _JournalEntryCard({
    required this.tenantId,
    required this.entry,
    required this.currency,
    required this.arabic,
    required this.accountById,
    required this.canReverse,
    required this.onReverse,
  });

  final String tenantId;
  final Map<String, dynamic> entry;
  final Currency currency;
  final bool arabic;
  final Map<String, Map<String, dynamic>> accountById;
  final bool canReverse;
  final VoidCallback onReverse;

  @override
  ConsumerState<_JournalEntryCard> createState() => _JournalEntryCardState();
}

class _JournalEntryCardState extends ConsumerState<_JournalEntryCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entry = widget.entry;
    final status = asString(entry['status'], 'posted');
    final entryId = asString(entry['id']);
    return AppCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withAlpha(22),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(Icons.menu_book_rounded, color: theme.colorScheme.primary, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${asString(entry['entry_no'])} • ${asString(entry['description'])}',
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
                          Text(formatDate(entry['entry_date']), style: theme.textTheme.bodySmall),
                          if (asString(entry['source_type']).isNotEmpty)
                            Text(asString(entry['source_type']), style: theme.textTheme.bodySmall),
                          StatusBadge(
                            status: status,
                            label: context.t('accounting.status.${status == 'posted' ? 'posted' : status}'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  formatMoney(entry['total_debit'], widget.currency, widget.arabic),
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(width: 4),
                Icon(_expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: theme.colorScheme.onSurfaceVariant),
              ],
            ),
          ),
          if (_expanded) ...[
            const SizedBox(height: 10),
            const Divider(height: 1),
            const SizedBox(height: 8),
            ref.watch(journalLinesProvider((tenantId: widget.tenantId, entryId: entryId))).when(
                  loading: () => const Padding(
                    padding: EdgeInsets.symmetric(vertical: 14),
                    child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4))),
                  ),
                  error: (error, _) => AppBanner(message: failureText(error), kind: AppBannerKind.error),
                  data: (lines) => Column(
                    children: [
                      for (final line in lines)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${asString(widget.accountById[asString(line['account_id'])]?['code'])} • '
                                  '${localizedRowName(widget.accountById[asString(line['account_id'])] ?? const {}, widget.arabic)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                              SizedBox(
                                width: 100,
                                child: Text(
                                  asDouble(line['debit']) > 0 ? formatMoney(line['debit'], widget.currency, widget.arabic) : '',
                                  textAlign: TextAlign.end,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                              SizedBox(
                                width: 100,
                                child: Text(
                                  asDouble(line['credit']) > 0 ? formatMoney(line['credit'], widget.currency, widget.arabic) : '',
                                  textAlign: TextAlign.end,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
            if (widget.canReverse) ...[
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: AppButton(
                  label: context.t('accounting.reverse'),
                  icon: Icons.undo_rounded,
                  variant: AppButtonVariant.secondary,
                  onPressed: widget.onReverse,
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _AccountLine extends StatelessWidget {
  const _AccountLine({required this.account, required this.arabic});

  final Map<String, dynamic> account;
  final bool arabic;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final type = asString(account['account_type']);
    final isGroup = account['is_group'] == true;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(
        children: [
          Container(
            width: 64,
            padding: const EdgeInsets.symmetric(vertical: 4),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withAlpha(20),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(asString(account['code']), style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w700)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  localizedRowName(account, arabic),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: isGroup ? FontWeight.w700 : FontWeight.w500),
                ),
                Text(
                  [
                    type,
                    if (asString(account['subtype']).isNotEmpty) asString(account['subtype']),
                    if (account['is_active'] == false) context.t('common.inactive'),
                  ].join(' • '),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          if (isGroup) Icon(Icons.folder_outlined, size: 18, color: theme.colorScheme.onSurfaceVariant),
        ],
      ),
    );
  }
}

class _PeriodRow extends StatelessWidget {
  const _PeriodRow({
    required this.period,
    required this.canManage,
    required this.onClose,
    required this.onReopen,
  });

  final Map<String, dynamic> period;
  final bool canManage;
  final VoidCallback onClose;
  final VoidCallback onReopen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = asString(period['status'], 'open');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(color: AppColors.indigo.withAlpha(22), borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.event_note_rounded, color: AppColors.indigo, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(asString(period['name']), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${formatDate(period['start_date'])} — ${formatDate(period['end_date'])}',
                      style: theme.textTheme.bodySmall,
                    ),
                    StatusBadge(status: status, label: context.t('accounting.status.$status')),
                  ],
                ),
              ],
            ),
          ),
          if (canManage) ...[
            const SizedBox(width: 8),
            AppButton(
              label: context.t(status == 'closed' ? 'accounting.reopen_period' : 'accounting.close_period'),
              variant: AppButtonVariant.secondary,
              onPressed: status == 'closed' ? onReopen : onClose,
            ),
          ],
        ],
      ),
    );
  }
}

Future<bool?> showJournalDialog(BuildContext context, {required String tenantId}) {
  return showAppDialog<bool>(
    context,
    title: context.t('accounting.new_journal'),
    maxWidth: 820,
    builder: (ctx) => _JournalForm(tenantId: tenantId),
  );
}

class _JournalLine {
  _JournalLine() {
    debit = TextEditingController();
    credit = TextEditingController();
    description = TextEditingController();
  }

  late final TextEditingController debit;
  late final TextEditingController credit;
  late final TextEditingController description;
  String? accountId;

  void dispose() {
    debit.dispose();
    credit.dispose();
    description.dispose();
  }
}

class _JournalForm extends ConsumerStatefulWidget {
  const _JournalForm({required this.tenantId});

  final String tenantId;

  @override
  ConsumerState<_JournalForm> createState() => _JournalFormState();
}

class _JournalFormState extends ConsumerState<_JournalForm> {
  final _description = TextEditingController();
  final _reference = TextEditingController();
  final List<_JournalLine> _lines = [_JournalLine(), _JournalLine()];
  DateTime _date = DateTime.now();
  bool _saving = false;

  @override
  void dispose() {
    _description.dispose();
    _reference.dispose();
    for (final line in _lines) {
      line.dispose();
    }
    super.dispose();
  }

  double _value(TextEditingController controller) => double.tryParse(controller.text.trim()) ?? 0;

  double get _totalDebit => _lines.fold(0, (sum, line) => sum + _value(line.debit));
  double get _totalCredit => _lines.fold(0, (sum, line) => sum + _value(line.credit));

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  void _removeLine(_JournalLine line) {
    if (_lines.length <= 2) return;
    setState(() {
      _lines.remove(line);
      line.dispose();
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final session = ref.read(clientSessionProvider);
    if (!session.canWrite) {
      showAppSnack(context, context.t('settings.read_only'), kind: AppBannerKind.warning);
      return;
    }
    if (_description.text.trim().isEmpty) {
      showAppSnack(context, context.t('common.required'), kind: AppBannerKind.warning);
      return;
    }
    final payloadLines = <Map<String, dynamic>>[];
    for (var i = 0; i < _lines.length; i++) {
      final line = _lines[i];
      final debit = _value(line.debit);
      final credit = _value(line.credit);
      if (line.accountId == null || line.accountId!.isEmpty) {
        showAppSnack(context, context.t('accounting.account'), kind: AppBannerKind.warning);
        return;
      }
      if ((debit > 0) == (credit > 0)) {
        showAppSnack(context, context.t('accounting.unbalanced'), kind: AppBannerKind.warning);
        return;
      }
      payloadLines.add({
        'line_no': i + 1,
        'account_id': line.accountId,
        'debit': debit,
        'credit': credit,
        if (line.description.text.trim().isNotEmpty) 'description': line.description.text.trim(),
      });
    }
    if (_totalDebit <= 0 || _totalDebit != _totalCredit) {
      showAppSnack(context, context.t('accounting.unbalanced'), kind: AppBannerKind.warning);
      return;
    }
    setState(() => _saving = true);
    final id = Uuid.v4();
    final synced = await enqueueAndSync(
      ref,
      tenantId: widget.tenantId,
      operationType: SyncOperationType.journalEntryPost,
      payload: {
        'id': id,
        'entry_date': dateOnly(_date),
        'description': _description.text.trim(),
        'source_type': 'manual',
        if (_reference.text.trim().isNotEmpty) 'reference': _reference.text.trim(),
        'lines': payloadLines,
      },
      idempotencyKey: 'journal-$id',
    );
    if (!mounted) return;
    setState(() => _saving = false);
    Navigator.of(context).pop(synced);
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(uiPrefsProvider);
    final arabic = prefs.language == 'ar';
    final session = ref.watch(clientSessionProvider);
    final accounts = (ref.watch(accountsProvider(widget.tenantId)).valueOrNull ?? const <Map<String, dynamic>>[])
        .where((a) => a['is_group'] != true && a['is_active'] != false)
        .toList(growable: false);
    final balanced = _totalDebit > 0 && _totalDebit == _totalCredit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: AppTextField(
                label: context.t('common.date'),
                controller: TextEditingController(text: formatDate(_date)),
                readOnly: true,
                prefixIcon: Icons.event_rounded,
                onTap: _pickDate,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: AppTextField(
                label: context.t('common.description'),
                controller: _description,
                prefixIcon: Icons.notes_rounded,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        AppTextField(
          label: '${context.t('common.reference')} (${context.t('common.optional')})',
          controller: _reference,
          prefixIcon: Icons.tag_rounded,
        ),
        const SizedBox(height: 14),
        SectionHeader(
          title: context.t('accounting.journal'),
          trailing: TextButton.icon(
            onPressed: _saving
                ? null
                : () => setState(() {
                      _lines.add(_JournalLine());
                    }),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(context.t('accounting.add_line')),
          ),
        ),
        const SizedBox(height: 6),
        for (final line in _lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: AppCard(
              padding: const EdgeInsets.all(10),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: AppDropdownField<String>(
                          label: context.t('accounting.account'),
                          value: line.accountId,
                          items: [
                            for (final account in accounts)
                              DropdownMenuItem(
                                value: asString(account['id']),
                                child: Text(
                                  '${asString(account['code'])} • ${localizedRowName(account, arabic)}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (value) => setState(() => line.accountId = value),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (_lines.length > 2)
                        AppIconAction(
                          icon: Icons.delete_outline_rounded,
                          tooltip: context.t('common.delete'),
                          color: Theme.of(context).colorScheme.error,
                          onPressed: _saving ? null : () => _removeLine(line),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: line.debit,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(labelText: context.t('accounting.debit')),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          controller: line.credit,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: InputDecoration(labelText: context.t('accounting.credit')),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          controller: line.description,
                          decoration: InputDecoration(
                            labelText: '${context.t('common.description')} (${context.t('common.optional')})',
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 4),
        AppBanner(
          message: balanced
              ? '${context.t('accounting.debit')}: ${formatMoney(_totalDebit, session.currency, arabic)} = ${context.t('accounting.credit')}: ${formatMoney(_totalCredit, session.currency, arabic)}'
              : context.t('accounting.unbalanced'),
          kind: balanced ? AppBannerKind.success : AppBannerKind.warning,
        ),
        const SizedBox(height: 16),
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
                label: context.t('accounting.post_entry'),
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

Future<bool?> showReverseDialog(
  BuildContext context, {
  required String tenantId,
  required Map<String, dynamic> entry,
}) {
  return showAppDialog<bool>(
    context,
    title: context.t('accounting.reverse'),
    builder: (ctx) => _ReverseForm(tenantId: tenantId, entry: entry),
  );
}

class _ReverseForm extends ConsumerStatefulWidget {
  const _ReverseForm({required this.tenantId, required this.entry});

  final String tenantId;
  final Map<String, dynamic> entry;

  @override
  ConsumerState<_ReverseForm> createState() => _ReverseFormState();
}

class _ReverseFormState extends ConsumerState<_ReverseForm> {
  final _reason = TextEditingController();
  DateTime _date = DateTime.now();
  bool _saving = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_reason.text.trim().isEmpty) {
      showAppSnack(context, context.t('common.required'), kind: AppBannerKind.warning);
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(clientRepositoryProvider(widget.tenantId)).reverseJournalEntry(
            entryId: asString(widget.entry['id']),
            reversalDate: _date,
            reason: _reason.text.trim(),
            idempotencyKey: newSyncKey('reverse'),
          );
      markTenantDataChanged(ref);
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppBanner(
          message: '${asString(widget.entry['entry_no'])} • ${asString(widget.entry['description'])}',
          kind: AppBannerKind.info,
        ),
        const SizedBox(height: 12),
        AppTextField(
          label: context.t('common.date'),
          controller: TextEditingController(text: formatDate(_date)),
          readOnly: true,
          prefixIcon: Icons.event_rounded,
          onTap: _pickDate,
        ),
        const SizedBox(height: 12),
        AppTextField(
          label: context.t('accounting.reverse_reason'),
          controller: _reason,
          prefixIcon: Icons.notes_rounded,
          maxLines: 2,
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
                label: context.t('accounting.reverse'),
                icon: Icons.undo_rounded,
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

Future<String?> showReasonDialog(BuildContext context, {required String title, required String label}) async {
  final controller = TextEditingController();
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSpacing.radiusLg)),
      title: Text(title),
      content: SizedBox(
        width: 420,
        child: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 2,
          decoration: InputDecoration(labelText: label),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(ctx.t('common.cancel'))),
        FilledButton(
          onPressed: () {
            final text = controller.text.trim();
            if (text.isEmpty) return;
            Navigator.of(ctx).pop(text);
          },
          child: Text(ctx.t('common.confirm')),
        ),
      ],
    ),
  );
  controller.dispose();
  return result;
}
