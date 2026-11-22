import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import '../../domain/models/business_profile.dart';
import '../../domain/models/invoice.dart';
import '../../domain/models/invoice_item.dart';
import '../../domain/models/invoice_template.dart';
import '../../services/printing_service.dart';
import '../providers/app_state_provider.dart';

class InvoiceDesignerScreen extends StatefulWidget {
  const InvoiceDesignerScreen({super.key});

  @override
  State<InvoiceDesignerScreen> createState() => _InvoiceDesignerScreenState();
}

class _InvoiceDesignerScreenState extends State<InvoiceDesignerScreen> {
  late InvoiceTemplate _template;
  late TextEditingController _titleCtrl;
  late TextEditingController _vpaCtrl;
  late TextEditingController _vpaNameCtrl;
  late TextEditingController _termsCtrl;
  late TextEditingController _footerCtrl;
  late TextEditingController _customWidthCtrl;
  late TextEditingController _customHeightCtrl;

  @override
  void initState() {
    super.initState();
    _template = InvoiceTemplate();
    _titleCtrl = TextEditingController(text: _template.invoiceTitle);
    _vpaCtrl = TextEditingController(text: _template.upiVpa);
    _vpaNameCtrl = TextEditingController(text: _template.upiName);
    _termsCtrl = TextEditingController(text: _template.termsAndConditions);
    _footerCtrl = TextEditingController(text: _template.thankYouMessage);
    _customWidthCtrl = TextEditingController(text: _template.customWidthMm.toStringAsFixed(0));
    _customHeightCtrl = TextEditingController(text: _template.customHeightMm.toStringAsFixed(0));
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _vpaCtrl.dispose();
    _vpaNameCtrl.dispose();
    _termsCtrl.dispose();
    _footerCtrl.dispose();
    _customWidthCtrl.dispose();
    _customHeightCtrl.dispose();
    super.dispose();
  }

  Invoice _getSampleInvoice() {
    return Invoice(
      id: 'preview-inv-001',
      invoiceNumber: 'INV-202611-0042',
      invoiceDate: DateTime.now(),
      customerName: 'Sarah Jenkins',
      customerPhone: '+91 98765 43210',
      customerAddress: '42 MG Road, Sector 4, Chennai',
      subtotalCents: 155000,
      taxCents: 27900,
      discountCents: 5000,
      totalCents: 177900,
      paidCents: 200000,
      changeCents: 22100,
      paymentMethod: 'UPI',
      paymentStatus: 'PAID',
      status: 'ISSUED',
      items: [
        InvoiceItem(
          id: 'item-1',
          invoiceId: 'preview-inv-001',
          productId: 'prod-1',
          productName: 'Paracetamol 650mg Tabs',
          productNameSecondary: 'பாராசிட்டமால்',
          quantity: 2,
          unitPriceCents: 35000,
          taxRateBasisPoints: 1800,
          taxCents: 12600,
          lineTotalCents: 70000,
          itemMetadataJson: '{"batch_number": "B7894", "expiry_date": "2028-06-30"}',
        ),
        InvoiceItem(
          id: 'item-2',
          invoiceId: 'preview-inv-001',
          productId: 'prod-2',
          productName: 'Cotton Crew Neck T-Shirt',
          productNameSecondary: 'டி-சர்ட்',
          quantity: 1,
          unitPriceCents: 85000,
          taxRateBasisPoints: 1800,
          taxCents: 15300,
          lineTotalCents: 85000,
          itemMetadataJson: '{"size": "L", "color": "Navy Blue"}',
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final business = context.watch<AppStateProvider>().businessProfile ??
        BusinessProfile(
          id: 'default',
          name: 'Universal Retail Store',
          legalName: 'Universal Enterprise Private Limited',
          address: 'No 10, Commerce Boulevard, Chennai 600001',
          phone: '+91 94444 12345',
          taxId: '33AAAAA0000A1Z5',
          currencySymbol: '₹',
          currencyCode: 'INR',
        );

    final isWide = MediaQuery.of(context).size.width >= 900;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Invoice & Receipt Customizer', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF0F172A)),
          tooltip: 'Back to Settings',
          onPressed: () => Navigator.maybePop(context),
        ),
        actions: [
          FilledButton.icon(
            onPressed: () async {
              await PrintingService.printReceipt(
                business: business,
                invoice: _getSampleInvoice(),
                template: _template,
              );
            },
            icon: const Icon(Icons.print, size: 18),
            label: const Text('Test Print'),
          ),
          const SizedBox(width: 16),
        ],
      ),
      body: isWide
          ? Row(
              children: [
                Expanded(
                  flex: 5,
                  child: _buildControlsPane(business),
                ),
                const VerticalDivider(width: 1),
                Expanded(
                  flex: 6,
                  child: _buildPreviewPane(business),
                ),
              ],
            )
          : DefaultTabController(
              length: 2,
              child: Column(
                children: [
                  const TabBar(
                    tabs: [
                      Tab(icon: Icon(Icons.tune), text: 'Layout & Options'),
                      Tab(icon: Icon(Icons.visibility), text: 'Live Preview'),
                    ],
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        _buildControlsPane(business),
                        _buildPreviewPane(business),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildControlsPane(BusinessProfile business) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: Colors.grey.shade300),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Paper Size & Format', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: PaperFormat.values.map((format) {
                    final selected = _template.paperFormat == format;
                    return ChoiceChip(
                      label: Text(format.displayName),
                      selected: selected,
                      onSelected: (val) {
                        if (val) setState(() => _template = _template.copyWith(paperFormat: format));
                      },
                    );
                  }).toList(),
                ),
                if (_template.paperFormat == PaperFormat.custom) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _customWidthCtrl,
                          decoration: const InputDecoration(labelText: 'Width (mm)', border: OutlineInputBorder()),
                          keyboardType: TextInputType.number,
                          onChanged: (val) {
                            final w = double.tryParse(val);
                            if (w != null) setState(() => _template = _template.copyWith(customWidthMm: w));
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: _customHeightCtrl,
                          decoration: const InputDecoration(labelText: 'Height (mm)', border: OutlineInputBorder()),
                          keyboardType: TextInputType.number,
                          onChanged: (val) {
                            final h = double.tryParse(val);
                            if (h != null) setState(() => _template = _template.copyWith(customHeightMm: h));
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: Colors.grey.shade300),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Header & Titles', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                const SizedBox(height: 12),
                TextField(
                  controller: _titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Invoice Title',
                    hintText: 'e.g. TAX INVOICE, RETAIL BILL, CASH MEMO',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (val) => setState(() => _template = _template.copyWith(invoiceTitle: val)),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Show Store Header & Logo'),
                  value: _template.showHeader,
                  onChanged: (v) => setState(() => _template = _template.copyWith(showHeader: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Show Business Address & Phone'),
                  value: _template.showBusinessDetails,
                  onChanged: (v) => setState(() => _template = _template.copyWith(showBusinessDetails: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Show Tax/GST Number'),
                  value: _template.showTaxDetails,
                  onChanged: (v) => setState(() => _template = _template.copyWith(showTaxDetails: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Show Customer Bill-To Info'),
                  value: _template.showCustomerDetails,
                  onChanged: (v) => setState(() => _template = _template.copyWith(showCustomerDetails: v)),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: Colors.grey.shade300),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Payment & QR Code', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Print Dynamic UPI Payment QR'),
                  subtitle: const Text('Customer can scan from invoice to pay the exact amount'),
                  value: _template.showPaymentQr,
                  onChanged: (v) => setState(() => _template = _template.copyWith(showPaymentQr: v)),
                ),
                if (_template.showPaymentQr) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: _vpaCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Merchant UPI ID (VPA)',
                      hintText: 'e.g. storename@icici or 9876543210@upi',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (val) => setState(() => _template = _template.copyWith(upiVpa: val)),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _vpaNameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Payee Name',
                      hintText: 'e.g. Universal Store Pvt Ltd',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (val) => setState(() => _template = _template.copyWith(upiName: val)),
                  ),
                ],
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Show Tax Breakdown (CGST / SGST split)'),
                  value: _template.showTaxBreakdown,
                  onChanged: (v) => setState(() => _template = _template.copyWith(showTaxBreakdown: v)),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: Colors.grey.shade300),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Terms & Thank You Note', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                const SizedBox(height: 12),
                TextField(
                  controller: _termsCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Terms & Conditions',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (val) => setState(() => _template = _template.copyWith(termsAndConditions: val)),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _footerCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Thank You Message',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (val) => setState(() => _template = _template.copyWith(thankYouMessage: val)),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _buildPreviewPane(BusinessProfile business) {
    return Container(
      color: Colors.grey.shade200,
      child: PdfPreview(
        build: (format) => PrintingService.generateReceiptPdf(
          business: business,
          invoice: _getSampleInvoice(),
          template: _template,
        ),
        allowPrinting: true,
        allowSharing: true,
        canChangePageFormat: false,
        canChangeOrientation: false,
        initialPageFormat: _template.paperFormat.toPdfPageFormat(
          customWidthMm: _template.customWidthMm,
          customHeightMm: _template.customHeightMm,
        ),
      ),
    );
  }
}
