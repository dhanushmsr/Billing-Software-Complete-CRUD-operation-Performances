import 'invoice_item.dart';

class Invoice {
  final String id;
  final String invoiceNumber;
  final DateTime invoiceDate;
  final DateTime? dueDate;
  final String customerName;
  final String customerPhone;
  final String customerAddress;
  final String customerTaxId;
  final int subtotalCents;
  final int discountCents;
  final int taxCents;
  final int totalCents;
  final int paidCents;
  final int changeCents;
  final String paymentMethod;
  final String paymentStatus;
  final String status;
  final String notes;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<InvoiceItem> items;

  Invoice({
    required this.id,
    required this.invoiceNumber,
    required this.invoiceDate,
    this.dueDate,
    this.customerName = 'Walking Customer',
    this.customerPhone = '',
    this.customerAddress = '',
    this.customerTaxId = '',
    required this.subtotalCents,
    this.discountCents = 0,
    required this.taxCents,
    required this.totalCents,
    required this.paidCents,
    this.changeCents = 0,
    this.paymentMethod = 'CASH',
    this.paymentStatus = 'PAID',
    this.status = 'COMPLETED',
    this.notes = '',
    DateTime? createdAt,
    DateTime? updatedAt,
    List<InvoiceItem>? items,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now(),
        items = items ?? [];

  Invoice copyWith({
    String? status,
    String? paymentStatus,
    String? notes,
    List<InvoiceItem>? items,
  }) {
    return Invoice(
      id: id,
      invoiceNumber: invoiceNumber,
      invoiceDate: invoiceDate,
      dueDate: dueDate,
      customerName: customerName,
      customerPhone: customerPhone,
      customerAddress: customerAddress,
      customerTaxId: customerTaxId,
      subtotalCents: subtotalCents,
      discountCents: discountCents,
      taxCents: taxCents,
      totalCents: totalCents,
      paidCents: paidCents,
      changeCents: changeCents,
      paymentMethod: paymentMethod,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      status: status ?? this.status,
      notes: notes ?? this.notes,
      createdAt: createdAt,
      updatedAt: DateTime.now(),
      items: items ?? this.items,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'invoice_number': invoiceNumber,
      'invoice_date': invoiceDate.toIso8601String(),
      'due_date': dueDate?.toIso8601String(),
      'customer_name': customerName,
      'customer_phone': customerPhone,
      'customer_address': customerAddress,
      'customer_tax_id': customerTaxId,
      'subtotal_cents': subtotalCents,
      'discount_cents': discountCents,
      'tax_cents': taxCents,
      'total_cents': totalCents,
      'paid_cents': paidCents,
      'change_cents': changeCents,
      'payment_method': paymentMethod,
      'payment_status': paymentStatus,
      'status': status,
      'notes': notes,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }

  factory Invoice.fromMap(Map<String, dynamic> map, {List<InvoiceItem>? items}) {
    return Invoice(
      id: map['id'] as String,
      invoiceNumber: map['invoice_number'] as String,
      invoiceDate: DateTime.tryParse(map['invoice_date'] as String? ?? '') ?? DateTime.now(),
      dueDate: map['due_date'] != null ? DateTime.tryParse(map['due_date'] as String) : null,
      customerName: map['customer_name'] as String? ?? 'Walking Customer',
      customerPhone: map['customer_phone'] as String? ?? '',
      customerAddress: map['customer_address'] as String? ?? '',
      customerTaxId: map['customer_tax_id'] as String? ?? '',
      subtotalCents: (map['subtotal_cents'] as num?)?.toInt() ?? 0,
      discountCents: (map['discount_cents'] as num?)?.toInt() ?? 0,
      taxCents: (map['tax_cents'] as num?)?.toInt() ?? 0,
      totalCents: (map['total_cents'] as num?)?.toInt() ?? 0,
      paidCents: (map['paid_cents'] as num?)?.toInt() ?? 0,
      changeCents: (map['change_cents'] as num?)?.toInt() ?? 0,
      paymentMethod: map['payment_method'] as String? ?? 'CASH',
      paymentStatus: map['payment_status'] as String? ?? 'PAID',
      status: map['status'] as String? ?? 'COMPLETED',
      notes: map['notes'] as String? ?? '',
      createdAt: DateTime.tryParse(map['created_at'] as String? ?? '') ?? DateTime.now(),
      updatedAt: DateTime.tryParse(map['updated_at'] as String? ?? '') ?? DateTime.now(),
      items: items ?? [],
    );
  }
}
