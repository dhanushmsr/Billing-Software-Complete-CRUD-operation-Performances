import 'package:flutter_test/flutter_test.dart';
import 'package:universal_billing/domain/models/business_profile.dart';
import 'package:universal_billing/domain/models/industry_config.dart';
import 'package:universal_billing/domain/models/invoice.dart';
import 'package:universal_billing/domain/models/invoice_item.dart';
import 'package:universal_billing/domain/models/invoice_template.dart';
import 'package:universal_billing/services/printing_service.dart';

void main() {
  group('Industry Configuration & Attributes Tests', () {
    test('Pharmacy attributes serialize and deserialize correctly', () {
      final attrs = IndustryAttributes(
        batchNumber: 'B-2026-X',
        expiryDate: '2027-12-31',
        manufacturer: 'Cipla Ltd',
        composition: 'Amoxicillin 500mg',
        requiresPrescription: true,
      );

      final jsonStr = attrs.toJson();
      final decoded = IndustryAttributes.fromJson(jsonStr);

      expect(decoded.batchNumber, 'B-2026-X');
      expect(decoded.expiryDate, '2027-12-31');
      expect(decoded.manufacturer, 'Cipla Ltd');
      expect(decoded.composition, 'Amoxicillin 500mg');
      expect(decoded.requiresPrescription, isTrue);
    });

    test('Fashion attributes support multi-variant matrix', () {
      final attrs = IndustryAttributes(
        size: 'XL',
        color: 'Cobalt Blue',
        styleCode: 'SS26-POLO',
        variants: [
          {'size': 'M', 'color': 'Red', 'stock': 15},
          {'size': 'L', 'color': 'Blue', 'stock': 22},
        ],
      );

      final jsonStr = attrs.toJson();
      final decoded = IndustryAttributes.fromJson(jsonStr);

      expect(decoded.size, 'XL');
      expect(decoded.color, 'Cobalt Blue');
      expect(decoded.variants.length, 2);
      expect(decoded.variants[0]['stock'], 15);
    });

    test('Wholesale resolves tiered pricing based on volume', () {
      final attrs = IndustryAttributes(
        tieredPricing: [
          {'min_qty': 10, 'unit_price_cents': 900},
          {'min_qty': 50, 'unit_price_cents': 750},
          {'min_qty': 100, 'unit_price_cents': 600},
        ],
      );

      final defaultPrice = 1000;
      expect(attrs.resolveUnitPrice(defaultPrice, 5), 1000); // Below tier
      expect(attrs.resolveUnitPrice(defaultPrice, 10), 900); // 1st tier
      expect(attrs.resolveUnitPrice(defaultPrice, 25), 900);
      expect(attrs.resolveUnitPrice(defaultPrice, 50), 750); // 2nd tier
      expect(attrs.resolveUnitPrice(defaultPrice, 150), 600); // 3rd tier
    });

    test('Electronics attributes track serial number and warranty', () {
      final attrs = IndustryAttributes(
        serialNumber: 'SN-99882211',
        imei: '865432098765432',
        warrantyMonths: 24,
      );

      final map = attrs.toMap();
      expect(map['serial_number'], 'SN-99882211');
      expect(map['imei'], '865432098765432');
      expect(map['warranty_months'], 24);
    });

    test('Restaurant attributes track table number and KOT', () {
      final attrs = IndustryAttributes(
        tableNumber: 'T-14',
        kotNumber: 'KOT-088',
        course: 'Main',
        isVeg: true,
      );

      expect(attrs.tableNumber, 'T-14');
      expect(attrs.kotNumber, 'KOT-088');
      expect(attrs.isVeg, isTrue);
    });
  });

  group('Invoice Template & PDF Rendering Tests', () {
    test('Template serializes and copies with proper settings', () {
      final template = InvoiceTemplate(
        paperFormat: PaperFormat.thermal58mm,
        invoiceTitle: 'CASH RECEIPT',
        showPaymentQr: true,
        upiVpa: 'store@upi',
      );

      final map = template.toMap();
      expect(map['paper_format'], 'thermal58mm');
      expect(map['invoice_title'], 'CASH RECEIPT');
      expect(map['upi_vpa'], 'store@upi');

      final copied = template.copyWith(paperFormat: PaperFormat.a4);
      expect(copied.paperFormat, PaperFormat.a4);
      expect(copied.invoiceTitle, 'CASH RECEIPT');
    });

    test('PrintingService generates valid PDF bytes for thermal 58mm with QR code', () async {
      final business = BusinessProfile(
        id: 'biz-1',
        name: 'Grand City Pharmacy',
        address: '123 Health Ave, Chennai',
        phone: '9876543210',
        taxId: '33AABCU9603R1ZX',
      );

      final invoice = Invoice(
        id: 'inv-1',
        invoiceNumber: 'INV-202611-001',
        invoiceDate: DateTime.now(),
        customerName: 'Robert Langdon',
        customerPhone: '9876512345',
        subtotalCents: 50000,
        taxCents: 9000,
        discountCents: 1000,
        totalCents: 58000,
        paidCents: 58000,
        paymentMethod: 'UPI',
        items: [
          InvoiceItem(
            id: 'item-1',
            invoiceId: 'inv-1',
            productId: 'p-1',
            productName: 'Paracetamol 650mg',
            quantity: 2,
            unitPriceCents: 25000,
            taxRateBasisPoints: 1800,
            taxCents: 9000,
            lineTotalCents: 50000,
            itemMetadataJson: '{"batch_number": "B12", "expiry_date": "2027-11"}',
          ),
        ],
      );

      final template58 = InvoiceTemplate(
        paperFormat: PaperFormat.thermal58mm,
        showPaymentQr: true,
        upiVpa: 'grandcity@upi',
      );

      final pdfBytes58 = await PrintingService.generateReceiptPdf(
        business: business,
        invoice: invoice,
        template: template58,
      );

      expect(pdfBytes58, isNotEmpty);
      expect(pdfBytes58.length, greaterThan(1000)); // Valid PDF content
    });

    test('PrintingService generates valid PDF bytes for standard A4 document', () async {
      final business = BusinessProfile(
        id: 'biz-1',
        name: 'Apex Wholesale Corp',
        address: 'Warehouse 4, Trade Zone',
        phone: '044-22334455',
        taxId: '33AABCA1234F1ZX',
      );

      final invoice = Invoice(
        id: 'inv-2',
        invoiceNumber: 'INV-202611-002',
        invoiceDate: DateTime.now(),
        customerName: 'Metro Mart',
        customerPhone: '9888877777',
        subtotalCents: 1200000,
        taxCents: 216000,
        discountCents: 50000,
        totalCents: 1366000,
        paidCents: 1366000,
        paymentMethod: 'BANK_TRANSFER',
        items: [
          InvoiceItem(
            id: 'item-2',
            invoiceId: 'inv-2',
            productId: 'p-2',
            productName: 'Premium Basmati Rice 25kg Bag',
            quantity: 10,
            unitPriceCents: 120000,
            taxRateBasisPoints: 1800,
            taxCents: 216000,
            lineTotalCents: 1200000,
          ),
        ],
      );

      final templateA4 = InvoiceTemplate(
        paperFormat: PaperFormat.a4,
        showTaxBreakdown: true,
        showBankDetails: true,
        bankName: 'HDFC Bank',
        bankAccountNumber: '50200012345678',
        bankIfsc: 'HDFC0001234',
      );

      final pdfBytesA4 = await PrintingService.generateReceiptPdf(
        business: business,
        invoice: invoice,
        template: templateA4,
      );

      expect(pdfBytesA4, isNotEmpty);
      expect(pdfBytesA4.length, greaterThan(2000));
    });
  });
}
