import 'package:flutter/foundation.dart';
import '../../domain/models/invoice.dart';
import '../../domain/models/invoice_item.dart';
import '../../domain/repositories/i_invoice_repository.dart';

class SalesProvider extends ChangeNotifier {
  final IInvoiceRepository _invoiceRepo;

  List<Invoice> _invoices = [];
  DailySalesStats? _dailyStats;
  bool _isLoading = false;
  DateTime _selectedDate = DateTime.now();
  String _searchQuery = '';

  SalesProvider(this._invoiceRepo);

  List<Invoice> get invoices => _invoices;
  DailySalesStats? get dailyStats => _dailyStats;
  bool get isLoading => _isLoading;
  DateTime get selectedDate => _selectedDate;
  String get searchQuery => _searchQuery;

  Future<void> loadSales({String? query, DateTime? date}) async {
    _isLoading = true;
    _searchQuery = query ?? _searchQuery;
    _selectedDate = date ?? _selectedDate;
    notifyListeners();

    try {
      final dayStart = DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day);
      final dayEnd = DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day, 23, 59, 59);

      _invoices = await _invoiceRepo.getInvoices(
        query: _searchQuery,
        startDate: _searchQuery.isEmpty ? dayStart : null,
        endDate: _searchQuery.isEmpty ? dayEnd : null,
      );

      _dailyStats = await _invoiceRepo.getDailySalesStats(date: _selectedDate);
    } catch (e) {
      debugPrint('Error loading sales: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> processReturn({
    required String invoiceId,
    required List<InvoiceItem> items,
    String notes = '',
  }) async {
    await _invoiceRepo.processReturn(
      invoiceId: invoiceId,
      returnedItems: items,
      notes: notes,
    );
    await loadSales();
  }

  Future<void> cancelInvoice({
    required String invoiceId,
    String reason = '',
  }) async {
    await _invoiceRepo.cancelInvoice(
      invoiceId: invoiceId,
      reason: reason,
    );
    await loadSales();
  }
}
