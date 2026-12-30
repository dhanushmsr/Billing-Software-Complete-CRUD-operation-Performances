import 'package:flutter_test/flutter_test.dart';
import 'package:universal_billing/core/constants.dart';
import 'package:universal_billing/data/repositories/coordinator/repository_coordinator.dart';
import 'package:universal_billing/data/repositories/local/sqlite_business_repository.dart';
import 'package:universal_billing/data/repositories/local/sqlite_catalog_repository.dart';
import 'package:universal_billing/data/repositories/local/sqlite_invoice_repository.dart';
import 'package:universal_billing/data/repositories/saas/saas_business_repository.dart';
import 'package:universal_billing/data/repositories/saas/saas_catalog_repository.dart';
import 'package:universal_billing/data/repositories/saas/saas_invoice_repository.dart';
import 'package:universal_billing/domain/models/business_profile.dart';
import 'package:universal_billing/domain/models/category.dart';
import 'package:universal_billing/domain/models/invoice.dart';
import 'package:universal_billing/domain/models/invoice_item.dart';
import 'package:universal_billing/domain/models/product.dart';
import 'package:universal_billing/domain/models/stock_movement.dart';
import 'package:universal_billing/domain/repositories/i_business_repository.dart';
import 'package:universal_billing/domain/repositories/i_catalog_repository.dart';
import 'package:universal_billing/domain/repositories/i_invoice_repository.dart';
import 'package:universal_billing/services/api_client.dart';

class FakeLocalCatalogRepo implements SqliteCatalogRepository {
  final List<Product> products = [];
  final List<Category> categories = [];

  @override
  Future<List<Category>> getCategories() async => categories;

  @override
  Future<void> saveCategory(Category category) async => categories.add(category);

  @override
  Future<void> deleteCategory(String id) async => categories.removeWhere((c) => c.id == id);

  @override
  Future<List<Product>> getProducts({String? query, String? categoryId, bool? lowStockOnly}) async => products;

  @override
  Future<Product?> getProductById(String id) async => products.firstWhere((p) => p.id == id);

  @override
  Future<Product?> getProductByBarcode(String barcode) async => products.firstWhere((p) => p.barcode == barcode);

  @override
  Future<void> saveProduct(Product product) async => products.add(product);

  @override
  Future<Map<String, dynamic>> bulkSaveProducts(List<Product> items, {String duplicateStrategy = 'skip', bool dryRun = false}) async {
    products.addAll(items);
    return {'success': true, 'imported_count': items.length, 'updated_count': 0, 'skipped_count': 0, 'errors': []};
  }

  @override
  Future<void> deleteProduct(String id) async => products.removeWhere((p) => p.id == id);

  @override
  Future<void> recordStockMovement({
    required String productId,
    required int quantityChange,
    required String movementType,
    String referenceId = '',
    String notes = '',
  }) async {}

  @override
  Future<List<StockMovement>> getStockMovements(String productId) async => [];

  @override
  Future<int> getLowStockCount() async => products.where((p) => p.isLowStock).length;
}

class FakeSaasCatalogRepo implements SaasCatalogRepository {
  final List<Product> saasProducts = [];

  @override
  Future<List<Category>> getCategories() async => [];

  @override
  Future<void> saveCategory(Category category) async {}

  @override
  Future<void> deleteCategory(String id) async {}

  @override
  Future<List<Product>> getProducts({String? query, String? categoryId, bool? lowStockOnly}) async => saasProducts;

  @override
  Future<Product?> getProductById(String id) async => null;

  @override
  Future<Product?> getProductByBarcode(String barcode) async => null;

  @override
  Future<void> saveProduct(Product product) async => saasProducts.add(product);

  @override
  Future<Map<String, dynamic>> bulkSaveProducts(List<Product> items, {String duplicateStrategy = 'skip', bool dryRun = false}) async {
    saasProducts.addAll(items);
    return {'success': true, 'imported_count': items.length, 'updated_count': 0, 'skipped_count': 0, 'errors': []};
  }

  @override
  Future<void> deleteProduct(String id) async {}

  @override
  Future<void> recordStockMovement({
    required String productId,
    required int quantityChange,
    required String movementType,
    String referenceId = '',
    String notes = '',
  }) async {}

  @override
  Future<List<StockMovement>> getStockMovements(String productId) async => [];

  @override
  Future<int> getLowStockCount() async => saasProducts.where((p) => p.isLowStock).length;
}

void main() {
  group('Dynamic Repository Coordinator Switching Tests', () {
    late FakeLocalCatalogRepo localRepo;
    late FakeSaasCatalogRepo saasRepo;
    late DynamicCatalogRepository dynamicCatalogRepo;
    AppMode currentMode = AppMode.offlineStandalone;
    String? currentToken;

    setUp(() {
      localRepo = FakeLocalCatalogRepo();
      saasRepo = FakeSaasCatalogRepo();

      localRepo.products.add(Product(
        id: 'local-prod-1',
        nameEn: 'Local Offline Product',
        unitPriceCents: 1000,
      ));

      saasRepo.saasProducts.add(Product(
        id: 'saas-prod-1',
        nameEn: 'Cloud SaaS Product',
        unitPriceCents: 5000,
      ));

      dynamicCatalogRepo = DynamicCatalogRepository(
        localRepo: localRepo as SqliteCatalogRepository,
        saasRepo: saasRepo as SaasCatalogRepository,
        getAppMode: () => currentMode,
        getToken: () => currentToken,
      );
    });

    test('In Offline Standalone mode, reads from local repository', () async {
      currentMode = AppMode.offlineStandalone;
      currentToken = null;

      final products = await dynamicCatalogRepo.getProducts();
      expect(products.length, 1);
      expect(products.first.nameEn, 'Local Offline Product');
    });

    test('In Online SaaS mode with auth token, reads from SaaS repository', () async {
      currentMode = AppMode.onlineSaas;
      currentToken = 'valid-jwt-bearer-token';

      final products = await dynamicCatalogRepo.getProducts();
      expect(products.length, 1);
      expect(products.first.nameEn, 'Cloud SaaS Product');
    });

    test('In Online SaaS mode without auth token, falls back safely to local repository', () async {
      currentMode = AppMode.onlineSaas;
      currentToken = null;

      final products = await dynamicCatalogRepo.getProducts();
      expect(products.length, 1);
      expect(products.first.nameEn, 'Local Offline Product');
    });
  });

  group('ApiClient Tests', () {
    test('Token injection and base URL configuration', () {
      final client = ApiClient(baseUrl: 'https://test-api.example.com/api/v1');
      expect(client.baseUrl, 'https://test-api.example.com/api/v1');

      client.setAuthToken('test-jwt-token-999');
      expect(client.authToken, 'test-jwt-token-999');

      client.setAuthToken(null);
      expect(client.authToken, isNull);
    });
  });
}
