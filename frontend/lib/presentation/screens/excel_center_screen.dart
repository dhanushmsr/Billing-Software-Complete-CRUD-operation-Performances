import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../services/io_utils.dart';
import '../../services/saas_auth_service.dart';
import '../widgets/common/empty_state_view.dart';
import '../widgets/common/page_header.dart';
import '../widgets/common/status_badge.dart';

class ExcelCenterScreen extends StatefulWidget {
  const ExcelCenterScreen({super.key});

  @override
  State<ExcelCenterScreen> createState() => _ExcelCenterScreenState();
}

class _ExcelCenterScreenState extends State<ExcelCenterScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;

  // Import State
  PlatformFile? _selectedFile;
  Uint8List? _selectedFileBytes;
  int? _selectedFileSize;
  String _duplicateStrategy = 'skip'; // skip, update, reject
  bool _isImporting = false;
  Map<String, dynamic>? _importResult;

  // Export State
  bool _isExportingProducts = false;
  bool _isExportingInvoices = false;
  String _productSearchQuery = '';
  bool _exportActiveOnly = true;
  String _invoiceDateRange = 'ALL'; // ALL, TODAY, WEEK, MONTH
  String _invoicePaymentMethod = 'ALL';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _downloadTemplate() async {
    final authService = context.read<SaasAuthService>();
    try {
      final bytes = await authService.downloadExcelProductTemplate();
      triggerBinaryFileDownload(bytes, 'products_import_template.xlsx');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Official product template downloaded (products_import_template.xlsx)'),
            backgroundColor: AppColors.slate900,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to download template: $e'), backgroundColor: AppColors.danger),
        );
      }
    }
  }

  Future<void> _pickExcelFile() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx'],
      );

      if (result.isNotEmpty) {
        final file = result.first;
        if (!file.name.toLowerCase().endsWith('.xlsx')) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Strict policy: Only Microsoft Excel .xlsx files are supported!'),
                backgroundColor: AppColors.danger,
              ),
            );
          }
          return;
        }

        final bytes = await file.readAsBytes();
        final size = file.lengthSync() ?? bytes.length;

        setState(() {
          _selectedFile = file;
          _selectedFileBytes = bytes;
          _selectedFileSize = size;
          _importResult = null;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('File selection failed: $e'), backgroundColor: AppColors.danger),
        );
      }
    }
  }

  Future<void> _executeImport() async {
    if (_selectedFile == null || _selectedFileBytes == null) return;

    setState(() => _isImporting = true);
    final authService = context.read<SaasAuthService>();

    try {
      final res = await authService.importProductsExcel(
        _selectedFileBytes!,
        _selectedFile!.name,
        duplicateStrategy: _duplicateStrategy,
      );

      setState(() {
        _importResult = res;
        _isImporting = false;
      });

      if (mounted) {
        final success = res['success'] == true;
        final imported = res['imported_count'] ?? 0;
        final updated = res['updated_count'] ?? 0;

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              success
                  ? 'Batch import completed: $imported added, $updated updated!'
                  : 'Import batch encountered validation errors.',
            ),
            backgroundColor: success ? AppColors.slate900 : AppColors.danger,
          ),
        );
      }
    } catch (e) {
      setState(() => _isImporting = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Import failed: $e'), backgroundColor: AppColors.danger),
        );
      }
    }
  }

  Future<void> _exportProducts() async {
    setState(() => _isExportingProducts = true);
    final authService = context.read<SaasAuthService>();
    try {
      final bytes = await authService.exportProductsExcel(
        search: _productSearchQuery.isNotEmpty ? _productSearchQuery : null,
        isActive: _exportActiveOnly ? true : null,
      );
      final filename = 'products_catalog_${DateTime.now().millisecondsSinceEpoch}.xlsx';
      triggerBinaryFileDownload(bytes, filename);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Catalog exported successfully: $filename'), backgroundColor: AppColors.slate900),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Product export failed: $e'), backgroundColor: AppColors.danger),
        );
      }
    } finally {
      if (mounted) setState(() => _isExportingProducts = false);
    }
  }

  Future<void> _exportInvoices() async {
    setState(() => _isExportingInvoices = true);
    final authService = context.read<SaasAuthService>();
    try {
      DateTime? start;
      final now = DateTime.now();
      if (_invoiceDateRange == 'TODAY') {
        start = DateTime(now.year, now.month, now.day);
      } else if (_invoiceDateRange == 'WEEK') {
        start = now.subtract(const Duration(days: 7));
      } else if (_invoiceDateRange == 'MONTH') {
        start = now.subtract(const Duration(days: 30));
      }

      final bytes = await authService.exportInvoicesExcel(
        startDate: start?.toIso8601String(),
        paymentMethod: _invoicePaymentMethod != 'ALL' ? _invoicePaymentMethod : null,
      );
      final filename = 'invoices_ledger_${DateTime.now().millisecondsSinceEpoch}.xlsx';
      triggerBinaryFileDownload(bytes, filename);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Invoices exported successfully: $filename'), backgroundColor: AppColors.slate900),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Invoice export failed: $e'), backgroundColor: AppColors.danger),
        );
      }
    } finally {
      if (mounted) setState(() => _isExportingInvoices = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.slate50,
      appBar: AppBar(
        title: const Text('Excel Import & Export Center', style: AppTypography.h2),
        backgroundColor: Color(0xFF0D0D10),
        elevation: 0,
        bottom: TabBar(
          controller: _tabController,
          labelColor: AppColors.primary,
          unselectedLabelColor: AppColors.slate600,
          indicatorColor: AppColors.primary,
          tabs: const [
            Tab(icon: Icon(Icons.file_upload_rounded), text: 'Bulk Product Import (.xlsx)'),
            Tab(icon: Icon(Icons.file_download_rounded), text: 'Catalog & Ledger Export (.xlsx)'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildImportTab(),
          _buildExportTab(),
        ],
      ),
    );
  }

  // ==========================================
  // TAB 1: EXCEL PRODUCT IMPORT
  // ==========================================
  Widget _buildImportTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PageHeader(
                title: 'Bulk Product Catalog Import',
                subtitle: 'Import hundreds of products and stock counts using standard Microsoft Excel (.xlsx) spreadsheets',
                actions: [
                  OutlinedButton.icon(
                    onPressed: _downloadTemplate,
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: const Text('Download Excel Template'),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // File Selection Box
              Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: AppColors.slate200),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: AppColors.primaryLight,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.table_chart_rounded, size: 40, color: AppColors.primary),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        _selectedFile != null ? _selectedFile!.name : 'Select Microsoft Excel File (.xlsx)',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _selectedFile != null
                            ? 'Size: ${((_selectedFileSize ?? 0) / 1024).toStringAsFixed(1)} KB • Ready for validation'
                            : 'Upload your completed template file. Only .xlsx format is accepted.',
                        style: const TextStyle(color: AppColors.slate500, fontSize: 13),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: _pickExcelFile,
                            icon: const Icon(Icons.folder_open_rounded, size: 16),
                            label: Text(_selectedFile != null ? 'Change File' : 'Browse File'),
                          ),
                          if (_selectedFile != null) ...[
                            const SizedBox(width: 12),
                            FilledButton.icon(
                              onPressed: _isImporting ? null : _executeImport,
                              icon: _isImporting
                                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                                  : const Icon(Icons.cloud_upload_rounded, size: 16),
                              label: Text(_isImporting ? 'Importing Batch...' : 'Confirm & Import'),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // Duplicate Resolution Strategy
              Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: AppColors.slate200),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Duplicate SKU Policy', style: AppTypography.h3),
                      const SizedBox(height: 8),
                      const Text('Specify what action to take when an imported row contains a SKU that already exists:', style: TextStyle(color: AppColors.slate600, fontSize: 13)),
                      const SizedBox(height: 12),
                      RadioListTile<String>(
                        title: const Text('Skip Existing Products (Safe Default)', style: TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: const Text('Leave existing items in catalog intact; only add new unique items.'),
                        value: 'skip',
                        groupValue: _duplicateStrategy,
                        onChanged: (v) => setState(() => _duplicateStrategy = v!),
                      ),
                      RadioListTile<String>(
                        title: const Text('Update Existing Products', style: TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: const Text('Overwrite existing prices, barcodes, units, and update stock counts with audit tracking.'),
                        value: 'update',
                        groupValue: _duplicateStrategy,
                        onChanged: (v) => setState(() => _duplicateStrategy = v!),
                      ),
                      RadioListTile<String>(
                        title: const Text('Reject Entire Batch on Collision', style: TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: const Text('Abort the entire import if any SKU collision is detected, ensuring strict data integrity.'),
                        value: 'reject',
                        groupValue: _duplicateStrategy,
                        onChanged: (v) => setState(() => _duplicateStrategy = v!),
                      ),
                    ],
                  ),
                ),
              ),

              // Import Results Summary Card
              if (_importResult != null) ...[
                const SizedBox(height: 20),
                Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: _importResult!['success'] == true ? AppColors.successBorder : AppColors.dangerBorder,
                      width: 1.5,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              _importResult!['success'] == true ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                              color: _importResult!['success'] == true ? AppColors.success : AppColors.danger,
                              size: 24,
                            ),
                            const SizedBox(width: 12),
                            Text(
                              _importResult!['success'] == true ? 'Import Successfully Processed' : 'Import Batch Failed Validation',
                              style: AppTypography.h3,
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceAround,
                          children: [
                            _buildCountSummary('Total Rows', '${_importResult!["total_rows"] ?? 0}'),
                            _buildCountSummary('Imported', '${_importResult!["imported_count"] ?? 0}', color: AppColors.success),
                            _buildCountSummary('Updated', '${_importResult!["updated_count"] ?? 0}', color: AppColors.primary),
                            _buildCountSummary('Skipped', '${_importResult!["skipped_count"] ?? 0}', color: AppColors.slate500),
                            _buildCountSummary('Errors', '${(_importResult!["errors"] as List?)?.length ?? 0}', color: AppColors.danger),
                          ],
                        ),
                        if (_importResult!['errors'] is List && (_importResult!['errors'] as List).isNotEmpty) ...[
                          const SizedBox(height: 20),
                          const Divider(),
                          const SizedBox(height: 12),
                          const Text('Validation Errors Found:', style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.danger)),
                          const SizedBox(height: 8),
                          ListView.separated(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: (_importResult!['errors'] as List).length,
                            separatorBuilder: (_, __) => const Divider(height: 8),
                            itemBuilder: (ctx, i) {
                              final err = (_importResult!['errors'] as List)[i];
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(color: AppColors.dangerLight, borderRadius: BorderRadius.circular(4)),
                                      child: Text('Row ${err["row"] ?? "?"}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppColors.danger)),
                                    ),
                                    const SizedBox(width: 8),
                                    Text('[${err["field"] ?? "general"}]', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(err['error'] ?? 'Invalid data', style: const TextStyle(fontSize: 12, color: AppColors.slate700)),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCountSummary(String label, String value, {Color color = AppColors.slate900}) {
    return Column(
      children: [
        Text(value, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 20, color: color)),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(fontSize: 12, color: AppColors.slate500)),
      ],
    );
  }

  // ==========================================
  // TAB 2: EXCEL EXPORT
  // ==========================================
  Widget _buildExportTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const PageHeader(
                title: 'Catalog & Ledger Excel Export',
                subtitle: 'Export complete product listings, inventory levels, and finalized billing ledgers to .xlsx files',
              ),
              const SizedBox(height: 20),

              // Export Products Card
              Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: AppColors.slate200),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Row(
                            children: [
                              Icon(Icons.inventory_2_rounded, color: AppColors.primary),
                              SizedBox(width: 10),
                              Text('Export Product Catalog & Stock Levels', style: AppTypography.h3),
                            ],
                          ),
                          FilledButton.icon(
                            onPressed: _isExportingProducts ? null : _exportProducts,
                            icon: _isExportingProducts
                                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                                : const Icon(Icons.download_rounded, size: 16),
                            label: Text(_isExportingProducts ? 'Generating...' : 'Export Products (.xlsx)'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              decoration: InputDecoration(
                                hintText: 'Filter by product name, SKU, or barcode...',
                                prefixIcon: const Icon(Icons.search_rounded, size: 18),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                isDense: true,
                              ),
                              onChanged: (val) => setState(() => _productSearchQuery = val),
                            ),
                          ),
                          const SizedBox(width: 16),
                          FilterChip(
                            label: const Text('Active Catalog Only'),
                            selected: _exportActiveOnly,
                            onSelected: (v) => setState(() => _exportActiveOnly = v),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // Export Invoices Card
              Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: AppColors.slate200),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Row(
                            children: [
                              Icon(Icons.receipt_long_rounded, color: AppColors.success),
                              SizedBox(width: 10),
                              Text('Export Invoices & Sales Ledger', style: AppTypography.h3),
                            ],
                          ),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(backgroundColor: AppColors.success),
                            onPressed: _isExportingInvoices ? null : _exportInvoices,
                            icon: _isExportingInvoices
                                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                                : const Icon(Icons.download_rounded, size: 16),
                            label: Text(_isExportingInvoices ? 'Generating...' : 'Export Invoices (.xlsx)'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: _invoiceDateRange,
                              decoration: const InputDecoration(labelText: 'Date Range'),
                              items: const [
                                DropdownMenuItem(value: 'ALL', child: Text('All Historical Invoices')),
                                DropdownMenuItem(value: 'TODAY', child: Text('Today Only')),
                                DropdownMenuItem(value: 'WEEK', child: Text('Last 7 Days')),
                                DropdownMenuItem(value: 'MONTH', child: Text('Last 30 Days')),
                              ],
                              onChanged: (val) => setState(() => _invoiceDateRange = val ?? 'ALL'),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: _invoicePaymentMethod,
                              decoration: const InputDecoration(labelText: 'Payment Method'),
                              items: const [
                                DropdownMenuItem(value: 'ALL', child: Text('All Payment Channels')),
                                DropdownMenuItem(value: 'CASH', child: Text('Cash Only')),
                                DropdownMenuItem(value: 'UPI', child: Text('UPI Only')),
                                DropdownMenuItem(value: 'CARD', child: Text('Card Only')),
                                DropdownMenuItem(value: 'CREDIT', child: Text('Credit / Due Only')),
                              ],
                              onChanged: (val) => setState(() => _invoicePaymentMethod = val ?? 'ALL'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
