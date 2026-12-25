import 'package:professor_core/professor_core.dart';

import 'models.dart';
import 'templates.dart';

class AccountBalance {
  const AccountBalance({required this.account, required this.debit, required this.credit, required this.balance});

  final Account account;
  final Money debit;
  final Money credit;

  /// Signed debit-minus-credit.
  final Money balance;

  /// Natural balance according to the account type.
  Money get naturalBalance => switch (account.type) {
        AccountType.asset || AccountType.expense => balance,
        AccountType.liability || AccountType.equity || AccountType.revenue => balance.negated,
      };
}

class TrialBalance {
  const TrialBalance({required this.rows, required this.totalDebit, required this.totalCredit});

  final List<AccountBalance> rows;
  final Money totalDebit;
  final Money totalCredit;

  bool get isBalanced => totalDebit == totalCredit;
  Money get totalDebits => totalDebit;
  Money get totalCredits => totalCredit;
}

class ProfitAndLoss {
  const ProfitAndLoss({
    required this.revenues,
    required this.expenses,
    required this.totalRevenue,
    required this.totalExpenses,
  });

  final List<AccountBalance> revenues;
  final List<AccountBalance> expenses;
  final Money totalRevenue;
  final Money totalExpenses;
  Money get netProfit => totalRevenue - totalExpenses;
  Money get grossProfit => totalRevenue - totalExpenses; // detailed grouping is tenant-configurable
  bool get isLoss => netProfit.isNegative;
}

class BalanceSheet {
  const BalanceSheet({
    required this.assets,
    required this.liabilities,
    required this.equity,
    required this.totalAssets,
    required this.totalLiabilities,
    required this.totalEquity,
    required this.currentEarnings,
  });

  final List<AccountBalance> assets;
  final List<AccountBalance> liabilities;
  final List<AccountBalance> equity;

  /// Asset accounts (debit positive).
  final Money totalAssets;

  /// Liability accounts (credit positive).
  final Money totalLiabilities;

  /// Equity accounts including [currentEarnings] (credit positive).
  final Money totalEquity;
  final Money currentEarnings;

  Money get totalLiabilitiesAndEquity => totalLiabilities + totalEquity;
  bool get isBalanced => Money.fromMinor(totalAssets.minor - totalLiabilitiesAndEquity.minor).isZero;
}

class CashFlowLine {
  const CashFlowLine({required this.account, required this.inflow, required this.outflow});
  final Account account;
  final Money inflow;
  final Money outflow;
  Money get net => inflow - outflow;
}

class CashFlowSummary {
  const CashFlowSummary({required this.lines, required this.totalInflow, required this.totalOutflow});
  final List<CashFlowLine> lines;
  final Money totalInflow;
  final Money totalOutflow;
  Money get netChange => totalInflow - totalOutflow;
}

enum PeriodOpenResult { open, closed }

/// Guard that mirrors the accounting-period status checks in SQL.
class PeriodGuard {
  PeriodGuard([List<AccountingPeriod> periods = const []]) : periods = List.of(periods);

  final List<AccountingPeriod> periods;

  void addPeriod(AccountingPeriod period) => periods.add(period);

  PeriodOpenResult statusOn(DateTime date) {
    for (final period in periods) {
      if (period.contains(date)) {
        return period.status == PeriodStatus.closed ? PeriodOpenResult.closed : PeriodOpenResult.open;
      }
    }
    return PeriodOpenResult.open;
  }

  bool isOpen(DateTime date) => statusOn(date) == PeriodOpenResult.open;
}

/// In-memory ledger used for offline previews and unit tests. It enforces the
/// same invariants as the PostgreSQL engine: balanced entries, valid active
/// non-group accounts, open periods, idempotency and reversal-only corrections.
class InMemoryLedger {
  InMemoryLedger({List<Account>? accounts, PeriodGuard? periodGuard})
      : _accounts = {for (final a in (accounts ?? defaultChartOfAccounts())) a.id: a},
        periodGuard = periodGuard ?? PeriodGuard();

  final Map<String, Account> _accounts;
  final PeriodGuard periodGuard;
  final Map<String, Account> _accountsBySystemKey = {};
  final Map<String, JournalEntry> _entries = {};
  final Map<String, String> _idempotency = {};
  int _sequence = 0;

  List<Account> get accounts => List.unmodifiable(_accounts.values);
  List<JournalEntry> get entries => List.unmodifiable(_entries.values);
  PeriodGuard get periods => periodGuard;

  Account? accountBySystemKey(String key) {
    if (_accountsBySystemKey.isEmpty) {
      for (final a in _accounts.values) {
        if (a.systemKey != null) _accountsBySystemKey[a.systemKey!] = a;
      }
    }
    return _accountsBySystemKey[key];
  }

  Account? accountById(String id) => _accounts[id];

  Result<JournalEntry> post({
    String? id,
    String? number,
    required DateTime date,
    required String description,
    required List<JournalLineDraft> lines,
    String sourceType = 'manual',
    String? sourceId,
    String? reference,
    String? idempotencyKey,
  }) {
    if (description.trim().isEmpty) {
      return const Err(AppFailure('VALIDATION_FAILED', 'Description is required'));
    }
    if (lines.length < 2) {
      return const Err(AppFailure('VALIDATION_FAILED', 'A journal entry needs at least two lines'));
    }
    if (!periodGuard.isOpen(date)) {
      return const Err(AppFailure('PERIOD_CLOSED', 'Accounting period is closed'));
    }
    if (idempotencyKey != null) {
      final existingId = _idempotency[idempotencyKey];
      if (existingId != null) {
        final existing = _entries[existingId]!;
        final replayLines = _canonicalLines(lines);
        if (existing.sourceType != sourceType ||
            existing.sourceId != sourceId ||
            existing.description != description ||
            _canonicalEntryLines(existing.lines) != replayLines) {
          return const Err(AppFailure('IDEMPOTENCY_KEY_REUSED', 'Idempotency key was reused with a different payload'));
        }
        return Ok(existing);
      }
    }

    var totalDebit = Money.zero;
    var totalCredit = Money.zero;
    final built = <JournalLine>[];
    var lineNo = 0;
    for (final line in lines) {
      lineNo++;
      if (line.debit.isNegative || line.credit.isNegative) {
        return const Err(AppFailure('VALIDATION_FAILED', 'Debit and credit must be non-negative'));
      }
      final hasDebit = line.debit.isPositive;
      final hasCredit = line.credit.isPositive;
      if (hasDebit == hasCredit) {
        return const Err(AppFailure('VALIDATION_FAILED', 'Each line must have exactly one of debit or credit'));
      }
      final account = _accounts[line.accountId];
      if (account == null) {
        return const Err(AppFailure('VALIDATION_FAILED', 'Unknown account'));
      }
      if (account.isGroup) {
        return const Err(AppFailure('VALIDATION_FAILED', 'Group accounts cannot be posted to'));
      }
      if (!account.isActive) {
        return const Err(AppFailure('VALIDATION_FAILED', 'Account is inactive'));
      }
      totalDebit += line.debit;
      totalCredit += line.credit;
      built.add(JournalLine(accountId: line.accountId, debit: line.debit, credit: line.credit, memo: line.memo, lineNo: lineNo));
    }
    if (totalDebit != totalCredit) {
      return Err(AppFailure('UNBALANCED',
          'Entry is not balanced: debits ${totalDebit.toStringAsFixed(4)} vs credits ${totalCredit.toStringAsFixed(4)}'));
    }
    if (totalDebit.isZero) {
      return const Err(AppFailure('VALIDATION_FAILED', 'Entry total must be greater than zero'));
    }
    final existingId = id ?? Uuid.v4();
    if (_entries.containsKey(existingId)) {
      return const Err(AppFailure('DUPLICATE', 'Journal entry id already exists'));
    }
    _sequence++;
    final entry = JournalEntry(
      id: existingId,
      number: number ?? 'JE-${_sequence.toString().padLeft(6, '0')}',
      date: date,
      description: description,
      lines: List.unmodifiable(built),
      sourceType: sourceType,
      sourceId: sourceId,
      reference: reference,
      idempotencyKey: idempotencyKey,
    );
    _entries[existingId] = entry;
    if (idempotencyKey != null) _idempotency[idempotencyKey] = existingId;
    return Ok(entry);
  }

  /// Posts a template directly. The template is balanced for the supplied
  /// amounts by construction; a sanity check still guards it.
  Result<JournalEntry> postTemplate({
    required DateTime date,
    required String description,
    required List<PostingLine> template,
    required String sourceType,
    String? sourceId,
    String? reference,
    String? idempotencyKey,
    String? id,
  }) {
    final lines = <JournalLineDraft>[];
    for (final l in template) {
      final account = accountBySystemKey(l.accountKey);
      if (account == null) {
        return Err(AppFailure('VALIDATION_FAILED', 'Missing account for key ${l.accountKey}'));
      }
      lines.add(JournalLineDraft(accountId: account.id, debit: l.debit, credit: l.credit, memo: l.memo));
    }
    return post(
      id: id,
      date: date,
      description: description,
      lines: lines,
      sourceType: sourceType,
      sourceId: sourceId,
      reference: reference,
      idempotencyKey: idempotencyKey,
    );
  }

  Result<JournalEntry> reverse({
    required String entryId,
    required DateTime date,
    required String reason,
    String? idempotencyKey,
  }) {
    final original = _entries[entryId];
    if (original == null) return const Err(AppFailure('NOT_FOUND', 'Journal entry not found'));
    if (original.reversalOfId != null) {
      return const Err(AppFailure('INVALID_STATE', 'A reversal entry cannot itself be reversed'));
    }
    if (original.status == EntryStatus.reversed) {
      return const Err(AppFailure('INVALID_STATE', 'Journal entry is already reversed'));
    }
    if (reason.trim().isEmpty) {
      return const Err(AppFailure('VALIDATION_FAILED', 'A reversal reason is required'));
    }
    final key = idempotencyKey ?? 'reversal:${original.id}';
    final replay = _idempotency[key];
    if (replay != null) return Ok(_entries[replay]!);
    final reversedLines = original.lines
        .map((l) => JournalLineDraft(accountId: l.accountId, debit: l.credit, credit: l.debit, memo: l.memo))
        .toList();
    final result = post(
      date: date,
      description: 'Reversal of ${original.number}: $reason',
      lines: reversedLines,
      sourceType: 'reversal',
      sourceId: original.id,
      reference: original.number,
      idempotencyKey: key,
    );
    return result.map((reversal) {
      final updated = JournalEntry(
        id: original.id,
        number: original.number,
        date: original.date,
        description: original.description,
        lines: original.lines,
        sourceType: original.sourceType,
        sourceId: original.sourceId,
        reference: original.reference,
        status: EntryStatus.reversed,
        idempotencyKey: original.idempotencyKey,
      );
      _entries[original.id] = updated;
      return JournalEntry(
        id: reversal.id,
        number: reversal.number,
        date: reversal.date,
        description: reversal.description,
        lines: reversal.lines,
        sourceType: reversal.sourceType,
        sourceId: reversal.sourceId,
        reference: reversal.reference,
        status: EntryStatus.posted,
        reversalOfId: original.id,
        idempotencyKey: reversal.idempotencyKey,
      );
    });
  }

  /// All posted entries (including reversals) with dates within [from]..[to].
  Iterable<JournalEntry> _inRange(DateTime? from, DateTime? to) sync* {
    for (final entry in _entries.values) {
      if (from != null) {
        final f = DateTime.utc(from.year, from.month, from.day);
        final d = DateTime.utc(entry.date.year, entry.date.month, entry.date.day);
        if (d.isBefore(f)) continue;
      }
      if (to != null) {
        final t = DateTime.utc(to.year, to.month, to.day);
        final d = DateTime.utc(entry.date.year, entry.date.month, entry.date.day);
        if (d.isAfter(t)) continue;
      }
      yield entry;
    }
  }

  Map<String, Money> _rawTotals({DateTime? from, DateTime? to}) {
    final debit = <String, Money>{};
    final credit = <String, Money>{};
    for (final entry in _inRange(from, to)) {
      for (final line in entry.lines) {
        debit[line.accountId] = (debit[line.accountId] ?? Money.zero) + line.debit;
        credit[line.accountId] = (credit[line.accountId] ?? Money.zero) + line.credit;
      }
    }
    _lastDebits = debit;
    _lastCredits = credit;
    return const {};
  }

  Map<String, Money> _lastDebits = {};
  Map<String, Money> _lastCredits = {};

  AccountBalance _balanceFor(Account account, {DateTime? from, DateTime? to}) {
    _rawTotals(from: from, to: to);
    final d = _lastDebits[account.id] ?? Money.zero;
    final c = _lastCredits[account.id] ?? Money.zero;
    return AccountBalance(account: account, debit: d, credit: c, balance: d - c);
  }

  TrialBalance trialBalance({DateTime? from, DateTime? to}) {
    _rawTotals(from: from, to: to);
    final rows = <AccountBalance>[];
    var totalDebit = Money.zero;
    var totalCredit = Money.zero;
    for (final account in _accounts.values) {
      final d = _lastDebits[account.id] ?? Money.zero;
      final c = _lastCredits[account.id] ?? Money.zero;
      if (d.isZero && c.isZero) continue;
      rows.add(AccountBalance(account: account, debit: d, credit: c, balance: d - c));
      totalDebit += d;
      totalCredit += c;
    }
    rows.sort((a, b) => a.account.code.compareTo(b.account.code));
    return TrialBalance(rows: List.unmodifiable(rows), totalDebit: totalDebit, totalCredit: totalCredit);
  }

  ProfitAndLoss profitAndLoss({DateTime? from, DateTime? to}) {
    _rawTotals(from: from, to: to);
    final revenues = <AccountBalance>[];
    final expenses = <AccountBalance>[];
    var totalRevenue = Money.zero;
    var totalExpenses = Money.zero;
    for (final account in _accounts.values) {
      final d = _lastDebits[account.id] ?? Money.zero;
      final c = _lastCredits[account.id] ?? Money.zero;
      if (d.isZero && c.isZero) continue;
      final bal = AccountBalance(account: account, debit: d, credit: c, balance: d - c);
      if (account.type == AccountType.revenue) {
        revenues.add(bal);
        totalRevenue += c - d;
      } else if (account.type == AccountType.expense) {
        expenses.add(bal);
        totalExpenses += d - c;
      }
    }
    int byCode(AccountBalance a, AccountBalance b) => a.account.code.compareTo(b.account.code);
    revenues.sort(byCode);
    expenses.sort(byCode);
    return ProfitAndLoss(
      revenues: List.unmodifiable(revenues),
      expenses: List.unmodifiable(expenses),
      totalRevenue: totalRevenue,
      totalExpenses: totalExpenses,
    );
  }

  /// Balance sheet as of [to]. When [from] is supplied the P&L only covers
  /// that range, otherwise earnings cover all entries up to [to].
  BalanceSheet balanceSheet({DateTime? to}) {
    _rawTotals(to: to);
    final assets = <AccountBalance>[];
    final liabilities = <AccountBalance>[];
    final equity = <AccountBalance>[];
    var totalAssets = Money.zero;
    var totalLiabilities = Money.zero;
    var totalEquity = Money.zero;
    var earnings = Money.zero;
    for (final account in _accounts.values) {
      final d = _lastDebits[account.id] ?? Money.zero;
      final c = _lastCredits[account.id] ?? Money.zero;
      if (d.isZero && c.isZero) continue;
      final bal = AccountBalance(account: account, debit: d, credit: c, balance: d - c);
      switch (account.type) {
        case AccountType.asset:
          assets.add(bal);
          totalAssets += d - c;
        case AccountType.liability:
          liabilities.add(bal);
          totalLiabilities += c - d;
        case AccountType.equity:
          equity.add(bal);
          totalEquity += c - d;
        case AccountType.revenue:
          earnings += c - d;
        case AccountType.expense:
          earnings -= d - c;
      }
    }
    int byCode(AccountBalance a, AccountBalance b) => a.account.code.compareTo(b.account.code);
    assets.sort(byCode);
    liabilities.sort(byCode);
    equity.sort(byCode);
    return BalanceSheet(
      assets: List.unmodifiable(assets),
      liabilities: List.unmodifiable(liabilities),
      equity: List.unmodifiable(equity),
      totalAssets: totalAssets,
      totalLiabilities: totalLiabilities,
      totalEquity: totalEquity + earnings,
      currentEarnings: earnings,
    );
  }

  AccountBalance balanceOf(String accountId, {DateTime? from, DateTime? to}) {
    final account = _accounts[accountId];
    if (account == null) throw ArgumentError('Unknown account $accountId');
    return _balanceFor(account, from: from, to: to);
  }

  Money balanceBySystemKey(String key, {DateTime? from, DateTime? to}) {
    final account = accountBySystemKey(key);
    if (account == null) throw ArgumentError('Unknown account key $key');
    return _balanceFor(account, from: from, to: to).balance;
  }

  CashFlowSummary cashFlow({DateTime? from, DateTime? to}) {
    _rawTotals(from: from, to: to);
    final lines = <CashFlowLine>[];
    var totalIn = Money.zero;
    var totalOut = Money.zero;
    for (final account in _accounts.values) {
      if (account.type != AccountType.asset) continue;
      if (account.systemKey != AccountKeys.cash && account.systemKey != AccountKeys.bank) continue;
      final d = _lastDebits[account.id] ?? Money.zero;
      final c = _lastCredits[account.id] ?? Money.zero;
      if (d.isZero && c.isZero) continue;
      lines.add(CashFlowLine(account: account, inflow: d, outflow: c));
      totalIn += d;
      totalOut += c;
    }
    return CashFlowSummary(lines: List.unmodifiable(lines), totalInflow: totalIn, totalOutflow: totalOut);
  }

  static String _canonicalLines(List<JournalLineDraft> lines) =>
      lines.map((l) => '${l.accountId}:${l.debit.toString()}:${l.credit.toString()}').join('|');

  static String _canonicalEntryLines(List<JournalLine> lines) =>
      lines.map((l) => '${l.accountId}:${l.debit.toString()}:${l.credit.toString()}').join('|');
}
