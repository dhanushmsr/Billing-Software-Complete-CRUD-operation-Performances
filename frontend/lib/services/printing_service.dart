import 'dart:typed_data';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../core/constants.dart';
import '../core/financial.dart';
import '../domain/models/business_profile.dart';
import '../domain/models/invoice.dart';
import '../domain/models/invoice_template.dart';
import '../domain/models/industry_config.dart';

class PrintingService {
  /// Generates invoice PDF with full support for customizable templates,
  /// thermal receipts (58mm, 80mm), standard documents (A4, A5), custom dimensions,
  /// QR codes, and industry-specific metadata.
  static Future<Uint8List> generateReceiptPdf({
    required BusinessProfile business,
    required Invoice invoice,
    ReceiptPaperSize paperSize = ReceiptPaperSize.thermal80mm,
    InvoiceTemplate? template,
  }) async {
    final pdf = pw.Document();
    final activeTemplate = template ?? _templateFromPaperSize(paperSize);

    final PdfPageFormat format = activeTemplate.paperFormat.toPdfPageFormat(
      customWidthMm: activeTemplate.customWidthMm,
      customHeightMm: activeTemplate.customHeightMm,
    );

    final isThermal = activeTemplate.paperFormat == PaperFormat.thermal58mm ||
        activeTemplate.paperFormat == PaperFormat.thermal80mm;

    final dateFormat = DateFormat('dd-MM-yyyy hh:mm a');
    final formattedDate = dateFormat.format(invoice.invoiceDate);

    pdf.addPage(
      pw.Page(
        pageFormat: format,
        build: (pw.Context context) {
          if (isThermal) {
            return _buildThermalReceipt(business, invoice, formattedDate, activeTemplate);
          } else {
            return _buildStandardDocument(business, invoice, formattedDate, activeTemplate);
          }
        },
      ),
    );

    return await pdf.save();
  }

  static InvoiceTemplate _templateFromPaperSize(ReceiptPaperSize paperSize) {
    switch (paperSize) {
      case ReceiptPaperSize.thermal58mm:
        return InvoiceTemplate(paperFormat: PaperFormat.thermal58mm);
      case ReceiptPaperSize.thermal80mm:
      case ReceiptPaperSize.thermal104mm:
        return InvoiceTemplate(paperFormat: PaperFormat.thermal80mm);
      case ReceiptPaperSize.standardA5:
        return InvoiceTemplate(paperFormat: PaperFormat.a5);
      case ReceiptPaperSize.standardA4:
        return InvoiceTemplate(paperFormat: PaperFormat.a4);
    }
  }

  static String _resolvePdfCurrencySymbol(BusinessProfile business) {
    final sym = business.currencySymbol.trim();
    // Helvetica PDF font lacks the Indian Rupee glyph (U+20B9) resulting in broken tofu boxes.
    // Replace with standard, clean 'Rs. ' prefix for crisp cross-platform printing.
    if (sym == '₹' || sym.contains('₹') || business.currencyCode.toUpperCase() == 'INR') {
      return 'Rs. ';
    }
    return sym.isNotEmpty ? sym : (business.currencyCode.isNotEmpty ? '${business.currencyCode} ' : '\$');
  }

  static pw.Widget _buildThermalReceipt(
    BusinessProfile business,
    Invoice invoice,
    String formattedDate,
    InvoiceTemplate template,
  ) {
    final sym = _resolvePdfCurrencySymbol(business);
    final is58 = template.paperFormat == PaperFormat.thermal58mm;
    final titleSize = is58 ? 9.5 : 12.0;
    final textSize = is58 ? 6.5 : 8.0;
    final headerSize = is58 ? 7.5 : 9.0;

    // Build UPI Payment String for QR
    final vpa = template.upiVpa.isNotEmpty ? template.upiVpa : 'merchant@upi';
    final payeeName = template.upiName.isNotEmpty ? template.upiName : business.name;
    final amountMajor = (invoice.totalCents / 100.0).toStringAsFixed(2);
    final upiPayload = 'upi://pay?pa=$vpa&pn=${Uri.encodeComponent(payeeName)}&am=$amountMajor&cu=${business.currencyCode}&tn=Inv_${invoice.invoiceNumber}';

    return pw.Container(
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          if (template.showHeader) ...[
            pw.Text(
              business.name.toUpperCase(),
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: titleSize),
              textAlign: pw.TextAlign.center,
            ),
            if (template.showBusinessDetails && business.address.isNotEmpty)
              pw.Text(
                business.address,
                style: pw.TextStyle(fontSize: textSize),
                textAlign: pw.TextAlign.center,
              ),
            if (template.showBusinessDetails && business.phone.isNotEmpty)
              pw.Text('TEL: ${business.phone}', style: pw.TextStyle(fontSize: textSize)),
            if (template.showTaxDetails && business.taxId.isNotEmpty)
              pw.Text('GSTIN: ${business.taxId}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: textSize)),
            pw.SizedBox(height: 2),
            pw.Text(
              '*** ${template.invoiceTitle} ***',
              style: pw.TextStyle(fontSize: textSize, fontWeight: pw.FontWeight.bold),
              textAlign: pw.TextAlign.center,
            ),
            pw.Divider(thickness: 0.8),
          ],
          // Invoice metadata
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text('INV: ${invoice.invoiceNumber}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: textSize)),
              pw.Text(formattedDate, style: pw.TextStyle(fontSize: textSize)),
            ],
          ),
          if (template.showCustomerDetails && invoice.customerName.isNotEmpty) ...[
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('CUST: ${invoice.customerName}', style: pw.TextStyle(fontSize: textSize)),
                if (invoice.customerPhone.isNotEmpty)
                  pw.Text('PH: ${invoice.customerPhone}', style: pw.TextStyle(fontSize: textSize)),
              ],
            ),
          ],
          pw.Divider(thickness: 0.8),

          // Items Table Header
          pw.Row(
            children: [
              pw.Expanded(flex: 5, child: pw.Text('ITEM', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: textSize))),
              if (template.showQuantity)
                pw.Expanded(flex: 2, child: pw.Text('QTY', textAlign: pw.TextAlign.center, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: textSize))),
              if (template.showRate)
                pw.Expanded(flex: 3, child: pw.Text('PRICE', textAlign: pw.TextAlign.right, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: textSize))),
              if (template.showAmount)
                pw.Expanded(flex: 3, child: pw.Text('TOTAL', textAlign: pw.TextAlign.right, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: textSize))),
            ],
          ),
          pw.Divider(thickness: 0.5),

          // Items List
          ...invoice.items.map((item) {
            final lineTotal = Money(item.lineTotalCents).format(symbol: sym);
            final unitPrice = Money(item.unitPriceCents).format(symbol: sym);
            final attrs = IndustryAttributes.fromJson(item.itemMetadataJson);

            // Construct industry subtitle (e.g. Batch, Expiry, Size, IMEI)
            final metaParts = <String>[];
            if (attrs.batchNumber != null && attrs.batchNumber!.isNotEmpty) {
              metaParts.add('B:${attrs.batchNumber}');
            }
            if (attrs.expiryDate != null && attrs.expiryDate!.isNotEmpty) {
              metaParts.add('Exp:${attrs.expiryDate}');
            }
            if (attrs.size != null && attrs.size!.isNotEmpty) {
              metaParts.add('Size:${attrs.size}');
            }
            if (attrs.color != null && attrs.color!.isNotEmpty) {
              metaParts.add('Color:${attrs.color}');
            }
            if (attrs.imei != null && attrs.imei!.isNotEmpty) {
              metaParts.add('IMEI:${attrs.imei}');
            }
            if (attrs.serialNumber != null && attrs.serialNumber!.isNotEmpty) {
              metaParts.add('SN:${attrs.serialNumber}');
            }
            if (attrs.tableNumber != null && attrs.tableNumber!.isNotEmpty) {
              metaParts.add('Tbl:${attrs.tableNumber}');
            }

            return pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
              child: pw.Row(
                children: [
                  pw.Expanded(
                    flex: 5,
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(item.productName, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: textSize)),
                        if (metaParts.isNotEmpty)
                          pw.Text(metaParts.join(' | '), style: pw.TextStyle(fontSize: textSize - 1.2, color: PdfColors.grey700)),
                      ],
                    ),
                  ),
                  if (template.showQuantity)
                    pw.Expanded(flex: 2, child: pw.Text('${item.quantity}', textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: textSize))),
                  if (template.showRate)
                    pw.Expanded(flex: 3, child: pw.Text(unitPrice, textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: textSize))),
                  if (template.showAmount)
                    pw.Expanded(flex: 3, child: pw.Text(lineTotal, textAlign: pw.TextAlign.right, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: textSize))),
                ],
              ),
            );
          }),
          pw.Divider(thickness: 0.8),

          // Summaries
          _buildSummaryRow('Subtotal', Money(invoice.subtotalCents).format(symbol: sym), textSize),
          if (invoice.taxCents > 0)
            _buildSummaryRow('GST / Tax', Money(invoice.taxCents).format(symbol: sym), textSize),
          if (template.showTaxBreakdown && invoice.taxCents > 0) ...[
            _buildSummaryRow('  CGST (50%)', Money(invoice.taxCents ~/ 2).format(symbol: sym), textSize - 0.8),
            _buildSummaryRow('  SGST (50%)', Money(invoice.taxCents - (invoice.taxCents ~/ 2)).format(symbol: sym), textSize - 0.8),
          ],
          if (invoice.discountCents > 0)
            _buildSummaryRow('Discount', '- ${Money(invoice.discountCents).format(symbol: sym)}', textSize),
          pw.Divider(thickness: 1.2),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text('GRAND TOTAL', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: headerSize + 1.5)),
              pw.Text(Money(invoice.totalCents).format(symbol: sym), style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: headerSize + 1.5)),
            ],
          ),
          pw.Divider(thickness: 1.2),
          _buildSummaryRow('Payment Method', invoice.paymentMethod, textSize),
          _buildSummaryRow('Paid Amount', Money(invoice.paidCents).format(symbol: sym), textSize),
          if (invoice.changeCents > 0)
            _buildSummaryRow('Change Due', Money(invoice.changeCents).format(symbol: sym), textSize),

          // Payment QR Code (Thermal)
          if (template.showPaymentQr) ...[
            pw.SizedBox(height: 6),
            pw.Text('Scan to Pay with UPI', style: pw.TextStyle(fontSize: textSize - 0.5, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 3),
            pw.BarcodeWidget(
              barcode: pw.Barcode.qrCode(),
              data: upiPayload,
              width: is58 ? 48 : 64,
              height: is58 ? 48 : 64,
            ),
            pw.SizedBox(height: 2),
            pw.Text(vpa, style: pw.TextStyle(fontSize: textSize - 1.5)),
          ],

          pw.SizedBox(height: 6),
          pw.Text(
            template.thankYouMessage,
            style: pw.TextStyle(fontStyle: pw.FontStyle.italic, fontSize: textSize),
            textAlign: pw.TextAlign.center,
          ),
        ],
      ),
    );
  }

  static pw.Widget _buildStandardDocument(
    BusinessProfile business,
    Invoice invoice,
    String formattedDate,
    InvoiceTemplate template,
  ) {
    final sym = _resolvePdfCurrencySymbol(business);
    final accentColor = _parseColor(template.accentColorHex);

    // UPI QR Payload
    final vpa = template.upiVpa.isNotEmpty ? template.upiVpa : 'merchant@upi';
    final payeeName = template.upiName.isNotEmpty ? template.upiName : business.name;
    final amountMajor = (invoice.totalCents / 100.0).toStringAsFixed(2);
    final upiPayload = 'upi://pay?pa=$vpa&pn=${Uri.encodeComponent(payeeName)}&am=$amountMajor&cu=${business.currencyCode}&tn=Inv_${invoice.invoiceNumber}';

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        // Top Header
        if (template.showHeader)
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(business.name, style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: accentColor)),
                  if (template.showBusinessDetails && business.legalName.isNotEmpty)
                    pw.Text(business.legalName, style: const pw.TextStyle(fontSize: 9.5)),
                  if (template.showBusinessDetails && business.address.isNotEmpty)
                    pw.Text(business.address, style: const pw.TextStyle(fontSize: 9)),
                  if (template.showBusinessDetails && business.phone.isNotEmpty)
                    pw.Text('Phone: ${business.phone}', style: const pw.TextStyle(fontSize: 9)),
                  if (template.showTaxDetails && business.taxId.isNotEmpty)
                    pw.Text('GSTIN: ${business.taxId}', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
                ],
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(template.invoiceTitle, style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: accentColor)),
                  pw.SizedBox(height: 3),
                  pw.Text('Invoice #: ${invoice.invoiceNumber}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10)),
                  pw.Text('Date: $formattedDate', style: const pw.TextStyle(fontSize: 9)),
                  pw.Text('Status: ${invoice.status}', style: pw.TextStyle(fontSize: 9, color: PdfColors.green800, fontWeight: pw.FontWeight.bold)),
                ],
              ),
            ],
          ),
        pw.SizedBox(height: 12),

        // Customer & Payment Info Box
        if (template.showCustomerDetails)
          pw.Container(
            padding: const pw.EdgeInsets.all(8),
            decoration: pw.BoxDecoration(
              color: PdfColors.grey100,
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
              border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text('BILL TO:', style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.grey700)),
                    pw.Text(invoice.customerName.isNotEmpty ? invoice.customerName : 'Walk-in Customer',
                        style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
                    if (invoice.customerPhone.isNotEmpty)
                      pw.Text('Phone: ${invoice.customerPhone}', style: const pw.TextStyle(fontSize: 9)),
                    if (invoice.customerAddress.isNotEmpty)
                      pw.Text(invoice.customerAddress, style: const pw.TextStyle(fontSize: 9)),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text('PAYMENT:', style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: PdfColors.grey700)),
                    pw.Text('Method: ${invoice.paymentMethod}', style: const pw.TextStyle(fontSize: 9)),
                    pw.Text('Payment Status: ${invoice.paymentStatus}', style: const pw.TextStyle(fontSize: 9)),
                  ],
                ),
              ],
            ),
          ),
        pw.SizedBox(height: 12),

        // Items Table
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
          columnWidths: {
            0: const pw.FlexColumnWidth(0.8),
            1: const pw.FlexColumnWidth(4.5),
            2: const pw.FlexColumnWidth(1.5),
            3: const pw.FlexColumnWidth(2.0),
            4: const pw.FlexColumnWidth(1.8),
            5: const pw.FlexColumnWidth(2.2),
          },
          children: [
            pw.TableRow(
              decoration: pw.BoxDecoration(color: accentColor),
              children: [
                _buildCell('#', isHeader: true, headerColor: PdfColors.white),
                _buildCell('Description', isHeader: true, headerColor: PdfColors.white),
                _buildCell('Qty', isHeader: true, align: pw.TextAlign.center, headerColor: PdfColors.white),
                _buildCell('Rate', isHeader: true, align: pw.TextAlign.right, headerColor: PdfColors.white),
                _buildCell('Tax', isHeader: true, align: pw.TextAlign.right, headerColor: PdfColors.white),
                _buildCell('Amount', isHeader: true, align: pw.TextAlign.right, headerColor: PdfColors.white),
              ],
            ),
            ...invoice.items.asMap().entries.map((entry) {
              final idx = entry.key + 1;
              final item = entry.value;
              final attrs = IndustryAttributes.fromJson(item.itemMetadataJson);

              final metaParts = <String>[];
              if (attrs.batchNumber != null && attrs.batchNumber!.isNotEmpty) metaParts.add('Batch: ${attrs.batchNumber}');
              if (attrs.expiryDate != null && attrs.expiryDate!.isNotEmpty) metaParts.add('Exp: ${attrs.expiryDate}');
              if (attrs.size != null && attrs.size!.isNotEmpty) metaParts.add('Size: ${attrs.size}');
              if (attrs.color != null && attrs.color!.isNotEmpty) metaParts.add('Color: ${attrs.color}');
              if (attrs.serialNumber != null && attrs.serialNumber!.isNotEmpty) metaParts.add('SN: ${attrs.serialNumber}');
              if (attrs.imei != null && attrs.imei!.isNotEmpty) metaParts.add('IMEI: ${attrs.imei}');

              return pw.TableRow(
                children: [
                  _buildCell('$idx', align: pw.TextAlign.center),
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(4),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(item.productName, style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold)),
                        if (metaParts.isNotEmpty)
                          pw.Text(metaParts.join(' | '), style: const pw.TextStyle(fontSize: 7.5, color: PdfColors.grey700)),
                      ],
                    ),
                  ),
                  _buildCell('${item.quantity}', align: pw.TextAlign.center),
                  _buildCell(Money(item.unitPriceCents).format(symbol: sym), align: pw.TextAlign.right),
                  _buildCell(Money(item.taxCents).format(symbol: sym), align: pw.TextAlign.right),
                  _buildCell(Money(item.lineTotalCents).format(symbol: sym), align: pw.TextAlign.right, isBold: true),
                ],
              );
            }),
          ],
        ),
        pw.SizedBox(height: 12),

        // Bottom section: QR + Bank Details on Left, Totals on Right
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Expanded(
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  if (template.showPaymentQr) ...[
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.BarcodeWidget(
                          barcode: pw.Barcode.qrCode(),
                          data: upiPayload,
                          width: 70,
                          height: 70,
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text('Scan to Pay via UPI', style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold)),
                      ],
                    ),
                    pw.SizedBox(width: 12),
                  ],
                  if (template.showBankDetails && template.bankAccountNumber.isNotEmpty) ...[
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text('Bank Details:', style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold)),
                        pw.Text('Bank: ${template.bankName}', style: const pw.TextStyle(fontSize: 8)),
                        pw.Text('A/C Name: ${template.bankAccountName}', style: const pw.TextStyle(fontSize: 8)),
                        pw.Text('A/C No: ${template.bankAccountNumber}', style: const pw.TextStyle(fontSize: 8)),
                        pw.Text('IFSC: ${template.bankIfsc}', style: const pw.TextStyle(fontSize: 8)),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            pw.Container(
              width: 220,
              child: pw.Column(
                children: [
                  _buildSummaryRow('Subtotal:', Money(invoice.subtotalCents).format(symbol: sym), 9),
                  _buildSummaryRow('GST / Tax:', Money(invoice.taxCents).format(symbol: sym), 9),
                  if (template.showTaxBreakdown && invoice.taxCents > 0) ...[
                    _buildSummaryRow('  CGST (50%):', Money(invoice.taxCents ~/ 2).format(symbol: sym), 8),
                    _buildSummaryRow('  SGST (50%):', Money(invoice.taxCents - (invoice.taxCents ~/ 2)).format(symbol: sym), 8),
                  ],
                  if (invoice.discountCents > 0)
                    _buildSummaryRow('Discount:', '- ${Money(invoice.discountCents).format(symbol: sym)}', 9),
                  pw.Divider(color: PdfColors.grey400),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text('Grand Total:', style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: accentColor)),
                      pw.Text(Money(invoice.totalCents).format(symbol: sym), style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: accentColor)),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),

        pw.Spacer(),

        // Terms and conditions & footer
        if (template.termsAndConditions.isNotEmpty) ...[
          pw.Text('Terms & Conditions:', style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
          pw.Text(template.termsAndConditions, style: const pw.TextStyle(fontSize: 7.5, color: PdfColors.grey700)),
          pw.SizedBox(height: 6),
        ],
        pw.Divider(color: PdfColors.grey300),
        pw.Center(
          child: pw.Text(template.thankYouMessage, style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey600)),
        ),
      ],
    );
  }

  static pw.Widget _buildSummaryRow(String label, String value, double fontSize) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1.2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(label, style: pw.TextStyle(fontSize: fontSize)),
          pw.Text(value, style: pw.TextStyle(fontSize: fontSize, fontWeight: pw.FontWeight.bold)),
        ],
      ),
    );
  }

  static pw.Widget _buildCell(
    String text, {
    bool isHeader = false,
    bool isBold = false,
    pw.TextAlign align = pw.TextAlign.left,
    PdfColor? headerColor,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.all(4),
      child: pw.Text(
        text,
        textAlign: align,
        style: pw.TextStyle(
          fontSize: isHeader ? 8.5 : 8.5,
          fontWeight: isHeader || isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
          color: isHeader ? (headerColor ?? PdfColors.black) : PdfColors.black,
        ),
      ),
    );
  }

  static PdfColor _parseColor(String hexColor) {
    try {
      final clean = hexColor.replaceAll('#', '');
      final intVal = int.parse(clean, radix: 16);
      return PdfColor.fromInt(0xFF000000 | intVal);
    } catch (_) {
      return PdfColors.indigo900;
    }
  }

  static Future<void> printReceipt({
    required BusinessProfile business,
    required Invoice invoice,
    ReceiptPaperSize paperSize = ReceiptPaperSize.thermal80mm,
    InvoiceTemplate? template,
  }) async {
    final pdfBytes = await generateReceiptPdf(
      business: business,
      invoice: invoice,
      paperSize: paperSize,
      template: template,
    );
    await Printing.layoutPdf(
      onLayout: (PdfPageFormat format) async => pdfBytes,
      name: 'Invoice_${invoice.invoiceNumber}',
    );
  }
}
