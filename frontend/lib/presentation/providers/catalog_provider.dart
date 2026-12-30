import 'package:flutter/foundation.dart' hide Category;
import '../../domain/models/category.dart';
import '../../domain/models/product.dart';
import '../../domain/repositories/i_catalog_repository.dart';

class CatalogProvider extends ChangeNotifier {
  final ICatalogRepository _catalogRepo;

  List<Product> _products = [];
  List<Category> _categories = [];
  int _lowStockCount = 0;
  bool _isLoading = false;
  String _searchQuery = '';
  String? _selectedCategoryId;

  CatalogProvider(this._catalogRepo);

  List<Product> get products => _products;
  List<Category> get categories => _categories;
  int get lowStockCount => _lowStockCount;
  bool get isLoading => _isLoading;
  String get searchQuery => _searchQuery;
  String? get selectedCategoryId => _selectedCategoryId;

  Future<void> loadCatalog({String? query, String? categoryId, bool? lowStockOnly}) async {
    _isLoading = true;
    _searchQuery = query ?? _searchQuery;
    _selectedCategoryId = categoryId;
    notifyListeners();

    try {
      _products = await _catalogRepo.getProducts(
        query: _searchQuery,
        categoryId: _selectedCategoryId,
        lowStockOnly: lowStockOnly,
      );
      _categories = await _catalogRepo.getCategories();
      _lowStockCount = await _catalogRepo.getLowStockCount();
    } catch (e) {
      debugPrint('Error loading catalog: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> saveProduct(Product product) async {
    await _catalogRepo.saveProduct(product);
    await loadCatalog();
  }

  Future<Map<String, dynamic>> bulkSaveProducts(
    List<Product> products, {
    String duplicateStrategy = 'skip',
    bool dryRun = false,
  }) async {
    final res = await _catalogRepo.bulkSaveProducts(
      products,
      duplicateStrategy: duplicateStrategy,
      dryRun: dryRun,
    );
    if (!dryRun) {
      await loadCatalog();
    }
    return res;
  }

  Future<void> deleteProduct(String id) async {
    await _catalogRepo.deleteProduct(id);
    await loadCatalog();
  }

  Future<void> saveCategory(Category category) async {
    await _catalogRepo.saveCategory(category);
    await loadCatalog();
  }
}
