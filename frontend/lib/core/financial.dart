import 'package:intl/intl.dart';

/// Pure minor-unit integer financial calculator.
/// All money values are strictly represented as integers in minor units (e.g., paise, cents).
/// Tax rates are represented as basis points (e.g., 18% = 1800 basis points, 5% = 500 bp).
class Money {
  final int cents;

  const Money(this.cents);

  static const Money zero = Money(0);

  factory Money.fromMajor(num major) {
    return Money((major * 100).round());
  }

  double toMajor() => cents / 100.0;

  Money operator +(Money other) => Money(cents + other.cents);
  Money operator -(Money other) => Money(cents - other.cents);
  Money operator *(int factor) => Money(cents * factor);

  bool operator <(Money other) => cents < other.cents;
  bool operator <=(Money other) => cents <= other.cents;
  bool operator >(Money other) => cents > other.cents;
  bool operator >=(Money other) => cents >= other.cents;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Money && runtimeType == other.runtimeType && cents == other.cents;

  @override
  int get hashCode => cents.hashCode;

  String format({String symbol = '₹', bool includeSymbol = true}) {
    final formatCurrency = NumberFormat('#,##,##0.00', 'en_IN');
    final formatted = formatCurrency.format(cents / 100.0);
    return includeSymbol ? '$symbol$formatted' : formatted;
  }

  @override
  String toString() => format();
}

class TaxCalculationResult {
  final Money baseAmount;
  final Money taxAmount;
  final Money totalAmount;
  final int rateBasisPoints;

  const TaxCalculationResult({
    required this.baseAmount,
    required this.taxAmount,
    required this.totalAmount,
    required this.rateBasisPoints,
  });
}

class FinancialCalculator {
  /// Calculate tax and base amount.
  /// If [taxInclusive] is true, the given [priceCents] already includes tax:
  /// base = round(priceCents * 10000 / (10000 + rateBasisPoints))
  /// tax = priceCents - base
  ///
  /// If [taxInclusive] is false, tax is added on top of [priceCents]:
  /// base = priceCents
  /// tax = round(priceCents * rateBasisPoints / 10000)
  /// total = base + tax
  static TaxCalculationResult calculateItemTax({
    required int unitPriceCents,
    required int quantity,
    required int taxRateBasisPoints,
    required bool taxInclusive,
  }) {
    if (quantity <= 0) {
      return const TaxCalculationResult(
        baseAmount: Money.zero,
        taxAmount: Money.zero,
        totalAmount: Money.zero,
        rateBasisPoints: 0,
      );
    }

    final totalLinePriceCents = unitPriceCents * quantity;

    if (taxRateBasisPoints <= 0) {
      final amt = Money(totalLinePriceCents);
      return TaxCalculationResult(
        baseAmount: amt,
        taxAmount: Money.zero,
        totalAmount: amt,
        rateBasisPoints: 0,
      );
    }

    if (taxInclusive) {
      final baseCents = (totalLinePriceCents * 10000 / (10000 + taxRateBasisPoints)).round();
      final taxCents = totalLinePriceCents - baseCents;
      return TaxCalculationResult(
        baseAmount: Money(baseCents),
        taxAmount: Money(taxCents),
        totalAmount: Money(totalLinePriceCents),
        rateBasisPoints: taxRateBasisPoints,
      );
    } else {
      final baseCents = totalLinePriceCents;
      final taxCents = (baseCents * taxRateBasisPoints / 10000.0).round();
      final totalCents = baseCents + taxCents;
      return TaxCalculationResult(
        baseAmount: Money(baseCents),
        taxAmount: Money(taxCents),
        totalAmount: Money(totalCents),
        rateBasisPoints: taxRateBasisPoints,
      );
    }
  }

  /// Calculates invoice summary given items and cash discount.
  /// Subtotal is sum of base amounts, tax is sum of taxes,
  /// total = subtotal + tax - discount (never negative).
  static InvoiceTotals calculateInvoiceTotals({
    required List<TaxCalculationResult> lineCalculations,
    required int discountCents,
  }) {
    int totalBaseCents = 0;
    int totalTaxCents = 0;

    for (final line in lineCalculations) {
      totalBaseCents += line.baseAmount.cents;
      totalTaxCents += line.taxAmount.cents;
    }

    final grossCents = totalBaseCents + totalTaxCents;
    final finalCents = grossCents > discountCents ? grossCents - discountCents : 0;

    return InvoiceTotals(
      subtotal: Money(totalBaseCents),
      taxTotal: Money(totalTaxCents),
      discount: Money(discountCents),
      grandTotal: Money(finalCents),
    );
  }
}

class InvoiceTotals {
  final Money subtotal;
  final Money taxTotal;
  final Money discount;
  final Money grandTotal;

  const InvoiceTotals({
    required this.subtotal,
    required this.taxTotal,
    required this.discount,
    required this.grandTotal,
  });
}
