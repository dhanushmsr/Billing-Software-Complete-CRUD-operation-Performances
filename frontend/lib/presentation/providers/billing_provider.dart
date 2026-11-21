import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../../core/financial.dart';
import '../../domain/models/invoice.dart';
import '../../domain/models/invoice_item.dart';
import '../../domain/models/product.dart';
import '../../domain/repositories/i_invoice_repository.dart';

class CartLineItem {
  final Product product;
  int quantity;
  int unitPriceCents;

  CartLineItem({
    required this.product,
    this.quantity = 1,
    int? unitPriceCents,
  }) : unitPriceCents = unitPriceCents ?? product.unitPriceCents;

  TaxCalculationResult get taxCalculation => FinancialCalculator.calculateItemTax(
        unitPriceCents: unitPriceCents,
        quantity: quantity,
        taxRateBasisPoints: product.taxRateBasisPoints,
        taxInclusive: product.taxInclusive,
      );

  int get lineTotalCents => taxCalculation.totalAmount.cents;
}

class HeldCart {
  final String id;
  final String customerName;
  final String customerPhone;
  final List<CartLineItem> items;
  final int discountCents;
  final String paymentMethod;
  final DateTime heldAt;
  final int totalCents;

  HeldCart({
    required this.id,
    required this.customerName,
    required this.customerPhone,
    required this.items,
    required this.discountCents,
    required this.paymentMethod,
    required this.heldAt,
    required this.totalCents,
  });
}

class BillingProvider extends ChangeNotifier {
  final List<CartLineItem> _cart = [];
  final List<HeldCart> _heldCarts = [];
  String _customerName = 'Walk-in Customer';
  String _customerPhone = '';
  int _discountCents = 0;
  String _paymentMethod = 'CASH';
  bool _isProcessing = false;
  Invoice? _lastFinalizedInvoice;
  final _uuid = const Uuid();

  // Split Payment Tracking
  int _cashPortionCents = 0;
  int _upiPortionCents = 0;
  bool _isSplitPayment = false;

  List<CartLineItem> get cart => List.unmodifiable(_cart);
  List<HeldCart> get heldCarts => List.unmodifiable(_heldCarts);
  String get customerName => _customerName;
  String get customerPhone => _customerPhone;
  int get discountCents => _discountCents;
  String get paymentMethod => _paymentMethod;
  bool get isProcessing => _isProcessing;
  bool get isEmpty => _cart.isEmpty;
  bool get isSplitPayment => _isSplitPayment;
  int get cashPortionCents => _cashPortionCents;
  int get upiPortionCents => _upiPortionCents;
  Invoice? get lastFinalizedInvoice => _lastFinalizedInvoice;

  InvoiceTotals get totals {
    final lineCalcs = _cart.map((i) => i.taxCalculation).toList();
    return FinancialCalculator.calculateInvoiceTotals(
      lineCalculations: lineCalcs,
      discountCents: _discountCents,
    );
  }

  void setCustomerName(String name) {
    _customerName = name.trim().isEmpty ? 'Walk-in Customer' : name.trim();
    notifyListeners();
  }

  void setCustomerPhone(String phone) {
    _customerPhone = phone.trim();
    notifyListeners();
  }

  void setDiscount(int cents) {
    _discountCents = cents >= 0 ? cents : 0;
    notifyListeners();
  }

  void setPaymentMethod(String method) {
    _paymentMethod = method;
    _isSplitPayment = false;
    notifyListeners();
  }

  void setSplitPayment({required int cashCents, required int upiCents}) {
    _isSplitPayment = true;
    _cashPortionCents = cashCents;
    _upiPortionCents = upiCents;
    _paymentMethod = 'SPLIT (Cash + UPI)';
    notifyListeners();
  }

  void addItem(Product product) {
    final existingIdx = _cart.indexWhere((item) => item.product.id == product.id);
    if (existingIdx != -1) {
      _cart[existingIdx].quantity += 1;
    } else {
      _cart.add(CartLineItem(product: product, quantity: 1));
    }
    notifyListeners();
  }

  void updateQuantity(int index, int qty) {
    if (index >= 0 && index < _cart.length) {
      if (qty <= 0) {
        _cart.removeAt(index);
      } else {
        _cart[index].quantity = qty;
      }
      notifyListeners();
    }
  }

  void changeQuantity(int index, int delta) {
    if (index >= 0 && index < _cart.length) {
      final newQty = _cart[index].quantity + delta;
      updateQuantity(index, newQty);
    }
  }

  void removeItem(int index) {
    if (index >= 0 && index < _cart.length) {
      _cart.removeAt(index);
      notifyListeners();
    }
  }

  void clearCart() {
    _cart.clear();
    _customerName = 'Walk-in Customer';
    _customerPhone = '';
    _discountCents = 0;
    _paymentMethod = 'CASH';
    _isSplitPayment = false;
    _cashPortionCents = 0;
    _upiPortionCents = 0;
    notifyListeners();
  }

  /// Holds/parks the current cart to serve another customer.
  String? holdCurrentCart({String? note}) {
    if (_cart.isEmpty) return null;

    final heldId = _uuid.v4();
    final currentTotal = totals.grandTotal.cents;

    _heldCarts.add(HeldCart(
      id: heldId,
      customerName: note != null && note.isNotEmpty ? note : _customerName,
      customerPhone: _customerPhone,
      items: List.from(_cart),
      discountCents: _discountCents,
      paymentMethod: _paymentMethod,
      heldAt: DateTime.now(),
      totalCents: currentTotal,
    ));

    clearCart();
    return heldId;
  }

  /// Recalls a previously parked cart.
  bool recallHeldCart(String heldId) {
    final idx = _heldCarts.indexWhere((c) => c.id == heldId);
    if (idx == -1) return false;

    final held = _heldCarts.removeAt(idx);
    _cart.clear();
    _cart.addAll(held.items);
    _customerName = held.customerName;
    _customerPhone = held.customerPhone;
    _discountCents = held.discountCents;
    _paymentMethod = held.paymentMethod;

    notifyListeners();
    return true;
  }

  /// Removes a parked cart without recalling.
  void removeHeldCart(String heldId) {
    _heldCarts.removeWhere((c) => c.id == heldId);
    notifyListeners();
  }

  Future<Invoice?> finalizeInvoice(IInvoiceRepository invoiceRepo) async {
    if (_cart.isEmpty) return null;

    _isProcessing = true;
    notifyListeners();

    try {
      final invNumber = await invoiceRepo.generateNextInvoiceNumber();
      final invoiceId = _uuid.v4();
      final currentTotals = totals;

      final items = _cart.map((cartItem) {
        final calc = cartItem.taxCalculation;
        return InvoiceItem(
          id: _uuid.v4(),
          invoiceId: invoiceId,
          productId: cartItem.product.id,
          productName: cartItem.product.nameEn,
          productNameSecondary: cartItem.product.nameSecondary,
          quantity: cartItem.quantity,
          unitPriceCents: cartItem.unitPriceCents,
          taxRateBasisPoints: cartItem.product.taxRateBasisPoints,
          taxCents: calc.taxAmount.cents,
          discountCents: 0,
          lineTotalCents: calc.totalAmount.cents,
          itemMetadataJson: cartItem.product.industryAttributesJson,
        );
      }).toList();

      final paymentMethodStr = _isSplitPayment
          ? 'SPLIT (Cash: ₹${(_cashPortionCents / 100).toStringAsFixed(2)}, UPI: ₹${(_upiPortionCents / 100).toStringAsFixed(2)})'
          : _paymentMethod;

      final invoice = Invoice(
        id: invoiceId,
        invoiceNumber: invNumber,
        invoiceDate: DateTime.now(),
        customerName: _customerName,
        customerPhone: _customerPhone,
        subtotalCents: currentTotals.subtotal.cents,
        discountCents: currentTotals.discount.cents,
        taxCents: currentTotals.taxTotal.cents,
        totalCents: currentTotals.grandTotal.cents,
        paidCents: currentTotals.grandTotal.cents,
        paymentMethod: paymentMethodStr,
        paymentStatus: 'PAID',
        items: items,
      );

      final createdInvoice = await invoiceRepo.createInvoice(invoice: invoice, items: items);
      _lastFinalizedInvoice = createdInvoice;
      clearCart();
      return createdInvoice;
    } catch (e) {
      debugPrint('Error finalizing invoice: $e');
      rethrow;
    } finally {
      _isProcessing = false;
      notifyListeners();
    }
  }
}
