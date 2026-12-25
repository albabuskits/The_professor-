import 'money.dart';

/// ISO-style currency metadata used for display (amounts are stored as plain
/// fixed-point numbers in the tenant's base currency).
class Currency {
  const Currency({
    required this.code,
    required this.nameEn,
    required this.nameAr,
    required this.symbol,
    this.decimals = 2,
  });

  final String code;
  final String nameEn;
  final String nameAr;
  final String symbol;

  /// Number of digits shown in the UI (storage is always 4 dp).
  final int decimals;

  String name(bool arabic) => arabic ? nameAr : nameEn;

  static const yer = Currency(code: 'YER', nameEn: 'Yemeni Rial', nameAr: 'ريال يمني', symbol: '﷼', decimals: 0);
  static const sar = Currency(code: 'SAR', nameEn: 'Saudi Riyal', nameAr: 'ريال سعودي', symbol: '﷼', decimals: 2);
  static const usd = Currency(code: 'USD', nameEn: 'US Dollar', nameAr: 'دولار أمريكي', symbol: '\$', decimals: 2);

  static const List<Currency> builtIn = [yer, sar, usd];

  static Currency byCode(String code) {
    final upper = code.toUpperCase();
    for (final c in builtIn) {
      if (c.code == upper) return c;
    }
    return Currency(code: upper, nameEn: upper, nameAr: upper, symbol: upper, decimals: 2);
  }

  /// Formats [amount] with grouping (thousands separators) in Western digits.
  String format(Money amount, {bool showSymbol = true, bool arabic = false}) {
    final fixed = amount.toStringAsFixed(decimals);
    final negative = fixed.startsWith('-');
    final body = negative ? fixed.substring(1) : fixed;
    final parts = body.split('.');
    final digits = parts.first;
    final buffer = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
      buffer.write(digits[i]);
    }
    final grouped = parts.length > 1 ? '$buffer.${parts[1]}' : buffer.toString();
    final signed = negative ? '-$grouped' : grouped;
    if (!showSymbol) return signed;
    return arabic ? '$signed ${this.symbol}' : '${this.symbol} $signed';
  }
}
