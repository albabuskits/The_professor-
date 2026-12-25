import 'package:professor_core/professor_core.dart';

enum AccountType { asset, liability, equity, revenue, expense }

enum EntryStatus { draft, posted, reversed }

enum PeriodStatus { open, closed }

/// Well-known chart-of-accounts keys used by posting templates. Mirrors
/// `system_key` values seeded by the backend migrations.
class AccountKeys {
  const AccountKeys._();

  static const cash = 'cash';
  static const bank = 'bank';
  static const accountsReceivable = 'accounts_receivable';
  static const inventory = 'inventory';
  static const accountsPayable = 'accounts_payable';
  static const taxPayable = 'tax_payable';
  static const taxReceivable = 'tax_receivable';
  static const ownerCapital = 'owner_capital';
  static const retainedEarnings = 'retained_earnings';
  static const openingBalanceEquity = 'opening_balance_equity';
  static const sales = 'sales';
  static const otherIncome = 'other_income';
  static const salesReturns = 'sales_returns';
  static const costOfGoodsSold = 'cost_of_goods_sold';
  static const expenseRent = 'expense_rent';
  static const expenseSalaries = 'expense_salaries';
  static const expenseUtilities = 'expense_utilities';
  static const expenseGeneral = 'expense_general';
  static const discountsAllowed = 'discounts_allowed';
}

class Account {
  const Account({
    required this.id,
    required this.code,
    required this.name,
    required this.type,
    this.nameAr = '',
    this.systemKey,
    this.isGroup = false,
    this.isActive = true,
  });

  final String id;
  final String code;
  final String name;
  final String nameAr;
  final AccountType type;
  final String? systemKey;
  final bool isGroup;
  final bool isActive;
}

class JournalLineDraft {
  JournalLineDraft({
    required this.accountId,
    Money? debit,
    Money? credit,
    this.memo,
  })  : debit = debit ?? Money.zero,
        credit = credit ?? Money.zero;

  final String accountId;
  final Money debit;
  final Money credit;
  final String? memo;
}

class JournalLine extends JournalLineDraft {
  JournalLine({
    required super.accountId,
    super.debit,
    super.credit,
    super.memo,
    required this.lineNo,
  });

  final int lineNo;
}

class JournalEntry {
  const JournalEntry({
    required this.id,
    required this.date,
    required this.description,
    required this.lines,
    required this.sourceType,
    this.sourceId,
    this.reference,
    this.number,
    this.status = EntryStatus.posted,
    this.reversalOfId,
    this.idempotencyKey,
  });

  final String id;
  final DateTime date;
  final String description;
  final List<JournalLine> lines;
  final String sourceType;
  final String? sourceId;
  final String? reference;
  final String? number;
  final EntryStatus status;
  final String? reversalOfId;
  final String? idempotencyKey;

  Money get totalDebit => lines.fold(Money.zero, (sum, l) => sum + l.debit);
  Money get totalCredit => lines.fold(Money.zero, (sum, l) => sum + l.credit);
  bool get isBalanced => totalDebit == totalCredit;
}

class AccountingPeriod {
  const AccountingPeriod({
    required this.id,
    required this.name,
    required this.startDate,
    required this.endDate,
    this.status = PeriodStatus.open,
  });

  final String id;
  final String name;
  final DateTime startDate;
  final DateTime endDate;
  final PeriodStatus status;

  bool contains(DateTime date) {
    final d = DateTime.utc(date.year, date.month, date.day);
    final s = DateTime.utc(startDate.year, startDate.month, startDate.day);
    final e = DateTime.utc(endDate.year, endDate.month, endDate.day);
    return !d.isBefore(s) && !d.isAfter(e);
  }
}

/// Default chart of accounts mirrored from `app.seed_chart_of_accounts`.
List<Account> defaultChartOfAccounts() {
  const data = <(String, String, String, AccountType, String?, bool)>[
    ('1000', 'Assets', 'الأصول', AccountType.asset, null, true),
    ('1100', 'Cash on Hand', 'الصندوق', AccountType.asset, AccountKeys.cash, false),
    ('1110', 'Bank Accounts', 'الحسابات البنكية', AccountType.asset, AccountKeys.bank, false),
    ('1200', 'Accounts Receivable', 'العملاء (الذمم المدينة)', AccountType.asset, AccountKeys.accountsReceivable, false),
    ('1300', 'Inventory', 'المخزون', AccountType.asset, AccountKeys.inventory, false),
    ('1400', 'Prepaid Expenses', 'مصروفات مقدمة', AccountType.asset, null, false),
    ('2000', 'Liabilities', 'الالتزامات', AccountType.liability, null, true),
    ('2100', 'Accounts Payable', 'الموردون (الذمم الدائنة)', AccountType.liability, AccountKeys.accountsPayable, false),
    ('2200', 'VAT Payable', 'ضريبة القيمة المضافة المستحقة', AccountType.liability, AccountKeys.taxPayable, false),
    ('2210', 'Input VAT Receivable', 'ضريبة المدخلات', AccountType.liability, AccountKeys.taxReceivable, false),
    ('3000', 'Equity', 'حقوق الملكية', AccountType.equity, null, true),
    ('3100', "Owner's Capital", 'رأس مال المالك', AccountType.equity, AccountKeys.ownerCapital, false),
    ('3200', 'Retained Earnings', 'الأرباح المحتجزة', AccountType.equity, AccountKeys.retainedEarnings, false),
    ('3300', 'Opening Balance Equity', 'رصيد الافتتاح', AccountType.equity, AccountKeys.openingBalanceEquity, false),
    ('4000', 'Revenue', 'الإيرادات', AccountType.revenue, null, true),
    ('4100', 'Sales Revenue', 'إيرادات المبيعات', AccountType.revenue, AccountKeys.sales, false),
    ('4200', 'Other Income', 'إيرادات أخرى', AccountType.revenue, AccountKeys.otherIncome, false),
    ('4300', 'Sales Returns and Allowances', 'مردودات ومسموحات المبيعات', AccountType.revenue, AccountKeys.salesReturns, false),
    ('5000', 'Cost of Goods Sold', 'تكلفة المبيعات', AccountType.expense, AccountKeys.costOfGoodsSold, false),
    ('6000', 'Expenses', 'المصروفات', AccountType.expense, null, true),
    ('6100', 'Rent Expense', 'مصروف الإيجار', AccountType.expense, AccountKeys.expenseRent, false),
    ('6200', 'Salaries and Wages', 'الرواتب والأجور', AccountType.expense, AccountKeys.expenseSalaries, false),
    ('6300', 'Utilities', 'المرافق والخدمات', AccountType.expense, AccountKeys.expenseUtilities, false),
    ('6400', 'General and Administrative Expenses', 'مصروفات إدارية وعمومية', AccountType.expense, AccountKeys.expenseGeneral, false),
    ('6500', 'Discounts Allowed', 'الخصومات المسموح بها', AccountType.expense, AccountKeys.discountsAllowed, false),
  ];
  return data
      .map((e) => Account(
            id: 'acct-${e.$1}',
            code: e.$1,
            name: e.$2,
            nameAr: e.$3,
            type: e.$4,
            systemKey: e.$5,
            isGroup: e.$6,
          ))
      .toList(growable: false);
}
