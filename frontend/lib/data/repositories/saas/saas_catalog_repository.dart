import 'dart:convert';
import '../../../domain/models/category.dart';
import '../../../domain/models/product.dart';
import '../../../domain/models/stock_movement.dart';
import '../../../domain/repositories/i_catalog_repository.dart';
import '../../../services/api_client.dart';

class SaasCatalogRepository implements ICatalogRepository {
  final ApiClient _apiClient;

  SaasCatalogRepository(this._apiClient);

  Category _mapCategory(Map<String, dynamic> doc) {
    return Category(
      id: doc['category_id'] as String? ?? doc['id'] as String? ?? '',
      name: doc['name'] as String? ?? '',
      description: doc['description'] as String? ?? '',
      createdAt: doc['created_at'] != null ? DateTime.tryParse(doc['created_at'].toString()) ?? DateTime.now() : DateTime.now(),
    );
  }

  Product _mapProduct(Map<String, dynamic> doc) {
    dynamic indAttr = doc['industry_attributes'] ?? doc['industry_attributes_json'];
    String indAttrStr = '{}';
    if (indAttr is Map) {
      indAttrStr = jsonEncode(indAttr);
    } else if (indAttr is String && indAttr.isNotEmpty) {
      indAttrStr = indAttr;
    }

    return Product(
      id: doc['product_id'] as String? ?? doc['id'] as String? ?? '',
      categoryId: doc['category_id'] as String? ?? '',
      sku: doc['sku'] as String? ?? '',
      barcode: doc['barcode'] as String? ?? '',
      nameEn: doc['name_en'] as String? ?? '',
      nameSecondary: doc['name_secondary'] as String? ?? '',
      unit: doc['unit'] as String? ?? 'PCS',
      unitPriceCents: (doc['unit_price_cents'] as num?)?.toInt() ?? 0,
      purchasePriceCents: (doc['purchase_price_cents'] as num?)?.toInt() ?? 0,
      taxRateBasisPoints: (doc['tax_rate_basis_points'] as num?)?.toInt() ?? 0,
      taxInclusive: doc['tax_inclusive'] == true || doc['tax_inclusive'] == 1,
      stockQuantity: (doc['stock_quantity'] as num?)?.toInt() ?? 0,
      minStockAlert: (doc['min_stock_alert'] as num?)?.toInt() ?? 10,
      isActive: doc['is_active'] != false && doc['is_active'] != 0,
      imageUrl: doc['image_url'] as String? ?? '',
      industryAttributesJson: indAttrStr,
      createdAt: doc['created_at'] != null ? DateTime.tryParse(doc['created_at'].toString()) : null,
      updatedAt: doc['updated_at'] != null ? DateTime.tryParse(doc['updated_at'].toString()) : null,
    );
  }

  @override
  Future<List<Category>> getCategories() async {
    final response = await _apiClient.get('/catalog/categories');
    if (response is List) {
      return response.map((item) => _mapCategory(item as Map<String, dynamic>)).toList();
    }
    return [];
  }

  @override
  Future<void> saveCategory(Category category) async {
    await _apiClient.post('/catalog/categories', body: {
      'name': category.name,
      'description': category.description,
    });
  }

  @override
  Future<void> deleteCategory(String id) async {
    // In SaaS mode, category deactivation/deletion
  }

  @override
  Future<List<Product>> getProducts({String? query, String? categoryId, bool? lowStockOnly}) async {
    final queryParams = <String, dynamic>{
      'limit': 200,
    };
    if (query != null && query.trim().isNotEmpty) {
      queryParams['search'] = query.trim();
    }
    if (categoryId != null && categoryId.isNotEmpty) {
      queryParams['category_id'] = categoryId;
    }
    if (lowStockOnly == true) {
      queryParams['low_stock_only'] = true;
    }

    final response = await _apiClient.get('/catalog/products', queryParams: queryParams);
    if (response is List) {
      return response.map((item) => _mapProduct(item as Map<String, dynamic>)).toList();
    }
    return [];
  }

  @override
  Future<Product?> getProductById(String id) async {
    try {
      final response = await _apiClient.get('/catalog/products/$id');
      if (response is Map<String, dynamic>) {
        return _mapProduct(response);
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<Product?> getProductByBarcode(String barcode) async {
    if (barcode.trim().isEmpty) return null;
    final products = await getProducts(query: barcode.trim());
    for (final p in products) {
      if (p.barcode == barcode.trim()) return p;
    }
    return products.isNotEmpty ? products.first : null;
  }

  Map<String, dynamic> _productToPayload(Product product) {
    Map<String, dynamic> attrMap = {};
    try {
      if (product.industryAttributesJson.isNotEmpty) {
        attrMap = jsonDecode(product.industryAttributesJson) as Map<String, dynamic>;
      }
    } catch (_) {}

    return {
      'category_id': product.categoryId,
      'sku': product.sku.isNotEmpty ? product.sku : 'SKU-${DateTime.now().millisecondsSinceEpoch}',
      'barcode': product.barcode,
      'name_en': product.nameEn,
      'name_secondary': product.nameSecondary,
      'unit': product.unit,
      'unit_price_cents': product.unitPriceCents,
      'purchase_price_cents': product.purchasePriceCents,
      'tax_rate_basis_points': product.taxRateBasisPoints,
      'tax_inclusive': product.taxInclusive,
      'stock_quantity': product.stockQuantity,
      'min_stock_alert': product.minStockAlert,
      'image_url': product.imageUrl,
      'industry_attributes': attrMap,
    };
  }

  @override
  Future<void> saveProduct(Product product) async {
    final body = _productToPayload(product);

    if (product.id.isNotEmpty && !product.id.startsWith('temp-')) {
      final updateBody = Map<String, dynamic>.from(body)
        ..remove('sku')
        ..remove('stock_quantity');
      await _apiClient.put('/catalog/products/${product.id}', body: updateBody);
      return;
    }

    await _apiClient.post('/catalog/products', body: body);
  }

  @override
  Future<Map<String, dynamic>> bulkSaveProducts(
    List<Product> products, {
    String duplicateStrategy = 'skip',
    bool dryRun = false,
  }) async {
    final res = await _apiClient.post('/catalog/products/bulk', body: {
      'products': products.map(_productToPayload).toList(),
      'duplicate_strategy': duplicateStrategy,
      'dry_run': dryRun,
    });
    if (res is Map<String, dynamic>) {
      return res;
    }
    return {'success': true, 'imported_count': products.length, 'updated_count': 0, 'skipped_count': 0, 'errors': []};
  }

  @override
  Future<void> deleteProduct(String id) async {
    await _apiClient.delete('/catalog/products/$id');
  }

  @override
  Future<void> recordStockMovement({
    required String productId,
    required int quantityChange,
    required String movementType,
    String referenceId = '',
    String notes = '',
  }) async {
    // In SaaS mode, stock adjustments are tracked on the backend
  }

  @override
  Future<List<StockMovement>> getStockMovements(String productId) async {
    return [];
  }

  @override
  Future<int> getLowStockCount() async {
    try {
      final lowStockProducts = await getProducts(lowStockOnly: true);
      return lowStockProducts.length;
    } catch (_) {
      return 0;
    }
  }
}
