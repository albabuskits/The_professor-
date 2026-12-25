import 'fixed4.dart';

export 'fixed4.dart';

/// An exact monetary amount stored with 4 decimal places (BigInt minor units).
///
/// All arithmetic routes through [Fixed4] and rounding is half away from zero,
/// matching PostgreSQL's `round(numeric)` and `numeric(19,4)` columns.
class Money extends Fixed4 {
  const Money.fromMinor(super.minor) : super.fromMinor();

  factory Money.fromFixed(Fixed4 value) => Money.fromMinor(value.minor);

  static final Money zero = const Money.fromMinor(BigInt.zero);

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
  Money multiplyFixed(Fixed4 other, {RoundingMode rounding = RoundingMode.halfUp}) =>
      Money.fromMinor(Fixed4.fromMinor(minor).multiply(other, rounding: rounding).minor);
  Money divideFixed(Fixed4 other, {RoundingMode rounding = RoundingMode.halfUp}) =>
      Money.fromMinor(Fixed4.fromMinor(minor).divide(other, rounding: rounding).minor);

  @override
  bool operator ==(Object other) => other is Fixed4 && other.minor == minor;

  @override
  int get hashCode => minor.hashCode;

  /// Splits this money into parts proportional to [weights] using the
  /// largest-remainder method so the parts always sum back exactly to this
  /// amount (used for proportional discounts, landed costs and allocations).
  List<Money> allocate(List<int> weights) {
    if (weights.isEmpty) throw ArgumentError('weights must not be empty');
    if (weights.any((w) => w < 0)) throw ArgumentError('weights must be non-negative');
    final total = weights.fold<int>(0, (a, b) => a + b);
    if (total == 0) throw ArgumentError('weights must not sum to zero');
    final shares = <BigInt>[];
    final remainders = <int>[];
    for (var i = 0; i < weights.length; i++) {
      final product = minor * BigInt.from(weights[i]);
      final base = product ~/ BigInt.from(total);
      shares.add(base);
      remainders.add((product - base * BigInt.from(total)).abs().toInt());
    }
    var assigned = shares.fold<BigInt>(BigInt.zero, (a, b) => a + b);
    final leftover = (minor - assigned).toInt();
    assigned = shares.fold<BigInt>(BigInt.zero, (a, b) => a + b);
    final order = List<int>.generate(weights.length, (i) => i)
      ..sort((a, b) {
        final cmp = remainders[b].compareTo(remainders[a]);
        return cmp != 0 ? cmp : a.compareTo(b);
      });
    final step = leftover >= 0 ? 1 : -1;
    for (var i = 0; i < leftover.abs(); i++) {
      final idx = order[i % order.length];
      shares[idx] += BigInt.from(step);
    }
    return shares.map(Money.fromMinor).toList(growable: false);
  }

  @override
  String toString() => toStringAsFixed(4) == '-0.0000' ? '0.0000' : toStringAsFixed(4);
}
