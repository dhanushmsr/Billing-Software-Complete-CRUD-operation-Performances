class BusinessProfile {
  final String id;
  final String name;
  final String legalName;
  final String address;
  final String phone;
  final String email;
  final String taxId; // GSTIN / VAT ID
  final String currencyCode;
  final String currencySymbol;
  final String logoPath;
  final String invoiceFooter;
  final String adminPinHash; // Securely hashed local PIN for admin features
  final DateTime createdAt;
  final DateTime updatedAt;

  BusinessProfile({
    required this.id,
    required this.name,
    this.legalName = '',
    this.address = '',
    this.phone = '',
    this.email = '',
    this.taxId = '',
    this.currencyCode = 'INR',
    this.currencySymbol = '₹',
    this.logoPath = '',
    this.invoiceFooter = 'Thank you for your business!',
    this.adminPinHash = '',
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'legal_name': legalName,
      'address': address,
      'phone': phone,
      'email': email,
      'tax_id': taxId,
      'currency_code': currencyCode,
      'currency_symbol': currencySymbol,
      'logo_path': logoPath,
      'invoice_footer': invoiceFooter,
      'admin_pin_hash': adminPinHash,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }

  factory BusinessProfile.fromMap(Map<String, dynamic> map) {
    return BusinessProfile(
      id: map['id'] as String,
      name: map['name'] as String,
      legalName: map['legal_name'] as String? ?? '',
      address: map['address'] as String? ?? '',
      phone: map['phone'] as String? ?? '',
      email: map['email'] as String? ?? '',
      taxId: map['tax_id'] as String? ?? '',
      currencyCode: map['currency_code'] as String? ?? 'INR',
      currencySymbol: map['currency_symbol'] as String? ?? '₹',
      logoPath: map['logo_path'] as String? ?? '',
      invoiceFooter: map['invoice_footer'] as String? ?? 'Thank you for your business!',
      adminPinHash: map['admin_pin_hash'] as String? ?? '',
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ?? DateTime.now(),
      updatedAt: DateTime.tryParse(map['updated_at'] as String? ?? '') ?? DateTime.now(),
    );
  }
}
