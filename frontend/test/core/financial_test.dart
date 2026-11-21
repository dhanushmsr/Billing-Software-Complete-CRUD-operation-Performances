import 'package:flutter_test/flutter_test.dart';
import 'package:universal_billing/core/financial.dart';

void main() {
  group('Money Class Tests', () {
    test('Constructs from minor and major units', () {
      final m1 = Money(1550);
      expect(m1.cents, 1550);
      expect(m1.toMajor(), 15.50);

      final m2 = Money.fromMajor(15.50);
      expect(m2.cents, 1550);

      // Verify no floating point drift on 0.1 + 0.2
      final a = Money.fromMajor(0.10);
      final b = Money.fromMajor(0.20);
      final c = a + b;
      expect(c.cents, 30);
      expect(c.toMajor(), 0.30);
    });

    test('Arithmetic operations', () {
      final m1 = Money(1000);
      final m2 = Money(350);

      expect((m1 + m2).cents, 1350);
      expect((m1 - m2).cents, 650);
      expect((m2 * 3).cents, 1050);
      expect(m1 > m2, true);
      expect(m2 < m1, true);
    });

    test('Formatting outputs proper currency', () {
      final m = Money(12345678); // 1,23,456.78
      expect(m.format(symbol: '₹'), '₹1,23,456.78');
      expect(m.format(symbol: '\$', includeSymbol: false), '1,23,456.78');
    });
  });

  group('FinancialCalculator Tax & Totals Tests', () {
    test('Tax Exclusive: 100.00 at 18% GST gives base 100, tax 18, total 118', () {
      final res = FinancialCalculator.calculateItemTax(
        unitPriceCents: 10000, // 100.00
        quantity: 1,
        taxRateBasisPoints: 1800, // 18.00%
        taxInclusive: false,
      );

      expect(res.baseAmount.cents, 10000);
      expect(res.taxAmount.cents, 1800);
      expect(res.totalAmount.cents, 11800);
    });

    test('Tax Inclusive: 118.00 at 18% GST gives base 100, tax 18, total 118', () {
      final res = FinancialCalculator.calculateItemTax(
        unitPriceCents: 11800, // 118.00 inclusive
        quantity: 1,
        taxRateBasisPoints: 1800,
        taxInclusive: true,
      );

      expect(res.baseAmount.cents, 10000);
      expect(res.taxAmount.cents, 1800);
      expect(res.totalAmount.cents, 11800);
    });

    test('Zero tax rate returns zero tax and full base', () {
      final res = FinancialCalculator.calculateItemTax(
        unitPriceCents: 5000,
        quantity: 3,
        taxRateBasisPoints: 0,
        taxInclusive: true,
      );

      expect(res.baseAmount.cents, 15000);
      expect(res.taxAmount.cents, 0);
      expect(res.totalAmount.cents, 15000);
    });

    test('Invoice Totals with multiple items and cash discount', () {
      final item1 = FinancialCalculator.calculateItemTax(
        unitPriceCents: 10000,
        quantity: 2,
        taxRateBasisPoints: 1800,
        taxInclusive: false,
      ); // base 20000, tax 3600, total 23600

      final item2 = FinancialCalculator.calculateItemTax(
        unitPriceCents: 5000,
        quantity: 1,
        taxRateBasisPoints: 500,
        taxInclusive: false,
      ); // base 5000, tax 250, total 5250

      final totals = FinancialCalculator.calculateInvoiceTotals(
        lineCalculations: [item1, item2],
        discountCents: 850, // 8.50 discount
      );

      expect(totals.subtotal.cents, 25000); // 200.00 + 50.00 = 250.00
      expect(totals.taxTotal.cents, 3850);  // 36.00 + 2.50 = 38.50
      expect(totals.discount.cents, 850);   // 8.50
      // 25000 + 3850 - 850 = 28000 (280.00)
      expect(totals.grandTotal.cents, 28000);
    });
  });
}
