import '../models/invoice.dart';
import '../models/invoice_item.dart';

class DailySalesStats {
  final int totalRevenueCents;
  final int totalTaxCents;
  final int netIncomeCents;
  final int invoiceCount;

  const DailySalesStats({
    required this.totalRevenueCents,
    required this.totalTaxCents,
    required this.netIncomeCents,
    required this.invoiceCount,
  });
}

abstract class IInvoiceRepository {
  Future<Invoice> createInvoice({
    required Invoice invoice,
    required List<InvoiceItem> items,
  });

  Future<List<Invoice>> getInvoices({
    String? query,
    DateTime? startDate,
    DateTime? endDate,
    int limit = 100,
    int offset = 0,
  });

  Future<Invoice?> getInvoiceById(String id);
  Future<Invoice?> getInvoiceByNumber(String invoiceNumber);

  Future<void> processReturn({
    required String invoiceId,
    required List<InvoiceItem> returnedItems,
    String notes = '',
  });

  Future<void> cancelInvoice({
    required String invoiceId,
    String reason = '',
  });

  Future<DailySalesStats> getDailySalesStats({DateTime? date});
  Future<String> generateNextInvoiceNumber();
}
