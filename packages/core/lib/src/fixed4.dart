/// Rounding modes. [halfUp] rounds half away from zero, matching PostgreSQL's
/// `round(numeric)` for positive and negative values.
enum RoundingMode {
  halfUp,
  halfEven,
  down,
  up,
  floor,
  ceiling,
}

/// An exact decimal number with 4 decimal places stored as [BigInt] minor
/// units (1 unit = 0.0001). All arithmetic is exact; division and parsing of
/// over-precise input round explicitly with [RoundingMode.halfUp] by default.
class Fixed4 implements Comparable<Fixed4> {
  const Fixed4.fromMinor(this.minor);

  /// Minor units (value × 10,000).
  final BigInt minor;

  static final BigInt _scale = BigInt.from(10000);
  static final BigInt _ten = BigInt.from(10);

  static final RegExp _pattern = RegExp(r'^([+-]?)(?:(\d+)(?:\.(\d*))?|\.(\d+))$');

  static Fixed4 zero() => Fixed4.fromMinor(BigInt.zero);

  static Fixed4 fromInt(int value) => Fixed4.fromMinor(BigInt.from(value) * _scale);

  /// Parses a decimal string. More than 4 fractional digits are rejected
  /// unless [rounding] is supplied.
  static Fixed4 parse(String input, {RoundingMode? rounding}) {
    final cleaned = input.trim().replaceAll(',', '').replaceAll(' ', '').replaceAll('_', '');
    final match = _pattern.firstMatch(cleaned);
    if (match == null) {
      throw FormatException('Invalid decimal amount', input);
    }
    final negative = match.group(1) == '-';
    final wholeDigits = match.group(2) ?? '0';
    final fracDigits = match.group(3) ?? match.group(4) ?? '';
    final whole = wholeDigits.isEmpty ? BigInt.zero : BigInt.parse(wholeDigits);
    BigInt units;
    if (fracDigits.length <= 4) {
      final padded = fracDigits.padRight(4, '0');
      units = whole * _scale + (padded.isEmpty ? BigInt.zero : BigInt.parse(padded));
    } else {
      if (rounding == null) {
        throw FormatException('Too many decimal places (max 4)', input);
      }
      final shift = fracDigits.length - 4;
      final divisor = _pow10(shift);
      final numerator = whole * _scale * divisor + BigInt.parse(fracDigits);
      units = roundDivide(numerator, divisor, rounding);
    }
    return Fixed4.fromMinor(negative ? -units : units);
  }

  static Fixed4? tryParse(String input) {
    try {
      return parse(input);
    } on FormatException {
      return null;
    }
  }

  static BigInt _pow10(int exponent) {
    var result = BigInt.one;
    for (var i = 0; i < exponent; i++) {
      result *= _ten;
    }
    return result;
  }

  /// Divides [numerator] by a positive [denominator], rounding using [mode].
  /// Rounding is applied to the magnitude, then the sign is restored.
  static BigInt roundDivide(BigInt numerator, BigInt denominator, RoundingMode mode) {
    if (denominator == BigInt.zero) {
      throw ArgumentError('Division by zero');
    }
    final divisor = denominator.isNegative ? -denominator : denominator;
    final dividend = denominator.isNegative ? -numerator : numerator;
    final negative = dividend.isNegative;
    final absNum = dividend.abs();
    final quotient = absNum ~/ divisor;
    final remainder = absNum % divisor;
    var result = quotient;
    if (remainder != BigInt.zero) {
      final twice = remainder * BigInt.two;
      switch (mode) {
        case RoundingMode.halfUp:
          if (twice >= divisor) result += BigInt.one;
        case RoundingMode.halfEven:
          final cmp = twice.compareTo(divisor);
          if (cmp > 0 || (cmp == 0 && quotient.isOdd)) result += BigInt.one;
        case RoundingMode.down:
          break;
        case RoundingMode.up:
          result += BigInt.one;
        case RoundingMode.floor:
          if (negative) result += BigInt.one;
        case RoundingMode.ceiling:
          if (!negative) result += BigInt.one;
      }
    }
    return negative ? -result : result;
  }

  bool get isZero => minor == BigInt.zero;
  bool get isPositive => minor > BigInt.zero;
  bool get isNegative => minor < BigInt.zero;

  Fixed4 get absFixed => Fixed4.fromMinor(minor.abs());
  Fixed4 get negated => Fixed4.fromMinor(-minor);

  Fixed4 operator +(Fixed4 other) => Fixed4.fromMinor(minor + other.minor);
  Fixed4 operator -(Fixed4 other) => Fixed4.fromMinor(minor - other.minor);
  Fixed4 operator -() => Fixed4.fromMinor(-minor);

  Fixed4 operator *(Fixed4 other) => multiply(other);
  Fixed4 operator /(Fixed4 other) => divide(other);

  /// Exact product rounded to 4 decimal places (default half-up).
  Fixed4 multiply(Fixed4 other, {RoundingMode rounding = RoundingMode.halfUp}) =>
      Fixed4.fromMinor(roundDivide(minor * other.minor, _scale, rounding));

  /// Exact quotient rounded to 4 decimal places (default half-up).
  Fixed4 divide(Fixed4 other, {RoundingMode rounding = RoundingMode.halfUp}) {
    if (other.isZero) throw ArgumentError('Division by zero');
    return Fixed4.fromMinor(roundDivide(minor * _scale, other.minor, rounding));
  }

  bool operator <(Fixed4 other) => minor < other.minor;
  bool operator <=(Fixed4 other) => minor <= other.minor;
  bool operator >(Fixed4 other) => minor > other.minor;
  bool operator >=(Fixed4 other) => minor >= other.minor;

  @override
  int compareTo(Fixed4 other) => minor.compareTo(other.minor);

  @override
  bool operator ==(Object other) => other is Fixed4 && other.minor == minor;

  @override
  int get hashCode => minor.hashCode;

  /// Formats with exactly [decimals] digits (0–4), rounding half away from
  /// zero when fewer digits than the stored precision are requested.
  String toStringAsFixed(int decimals) {
    if (decimals < 0) throw ArgumentError.value(decimals, 'decimals');
    final negative = minor.isNegative;
    var abs = minor.abs();
    String body;
    if (decimals >= 4) {
      final whole = abs ~/ _scale;
      final frac = (abs % _scale).toString().padLeft(4, '0');
      body = decimals == 4 ? '$whole.$frac' : '$whole.$frac${''.padRight(decimals - 4, '0')}';
    } else {
      final factor = _pow10(4 - decimals);
      abs = roundDivide(abs, factor, RoundingMode.halfUp);
      if (decimals == 0) {
        body = abs.toString();
      } else {
        final unit = _pow10(decimals);
        final whole = abs ~/ unit;
        final frac = (abs % unit).toString().padLeft(decimals, '0');
        body = '$whole.$frac';
      }
    }
    final isZeroOutput = body.split('').every((c) => c == '0' || c == '.');
    return negative && !isZeroOutput ? '-$body' : body;
  }

  @override
  String toString() => toStringAsFixed(4);
}
