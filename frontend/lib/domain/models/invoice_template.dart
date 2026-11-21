import 'dart:convert';
import 'package:pdf/pdf.dart';

enum PaperFormat {
  thermal58mm,
  thermal80mm,
  a4,
  a5,
  custom,
}

extension PaperFormatExtension on PaperFormat {
  String get displayName {
    switch (this) {
      case PaperFormat.thermal58mm:
        return '58mm Thermal Receipt';
      case PaperFormat.thermal80mm:
        return '80mm Thermal Receipt (Standard POS)';
      case PaperFormat.a4:
        return 'A4 Standard Document';
      case PaperFormat.a5:
        return 'A5 Compact Invoice';
      case PaperFormat.custom:
        return 'Custom Dimension';
    }
  }

  PdfPageFormat toPdfPageFormat({double customWidthMm = 80, double customHeightMm = 200}) {
    switch (this) {
      case PaperFormat.thermal58mm:
        return const PdfPageFormat(58 * PdfPageFormat.mm, double.infinity, marginAll: 2 * PdfPageFormat.mm);
      case PaperFormat.thermal80mm:
        return const PdfPageFormat(80 * PdfPageFormat.mm, double.infinity, marginAll: 3 * PdfPageFormat.mm);
      case PaperFormat.a4:
        return PdfPageFormat.a4.copyWith(
          marginTop: 10 * PdfPageFormat.mm,
          marginBottom: 10 * PdfPageFormat.mm,
          marginLeft: 10 * PdfPageFormat.mm,
          marginRight: 10 * PdfPageFormat.mm,
        );
      case PaperFormat.a5:
        return PdfPageFormat.a5.copyWith(
          marginTop: 8 * PdfPageFormat.mm,
          marginBottom: 8 * PdfPageFormat.mm,
          marginLeft: 8 * PdfPageFormat.mm,
          marginRight: 8 * PdfPageFormat.mm,
        );
      case PaperFormat.custom:
        return PdfPageFormat(
          customWidthMm * PdfPageFormat.mm,
          customHeightMm * PdfPageFormat.mm,
          marginAll: 4 * PdfPageFormat.mm,
        );
    }
  }
}

class InvoiceTemplate {
  final String id;
  final String name;
  final PaperFormat paperFormat;
  final double customWidthMm;
  final double customHeightMm;

  // Header & Title
  final String invoiceTitle; // e.g. "TAX INVOICE", "CASH MEMO", "BILL OF SUPPLY"
  final bool showHeader;
  final bool showLogo;
  final bool showBusinessDetails;
  final bool showTaxDetails; // GSTIN / PAN / VAT
  final bool showCustomerDetails;

  // Columns visibility
  final bool showItemCode;
  final bool showHsnCode;
  final bool showBatchExpiry;
  final bool showQuantity;
  final bool showUnit;
  final bool showRate;
  final bool showDiscountColumn;
  final bool showTaxColumn;
  final bool showAmount;

  // Footer & Payment
  final bool showTaxBreakdown; // CGST / SGST / IGST split
  final bool showPaymentQr; // UPI payment dynamic/static QR
  final String upiVpa; // e.g. merchant@upi
  final String upiName;
  final bool showBankDetails;
  final String bankAccountName;
  final String bankAccountNumber;
  final String bankIfsc;
  final String bankName;

  // Notes & Styling
  final String termsAndConditions;
  final String thankYouMessage;
  final String accentColorHex; // e.g. "#1E3A8A"

  InvoiceTemplate({
    this.id = 'default',
    this.name = 'Default Store Receipt',
    this.paperFormat = PaperFormat.thermal80mm,
    this.customWidthMm = 80,
    this.customHeightMm = 200,
    this.invoiceTitle = 'TAX INVOICE',
    this.showHeader = true,
    this.showLogo = false,
    this.showBusinessDetails = true,
    this.showTaxDetails = true,
    this.showCustomerDetails = true,
    this.showItemCode = false,
    this.showHsnCode = true,
    this.showBatchExpiry = true,
    this.showQuantity = true,
    this.showUnit = true,
    this.showRate = true,
    this.showDiscountColumn = true,
    this.showTaxColumn = true,
    this.showAmount = true,
    this.showTaxBreakdown = true,
    this.showPaymentQr = true,
    this.upiVpa = '',
    this.upiName = '',
    this.showBankDetails = false,
    this.bankAccountName = '',
    this.bankAccountNumber = '',
    this.bankIfsc = '',
    this.bankName = '',
    this.termsAndConditions = '1. Goods once sold will not be taken back without original bill.\n2. Subject to local jurisdiction.',
    this.thankYouMessage = 'Thank you for your visit! Please visit again.',
    this.accentColorHex = '#1E3A8A',
  });

  InvoiceTemplate copyWith({
    String? id,
    String? name,
    PaperFormat? paperFormat,
    double? customWidthMm,
    double? customHeightMm,
    String? invoiceTitle,
    bool? showHeader,
    bool? showLogo,
    bool? showBusinessDetails,
    bool? showTaxDetails,
    bool? showCustomerDetails,
    bool? showItemCode,
    bool? showHsnCode,
    bool? showBatchExpiry,
    bool? showQuantity,
    bool? showUnit,
    bool? showRate,
    bool? showDiscountColumn,
    bool? showTaxColumn,
    bool? showAmount,
    bool? showTaxBreakdown,
    bool? showPaymentQr,
    String? upiVpa,
    String? upiName,
    bool? showBankDetails,
    String? bankAccountName,
    String? bankAccountNumber,
    String? bankIfsc,
    String? bankName,
    String? termsAndConditions,
    String? thankYouMessage,
    String? accentColorHex,
  }) {
    return InvoiceTemplate(
      id: id ?? this.id,
      name: name ?? this.name,
      paperFormat: paperFormat ?? this.paperFormat,
      customWidthMm: customWidthMm ?? this.customWidthMm,
      customHeightMm: customHeightMm ?? this.customHeightMm,
      invoiceTitle: invoiceTitle ?? this.invoiceTitle,
      showHeader: showHeader ?? this.showHeader,
      showLogo: showLogo ?? this.showLogo,
      showBusinessDetails: showBusinessDetails ?? this.showBusinessDetails,
      showTaxDetails: showTaxDetails ?? this.showTaxDetails,
      showCustomerDetails: showCustomerDetails ?? this.showCustomerDetails,
      showItemCode: showItemCode ?? this.showItemCode,
      showHsnCode: showHsnCode ?? this.showHsnCode,
      showBatchExpiry: showBatchExpiry ?? this.showBatchExpiry,
      showQuantity: showQuantity ?? this.showQuantity,
      showUnit: showUnit ?? this.showUnit,
      showRate: showRate ?? this.showRate,
      showDiscountColumn: showDiscountColumn ?? this.showDiscountColumn,
      showTaxColumn: showTaxColumn ?? this.showTaxColumn,
      showAmount: showAmount ?? this.showAmount,
      showTaxBreakdown: showTaxBreakdown ?? this.showTaxBreakdown,
      showPaymentQr: showPaymentQr ?? this.showPaymentQr,
      upiVpa: upiVpa ?? this.upiVpa,
      upiName: upiName ?? this.upiName,
      showBankDetails: showBankDetails ?? this.showBankDetails,
      bankAccountName: bankAccountName ?? this.bankAccountName,
      bankAccountNumber: bankAccountNumber ?? this.bankAccountNumber,
      bankIfsc: bankIfsc ?? this.bankIfsc,
      bankName: bankName ?? this.bankName,
      termsAndConditions: termsAndConditions ?? this.termsAndConditions,
      thankYouMessage: thankYouMessage ?? this.thankYouMessage,
      accentColorHex: accentColorHex ?? this.accentColorHex,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'paper_format': paperFormat.name,
      'custom_width_mm': customWidthMm,
      'custom_height_mm': customHeightMm,
      'invoice_title': invoiceTitle,
      'show_header': showHeader,
      'show_logo': showLogo,
      'show_business_details': showBusinessDetails,
      'show_tax_details': showTaxDetails,
      'show_customer_details': showCustomerDetails,
      'show_item_code': showItemCode,
      'show_hsn_code': showHsnCode,
      'show_batch_expiry': showBatchExpiry,
      'show_quantity': showQuantity,
      'show_unit': showUnit,
      'show_rate': showRate,
      'show_discount_column': showDiscountColumn,
      'show_tax_column': showTaxColumn,
      'show_amount': showAmount,
      'show_tax_breakdown': showTaxBreakdown,
      'show_payment_qr': showPaymentQr,
      'upi_vpa': upiVpa,
      'upi_name': upiName,
      'show_bank_details': showBankDetails,
      'bank_account_name': bankAccountName,
      'bank_account_number': bankAccountNumber,
      'bank_ifsc': bankIfsc,
      'bank_name': bankName,
      'terms_and_conditions': termsAndConditions,
      'thank_you_message': thankYouMessage,
      'accent_color_hex': accentColorHex,
    };
  }

  String toJson() => jsonEncode(toMap());

  factory InvoiceTemplate.fromMap(Map<String, dynamic> map) {
    return InvoiceTemplate(
      id: map['id'] as String? ?? 'default',
      name: map['name'] as String? ?? 'Default Store Receipt',
      paperFormat: PaperFormat.values.firstWhere(
        (e) => e.name == map['paper_format'],
        orElse: () => PaperFormat.thermal80mm,
      ),
      customWidthMm: (map['custom_width_mm'] as num?)?.toDouble() ?? 80,
      customHeightMm: (map['custom_height_mm'] as num?)?.toDouble() ?? 200,
      invoiceTitle: map['invoice_title'] as String? ?? 'TAX INVOICE',
      showHeader: map['show_header'] ?? true,
      showLogo: map['show_logo'] ?? false,
      showBusinessDetails: map['show_business_details'] ?? true,
      showTaxDetails: map['show_tax_details'] ?? true,
      showCustomerDetails: map['show_customer_details'] ?? true,
      showItemCode: map['show_item_code'] ?? false,
      showHsnCode: map['show_hsn_code'] ?? true,
      showBatchExpiry: map['show_batch_expiry'] ?? true,
      showQuantity: map['show_quantity'] ?? true,
      showUnit: map['show_unit'] ?? true,
      showRate: map['show_rate'] ?? true,
      showDiscountColumn: map['show_discount_column'] ?? true,
      showTaxColumn: map['show_tax_column'] ?? true,
      showAmount: map['show_amount'] ?? true,
      showTaxBreakdown: map['show_tax_breakdown'] ?? true,
      showPaymentQr: map['show_payment_qr'] ?? true,
      upiVpa: map['upi_vpa'] as String? ?? '',
      upiName: map['upi_name'] as String? ?? '',
      showBankDetails: map['show_bank_details'] ?? false,
      bankAccountName: map['bank_account_name'] as String? ?? '',
      bankAccountNumber: map['bank_account_number'] as String? ?? '',
      bankIfsc: map['bank_ifsc'] as String? ?? '',
      bankName: map['bank_name'] as String? ?? '',
      termsAndConditions: map['terms_and_conditions'] as String? ??
          '1. Goods once sold will not be taken back without original bill.\n2. Subject to local jurisdiction.',
      thankYouMessage: map['thank_you_message'] as String? ??
          'Thank you for your visit! Please visit again.',
      accentColorHex: map['accent_color_hex'] as String? ?? '#1E3A8A',
    );
  }

  factory InvoiceTemplate.fromJson(String jsonStr) {
    try {
      final decoded = jsonDecode(jsonStr);
      if (decoded is Map<String, dynamic>) {
        return InvoiceTemplate.fromMap(decoded);
      }
    } catch (_) {}
    return InvoiceTemplate();
  }
}
