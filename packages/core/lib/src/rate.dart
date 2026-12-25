import 'fixed4.dart';
import 'money.dart';

/// Tax/percentage helpers shared by the apps and the accounting engine.
class RateCalculator {
  const RateCalculator._();

  static final Fixed4 _hundred = Fixed4.fromInt(100);

  /// `round(amount * rate / 100, 4)` — identical to PostgreSQL
  /// `round(net * rate / 100, 4)` from the SQL posting functions.
  static Money percentage(Fixed4 amount, Fixed4 ratePercent) {
    final scaled = amount.multiply(ratePercent);
    final divided = scaled.divide(_hundred);
    return Money.fromMinor(divided.minor);
  }

  /// Extracts the tax component from a tax-inclusive amount:
  /// `amount - round(amount * 100 / (100 + rate), 4)`.
  static Money inclusiveTax(Fixed4 grossAmount, Fixed4 ratePercent) {
    final divisor = Fixed4.fromMinor(_hundred.minor + ratePercent.minor);
    final netFixed = grossAmount.multiply(_hundred).divide(divisor);
    final net = Money.fromMinor(netFixed.minor);
    return Money.fromMinor(grossAmount.minor) - net;
  }
}
