import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'business_profile.dart';
import 'category.dart';
import 'product.dart';
import 'invoice.dart';
import 'invoice_item.dart';
import 'stock_movement.dart';

class LocalBackup {
  final String exportVersion;
  final DateTime exportedAt;
  final String source;
  final String checksumSha256;
  final BusinessProfile? businessProfile;
  final List<Category> categories;
  final List<Product> products;
  final List<Invoice> invoices;
  final List<InvoiceItem> invoiceItems;
  final List<StockMovement> stockMovements;

  LocalBackup({
    this.exportVersion = '1.0.0',
    DateTime? exportedAt,
    this.source = 'Universal_Billing_Standalone',
    this.checksumSha256 = '',
    this.businessProfile,
    this.categories = const [],
    this.products = const [],
    this.invoices = const [],
    this.invoiceItems = const [],
    this.stockMovements = const [],
  }) : exportedAt = exportedAt ?? DateTime.now();

  static String computePayloadHash(Map<String, dynamic> data) {
    final copy = Map<String, dynamic>.from(data)..remove('checksum_sha256');
    final jsonStr = jsonEncode(copy);
    return sha256.convert(utf8.encode(jsonStr)).toString();
  }

  Map<String, dynamic> toMap() {
    final payload = {
      'export_version': exportVersion,
      'exported_at': exportedAt.toIso8601String(),
      'source': source,
      'business_profile': businessProfile?.toMap(),
      'categories': categories.map((c) => c.toMap()).toList(),
      'products': products.map((p) => p.toMap()).toList(),
      'invoices': invoices.map((i) => i.toMap()).toList(),
      'invoice_items': invoiceItems.map((it) => it.toMap()).toList(),
      'stock_movements': stockMovements.map((s) => s.toMap()).toList(),
    };
    final hash = computePayloadHash(payload);
    payload['checksum_sha256'] = hash;
    return payload;
  }

  factory LocalBackup.fromMap(Map<String, dynamic> map) {
    final expectedHash = map['checksum_sha256'] as String? ?? '';
    if (expectedHash.isNotEmpty) {
      final actualHash = computePayloadHash(map);
      if (expectedHash != actualHash) {
        throw FormatException('Backup checksum verification failed: data may be corrupted or tampered.');
      }
    }

    return LocalBackup(
      exportVersion: map['export_version'] as String? ?? '1.0.0',
      exportedAt: DateTime.tryParse(map['exported_at'] as String? ?? '') ?? DateTime.now(),
      source: map['source'] as String? ?? 'Universal_Billing_Standalone',
      checksumSha256: expectedHash,
      businessProfile: map['business_profile'] != null
          ? BusinessProfile.fromMap(Map<String, dynamic>.from(map['business_profile']))
          : null,
      categories: (map['categories'] as List<dynamic>? ?? [])
          .map((c) => Category.fromMap(Map<String, dynamic>.from(c)))
          .toList(),
      products: (map['products'] as List<dynamic>? ?? [])
          .map((p) => Product.fromMap(Map<String, dynamic>.from(p)))
          .toList(),
      invoices: (map['invoices'] as List<dynamic>? ?? [])
          .map((i) => Invoice.fromMap(Map<String, dynamic>.from(i)))
          .toList(),
      invoiceItems: (map['invoice_items'] as List<dynamic>? ?? [])
          .map((it) => InvoiceItem.fromMap(Map<String, dynamic>.from(it)))
          .toList(),
      stockMovements: (map['stock_movements'] as List<dynamic>? ?? [])
          .map((s) => StockMovement.fromMap(Map<String, dynamic>.from(s)))
          .toList(),
    );
  }
}
