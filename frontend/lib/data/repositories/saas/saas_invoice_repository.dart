import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../../../domain/models/invoice.dart';
import '../../../domain/models/invoice_item.dart';
import '../../../domain/repositories/i_invoice_repository.dart';
import '../../../services/api_client.dart';

class SaasInvoiceRepository implements IInvoiceRepository {
  final ApiClient _apiClient;
  final _uuid = const Uuid();

  SaasInvoiceRepository(this._apiClient);

  Invoice _mapInvoice(Map<String, dynamic> doc) {
    List<InvoiceItem> items = [];
    if (doc['items'] is List) {
      items = (doc['items'] as List).map((i) {
        final itemMap = i as Map<String, dynamic>;
        return InvoiceItem(
          id: itemMap['item_id'] as String? ?? itemMap['id'] as String? ?? _uuid.v4(),
          invoiceId: doc['invoice_id'] as String? ?? doc['id'] as String? ?? '',
          productId: itemMap['product_id'] as String? ?? '',
          productName: itemMap['product_name'] as String? ?? '',
          productNameSecondary: itemMap['product_name_secondary'] as String? ?? '',
          quantity: (itemMap['quantity'] as num?)?.toInt() ?? 1,
          unitPriceCents: (itemMap['unit_price_cents'] as num?)?.toInt() ?? 0,
          taxRateBasisPoints: (itemMap['tax_rate_basis_points'] as num?)?.toInt() ?? 0,
          taxCents: (itemMap['tax_cents'] as num?)?.toInt() ?? 0,
          discountCents: (itemMap['discount_cents'] as num?)?.toInt() ?? 0,
          lineTotalCents: (itemMap['line_total_cents'] as num?)?.toInt() ?? 0,
        );
      }).toList();
    }

    return Invoice(
      id: doc['invoice_id'] as String? ?? doc['id'] as String? ?? '',
      invoiceNumber: doc['invoice_number'] as String? ?? '',
      invoiceDate: doc['created_at'] != null ? DateTime.tryParse(doc['created_at'].toString()) ?? DateTime.now() : DateTime.now(),
      dueDate: doc['due_date'] != null ? DateTime.tryParse(doc['due_date'].toString()) : null,
      customerName: doc['customer_name'] as String? ?? 'Walking Customer',
      customerPhone: doc['customer_phone'] as String? ?? '',
      customerAddress: doc['customer_address'] as String? ?? '',
      customerTaxId: doc['customer_tax_id'] as String? ?? '',
      subtotalCents: (doc['subtotal_cents'] as num?)?.toInt() ?? 0,
      discountCents: (doc['discount_cents'] as num?)?.toInt() ?? 0,
      taxCents: (doc['tax_cents'] as num?)?.toInt() ?? 0,
      totalCents: (doc['total_cents'] as num?)?.toInt() ?? 0,
      paidCents: (doc['paid_cents'] as num?)?.toInt() ?? 0,
      changeCents: (doc['change_cents'] as num?)?.toInt() ?? 0,
      paymentMethod: doc['payment_method'] as String? ?? 'CASH',
      paymentStatus: doc['payment_status'] as String? ?? 'PAID',
      status: doc['status'] as String? ?? 'ISSUED',
      notes: doc['notes'] as String? ?? '',
      createdAt: doc['created_at'] != null ? DateTime.tryParse(doc['created_at'].toString()) : null,
      updatedAt: doc['updated_at'] != null ? DateTime.tryParse(doc['updated_at'].toString()) : null,
      items: items,
    );
  }

  @override
  Future<String> generateNextInvoiceNumber() async {
    final now = DateTime.now();
    final prefix = 'INV-${DateFormat('yyyyMM').format(now)}-';
    try {
      final invoices = await getInvoices(limit: 1);
      if (invoices.isEmpty) {
        return '${prefix}0001';
      }
      final latest = invoices.first.invoiceNumber;
      if (latest.startsWith(prefix)) {
        final lastSeq = int.tryParse(latest.substring(prefix.length)) ?? 0;
        return '$prefix${(lastSeq + 1).toString().padLeft(4, '0')}';
      }
    } catch (_) {}
    return '$prefix${DateTime.now().millisecondsSinceEpoch.toString().substring(8)}';
  }

  @override
  Future<Invoice> createInvoice({
    required Invoice invoice,
    required List<InvoiceItem> items,
  }) async {
    final payloadItems = items.map((it) {
      return {
        'product_id': it.productId,
        'product_name': it.productName,
        'product_name_secondary': it.productNameSecondary,
        'quantity': it.quantity,
        'unit_price_cents': it.unitPriceCents,
        'tax_rate_basis_points': it.taxRateBasisPoints,
        'tax_inclusive': true,
        'discount_cents': it.discountCents,
      };
    }).toList();

    // Map payment method to supported enum
    String cleanPaymentMethod = invoice.paymentMethod.toUpperCase();
    if (cleanPaymentMethod.contains('SPLIT') || cleanPaymentMethod.contains('UPI')) {
      cleanPaymentMethod = 'UPI';
    } else if (cleanPaymentMethod.contains('CARD')) {
      cleanPaymentMethod = 'CARD';
    } else {
      cleanPaymentMethod = 'CASH';
    }

    final body = {
      'idempotency_key': _uuid.v4(),
      'customer_name': invoice.customerName,
      'customer_phone': invoice.customerPhone,
      'customer_address': invoice.customerAddress,
      'customer_tax_id': invoice.customerTaxId,
      'payment_method': cleanPaymentMethod,
      'payment_status': invoice.paymentStatus,
      'cash_discount_cents': invoice.discountCents,
      'paid_cents': invoice.paidCents,
      'items': payloadItems,
      'notes': invoice.notes,
    };

    final response = await _apiClient.post('/billing/invoices', body: body);
    if (response is Map<String, dynamic>) {
      return _mapInvoice(response);
    }
    return invoice;
  }

  @override
  Future<List<Invoice>> getInvoices({
    String? query,
    DateTime? startDate,
    DateTime? endDate,
    int limit = 100,
    int offset = 0,
  }) async {
    final queryParams = <String, dynamic>{
      'limit': limit,
      'skip': offset,
    };
    if (query != null && query.trim().isNotEmpty) {
      queryParams['search'] = query.trim();
    }

    final response = await _apiClient.get('/billing/invoices', queryParams: queryParams);
    if (response is List) {
      return response.map((item) => _mapInvoice(item as Map<String, dynamic>)).toList();
    }
    return [];
  }

  @override
  Future<Invoice?> getInvoiceById(String id) async {
    try {
      final response = await _apiClient.get('/billing/invoices/$id');
      if (response is Map<String, dynamic>) {
        return _mapInvoice(response);
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<Invoice?> getInvoiceByNumber(String invoiceNumber) async {
    final invoices = await getInvoices(query: invoiceNumber.trim(), limit: 1);
    if (invoices.isNotEmpty) {
      return invoices.first;
    }
    return null;
  }

  @override
  Future<void> processReturn({
    required String invoiceId,
    required List<InvoiceItem> returnedItems,
    String notes = '',
  }) async {
    await _apiClient.post(
      '/billing/invoices/$invoiceId/return',
      body: {'reason': notes.isNotEmpty ? notes : 'Customer return request'},
    );
  }

  @override
  Future<void> cancelInvoice({
    required String invoiceId,
    String reason = '',
  }) async {
    await processReturn(invoiceId: invoiceId, returnedItems: [], notes: reason);
  }

  @override
  Future<DailySalesStats> getDailySalesStats({DateTime? date}) async {
    final targetDate = date ?? DateTime.now();
    final dateStr = DateFormat('yyyy-MM-dd').format(targetDate);

    try {
      final response = await _apiClient.get(
        '/reports/summary',
        queryParams: {'start_date': dateStr, 'end_date': dateStr},
      );

      if (response is Map<String, dynamic>) {
        final totalSales = (response['total_sales_cents'] as num?)?.toInt() ?? 0;
        final tax = (response['tax_cents'] as num?)?.toInt() ?? 0;
        final invCount = (response['invoice_count'] as num?)?.toInt() ?? 0;
        return DailySalesStats(
          totalRevenueCents: totalSales,
          totalTaxCents: tax,
          netIncomeCents: totalSales - tax,
          invoiceCount: invCount,
        );
      }
    } catch (_) {}

    return const DailySalesStats(
      totalRevenueCents: 0,
      totalTaxCents: 0,
      netIncomeCents: 0,
      invoiceCount: 0,
    );
  }
}
