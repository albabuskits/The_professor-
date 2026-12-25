import 'package:professor_accounting_engine/professor_accounting_engine.dart';
import 'package:professor_core/professor_core.dart';
import 'package:test/test.dart';

void main() {
  group('Invoice totals (mirrors SQL)', () {
    test('sale with discount and VAT matches backend example (199.5 / 9.5)', () {
      final totals = InvoiceTotals.compute([
        InvoiceLineInput(
          description: 'Widget',
          quantity: Quantity.parse('2'),
          unitPrice: Money.parse('100'),
          discountAmount: Money.parse('10'),
          taxRate: Rate.percent('5'),
          unitCost: Money.parse('60'),
        ),
      ]);
      expect(totals.subtotal.toString(), '200.0000');
      expect(totals.discountTotal.toString(), '10.0000');
      expect(totals.taxableTotal.toString(), '190.0000');
      expect(totals.taxTotal.toString(), '9.5000');
      expect(totals.total.toString(), '199.5000');
      expect(totals.costTotal.toString(), '120.0000');
    });

    test('fractional quantities and percent discounts round half-up per line', () {
      final totals = InvoiceTotals.compute([
        InvoiceLineInput(quantity: Quantity.parse('1.5'), unitPrice: Money.parse('33.3333'), taxRate: Rate.percent('15')),
        InvoiceLineInput(
          quantity: Quantity.parse('3'),
          unitPrice: Money.parse('10'),
          discountPercent: Rate.percent('10'),
          taxRate: Rate.percent('15'),
        ),
      ]);
      // line1 gross = 1.5 * 33.3333 = 49.99995 -> 50.0000; tax = 7.5000
      expect(totals.lines[0].gross.toString(), '50.0000');
      expect(totals.lines[0].tax.toString(), '7.5000');
      // line2: gross 30, discount 3, net 27, tax 4.05
      expect(totals.lines[1].discount.toString(), '3.0000');
      expect(totals.lines[1].tax.toString(), '4.0500');
      expect(totals.total.toString(), '88.5500');
    });

    test('tax-inclusive pricing extracts tax', () {
      final totals = InvoiceTotals.compute([
        InvoiceLineInput(quantity: Quantity.parse('1'), unitPrice: Money.parse('105'), taxRate: Rate.percent('5'), taxInclusive: true),
      ]);
      expect(totals.netTotal.toString(), '100.0000');
      expect(totals.taxTotal.toString(), '5.0000');
      expect(totals.total.toString(), '105.0000');
    });

    test('discount cannot make a line negative', () {
      final totals = InvoiceTotals.compute([
        InvoiceLineInput(quantity: Quantity.parse('1'), unitPrice: Money.parse('10'), discountAmount: Money.parse('50')),
      ]);
      expect(totals.total.toString(), '0.0000');
      expect(totals.discountTotal.toString(), '10.0000');
    });
  });

  group('Posting templates', () {
    final totals = InvoiceTotals.compute([
      InvoiceLineInput(quantity: Quantity.parse('2'), unitPrice: Money.parse('100'), discountAmount: Money.parse('10'), taxRate: Rate.percent('5'), unitCost: Money.parse('60')),
    ]);

    test('sales invoice template balances', () {
      final lines = PostingTemplates.salesInvoice(totals);
      final debit = lines.fold(Money.zero, (s, l) => s + l.debit);
      final credit = lines.fold(Money.zero, (s, l) => s + l.credit);
      expect(debit, credit);
      expect(debit.toString(), '209.5000');
      expect(lines.firstWhere((l) => l.accountKey == AccountKeys.sales).credit.toString(), '200.0000');
      expect(lines.firstWhere((l) => l.accountKey == AccountKeys.discountsAllowed).debit.toString(), '10.0000');
      expect(lines.firstWhere((l) => l.accountKey == AccountKeys.taxPayable).credit.toString(), '9.5000');
    });

    test('purchase, payment, return, expense and adjustments balance', () {
      List<PostingLine> pur = PostingTemplates.purchaseInvoice(totals);
      var d = pur.fold(Money.zero, (s, l) => s + l.debit);
      var c = pur.fold(Money.zero, (s, l) => s + l.credit);
      expect(d, c);
      expect(d.toString(), '199.5000');

      final pay = PostingTemplates.customerPayment(AccountKeys.cash, Money.parse('100'));
      expect(pay.fold(Money.zero, (s, l) => s + l.debit), Money.parse('100'));

      final all = <List<PostingLine>>[
        PostingTemplates.salesReturn(totals),
        PostingTemplates.salesReturnCogs(totals),
        PostingTemplates.salesCogs(totals),
        PostingTemplates.supplierPayment(AccountKeys.bank, Money.parse('100')),
        PostingTemplates.expense(AccountKeys.expenseRent, AccountKeys.cash, Money.parse('25')),
        PostingTemplates.accountTransfer(AccountKeys.cash, AccountKeys.bank, Money.parse('40')),
        PostingTemplates.cashClosing(AccountKeys.cash, Money.parse('-2.5')),
        PostingTemplates.cashClosing(AccountKeys.cash, Money.parse('3')),
        PostingTemplates.inventoryAdjustment(Money.parse('-12.5')),
        PostingTemplates.inventoryAdjustment(Money.parse('4')),
      ];
      for (final lines in all) {
        final debit = lines.fold(Money.zero, (s, l) => s + l.debit);
        final credit = lines.fold(Money.zero, (s, l) => s + l.credit);
        expect(debit, credit, reason: 'template must balance');
      }
    });
  });

  group('InMemoryLedger', () {
    late InMemoryLedger ledger;

    setUp(() {
      ledger = InMemoryLedger();
    });

    test('posts balanced entries, rejects unbalanced/group/unknown/one-sided lines', () {
      final cash = ledger.accountBySystemKey(AccountKeys.cash)!;
      final cap = ledger.accountBySystemKey(AccountKeys.ownerCapital)!;
      final assetsGroup = ledger.accounts.firstWhere((a) => a.code == '1000');
      final ok = ledger.post(
        date: DateTime(2026, 1, 5),
        description: 'Owner investment',
        lines: [JournalLineDraft(accountId: cash.id, debit: Money.parse('1000')), JournalLineDraft(accountId: cap.id, credit: Money.parse('1000'))],
      );
      expect(ok.isOk, isTrue);
      expect(ok.valueOrNull!.number, 'JE-000001');
      expect(ok.valueOrNull!.isBalanced, isTrue);

      final unbalanced = ledger.post(
        date: DateTime(2026, 1, 5),
        description: 'Bad',
        lines: [JournalLineDraft(accountId: cash.id, debit: Money.parse('100')), JournalLineDraft(accountId: cap.id, credit: Money.parse('90'))],
      );
      expect(unbalanced.failureOrNull!.code, 'UNBALANCED');

      final group = ledger.post(
        date: DateTime(2026, 1, 5),
        description: 'Group post',
        lines: [JournalLineDraft(accountId: assetsGroup.id, debit: Money.parse('10')), JournalLineDraft(accountId: cap.id, credit: Money.parse('10'))],
      );
      expect(group.failureOrNull!.code, 'VALIDATION_FAILED');

      final oneSided = ledger.post(
        date: DateTime(2026, 1, 5),
        description: 'Both sides',
        lines: [
          JournalLineDraft(accountId: cash.id, debit: Money.parse('10'), credit: Money.parse('10')),
          JournalLineDraft(accountId: cap.id, credit: Money.parse('10')),
        ],
      );
      expect(oneSided.failureOrNull!.code, 'VALIDATION_FAILED');

      final unknown = ledger.post(
        date: DateTime(2026, 1, 5),
        description: 'Unknown',
        lines: [JournalLineDraft(accountId: 'nope', debit: Money.parse('10')), JournalLineDraft(accountId: cap.id, credit: Money.parse('10'))],
      );
      expect(unknown.failureOrNull!.code, 'VALIDATION_FAILED');
    });

    test('idempotency replays identical request and rejects reused key with different payload', () {
      final cash = ledger.accountBySystemKey(AccountKeys.cash)!;
      final cap = ledger.accountBySystemKey(AccountKeys.ownerCapital)!;
      List<JournalLineDraft> lines(Money amount) => [
            JournalLineDraft(accountId: cash.id, debit: amount),
            JournalLineDraft(accountId: cap.id, credit: amount),
          ];
      final first = ledger.post(
        date: DateTime(2026, 1, 5),
        description: 'Capital',
        lines: lines(Money.parse('100')),
        idempotencyKey: 'cap-1',
      );
      final replay = ledger.post(
        date: DateTime(2026, 1, 5),
        description: 'Capital',
        lines: lines(Money.parse('100')),
        idempotencyKey: 'cap-1',
      );
      expect(replay.isOk, isTrue);
      expect(replay.valueOrNull!.id, first.valueOrNull!.id);
      expect(ledger.entries.length, 1);

      final conflict = ledger.post(
        date: DateTime(2026, 1, 5),
        description: 'Capital',
        lines: lines(Money.parse('200')),
        idempotencyKey: 'cap-1',
      );
      expect(conflict.failureOrNull!.code, 'IDEMPOTENCY_KEY_REUSED');
      expect(ledger.entries.length, 1);
    });

    test('period guard blocks posting into closed periods', () {
      final guard = PeriodGuard([
        AccountingPeriod(
          id: 'p1',
          name: 'FY2026',
          startDate: DateTime(2026, 1, 1),
          endDate: DateTime(2026, 12, 31),
          status: PeriodStatus.closed,
        ),
      ]);
      final closedLedger = InMemoryLedger(periodGuard: guard);
      final cash = closedLedger.accountBySystemKey(AccountKeys.cash)!;
      final cap = closedLedger.accountBySystemKey(AccountKeys.ownerCapital)!;
      final res = closedLedger.post(
        date: DateTime(2026, 6, 1),
        description: 'Late',
        lines: [JournalLineDraft(accountId: cash.id, debit: Money.parse('10')), JournalLineDraft(accountId: cap.id, credit: Money.parse('10'))],
      );
      expect(res.failureOrNull!.code, 'PERIOD_CLOSED');
      final res2 = closedLedger.post(
        date: DateTime(2027, 1, 2),
        description: 'Next year',
        lines: [JournalLineDraft(accountId: cash.id, debit: Money.parse('10')), JournalLineDraft(accountId: cap.id, credit: Money.parse('10'))],
      );
      expect(res2.isOk, isTrue);
    });

    test('reversal mirrors lines, only once, and requires an open period', () {
      final cash = ledger.accountBySystemKey(AccountKeys.cash)!;
      final cap = ledger.accountBySystemKey(AccountKeys.ownerCapital)!;
      final entry = ledger
          .post(
            date: DateTime(2026, 2, 1),
            description: 'Capital',
            lines: [JournalLineDraft(accountId: cash.id, debit: Money.parse('500')), JournalLineDraft(accountId: cap.id, credit: Money.parse('500'))],
          )
          .valueOrNull!;
      final guard = ledger.periods;
      guard.addPeriod(AccountingPeriod(id: 'closed', name: 'Closed', startDate: DateTime(2026, 3, 1), endDate: DateTime(2026, 3, 31), status: PeriodStatus.closed));
      final closedRev = ledger.reverse(entryId: entry.id, date: DateTime(2026, 3, 10), reason: 'Wrong');
      expect(closedRev.failureOrNull!.code, 'PERIOD_CLOSED');
      final rev = ledger.reverse(entryId: entry.id, date: DateTime(2026, 4, 1), reason: 'Corrected');
      expect(rev.isOk, isTrue);
      expect(rev.valueOrNull!.reversalOfId, entry.id);
      expect(rev.valueOrNull!.totalDebit, Money.parse('500'));
      expect(ledger.entries.firstWhere((e) => e.id == entry.id).status, EntryStatus.reversed);
      final again = ledger.reverse(entryId: entry.id, date: DateTime(2026, 4, 2), reason: 'Twice');
      expect(again.failureOrNull!.code, 'INVALID_STATE');
      expect(ledger.balanceBySystemKey(AccountKeys.cash), Money.zero);
    });

    test('statements match the backend trading cycle', () {
      final cash = ledger.accountBySystemKey(AccountKeys.cash)!;
      final cap = ledger.accountBySystemKey(AccountKeys.ownerCapital)!;
      final sales = ledger.accountBySystemKey(AccountKeys.sales)!;
      final cogs = ledger.accountBySystemKey(AccountKeys.costOfGoodsSold)!;
      final inventory = ledger.accountBySystemKey(AccountKeys.inventory)!;
      final ar = ledger.accountBySystemKey(AccountKeys.accountsReceivable)!;
      final ap = ledger.accountBySystemKey(AccountKeys.accountsPayable)!;
      final rent = ledger.accountBySystemKey(AccountKeys.expenseRent)!;
      final bank = ledger.accountBySystemKey(AccountKeys.bank)!;

      void post(List<(Account, Money, Money)> moves, String desc, String source, [String? key]) {
        final r = ledger.post(
          date: DateTime(2026, 1, 10),
          description: desc,
          sourceType: source,
          idempotencyKey: key,
          lines: [
            for (final m in moves)
              if (m.$2.isPositive) JournalLineDraft(accountId: m.$1.id, debit: m.$2) else JournalLineDraft(accountId: m.$1.id, credit: m.$3),
          ],
        );
        expect(r.isOk, isTrue, reason: r.failureOrNull?.toString());
      }

      post([(cash, Money.parse('1000'), Money.zero), (cap, Money.zero, Money.parse('1000'))], 'Capital', 'manual', 'c1');
      // Purchase 10 @ 60 on credit
      post([(inventory, Money.parse('600'), Money.zero), (ap, Money.zero, Money.parse('600'))], 'Purchase', 'purchase_invoice', 'p1');
      // Sale on credit: 2 @ 100, discount 10, VAT 5%, COGS 120
      post([
        (ar, Money.parse('199.5'), Money.zero),
        (ledger.accountBySystemKey(AccountKeys.discountsAllowed)!, Money.parse('10'), Money.zero),
        (sales, Money.zero, Money.parse('200')),
        (ledger.accountBySystemKey(AccountKeys.taxPayable)!, Money.zero, Money.parse('9.5')),
      ], 'Sale', 'sales_invoice', 's1');
      post([(cogs, Money.parse('120'), Money.zero), (inventory, Money.zero, Money.parse('120'))], 'COGS', 'sales_invoice_cogs', 'cogs1');
      // Expense 25 cash, transfer 40 cash->bank
      post([(rent, Money.parse('25'), Money.zero), (cash, Money.zero, Money.parse('25'))], 'Rent', 'expense', 'e1');
      post([(bank, Money.parse('40'), Money.zero), (cash, Money.zero, Money.parse('40'))], 'Transfer', 'account_transfer', 't1');

      expect(ledger.balanceBySystemKey(AccountKeys.cash).toString(), '935.0000');
      expect(ledger.balanceBySystemKey(AccountKeys.bank).toString(), '40.0000');
      expect(ledger.balanceBySystemKey(AccountKeys.inventory).toString(), '480.0000');
      expect(ledger.balanceBySystemKey(AccountKeys.accountsReceivable).toString(), '199.5000');
      expect(ledger.balanceBySystemKey(AccountKeys.accountsPayable).negated.toString(), '600.0000');

      final tb = ledger.trialBalance();
      expect(tb.isBalanced, isTrue);
      // Trial balance totals are gross posted debits/credits (mirrors app.trial_balance_json):
      // 1000 capital + 600 purchase + 209.5 sale + 120 COGS + 25 rent + 40 transfer = 1994.5.
      expect(tb.totalDebit.toString(), '1994.5000');
      expect(tb.totalCredit.toString(), '1994.5000');
      // Assets 935 + 40 + 480 + 199.5 = 1654.5; liabilities 600 + VAT 9.5 = 609.5; equity 1000; earnings = 200 - 10 - 120 - 25 = 45

      final pnl = ledger.profitAndLoss();
      expect(pnl.totalRevenue.toString(), '200.0000');
      expect(pnl.totalExpenses.toString(), '155.0000');
      expect(pnl.netProfit.toString(), '45.0000');
      final bs = ledger.balanceSheet();
      expect(bs.totalAssets.toString(), '1654.5000');
      expect(bs.totalLiabilities.toString(), '609.5000');
      expect(bs.totalEquity.toString(), '1045.0000');
      expect(bs.currentEarnings.toString(), '45.0000');
      expect(bs.isBalanced, isTrue);
      final cf = ledger.cashFlow();
      expect(cf.totalInflow.toString(), '1040.0000');
      expect(cf.totalOutflow.toString(), '65.0000');
      expect(cf.netChange.toString(), '975.0000');
    });

    test('postTemplate wires system keys to accounts', () {
      final totals = InvoiceTotals.compute([
        InvoiceLineInput(quantity: Quantity.parse('2'), unitPrice: Money.parse('100'), discountAmount: Money.parse('10'), taxRate: Rate.percent('5'), unitCost: Money.parse('60')),
      ]);
      final r = ledger.postTemplate(
        date: DateTime(2026, 1, 1),
        description: 'Invoice SI-1',
        template: PostingTemplates.salesInvoice(totals),
        sourceType: 'sales_invoice',
        sourceId: 'inv-1',
        idempotencyKey: 'sales:inv-1:revenue',
      );
      expect(r.isOk, isTrue);
      expect(ledger.balanceBySystemKey(AccountKeys.accountsReceivable).toString(), '199.5000');
      expect(ledger.balanceBySystemKey(AccountKeys.sales).negated.toString(), '200.0000');
    });
  });
}
