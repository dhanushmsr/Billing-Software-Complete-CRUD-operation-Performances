enum AppMode {
  notConfigured,
  offlineStandalone,
  onlineSaas,
}

enum ReceiptPaperSize {
  thermal58mm('58mm Thermal', 58.0),
  thermal80mm('80mm Thermal', 80.0),
  thermal104mm('104mm (4-inch) Thermal', 104.0),
  standardA4('A4 Document', 210.0),
  standardA5('A5 Document', 148.0);

  final String label;
  final double widthMm;
  const ReceiptPaperSize(this.label, this.widthMm);
}

enum PaymentMethod {
  cash('CASH', 'Cash'),
  upi('UPI', 'UPI / QR'),
  card('CARD', 'Card'),
  credit('CREDIT', 'Credit / Due');

  final String code;
  final String label;
  const PaymentMethod(this.code, this.label);

  static PaymentMethod fromCode(String code) {
    return PaymentMethod.values.firstWhere(
      (m) => m.code.toUpperCase() == code.toUpperCase(),
      orElse: () => PaymentMethod.cash,
    );
  }
}

enum InvoiceStatus {
  completed('COMPLETED', 'Completed'),
  returned('RETURNED', 'Returned'),
  cancelled('CANCELLED', 'Cancelled');

  final String code;
  final String label;
  const InvoiceStatus(this.code, this.label);

  static InvoiceStatus fromCode(String code) {
    return InvoiceStatus.values.firstWhere(
      (s) => s.code.toUpperCase() == code.toUpperCase(),
      orElse: () => InvoiceStatus.completed,
    );
  }
}

enum StockMovementType {
  initial('INITIAL', 'Initial Stock'),
  sale('SALE', 'Sale Deduction'),
  returnMovement('RETURN', 'Customer Return'),
  restock('RESTOCK', 'Restock / Purchase'),
  adjustment('ADJUSTMENT', 'Manual Adjustment'),
  damage('DAMAGE', 'Damaged / Write-off');

  final String code;
  final String label;
  const StockMovementType(this.code, this.label);

  static StockMovementType fromCode(String code) {
    return StockMovementType.values.firstWhere(
      (m) => m.code.toUpperCase() == code.toUpperCase(),
      orElse: () => StockMovementType.adjustment,
    );
  }
}
