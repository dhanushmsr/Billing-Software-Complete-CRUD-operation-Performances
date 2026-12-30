class Product {
  final String id;
  final String categoryId;
  final String sku;
  final String barcode;
  final String nameEn;
  final String nameSecondary;
  final String unit;
  final int unitPriceCents;
  final int purchasePriceCents;
  final int taxRateBasisPoints; // e.g. 1800 = 18.00%
  final bool taxInclusive;
  final int stockQuantity;
  final int minStockAlert;
  final bool isActive;
  final String imageUrl;
  final String industryAttributesJson;
  final DateTime createdAt;
  final DateTime updatedAt;

  Product({
    required this.id,
    this.categoryId = '',
    this.sku = '',
    this.barcode = '',
    required this.nameEn,
    this.nameSecondary = '',
    this.unit = 'PCS',
    required this.unitPriceCents,
    this.purchasePriceCents = 0,
    this.taxRateBasisPoints = 0,
    this.taxInclusive = true,
    this.stockQuantity = 0,
    this.minStockAlert = 10,
    this.isActive = true,
    this.imageUrl = '',
    this.industryAttributesJson = '{}',
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  bool get isLowStock => stockQuantity <= minStockAlert;

  Product copyWith({
    String? categoryId,
    String? sku,
    String? barcode,
    String? nameEn,
    String? nameSecondary,
    String? unit,
    int? unitPriceCents,
    int? purchasePriceCents,
    int? taxRateBasisPoints,
    bool? taxInclusive,
    int? stockQuantity,
    int? minStockAlert,
    bool? isActive,
    String? imageUrl,
    String? industryAttributesJson,
  }) {
    return Product(
      id: id,
      categoryId: categoryId ?? this.categoryId,
      sku: sku ?? this.sku,
      barcode: barcode ?? this.barcode,
      nameEn: nameEn ?? this.nameEn,
      nameSecondary: nameSecondary ?? this.nameSecondary,
      unit: unit ?? this.unit,
      unitPriceCents: unitPriceCents ?? this.unitPriceCents,
      purchasePriceCents: purchasePriceCents ?? this.purchasePriceCents,
      taxRateBasisPoints: taxRateBasisPoints ?? this.taxRateBasisPoints,
      taxInclusive: taxInclusive ?? this.taxInclusive,
      stockQuantity: stockQuantity ?? this.stockQuantity,
      minStockAlert: minStockAlert ?? this.minStockAlert,
      isActive: isActive ?? this.isActive,
      imageUrl: imageUrl ?? this.imageUrl,
      industryAttributesJson: industryAttributesJson ?? this.industryAttributesJson,
      createdAt: createdAt,
      updatedAt: DateTime.now(),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'category_id': categoryId,
      'sku': sku,
      'barcode': barcode,
      'name_en': nameEn,
      'name_secondary': nameSecondary,
      'unit': unit,
      'unit_price_cents': unitPriceCents,
      'purchase_price_cents': purchasePriceCents,
      'tax_rate_basis_points': taxRateBasisPoints,
      'tax_inclusive': taxInclusive ? 1 : 0,
      'stock_quantity': stockQuantity,
      'min_stock_alert': minStockAlert,
      'is_active': isActive ? 1 : 0,
      'image_url': imageUrl,
      'industry_attributes_json': industryAttributesJson,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }

  factory Product.fromMap(Map<String, dynamic> map) {
    return Product(
      id: map['id'] as String,
      categoryId: map['category_id'] as String? ?? '',
      sku: map['sku'] as String? ?? '',
      barcode: map['barcode'] as String? ?? '',
      nameEn: map['name_en'] as String,
      nameSecondary: map['name_secondary'] as String? ?? '',
      unit: map['unit'] as String? ?? 'PCS',
      unitPriceCents: (map['unit_price_cents'] as num?)?.toInt() ?? 0,
      purchasePriceCents: (map['purchase_price_cents'] as num?)?.toInt() ?? 0,
      taxRateBasisPoints: (map['tax_rate_basis_points'] as num?)?.toInt() ?? 0,
      taxInclusive: (map['tax_inclusive'] as num?)?.toInt() == 1,
      stockQuantity: (map['stock_quantity'] as num?)?.toInt() ?? 0,
      minStockAlert: (map['min_stock_alert'] as num?)?.toInt() ?? 10,
      isActive: (map['is_active'] as num?)?.toInt() == 1,
      imageUrl: map['image_url'] as String? ?? '',
      industryAttributesJson: map['industry_attributes_json'] as String? ?? '{}',
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ?? DateTime.now(),
      updatedAt: DateTime.tryParse(map['updated_at'] as String? ?? '') ?? DateTime.now(),
    );
  }
}
