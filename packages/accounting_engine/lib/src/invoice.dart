import 'package:professor_core/professor_core.dart';

/// One editable line on a sales or purchase invoice (offline preview).
class InvoiceLineInput {
  InvoiceLineInput({
    required this.quantity,
    required this.unitPrice,
    this.description = '',
    Money? discountAmount,
    this.discountPercent,
    Fixed4? taxRate,
    this.taxInclusive = false,
    this.unitCost,
  })  : discountAmount = discountAmount ?? Money.zero,
        taxRate = taxRate ?? Rate.zero;

  final String description;
  final Fixed4 quantity;
  final Money unitPrice;
  final Money discountAmount;
  final Fixed4? discountPercent;
  final Fixed4 taxRate;
  final bool taxInclusive;
  final Money? unitCost;
}

class ComputedInvoiceLine {
  const ComputedInvoiceLine({
    required this.input,
    required this.gross,
    required this.discount,
    required this.taxable,
    required this.net,
    required this.tax,
    required this.total,
    required this.cost,
  });

  final InvoiceLineInput input;

  /// quantity × unit price.
  final Money gross;
  final Money discount;

  /// gross − discount.
  final Money taxable;

  /// Revenue recognised for the line (excludes tax).
  final Money net;
  final Money tax;
  final Money total;

  /// quantity × unit cost (COGS for a sale, inventory cost for a purchase).
  final Money cost;
}

class InvoiceTotals {
  const InvoiceTotals({
    required this.lines,
    required this.subtotal,
    required this.discountTotal,
    required this.taxableTotal,
    required this.netTotal,
    required this.taxTotal,
    required this.total,
    required this.costTotal,
  });

  final List<ComputedInvoiceLine> lines;
  final Money subtotal;
  final Money discountTotal;
  final Money taxableTotal;
  final Money netTotal;
  final Money taxTotal;
  final Money total;
  final Money costTotal;

  /// Mirrors the backend rule `round(net * rate / 100)` per line.
  static InvoiceTotals compute(List<InvoiceLineInput> inputs) {
    final lines = <ComputedInvoiceLine>[];
    var subtotal = Money.zero;
    var discountTotal = Money.zero;
    var taxableTotal = Money.zero;
    var netTotal = Money.zero;
    var taxTotal = Money.zero;
    var total = Money.zero;
    var costTotal = Money.zero;
    for (final input in inputs) {
      final gross = Money.fromFixed(input.quantity.multiply(input.unitPrice));
      var discount = input.discountPercent != null
          ? RateCalculator.percentage(gross, input.discountPercent!)
          : input.discountAmount;
      if (discount < Money.zero) discount = Money.zero;
      if (discount > gross) discount = gross;
      final taxable = gross - discount;
      late final Money net;
      late final Money tax;
      if (input.taxInclusive) {
        tax = RateCalculator.inclusiveTax(taxable, input.taxRate);
        net = taxable - tax;
      } else {
        net = taxable;
        tax = RateCalculator.percentage(net, input.taxRate);
      }
      final lineTotal = input.taxInclusive ? taxable : net + tax;
      final unitCost = input.unitCost ?? Money.zero;
      final cost = Money.fromFixed(input.quantity.multiply(unitCost));
      final line = ComputedInvoiceLine(
        input: input,
        gross: gross,
        discount: discount,
        taxable: taxable,
        net: net,
        tax: tax,
        total: lineTotal,
        cost: cost,
      );
      lines.add(line);
      subtotal += gross;
      discountTotal += discount;
      taxableTotal += taxable;
      netTotal += net;
      taxTotal += tax;
      total += lineTotal;
      costTotal += cost;
    }
    return InvoiceTotals(
      lines: List.unmodifiable(lines),
      subtotal: subtotal,
      discountTotal: discountTotal,
      taxableTotal: taxableTotal,
      netTotal: netTotal,
      taxTotal: taxTotal,
      total: total,
      costTotal: costTotal,
    );
  }
}
