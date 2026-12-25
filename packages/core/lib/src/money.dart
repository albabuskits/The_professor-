import 'fixed4.dart';

/// An exact monetary amount stored with 4 decimal places (BigInt minor units).
///
/// All arithmetic routes through [Fixed4] and rounding is half away from zero,
/// matching PostgreSQL's `round(numeric)` and `numeric(19,4)` columns.
class Money extends Fixed4 {
  const Money.fromMinor(BigInt minor) : super.fromMinor(minor);

  factory Money.fromFixed(Fixed4 value) => Money.fromMinor(value.minor);

  static final Money zero = Money.fromMinor(BigInt.zero);

  static Money fromInt(int value) => Money.fromMinor(Fixed4.fromInt(value).minor);

  static Money parse(String input, {RoundingMode? rounding}) =>
      Money.fromMinor(Fixed4.parse(input, rounding: rounding).minor);

  static Money? tryParse(String input) => Fixed4.tryParse(input) == null
      ? null
      : Money.fromMinor(Fixed4.tryParse(input)!.minor);

  Money get absMoney => Money.fromMinor(minor.abs());
  Money get negated => Money.fromMinor(-minor);
  Money times(int factor) => Money.fromMinor(minor * BigInt.from(factor));

  Money operator +(Money other) => Money.fromMinor(minor + other.minor);
  Money operator -(Money other) => Money.fromMinor(minor - other.minor);
  Money operator -() => Money.fromMinor(-minor);

  Money multiplyFixed(Fixed4 other, {RoundingMode rounding = RoundingMode.halfUp}) =>
      Money.fromMinor(Fixed4.fromMinor(minor).multiply(other, rounding: rounding).minor);
  Money divideFixed(Fixed4 other, {RoundingMode rounding = RoundingMode.halfUp}) =>
      Money.fromMinor(Fixed4.fromMinor(minor).divide(other, rounding: rounding).minor);

  /// Splits this money into parts proportional to [weights] using the
  /// largest-remainder method so the parts always sum back exactly to this
  /// amount (used for proportional discounts, landed costs and allocations).
  List<Money> allocate(List<int> weights) {
    if (weights.isEmpty) throw ArgumentError('weights must not be empty');
    if (weights.any((w) => w < 0)) throw ArgumentError('weights must be non-negative');
    final total = weights.fold<int>(0, (a, b) => a + b);
    if (total == 0) throw ArgumentError('weights must not sum to zero');
    final divisor = BigInt.from(total);
    final shares = <BigInt>[];
    final remainders = <BigInt>[];
    for (final weight in weights) {
      final product = minor * BigInt.from(weight);
      final base = product ~/ divisor;
      shares.add(base);
      remainders.add((product - base * divisor).abs());
    }
    final assigned = shares.fold<BigInt>(BigInt.zero, (a, b) => a + b);
    final leftover = minor - assigned;
    final step = leftover.isNegative ? BigInt.from(-1) : BigInt.one;
    final order = List<int>.generate(weights.length, (i) => i)
      ..sort((a, b) {
        final cmp = remainders[b].compareTo(remainders[a]);
        return cmp != 0 ? cmp : a.compareTo(b);
      });
    final count = leftover.abs().toInt();
    for (var i = 0; i < count; i++) {
      final idx = order[i % order.length];
      shares[idx] += step;
    }
    return shares.map(Money.fromMinor).toList(growable: false);
  }

  @override
  String toString() => toStringAsFixed(4) == '-0.0000' ? '0.0000' : toStringAsFixed(4);
}
