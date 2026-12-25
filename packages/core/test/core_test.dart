import 'package:professor_core/professor_core.dart';
import 'package:test/test.dart';

void main() {
  group('Fixed4 / Money', () {
    test('parses and prints exactly four decimals', () {
      expect(Money.parse('997.5').toString(), '997.5000');
      expect(Money.parse('-0.0001').toString(), '-0.0001');
      expect(Money.parse('0').toString(), '0.0000');
      expect(Money.parse('1,234.5678').toString(), '1234.5678');
      expect(() => Money.parse('12.34567'), throwsFormatException);
      expect(Money.parse('12.34567', rounding: RoundingMode.halfUp).toString(), '12.3457');
    });

    test('half-up rounding matches PostgreSQL round(numeric)', () {
      // 0.00005 rounds up, -0.00005 rounds away from zero
      expect(Fixed4.fromMinor(BigInt.parse('5')).divide(Fixed4.fromInt(10)).toString(), '0.0001');
      expect(Fixed4.fromMinor(BigInt.parse('-5')).divide(Fixed4.fromInt(10)).toString(), '-0.0001');
      // 2.5 at 0 dp -> 3, -2.5 -> -3
      expect(Money.parse('2.5').toStringAsFixed(0), '3');
      expect(Money.parse('-2.5').toStringAsFixed(0), '-3');
    });

    test('arithmetic stays exact', () {
      final a = Money.parse('100.10');
      final b = Money.parse('0.20');
      expect((a + b).toString(), '100.3000');
      expect((a - b).toString(), '99.9000');
      expect(a.times(3).toString(), '300.3000');
      expect(Money.zero.toStringAsFixed(2), '0.00');
      expect((Money.parse('5') + Money.parse('-5')).isZero, isTrue);
    });

    test('percentage uses net * rate / 100 rounded', () {
      expect(RateCalculator.percentage(Money.parse('997.5'), Rate.percent('5')).toString(), '49.8750');
      expect(RateCalculator.percentage(Money.parse('1000'), Rate.percent('15')).toString(), '150.0000');
      expect(RateCalculator.percentage(Money.parse('10.01'), Rate.percent('7.5')).toString(), '0.7508');
    });

    test('inclusive tax extraction', () {
      final tax = RateCalculator.inclusiveTax(Money.parse('105'), Rate.percent('5'));
      expect(tax.toString(), '5.0000');
      final odd = RateCalculator.inclusiveTax(Money.parse('100'), Rate.percent('15'));
      expect(odd.toString(), '13.0435');
    });

    test('allocate distributes remaining minor units without loss', () {
      final parts = Money.parse('100').allocate([1, 1, 1]);
      expect(parts.map((p) => p.toString()).toList(), ['33.3334', '33.3333', '33.3333']);
      expect(parts.fold(Money.zero, (a, b) => a + b), Money.parse('100'));
      final weighted = Money.parse('0.0005').allocate([1, 2]);
      expect(weighted.fold(Money.zero, (a, b) => a + b).toString(), '0.0005');
    });

    test('currency formatting groups digits', () {
      expect(Currency.usd.format(Money.parse('1234.5')), '\$ 1,234.50');
      expect(Currency.yer.format(Money.parse('1234.5'), arabic: true), '1,235 ﷼');
      expect(Currency.sar.format(Money.parse('-1234567.89'), showSymbol: false), '-1,234,567.89');
    });
  });

  group('Quantity and Rate', () {
    test('quantity arithmetic', () {
      final q = Quantity.parse('10.5') - Quantity.parse('0.25');
      expect(q.toString(), '10.2500');
      expect(q.times(2).toString(), '20.5000');
      expect(Quantity.parse('-1').isNegative, isTrue);
    });
    test('rate parse', () {
      expect(Rate.percent('5').toString(), '5.0000');
      expect(Rate.percent('2.5').toString(), '2.5000');
    });
  });

  group('Result', () {
    test('ok and err', () {
      const Result<int> ok = Ok(3);
      const Result<int> err = Err(AppFailure('VALIDATION_FAILED', 'bad'));
      expect(ok.isOk, isTrue);
      expect(ok.when(ok: (v) => v * 2, err: (_) => -1), 6);
      expect(err.when(ok: (v) => v * 2, err: (f) => f.code), 'VALIDATION_FAILED');
      expect(err.map((v) => v + 1).isErr, isTrue);
      expect(ok.map((v) => v + 1).valueOrNull, 4);
    });
  });

  group('Uuid and clock', () {
    test('v4 format and uniqueness', () {
      final ids = List.generate(50, (_) => Uuid.v4());
      expect(ids.every(Uuid.isValid), isTrue);
      expect(ids.toSet().length, 50);
    });
    test('fixed clock', () {
      final clock = FixedClock(DateTime.utc(2026, 1, 1));
      clock.advance(const Duration(hours: 2));
      expect(clock.now().hour, 2);
    });
  });
}
