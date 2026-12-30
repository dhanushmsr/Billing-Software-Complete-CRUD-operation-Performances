import '../models/category.dart';
import '../models/product.dart';
import '../models/stock_movement.dart';

abstract class ICatalogRepository {
  Future<List<Category>> getCategories();
  Future<void> saveCategory(Category category);
  Future<void> deleteCategory(String id);

  Future<List<Product>> getProducts({String? query, String? categoryId, bool? lowStockOnly});
  Future<Product?> getProductById(String id);
  Future<Product?> getProductByBarcode(String barcode);
  Future<void> saveProduct(Product product);
  Future<Map<String, dynamic>> bulkSaveProducts(
    List<Product> products, {
    String duplicateStrategy = 'skip',
    bool dryRun = false,
  });
  Future<void> deleteProduct(String id);

  Future<void> recordStockMovement({
    required String productId,
    required int quantityChange,
    required String movementType,
    String referenceId = '',
    String notes = '',
  });

  Future<List<StockMovement>> getStockMovements(String productId);
  Future<int> getLowStockCount();
}
