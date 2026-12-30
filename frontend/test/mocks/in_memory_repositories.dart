import 'package:universal_billing/domain/models/business_profile.dart';
import 'package:universal_billing/domain/models/category.dart';
import 'package:universal_billing/domain/models/invoice.dart';
import 'package:universal_billing/domain/models/invoice_item.dart';
import 'package:universal_billing/domain/models/local_backup.dart';
import 'package:universal_billing/domain/models/product.dart';
import 'package:universal_billing/domain/models/stock_movement.dart';
import 'package:universal_billing/domain/repositories/i_backup_repository.dart';
import 'package:universal_billing/domain/repositories/i_business_repository.dart';
import 'package:universal_billing/domain/repositories/i_catalog_repository.dart';
import 'package:universal_billing/domain/repositories/i_invoice_repository.dart';

class InMemoryBusinessRepository implements IBusinessRepository {
  BusinessProfile? _profile;
  final Map<String, String> _metadata = {};

  InMemoryBusinessRepository([this._profile]);

  @override
  Future<BusinessProfile?> getProfile() async => _profile;

  @override
  Future<void> saveProfile(BusinessProfile profile) async {
    _profile = profile;
  }

  @override
  Future<bool> hasCompletedSetup() async => _profile != null && _profile!.name.isNotEmpty;

  @override
  Future<String?> getSystemMetadata(String key) async => _metadata[key];

  @override
  Future<void> setSystemMetadata(String key, String value) async {
    _metadata[key] = value;
  }
}

class InMemoryCatalogRepository implements ICatalogRepository {
  final List<Category> _categories = [];
  final List<Product> _products = [];
  final List<StockMovement> _movements = [];

  @override
  Future<List<Category>> getCategories() async => List.from(_categories);

  @override
  Future<void> saveCategory(Category category) async {
    _categories.removeWhere((c) => c.id == category.id);
    _categories.add(category);
  }

  @override
  Future<void> deleteCategory(String id) async {
    _categories.removeWhere((c) => c.id == id);
  }

  @override
  Future<List<Product>> getProducts({String? query, String? categoryId, bool? lowStockOnly}) async {
    var result = _products.where((p) => p.isActive).toList();
    if (categoryId != null && categoryId.isNotEmpty) {
      result = result.where((p) => p.categoryId == categoryId).toList();
    }
    if (query != null && query.trim().isNotEmpty) {
      final q = query.trim().toLowerCase();
      result = result.where((p) =>
          p.nameEn.toLowerCase().contains(q) ||
          p.nameSecondary.toLowerCase().contains(q) ||
          p.barcode == query.trim() ||
          p.sku.toLowerCase().contains(q)).toList();
    }
    if (lowStockOnly == true) {
      result = result.where((p) => p.isLowStock).toList();
    }
    return result;
  }

  @override
  Future<Product?> getProductById(String id) async {
    try {
      return _products.firstWhere((p) => p.id == id);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Product?> getProductByBarcode(String barcode) async {
    try {
      return _products.firstWhere((p) => p.barcode == barcode && p.isActive);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveProduct(Product product) async {
    final idx = _products.indexWhere((p) => p.id == product.id);
    if (idx != -1) {
      _products[idx] = product;
    } else {
      _products.add(product);
    }
  }

  @override
  Future<Map<String, dynamic>> bulkSaveProducts(
    List<Product> products, {
    String duplicateStrategy = 'skip',
    bool dryRun = false,
  }) async {
    int imported = 0;
    for (final p in products) {
      if (!dryRun) await saveProduct(p);
      imported++;
    }
    return {
      'success': true,
      'total_rows': products.length,
      'imported_count': imported,
      'updated_count': 0,
      'skipped_count': 0,
      'errors': [],
    };
  }

  @override
  Future<void> deleteProduct(String id) async {
    final idx = _products.indexWhere((p) => p.id == id);
    if (idx != -1) {
      _products[idx] = _products[idx].copyWith(isActive: false);
    }
  }

  @override
  Future<void> recordStockMovement({
    required String productId,
    required int quantityChange,
    required String movementType,
    String referenceId = '',
    String notes = '',
  }) async {
    final p = await getProductById(productId);
    if (p == null) return;
    final newStock = p.stockQuantity + quantityChange;
    await saveProduct(p.copyWith(stockQuantity: newStock));
    _movements.add(StockMovement(
      id: 'mov-${_movements.length + 1}',
      productId: productId,
      movementType: movementType,
      quantityChange: quantityChange,
      quantityAfter: newStock,
      referenceId: referenceId,
      notes: notes,
    ));
  }

  @override
  Future<List<StockMovement>> getStockMovements(String productId) async {
    return _movements.where((m) => m.productId == productId).toList();
  }

  @override
  Future<int> getLowStockCount() async {
    return _products.where((p) => p.isActive && p.isLowStock).length;
  }
}

class InMemoryInvoiceRepository implements IInvoiceRepository {
  final List<Invoice> _invoices = [];
  final ICatalogRepository catalogRepo;
  int _sequence = 1;

  InMemoryInvoiceRepository(this.catalogRepo);

  @override
  Future<String> generateNextInvoiceNumber() async {
    final numStr = 'INV-202611-${_sequence.toString().padLeft(4, '0')}';
    _sequence++;
    return numStr;
  }

  @override
  Future<Invoice> createInvoice({required Invoice invoice, required List<InvoiceItem> items}) async {
    final inv = invoice.copyWith(items: items);
    _invoices.add(inv);
    for (final it in items) {
      if (it.productId.isNotEmpty) {
        await catalogRepo.recordStockMovement(
          productId: it.productId,
          quantityChange: -it.quantity,
          movementType: 'SALE',
          referenceId: invoice.id,
        );
      }
    }
    return inv;
  }

  @override
  Future<List<Invoice>> getInvoices({String? query, DateTime? startDate, DateTime? endDate, int limit = 100, int offset = 0}) async {
    var res = List<Invoice>.from(_invoices);
    if (query != null && query.isNotEmpty) {
      final q = query.toLowerCase();
      res = res.where((i) =>
          i.invoiceNumber.toLowerCase().contains(q) ||
          i.customerName.toLowerCase().contains(q) ||
          i.customerPhone.contains(q)).toList();
    }
    return res;
  }

  @override
  Future<Invoice?> getInvoiceById(String id) async {
    try {
      return _invoices.firstWhere((i) => i.id == id);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Invoice?> getInvoiceByNumber(String invoiceNumber) async {
    try {
      return _invoices.firstWhere((i) => i.invoiceNumber == invoiceNumber);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> processReturn({required String invoiceId, required List<InvoiceItem> returnedItems, String notes = ''}) async {
    final idx = _invoices.indexWhere((i) => i.id == invoiceId);
    if (idx != -1) {
      _invoices[idx] = _invoices[idx].copyWith(status: 'RETURNED', notes: notes);
      for (final it in returnedItems) {
        if (it.productId.isNotEmpty) {
          await catalogRepo.recordStockMovement(
            productId: it.productId,
            quantityChange: it.quantity,
            movementType: 'RETURN',
            referenceId: invoiceId,
            notes: notes,
          );
        }
      }
    }
  }

  @override
  Future<void> cancelInvoice({required String invoiceId, String reason = ''}) async {
    final idx = _invoices.indexWhere((i) => i.id == invoiceId);
    if (idx != -1) {
      _invoices[idx] = _invoices[idx].copyWith(status: 'CANCELLED', notes: reason);
      for (final it in _invoices[idx].items) {
        if (it.productId.isNotEmpty) {
          await catalogRepo.recordStockMovement(
            productId: it.productId,
            quantityChange: it.quantity,
            movementType: 'ADJUSTMENT',
            referenceId: invoiceId,
            notes: 'Restored on bill cancel: $reason',
          );
        }
      }
    }
  }

  @override
  Future<DailySalesStats> getDailySalesStats({DateTime? date}) async {
    final validInvoices = _invoices.where((i) => i.status != 'CANCELLED').toList();
    int rev = 0;
    int tax = 0;
    for (var i in validInvoices) {
      rev += i.totalCents;
      tax += i.taxCents;
    }
    return DailySalesStats(
      totalRevenueCents: rev,
      totalTaxCents: tax,
      netIncomeCents: rev - tax,
      invoiceCount: validInvoices.length,
    );
  }
}

class InMemoryBackupRepository implements IBackupRepository {
  final IBusinessRepository businessRepo;
  final ICatalogRepository catalogRepo;
  final IInvoiceRepository invoiceRepo;

  InMemoryBackupRepository({
    required this.businessRepo,
    required this.catalogRepo,
    required this.invoiceRepo,
  });

  @override
  Future<LocalBackup> exportBackup() async {
    return LocalBackup(
      businessProfile: await businessRepo.getProfile(),
      categories: await catalogRepo.getCategories(),
      products: await catalogRepo.getProducts(),
      invoices: await invoiceRepo.getInvoices(),
    );
  }

  @override
  Future<void> restoreBackup(LocalBackup backup) async {
    if (backup.businessProfile != null) {
      await businessRepo.saveProfile(backup.businessProfile!);
    }
  }

  @override
  Future<String> exportToFile(String targetFilePath) async => targetFilePath;

  @override
  Future<void> restoreFromFile(String sourceFilePath) async {}
}
