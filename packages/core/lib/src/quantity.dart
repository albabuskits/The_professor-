import 'fixed4.dart';

export 'fixed4.dart';

/// An exact inventory quantity with 4 decimal places.
class Quantity extends Fixed4 {
  const Quantity.fromMinor(super.minor) : super.fromMinor();

  factory Quantity.fromFixed(Fixed4 value) => Quantity.fromMinor(value.minor);

  static final Quantity zero = const Quantity.fromMinor(BigInt.zero);

  static Quantity fromInt(int value) => Quantity.fromMinor(Fixed4.fromInt(value).minor);

  static Quantity parse(String input) => Quantity.fromMinor(Fixed4.parse(input).minor);

  Quantity get absQuantity => Quantity.fromMinor(minor.abs());
  Quantity times(int factor) => Quantity.fromMinor(minor * BigInt.from(factor));

  Quantity operator +(Quantity other) => Quantity.fromMinor(minor + other.minor);
  Quantity operator -(Quantity other) => Quantity.fromMinor(minor - other.minor);

  bool get isNegative => minor.isNegative;

  @override
  bool operator ==(Object other) => other is Fixed4 && other.minor == minor;

  @override
  int get hashCode => minor.hashCode;
}

/// A percentage rate (for example `5` = 5%).
class Rate extends Fixed4 {
  const Rate.fromMinor(super.minor) : super.fromMinor();

  /// `Rate.percent(5)` → 5%. Four decimal places of a percent are supported.
  static Rate percent(String value) => Rate.fromMinor(Fixed4.parse(value).minor);

  static Rate fromFixed(Fixed4 value) => Rate.fromMinor(value.minor);

  static final Rate zero = const Rate.fromMinor(_zero);

  static const BigInt _zero = BigInt.zero;

  @override
  bool operator ==(Object other) => other is Fixed4 && other.minor == minor;

  @override
  int get hashCode => minor.hashCode;
}
