import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import '../../core/constants.dart';
import '../../domain/models/business_profile.dart';
import '../../domain/models/invoice.dart';
import '../../domain/models/invoice_item.dart';
import '../../domain/models/invoice_template.dart';
import '../../services/printing_service.dart';
import '../../services/saas_auth_service.dart';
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

  bool _isLoadingCloud = false;
  bool _isSavingCloud = false;
  List<Map<String, dynamic>> _cloudTemplates = [];
  String? _currentTemplateId;
  bool _isDefaultTemplate = false;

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

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadCloudTemplates();
    });
  }

  Future<void> _loadCloudTemplates() async {
    final appMode = context.read<AppStateProvider>().appMode;
    if (appMode != AppMode.onlineSaas) return;

    setState(() => _isLoadingCloud = true);
    try {
      final templates = await context.read<SaasAuthService>().listInvoiceTemplates();
      if (mounted && templates.isNotEmpty) {
        setState(() {
          _cloudTemplates = templates;
          final defaultTmpl = templates.firstWhere(
            (t) => t['is_default'] == true,
            orElse: () => templates.first,
          );
          _applyCloudTemplate(defaultTmpl);
          _isLoadingCloud = false;
        });
      } else {
        if (mounted) setState(() => _isLoadingCloud = false);
      }
    } catch (e) {
      if (mounted) setState(() => _isLoadingCloud = false);
    }
  }

  void _applyCloudTemplate(Map<String, dynamic> tmpl) {
    _currentTemplateId = tmpl['template_id'];
    _isDefaultTemplate = tmpl['is_default'] == true;
    final paperSizeStr = (tmpl['paper_size'] as String? ?? 'THERMAL_80MM').toUpperCase();
    PaperFormat fmt = PaperFormat.thermal80mm;
    if (paperSizeStr.contains('58')) {
      fmt = PaperFormat.thermal58mm;
    } else if (paperSizeStr == 'A4') {
      fmt = PaperFormat.a4;
    } else if (paperSizeStr == 'A5') {
      fmt = PaperFormat.a5;
    } else if (paperSizeStr == 'CUSTOM') {
      fmt = PaperFormat.custom;
    }

    final styling = tmpl['styling'] as Map<String, dynamic>? ?? {};
    final components = (tmpl['components'] as List<dynamic>?)?.map((c) => c as Map<String, dynamic>).toList() ?? [];

    bool showLogo = false;
    bool showHeader = true;
    bool showCustomer = true;
    bool showQr = true;
    bool showBatch = true;
    bool showHsn = true;

    for (final comp in components) {
      final t = comp['type'] as String? ?? '';
      final en = comp['enabled'] == true;
      if (t == 'LOGO') showLogo = en;
      if (t == 'BUSINESS_HEADER') showHeader = en;
      if (t == 'CUSTOMER_INFO') showCustomer = en;
      if (t == 'UPI_QR' || t == 'QR_CODE') showQr = en;
      if (t == 'BATCH_EXPIRY') showBatch = en;
      if (t == 'HSN_SUMMARY') showHsn = en;
    }

    _template = _template.copyWith(
      id: _currentTemplateId ?? 'default',
      name: tmpl['name'] as String? ?? 'Default Template',
      paperFormat: fmt,
      showLogo: showLogo,
      showHeader: showHeader,
      showCustomerDetails: showCustomer,
      showPaymentQr: showQr,
      showBatchExpiry: showBatch,
      showHsnCode: showHsn,
      accentColorHex: styling['primary_color'] as String? ?? '#1E3A8A',
    );

    _titleCtrl.text = _template.invoiceTitle;
    _vpaCtrl.text = _template.upiVpa;
    _vpaNameCtrl.text = _template.upiName;
    _termsCtrl.text = _template.termsAndConditions;
    _footerCtrl.text = _template.thankYouMessage;
  }

  Future<void> _saveTemplateToCloud() async {
    final appMode = context.read<AppStateProvider>().appMode;
    if (appMode != AppMode.onlineSaas) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Offline mode: template saved in memory.'), backgroundColor: Colors.green),
      );
      return;
    }

    setState(() => _isSavingCloud = true);
    final authService = context.read<SaasAuthService>();

    String paperSize = 'THERMAL_80MM';
    if (_template.paperFormat == PaperFormat.thermal58mm) {
      paperSize = 'THERMAL_58MM';
    } else if (_template.paperFormat == PaperFormat.a4) {
      paperSize = 'A4';
    } else if (_template.paperFormat == PaperFormat.a5) {
      paperSize = 'A5';
    } else if (_template.paperFormat == PaperFormat.custom) {
      paperSize = 'CUSTOM';
    }

    final payload = {
      'name': _template.name,
      'paper_size': paperSize,
      'is_default': _isDefaultTemplate,
      'styling': {
        'font_family': 'Helvetica',
        'font_size_pt': 9,
        'primary_color': _template.accentColorHex,
        'accent_color': _template.accentColorHex,
        'show_borders': true,
        'compact_padding': _template.paperFormat == PaperFormat.thermal58mm,
      },
      'components': [
        {'id': 'comp_logo', 'name': 'Business Logo', 'type': 'LOGO', 'enabled': _template.showLogo, 'order': 1, 'config': {}},
        {'id': 'comp_hdr', 'name': 'Business Details', 'type': 'BUSINESS_HEADER', 'enabled': _template.showHeader, 'order': 2, 'config': {}},
        {'id': 'comp_cust', 'name': 'Customer Info', 'type': 'CUSTOMER_INFO', 'enabled': _template.showCustomerDetails, 'order': 3, 'config': {}},
        {'id': 'comp_items', 'name': 'Items Table', 'type': 'ITEMS_TABLE', 'enabled': true, 'order': 4, 'config': {}},
        {'id': 'comp_tax', 'name': 'Tax & Total', 'type': 'TOTALS_BREAKDOWN', 'enabled': _template.showTaxBreakdown, 'order': 5, 'config': {}},
        {'id': 'comp_qr', 'name': 'Payment QR', 'type': 'UPI_QR', 'enabled': _template.showPaymentQr, 'order': 6, 'config': {'vpa': _vpaCtrl.text}},
        {'id': 'comp_terms', 'name': 'Terms & Conditions', 'type': 'TERMS_AND_CONDITIONS', 'enabled': true, 'order': 7, 'config': {'text': _termsCtrl.text}},
      ],
      'custom_css': '',
    };

    try {
      if (_currentTemplateId != null && _currentTemplateId!.startsWith('tmpl_')) {
        await authService.updateInvoiceTemplate(_currentTemplateId!, payload);
      } else {
        final res = await authService.saveInvoiceTemplate(payload);
        _currentTemplateId = res['template_id'];
      }
      await _loadCloudTemplates();
      if (mounted) {
        setState(() => _isSavingCloud = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Invoice template saved to cloud successfully!'), backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSavingCloud = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save template: ${e.toString().replaceAll('Exception: ', '')}'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _setDefaultTemplate(String templateId) async {
    try {
      await context.read<SaasAuthService>().updateInvoiceTemplate(templateId, {'is_default': true});
      await _loadCloudTemplates();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Default invoice template updated!'), backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceAll('Exception: ', '')), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _deleteTemplate(String templateId) async {
    try {
      await context.read<SaasAuthService>().deleteInvoiceTemplate(templateId);
      _currentTemplateId = null;
      await _loadCloudTemplates();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Invoice template deleted.'), backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceAll('Exception: ', '')), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _showCreateTemplateDialog() {
    final nameCtrl = TextEditingController(text: 'Custom Receipt Format');
    String selectedFormat = 'THERMAL_80MM';

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Create New Invoice Template', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(labelText: 'Template Name *', hintText: 'e.g. A4 Tax Invoice / Wholesale Bill'),
            ),
            const SizedBox(height: 16),
            const Text('Paper Size & Format', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              value: selectedFormat,
              items: const [
                DropdownMenuItem(value: 'THERMAL_80MM', child: Text('Thermal 80mm (Standard POS)')),
                DropdownMenuItem(value: 'THERMAL_58MM', child: Text('Thermal 58mm (Compact)')),
                DropdownMenuItem(value: 'A4', child: Text('A4 Standard Document')),
                DropdownMenuItem(value: 'A5', child: Text('A5 Invoice')),
              ],
              onChanged: (v) {
                if (v != null) selectedFormat = v;
              },
              decoration: const InputDecoration(border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF4F46E5), foregroundColor: Colors.white),
            onPressed: () async {
              final name = nameCtrl.text.trim();
              if (name.isEmpty) return;
              Navigator.pop(ctx);
              try {
                final res = await context.read<SaasAuthService>().saveInvoiceTemplate({
                  'name': name,
                  'paper_size': selectedFormat,
                  'is_default': false,
                  'styling': {
                    'font_family': 'Helvetica',
                    'font_size_pt': 9,
                    'primary_color': '#1E3A8A',
                    'accent_color': '#1E3A8A',
                    'show_borders': true,
                    'compact_padding': selectedFormat == 'THERMAL_58MM',
                  },
                });
                _currentTemplateId = res['template_id'];
                await _loadCloudTemplates();
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(e.toString().replaceAll('Exception: ', '')), backgroundColor: Colors.red),
                  );
                }
              }
            },
            child: const Text('Create Template'),
          ),
        ],
      ),
    );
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
            onPressed: _isSavingCloud ? null : _saveTemplateToCloud,
            icon: _isSavingCloud
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.cloud_upload_rounded, size: 18),
            label: Text(_isSavingCloud ? 'Saving...' : 'Save to Cloud'),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF4F46E5)),
          ),
          const SizedBox(width: 8),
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
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0F172A)),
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
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const Text('Templates', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                        if (_isDefaultTemplate) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFECFDF5),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFFA7F3D0)),
                            ),
                            child: const Text('DEFAULT', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFF065F46))),
                          ),
                        ],
                      ],
                    ),
                    OutlinedButton.icon(
                      onPressed: _showCreateTemplateDialog,
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('New Template', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
                if (_cloudTemplates.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _cloudTemplates.map((t) {
                      final isSelected = t['template_id'] == _currentTemplateId;
                      final isDef = t['is_default'] == true;
                      return ChoiceChip(
                        label: Text(
                          "${t['name'] ?? 'Template'}${isDef ? ' ★' : ''}",
                          style: TextStyle(fontWeight: isSelected ? FontWeight.w800 : FontWeight.w500, fontSize: 12),
                        ),
                        selected: isSelected,
                        onSelected: (val) {
                          if (val) setState(() => _applyCloudTemplate(t));
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      if (!_isDefaultTemplate && _currentTemplateId != null)
                        TextButton.icon(
                          onPressed: () => _setDefaultTemplate(_currentTemplateId!),
                          icon: const Icon(Icons.star_rounded, size: 16, color: Color(0xFFD97706)),
                          label: const Text('Set as Default', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFFD97706))),
                        ),
                      if (_cloudTemplates.length > 1 && _currentTemplateId != null) ...[
                        const Spacer(),
                        TextButton.icon(
                          onPressed: () => _deleteTemplate(_currentTemplateId!),
                          icon: const Icon(Icons.delete_outline_rounded, size: 16, color: Colors.red),
                          label: const Text('Delete', style: TextStyle(fontSize: 12, color: Colors.red)),
                        ),
                      ],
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
