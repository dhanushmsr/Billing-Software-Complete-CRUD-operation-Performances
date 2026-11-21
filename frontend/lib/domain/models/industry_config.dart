import 'dart:convert';

enum IndustryType {
  general,
  pharmacy,
  supermarket,
  fashion,
  restaurant,
  electronics,
  wholesale,
}

extension IndustryTypeExtension on IndustryType {
  String get displayName {
    switch (this) {
      case IndustryType.pharmacy:
        return 'Pharmacy / Healthcare';
      case IndustryType.supermarket:
        return 'Supermarket / Grocery';
      case IndustryType.fashion:
        return 'Fashion / Apparel';
      case IndustryType.restaurant:
        return 'Restaurant / F&B';
      case IndustryType.electronics:
        return 'Electronics & Appliances';
      case IndustryType.wholesale:
        return 'Wholesale & B2B Distribution';
      case IndustryType.general:
        return 'General Retail';
    }
  }

  String get id => name;

  static IndustryType fromString(String? val) {
    if (val == null) return IndustryType.general;
    return IndustryType.values.firstWhere(
      (e) => e.name.toLowerCase() == val.toLowerCase(),
      orElse: () => IndustryType.general,
    );
  }
}

/// Comprehensive model for industry-specific product and line-item attributes.
class IndustryAttributes {
  // Pharmacy
  final String? batchNumber;
  final String? expiryDate; // YYYY-MM-DD
  final String? manufacturer;
  final String? composition;
  final bool requiresPrescription;

  // Supermarket
  final bool isWeighed;
  final double? unitWeightKg;
  final int promotionalDiscountPercent;

  // Fashion
  final String? size;
  final String? color;
  final String? styleCode;
  final List<Map<String, dynamic>> variants;

  // Restaurant
  final String? tableNumber;
  final String? kotNumber;
  final String? course; // Starter, Main, Dessert, Drink
  final bool isVeg;
  final String? orderNotes;

  // Electronics
  final String? serialNumber;
  final String? imei;
  final int warrantyMonths;
  final String? serviceNotes;

  // Wholesale
  final List<Map<String, dynamic>> tieredPricing; // [{min_qty: 10, unit_price_cents: 800}]
  final bool creditAllowed;
  final int creditLimitCents;

  // General custom fields
  final Map<String, dynamic> customFields;

  IndustryAttributes({
    this.batchNumber,
    this.expiryDate,
    this.manufacturer,
    this.composition,
    this.requiresPrescription = false,
    this.isWeighed = false,
    this.unitWeightKg,
    this.promotionalDiscountPercent = 0,
    this.size,
    this.color,
    this.styleCode,
    this.variants = const [],
    this.tableNumber,
    this.kotNumber,
    this.course,
    this.isVeg = true,
    this.orderNotes,
    this.serialNumber,
    this.imei,
    this.warrantyMonths = 0,
    this.serviceNotes,
    this.tieredPricing = const [],
    this.creditAllowed = false,
    this.creditLimitCents = 0,
    this.customFields = const {},
  });

  Map<String, dynamic> toMap() {
    return {
      if (batchNumber != null) 'batch_number': batchNumber,
      if (expiryDate != null) 'expiry_date': expiryDate,
      if (manufacturer != null) 'manufacturer': manufacturer,
      if (composition != null) 'composition': composition,
      'requires_prescription': requiresPrescription,
      'is_weighed': isWeighed,
      if (unitWeightKg != null) 'unit_weight_kg': unitWeightKg,
      'promotional_discount_percent': promotionalDiscountPercent,
      if (size != null) 'size': size,
      if (color != null) 'color': color,
      if (styleCode != null) 'style_code': styleCode,
      'variants': variants,
      if (tableNumber != null) 'table_number': tableNumber,
      if (kotNumber != null) 'kot_number': kotNumber,
      if (course != null) 'course': course,
      'is_veg': isVeg,
      if (orderNotes != null) 'order_notes': orderNotes,
      if (serialNumber != null) 'serial_number': serialNumber,
      if (imei != null) 'imei': imei,
      'warranty_months': warrantyMonths,
      if (serviceNotes != null) 'service_notes': serviceNotes,
      'tiered_pricing': tieredPricing,
      'credit_allowed': creditAllowed,
      'credit_limit_cents': creditLimitCents,
      'custom_fields': customFields,
    };
  }

  String toJson() => jsonEncode(toMap());

  factory IndustryAttributes.fromMap(Map<String, dynamic> map) {
    return IndustryAttributes(
      batchNumber: map['batch_number'] as String?,
      expiryDate: map['expiry_date'] as String?,
      manufacturer: map['manufacturer'] as String?,
      composition: map['composition'] as String?,
      requiresPrescription: map['requires_prescription'] == true,
      isWeighed: map['is_weighed'] == true,
      unitWeightKg: (map['unit_weight_kg'] as num?)?.toDouble(),
      promotionalDiscountPercent: (map['promotional_discount_percent'] as num?)?.toInt() ?? 0,
      size: map['size'] as String?,
      color: map['color'] as String?,
      styleCode: map['style_code'] as String?,
      variants: (map['variants'] as List<dynamic>?)
              ?.map((e) => Map<String, dynamic>.from(e as Map))
              .toList() ??
          const [],
      tableNumber: map['table_number'] as String?,
      kotNumber: map['kot_number'] as String?,
      course: map['course'] as String?,
      isVeg: map['is_veg'] ?? true,
      orderNotes: map['order_notes'] as String?,
      serialNumber: map['serial_number'] as String?,
      imei: map['imei'] as String?,
      warrantyMonths: (map['warranty_months'] as num?)?.toInt() ?? 0,
      serviceNotes: map['service_notes'] as String?,
      tieredPricing: (map['tiered_pricing'] as List<dynamic>?)
              ?.map((e) => Map<String, dynamic>.from(e as Map))
              .toList() ??
          const [],
      creditAllowed: map['credit_allowed'] == true,
      creditLimitCents: (map['credit_limit_cents'] as num?)?.toInt() ?? 0,
      customFields: map['custom_fields'] is Map
          ? Map<String, dynamic>.from(map['custom_fields'] as Map)
          : const {},
    );
  }

  factory IndustryAttributes.fromJson(String jsonStr) {
    try {
      final decoded = jsonDecode(jsonStr);
      if (decoded is Map<String, dynamic>) {
        return IndustryAttributes.fromMap(decoded);
      }
    } catch (_) {}
    return IndustryAttributes();
  }

  IndustryAttributes copyWith({
    String? batchNumber,
    String? expiryDate,
    String? manufacturer,
    String? composition,
    bool? requiresPrescription,
    bool? isWeighed,
    double? unitWeightKg,
    int? promotionalDiscountPercent,
    String? size,
    String? color,
    String? styleCode,
    List<Map<String, dynamic>>? variants,
    String? tableNumber,
    String? kotNumber,
    String? course,
    bool? isVeg,
    String? orderNotes,
    String? serialNumber,
    String? imei,
    int? warrantyMonths,
    String? serviceNotes,
    List<Map<String, dynamic>>? tieredPricing,
    bool? creditAllowed,
    int? creditLimitCents,
    Map<String, dynamic>? customFields,
  }) {
    return IndustryAttributes(
      batchNumber: batchNumber ?? this.batchNumber,
      expiryDate: expiryDate ?? this.expiryDate,
      manufacturer: manufacturer ?? this.manufacturer,
      composition: composition ?? this.composition,
      requiresPrescription: requiresPrescription ?? this.requiresPrescription,
      isWeighed: isWeighed ?? this.isWeighed,
      unitWeightKg: unitWeightKg ?? this.unitWeightKg,
      promotionalDiscountPercent: promotionalDiscountPercent ?? this.promotionalDiscountPercent,
      size: size ?? this.size,
      color: color ?? this.color,
      styleCode: styleCode ?? this.styleCode,
      variants: variants ?? this.variants,
      tableNumber: tableNumber ?? this.tableNumber,
      kotNumber: kotNumber ?? this.kotNumber,
      course: course ?? this.course,
      isVeg: isVeg ?? this.isVeg,
      orderNotes: orderNotes ?? this.orderNotes,
      serialNumber: serialNumber ?? this.serialNumber,
      imei: imei ?? this.imei,
      warrantyMonths: warrantyMonths ?? this.warrantyMonths,
      serviceNotes: serviceNotes ?? this.serviceNotes,
      tieredPricing: tieredPricing ?? this.tieredPricing,
      creditAllowed: creditAllowed ?? this.creditAllowed,
      creditLimitCents: creditLimitCents ?? this.creditLimitCents,
      customFields: customFields ?? this.customFields,
    );
  }

  /// Calculates tiered unit price for wholesale based on quantity purchased.
  int resolveUnitPrice(int defaultPriceCents, int quantity) {
    if (tieredPricing.isEmpty) return defaultPriceCents;
    int bestPrice = defaultPriceCents;
    int maxTierMet = 0;
    for (final tier in tieredPricing) {
      final minQty = (tier['min_qty'] as num?)?.toInt() ?? 0;
      final priceCents = (tier['unit_price_cents'] as num?)?.toInt() ?? defaultPriceCents;
      if (quantity >= minQty && minQty >= maxTierMet) {
        maxTierMet = minQty;
        bestPrice = priceCents;
      }
    }
    return bestPrice;
  }
}
