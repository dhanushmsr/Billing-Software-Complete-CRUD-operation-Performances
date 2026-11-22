import '../data/repositories/coordinator/repository_coordinator.dart';
import '../domain/repositories/i_catalog_repository.dart';
import '../domain/repositories/i_invoice_repository.dart';
import 'api_client.dart';

class ReportsService {
  final ApiClient _apiClient;
  final IInvoiceRepository _invoiceRepo;
  final ICatalogRepository _catalogRepo;
  final bool Function() _isOnline;

  ReportsService({
    required ApiClient apiClient,
    required IInvoiceRepository invoiceRepo,
    required ICatalogRepository catalogRepo,
    required bool Function() isOnline,
  })  : _apiClient = apiClient,
        _invoiceRepo = invoiceRepo,
        _catalogRepo = catalogRepo,
        _isOnline = isOnline;

  Future<Map<String, dynamic>> getSalesSummary({String? startDate, String? endDate}) async {
    if (_isOnline()) {
      try {
        final queryParams = <String, dynamic>{};
        if (startDate != null) queryParams['start_date'] = startDate;
        if (endDate != null) queryParams['end_date'] = endDate;
        final res = await _apiClient.get('/reports/summary', queryParams: queryParams);
        if (res is Map<String, dynamic>) {
          return res;
        }
      } catch (_) {
        // Fallback to local computation from repository coordinator
      }
    }

    // Compute from invoice repository
    final invoices = await _invoiceRepo.getInvoices();
    int totalSalesCents = 0;
    int subtotalCents = 0;
    int taxCents = 0;
    int discountCents = 0;
    int count = 0;

    for (final inv in invoices) {
      if (inv.status != 'CANCELLED') {
        totalSalesCents += inv.totalCents;
        subtotalCents += inv.subtotalCents;
        taxCents += inv.taxCents;
        discountCents += inv.discountCents;
        count++;
      }
    }

    return {
      'total_sales_cents': totalSalesCents,
      'subtotal_cents': subtotalCents,
      'tax_cents': taxCents,
      'discount_cents': discountCents,
      'invoice_count': count,
      'cgst_cents': taxCents ~/ 2,
      'sgst_cents': taxCents - (taxCents ~/ 2),
    };
  }

  Future<Map<String, dynamic>> getStockValuation() async {
    if (_isOnline()) {
      try {
        final res = await _apiClient.get('/reports/stock-valuation');
        if (res is Map<String, dynamic>) {
          return res;
        }
      } catch (_) {
        // Fallback to local computation
      }
    }

    final products = await _catalogRepo.getProducts();
    int totalRetailCents = 0;
    int totalUnits = 0;

    for (final p in products) {
      if (p.isActive) {
        totalRetailCents += p.unitPriceCents * p.stockQuantity;
        totalUnits += p.stockQuantity;
      }
    }

    return {
      'total_retail_cents': totalRetailCents,
      'total_cost_cents': 0,
      'total_units': totalUnits,
      'sku_count': products.length,
    };
  }
}
