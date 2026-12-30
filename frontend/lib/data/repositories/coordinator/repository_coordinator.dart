import '../../../core/constants.dart';
import '../../../domain/models/business_profile.dart';
import '../../../domain/models/category.dart';
import '../../../domain/models/invoice.dart';
import '../../../domain/models/invoice_item.dart';
import '../../../domain/models/product.dart';
import '../../../domain/models/stock_movement.dart';
import '../../../domain/repositories/i_business_repository.dart';
import '../../../domain/repositories/i_catalog_repository.dart';
import '../../../domain/repositories/i_invoice_repository.dart';
import '../../repositories/local/sqlite_business_repository.dart';
import '../../repositories/local/sqlite_catalog_repository.dart';
import '../../repositories/local/sqlite_invoice_repository.dart';
import '../../repositories/saas/saas_business_repository.dart';
import '../../repositories/saas/saas_catalog_repository.dart';
import '../../repositories/saas/saas_invoice_repository.dart';

typedef AppModeGetter = AppMode Function();
typedef AuthTokenGetter = String? Function();

class DynamicCatalogRepository implements ICatalogRepository {
  final SqliteCatalogRepository _localRepo;
  final SaasCatalogRepository _saasRepo;
  final AppModeGetter _getAppMode;
  final AuthTokenGetter _getToken;

  DynamicCatalogRepository({
    required SqliteCatalogRepository localRepo,
    required SaasCatalogRepository saasRepo,
    required AppModeGetter getAppMode,
    required AuthTokenGetter getToken,
  })  : _localRepo = localRepo,
        _saasRepo = saasRepo,
        _getAppMode = getAppMode,
        _getToken = getToken;

  ICatalogRepository get _activeRepo {
    if (_getAppMode() == AppMode.onlineSaas && _getToken() != null && _getToken()!.isNotEmpty) {
      return _saasRepo;
    }
    return _localRepo;
  }

  @override
  Future<List<Category>> getCategories() => _activeRepo.getCategories();

  @override
  Future<void> saveCategory(Category category) => _activeRepo.saveCategory(category);

  @override
  Future<void> deleteCategory(String id) => _activeRepo.deleteCategory(id);

  @override
  Future<List<Product>> getProducts({String? query, String? categoryId, bool? lowStockOnly}) =>
      _activeRepo.getProducts(query: query, categoryId: categoryId, lowStockOnly: lowStockOnly);

  @override
  Future<Product?> getProductById(String id) => _activeRepo.getProductById(id);

  @override
  Future<Product?> getProductByBarcode(String barcode) => _activeRepo.getProductByBarcode(barcode);

  @override
  Future<void> saveProduct(Product product) => _activeRepo.saveProduct(product);

  @override
  Future<Map<String, dynamic>> bulkSaveProducts(
    List<Product> products, {
    String duplicateStrategy = 'skip',
    bool dryRun = false,
  }) =>
      _activeRepo.bulkSaveProducts(
        products,
        duplicateStrategy: duplicateStrategy,
        dryRun: dryRun,
      );

  @override
  Future<void> deleteProduct(String id) => _activeRepo.deleteProduct(id);

  @override
  Future<void> recordStockMovement({
    required String productId,
    required int quantityChange,
    required String movementType,
    String referenceId = '',
    String notes = '',
  }) =>
      _activeRepo.recordStockMovement(
        productId: productId,
        quantityChange: quantityChange,
        movementType: movementType,
        referenceId: referenceId,
        notes: notes,
      );

  @override
  Future<List<StockMovement>> getStockMovements(String productId) =>
      _activeRepo.getStockMovements(productId);

  @override
  Future<int> getLowStockCount() => _activeRepo.getLowStockCount();
}

class DynamicInvoiceRepository implements IInvoiceRepository {
  final SqliteInvoiceRepository _localRepo;
  final SaasInvoiceRepository _saasRepo;
  final AppModeGetter _getAppMode;
  final AuthTokenGetter _getToken;

  DynamicInvoiceRepository({
    required SqliteInvoiceRepository localRepo,
    required SaasInvoiceRepository saasRepo,
    required AppModeGetter getAppMode,
    required AuthTokenGetter getToken,
  })  : _localRepo = localRepo,
        _saasRepo = saasRepo,
        _getAppMode = getAppMode,
        _getToken = getToken;

  IInvoiceRepository get _activeRepo {
    if (_getAppMode() == AppMode.onlineSaas && _getToken() != null && _getToken()!.isNotEmpty) {
      return _saasRepo;
    }
    return _localRepo;
  }

  @override
  Future<Invoice> createInvoice({
    required Invoice invoice,
    required List<InvoiceItem> items,
  }) =>
      _activeRepo.createInvoice(invoice: invoice, items: items);

  @override
  Future<List<Invoice>> getInvoices({
    String? query,
    DateTime? startDate,
    DateTime? endDate,
    int limit = 100,
    int offset = 0,
  }) =>
      _activeRepo.getInvoices(
        query: query,
        startDate: startDate,
        endDate: endDate,
        limit: limit,
        offset: offset,
      );

  @override
  Future<Invoice?> getInvoiceById(String id) => _activeRepo.getInvoiceById(id);

  @override
  Future<Invoice?> getInvoiceByNumber(String invoiceNumber) =>
      _activeRepo.getInvoiceByNumber(invoiceNumber);

  @override
  Future<void> processReturn({
    required String invoiceId,
    required List<InvoiceItem> returnedItems,
    String notes = '',
  }) =>
      _activeRepo.processReturn(
        invoiceId: invoiceId,
        returnedItems: returnedItems,
        notes: notes,
      );

  @override
  Future<void> cancelInvoice({
    required String invoiceId,
    String reason = '',
  }) =>
      _activeRepo.cancelInvoice(invoiceId: invoiceId, reason: reason);

  @override
  Future<DailySalesStats> getDailySalesStats({DateTime? date}) =>
      _activeRepo.getDailySalesStats(date: date);

  @override
  Future<String> generateNextInvoiceNumber() => _activeRepo.generateNextInvoiceNumber();
}

class DynamicBusinessRepository implements IBusinessRepository {
  final SqliteBusinessRepository _localRepo;
  final SaasBusinessRepository _saasRepo;
  final AppModeGetter _getAppMode;
  final AuthTokenGetter _getToken;

  DynamicBusinessRepository({
    required SqliteBusinessRepository localRepo,
    required SaasBusinessRepository saasRepo,
    required AppModeGetter getAppMode,
    required AuthTokenGetter getToken,
  })  : _localRepo = localRepo,
        _saasRepo = saasRepo,
        _getAppMode = getAppMode,
        _getToken = getToken;

  IBusinessRepository get _activeRepo {
    if (_getAppMode() == AppMode.onlineSaas && _getToken() != null && _getToken()!.isNotEmpty) {
      return _saasRepo;
    }
    return _localRepo;
  }

  @override
  Future<BusinessProfile?> getProfile() => _activeRepo.getProfile();

  @override
  Future<void> saveProfile(BusinessProfile profile) => _activeRepo.saveProfile(profile);

  @override
  Future<bool> hasCompletedSetup() => _activeRepo.hasCompletedSetup();

  @override
  Future<String?> getSystemMetadata(String key) => _localRepo.getSystemMetadata(key);

  @override
  Future<void> setSystemMetadata(String key, String value) =>
      _localRepo.setSystemMetadata(key, value);
}
