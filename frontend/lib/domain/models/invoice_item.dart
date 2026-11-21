class InvoiceItem {
  final String id;
  final String invoiceId;
  final String productId;
  final String productName;
  final String productNameSecondary;
  final int quantity;
  final int unitPriceCents;
  final int taxRateBasisPoints;
  final int taxCents;
  final int discountCents;
  final int lineTotalCents;
  final String itemMetadataJson;

  InvoiceItem({
    required this.id,
    required this.invoiceId,
    required this.productId,
    required this.productName,
    this.productNameSecondary = '',
    required this.quantity,
    required this.unitPriceCents,
    required this.taxRateBasisPoints,
    required this.taxCents,
    this.discountCents = 0,
    required this.lineTotalCents,
    this.itemMetadataJson = '{}',
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'invoice_id': invoiceId,
      'product_id': productId,
      'product_name': productName,
      'product_name_secondary': productNameSecondary,
      'quantity': quantity,
      'unit_price_cents': unitPriceCents,
      'tax_rate_basis_points': taxRateBasisPoints,
      'tax_cents': taxCents,
      'discount_cents': discountCents,
      'line_total_cents': lineTotalCents,
      'item_metadata_json': itemMetadataJson,
    };
  }

  factory InvoiceItem.fromMap(Map<String, dynamic> map) {
    return InvoiceItem(
      id: map['id'] as String,
      invoiceId: map['invoice_id'] as String,
      productId: map['product_id'] as String? ?? '',
      productName: map['product_name'] as String,
      productNameSecondary: map['product_name_secondary'] as String? ?? '',
      quantity: (map['quantity'] as num?)?.toInt() ?? 1,
      unitPriceCents: (map['unit_price_cents'] as num?)?.toInt() ?? 0,
      taxRateBasisPoints: (map['tax_rate_basis_points'] as num?)?.toInt() ?? 0,
      taxCents: (map['tax_cents'] as num?)?.toInt() ?? 0,
      discountCents: (map['discount_cents'] as num?)?.toInt() ?? 0,
      lineTotalCents: (map['line_total_cents'] as num?)?.toInt() ?? 0,
      itemMetadataJson: map['item_metadata_json'] as String? ?? '{}',
    );
  }
}
