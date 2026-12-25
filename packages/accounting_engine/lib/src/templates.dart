import 'package:professor_core/professor_core.dart';

import 'invoice.dart';
import 'models.dart';

/// A single proposed posting line referencing an account by `system_key`.
class PostingLine {
  PostingLine({required this.accountKey, Money? debit, Money? credit, this.memo})
      : debit = debit ?? Money.zero,
        credit = credit ?? Money.zero;

  final String accountKey;
  final Money debit;
  final Money credit;
  final String? memo;
}

/// Pure posting templates mirroring `app.confirm_sales_invoice_internal`,
/// `app.record_customer_payment_internal`, etc. Used for POS previews, tests
/// and offline explainability. The database remains authoritative.
class PostingTemplates {
  const PostingTemplates._();

  /// Mirrors `app.confirm_sales_invoice_internal`: A/R is debited with the
  /// invoice total (net + tax), sales revenue is credited with the gross
  /// subtotal, discounts are debited to Discounts Allowed and output VAT is
  /// credited.
  static List<PostingLine> salesInvoice(InvoiceTotals totals) {
    final lines = <PostingLine>[
      PostingLine(accountKey: AccountKeys.accountsReceivable, debit: totals.total, memo: 'Invoice total'),
      if (totals.discountTotal.isPositive)
        PostingLine(accountKey: AccountKeys.discountsAllowed, debit: totals.discountTotal, memo: 'Discounts allowed'),
      PostingLine(accountKey: AccountKeys.sales, credit: totals.subtotal, memo: 'Sales revenue'),
      if (totals.taxTotal.isPositive)
        PostingLine(accountKey: AccountKeys.taxPayable, credit: totals.taxTotal, memo: 'Output VAT'),
    ];
    return _clean(lines);
  }

  static List<PostingLine> salesCogs(InvoiceTotals totals) {
    if (!totals.costTotal.isPositive) return const [];
    return [
      PostingLine(accountKey: AccountKeys.costOfGoodsSold, debit: totals.costTotal, memo: 'Cost of goods sold'),
      PostingLine(accountKey: AccountKeys.inventory, credit: totals.costTotal, memo: 'Inventory issued'),
    ];
  }

  static List<PostingLine> salesReturn(InvoiceTotals totals) => _clean([
        PostingLine(accountKey: AccountKeys.salesReturns, debit: totals.netTotal, memo: 'Sales return'),
        if (totals.taxTotal.isPositive)
          PostingLine(accountKey: AccountKeys.taxPayable, debit: totals.taxTotal, memo: 'Output VAT reversed'),
        PostingLine(accountKey: AccountKeys.accountsReceivable, credit: totals.total, memo: 'Receivable reduced'),
      ]);

  static List<PostingLine> salesReturnCogs(InvoiceTotals totals) {
    if (!totals.costTotal.isPositive) return const [];
    return [
      PostingLine(accountKey: AccountKeys.inventory, debit: totals.costTotal, memo: 'Inventory returned'),
      PostingLine(accountKey: AccountKeys.costOfGoodsSold, credit: totals.costTotal, memo: 'COGS reversed'),
    ];
  }

  static List<PostingLine> customerPayment(String accountKey, Money amount) => [
        PostingLine(accountKey: accountKey, debit: amount, memo: 'Payment received'),
        PostingLine(accountKey: AccountKeys.accountsReceivable, credit: amount, memo: 'Receivable settled'),
      ];

  static List<PostingLine> purchaseInvoice(InvoiceTotals totals) => _clean([
        PostingLine(accountKey: AccountKeys.inventory, debit: totals.netTotal, memo: 'Inventory received'),
        if (totals.taxTotal.isPositive)
          PostingLine(accountKey: AccountKeys.taxReceivable, debit: totals.taxTotal, memo: 'Input VAT'),
        PostingLine(accountKey: AccountKeys.accountsPayable, credit: totals.total, memo: 'Payable to supplier'),
      ]);

  static List<PostingLine> supplierPayment(String accountKey, Money amount) => [
        PostingLine(accountKey: AccountKeys.accountsPayable, debit: amount, memo: 'Payable settled'),
        PostingLine(accountKey: accountKey, credit: amount, memo: 'Payment made'),
      ];

  static List<PostingLine> expense(String expenseAccountKey, String paymentAccountKey, Money amount) => [
        PostingLine(accountKey: expenseAccountKey, debit: amount, memo: 'Expense'),
        PostingLine(accountKey: paymentAccountKey, credit: amount, memo: 'Paid from account'),
      ];

  static List<PostingLine> accountTransfer(String fromKey, String toKey, Money amount) => [
        PostingLine(accountKey: toKey, debit: amount, memo: 'Transfer in'),
        PostingLine(accountKey: fromKey, credit: amount, memo: 'Transfer out'),
      ];

  /// Cash closing: [difference] is `counted - expected`.
  static List<PostingLine> cashClosing(String paymentAccountKey, Money difference) {
    if (difference.isZero) return const [];
    if (difference.isPositive) {
      return [
        PostingLine(accountKey: paymentAccountKey, debit: difference, memo: 'Cash overage'),
        PostingLine(accountKey: AccountKeys.otherIncome, credit: difference, memo: 'Cash over/short'),
      ];
    }
    final shortage = difference.absMoney;
    return [
      PostingLine(accountKey: AccountKeys.expenseGeneral, debit: shortage, memo: 'Cash shortage'),
      PostingLine(accountKey: paymentAccountKey, credit: shortage, memo: 'Cash over/short'),
    ];
  }

  /// Inventory adjustment: positive [difference] is an overage, negative a shortage.
  static List<PostingLine> inventoryAdjustment(Money difference) {
    if (difference.isZero) return const [];
    if (difference.isPositive) {
      return [
        PostingLine(accountKey: AccountKeys.inventory, debit: difference, memo: 'Inventory overage'),
        PostingLine(accountKey: AccountKeys.expenseGeneral, credit: difference, memo: 'Inventory adjustment gain'),
      ];
    }
    final shortage = difference.absMoney;
    return [
      PostingLine(accountKey: AccountKeys.expenseGeneral, debit: shortage, memo: 'Inventory shortage'),
      PostingLine(accountKey: AccountKeys.inventory, credit: shortage, memo: 'Inventory written down'),
    ];
  }

  static List<PostingLine> _clean(List<PostingLine> lines) =>
      lines.where((l) => l.debit.isPositive || l.credit.isPositive).toList(growable: false);
}
