import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/financial.dart';
import '../../core/theme/app_colors.dart';
import '../../domain/models/product.dart';
import '../providers/app_state_provider.dart';
import '../providers/catalog_provider.dart';
import '../providers/saas_auth_provider.dart';
import '../widgets/common/billing_skeleton_loader.dart';
import '../widgets/common/product_image_avatar.dart';
import 'excel_center_screen.dart';

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  final _searchCtrl = TextEditingController();
  bool _lowStockOnly = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String _mimeFromFilename(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    return 'image/jpeg';
  }

  Future<String?> _pickSingleImageAsDataUri() async {
    final result = await FilePicker.pickFiles(type: FileType.image);
    if (result.isEmpty) return null;
    final file = result.first;
    final bytes = await file.readAsBytes();
    if (bytes.length > 450 * 1024) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Image is larger than 450 KB. Please choose a smaller image or paste an https:// Image URL.'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
      return null;
    }
    final mime = _mimeFromFilename(file.name);
    return 'data:$mime;base64,${base64Encode(bytes)}';
  }

  void _openProductDialog([Product? existing]) {
    final nameEnCtrl = TextEditingController(text: existing?.nameEn ?? '');
    final nameSecCtrl = TextEditingController(text: existing?.nameSecondary ?? '');
    final skuCtrl = TextEditingController(text: existing?.sku ?? '');
    final barcodeCtrl = TextEditingController(text: existing?.barcode ?? '');
    final priceCtrl = TextEditingController(
      text: existing != null ? (existing.unitPriceCents / 100.0).toStringAsFixed(2) : '',
    );
    final purchaseCtrl = TextEditingController(
      text: existing != null && existing.purchasePriceCents > 0
          ? (existing.purchasePriceCents / 100.0).toStringAsFixed(2)
          : '',
    );
    final gstCtrl = TextEditingController(
      text: existing != null ? (existing.taxRateBasisPoints / 100.0).toStringAsFixed(0) : '18',
    );
    final stockCtrl = TextEditingController(
      text: existing != null ? existing.stockQuantity.toString() : '0',
    );
    final minStockCtrl = TextEditingController(
      text: existing != null ? existing.minStockAlert.toString() : '10',
    );
    final imageUrlCtrl = TextEditingController(text: existing?.imageUrl ?? '');
    String selectedUnit = existing?.unit ?? 'PCS';
    bool taxInclusive = existing?.taxInclusive ?? true;
    bool saving = false;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              title: Text(
                existing == null ? 'Add New Product' : 'Edit Product',
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
              ),
              content: SizedBox(
                width: 540,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Product Image Preview & Picker
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.slate50,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.slate200),
                        ),
                        child: Row(
                          children: [
                            ProductImageAvatar(
                              imageUrl: imageUrlCtrl.text,
                              fallbackLabel: nameEnCtrl.text.isEmpty ? 'P' : nameEnCtrl.text,
                              size: 60,
                              borderRadius: 12,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  TextField(
                                    controller: imageUrlCtrl,
                                    onChanged: (_) => setModalState(() {}),
                                    style: const TextStyle(fontSize: 12),
                                    decoration: const InputDecoration(
                                      labelText: 'Product Image URL (or pick file)',
                                      hintText: 'https://... or upload image',
                                      isDense: true,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      OutlinedButton.icon(
                                        onPressed: () async {
                                          final dataUri = await _pickSingleImageAsDataUri();
                                          if (dataUri != null) {
                                            setModalState(() => imageUrlCtrl.text = dataUri);
                                          }
                                        },
                                        icon: const Icon(Icons.upload_file_rounded, size: 15),
                                        label: const Text('Pick Image', style: TextStyle(fontSize: 12)),
                                        style: OutlinedButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                          minimumSize: Size.zero,
                                        ),
                                      ),
                                      if (imageUrlCtrl.text.isNotEmpty)
                                        TextButton.icon(
                                          onPressed: () => setModalState(() => imageUrlCtrl.clear()),
                                          icon: const Icon(Icons.clear_rounded, size: 15, color: AppColors.danger),
                                          label: const Text('Remove', style: TextStyle(fontSize: 12, color: AppColors.danger)),
                                          style: TextButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                            minimumSize: Size.zero,
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: nameEnCtrl,
                        onChanged: (_) => setModalState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Product Name (English) *',
                          hintText: 'e.g. Basmati Rice 1kg',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: nameSecCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Secondary Name (Tamil / Local)',
                          hintText: 'e.g. பாசுமதி அரிசி',
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: skuCtrl,
                              enabled: existing == null,
                              decoration: const InputDecoration(labelText: 'SKU Code', hintText: 'Auto if empty'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: barcodeCtrl,
                              decoration: const InputDecoration(labelText: 'Barcode', hintText: '890123...'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: priceCtrl,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'Selling Price *', hintText: '0.00'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: purchaseCtrl,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'Purchase Cost', hintText: '0.00'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: gstCtrl,
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: const InputDecoration(labelText: 'GST %', hintText: '18'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: ['PCS', 'KG', 'LTR', 'BOX', 'MTR', 'PKT'].contains(selectedUnit) ? selectedUnit : 'PCS',
                              decoration: const InputDecoration(labelText: 'Unit'),
                              items: ['PCS', 'KG', 'LTR', 'BOX', 'MTR', 'PKT']
                                  .map((u) => DropdownMenuItem(value: u, child: Text(u, style: const TextStyle(fontSize: 12))))
                                  .toList(),
                              onChanged: (val) {
                                if (val != null) setModalState(() => selectedUnit = val);
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: stockCtrl,
                              enabled: existing == null,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'Initial Stock Qty', hintText: '0'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: minStockCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'Low Stock Alert', hintText: '10'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Price is Tax Inclusive', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                        value: taxInclusive,
                        onChanged: (val) => setModalState(() => taxInclusive = val),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.of(ctx).pop(),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: saving
                      ? null
                      : () async {
                          if (nameEnCtrl.text.trim().isEmpty) {
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              const SnackBar(content: Text('Product name is required'), backgroundColor: AppColors.danger),
                            );
                            return;
                          }
                          final price = double.tryParse(priceCtrl.text.trim()) ?? 0.0;
                          final purchase = double.tryParse(purchaseCtrl.text.trim()) ?? 0.0;
                          final gst = double.tryParse(gstCtrl.text.trim()) ?? 0.0;
                          final stock = int.tryParse(stockCtrl.text.trim()) ?? 0;
                          final minStock = int.tryParse(minStockCtrl.text.trim()) ?? 10;

                          setModalState(() => saving = true);
                          try {
                            final product = Product(
                              id: existing?.id ?? '',
                              nameEn: nameEnCtrl.text.trim(),
                              nameSecondary: nameSecCtrl.text.trim(),
                              sku: skuCtrl.text.trim(),
                              barcode: barcodeCtrl.text.trim(),
                              unit: selectedUnit,
                              unitPriceCents: (price * 100).round(),
                              purchasePriceCents: (purchase * 100).round(),
                              taxRateBasisPoints: (gst * 100).round(),
                              taxInclusive: taxInclusive,
                              stockQuantity: stock,
                              minStockAlert: minStock,
                              imageUrl: imageUrlCtrl.text.trim(),
                            );

                            await this.context.read<CatalogProvider>().saveProduct(product);
                            if (ctx.mounted) Navigator.of(ctx).pop();
                            if (mounted) {
                              ScaffoldMessenger.of(this.context).showSnackBar(
                                SnackBar(
                                  content: Text(existing == null ? 'Product added successfully' : 'Product updated successfully'),
                                  backgroundColor: AppColors.slate900,
                                ),
                              );
                            }
                          } catch (e) {
                            setModalState(() => saving = false);
                            if (mounted) {
                              ScaffoldMessenger.of(this.context).showSnackBar(
                                SnackBar(content: Text('Failed to save product: $e'), backgroundColor: AppColors.danger),
                              );
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0F172A),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: Text(saving ? 'Saving...' : 'Save Product'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _openBulkUploadDialog() {
    final rows = <_BulkProductDraft>[
      _BulkProductDraft(sku: 'SKU-${DateTime.now().millisecondsSinceEpoch % 100000}-1'),
    ];
    String duplicateStrategy = 'skip';
    bool uploading = false;
    Map<String, dynamic>? resultSummary;

    String cleanNameFromFile(String filename) {
      final base = filename.replaceAll(RegExp(r'\.[^.]+$'), '');
      return base
          .replaceAll(RegExp(r'[-_]+'), ' ')
          .trim()
          .split(RegExp(r'\s+'))
          .where((w) => w.isNotEmpty)
          .map((w) => w[0].toUpperCase() + w.substring(1))
          .join(' ');
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          Future<void> pickMultipleImages() async {
            final picked = await FilePicker.pickFiles(type: FileType.image);
            if (picked.isEmpty) return;

            final newDrafts = <_BulkProductDraft>[];
            int skippedLarge = 0;
            final baseTs = DateTime.now().millisecondsSinceEpoch % 100000;
            for (int i = 0; i < picked.length; i++) {
              final f = picked[i];
              final bytes = await f.readAsBytes();
              if (bytes.length > 450 * 1024) {
                skippedLarge++;
                continue;
              }
              final dataUri = 'data:${_mimeFromFilename(f.name)};base64,${base64Encode(bytes)}';
              final draft = _BulkProductDraft(
                name: cleanNameFromFile(f.name),
                sku: 'SKU-$baseTs-${rows.length + newDrafts.length + 1}',
                imageUrl: dataUri,
              );
              newDrafts.add(draft);
            }

            setModalState(() {
              if (rows.length == 1 && rows.first.nameCtrl.text.trim().isEmpty && rows.first.imageUrlCtrl.text.trim().isEmpty) {
                rows.clear();
              }
              rows.addAll(newDrafts);
              resultSummary = null;
            });

            if (skippedLarge > 0 && mounted) {
              ScaffoldMessenger.of(this.context).showSnackBar(
                SnackBar(
                  content: Text('$skippedLarge image(s) exceeded 450 KB and were skipped.'),
                  backgroundColor: AppColors.warning,
                ),
              );
            }
          }

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: Row(
              children: [
                const Icon(Icons.collections_bookmark_rounded, color: AppColors.primary, size: 22),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Bulk Upload Products & Images',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: uploading ? null : () => Navigator.pop(ctx),
                ),
              ],
            ),
            content: SizedBox(
              width: 820,
              height: 520,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilledButton.icon(
                        onPressed: uploading ? null : pickMultipleImages,
                        icon: const Icon(Icons.add_photo_alternate_rounded, size: 17),
                        label: const Text('Pick Multiple Images'),
                      ),
                      OutlinedButton.icon(
                        onPressed: uploading
                            ? null
                            : () {
                                setModalState(() {
                                  rows.add(_BulkProductDraft(
                                    sku: 'SKU-${DateTime.now().millisecondsSinceEpoch % 100000}-${rows.length + 1}',
                                  ));
                                  resultSummary = null;
                                });
                              },
                        icon: const Icon(Icons.add_rounded, size: 17),
                        label: const Text('Add Row'),
                      ),
                      DropdownButton<String>(
                        value: duplicateStrategy,
                        underline: const SizedBox.shrink(),
                        items: const [
                          DropdownMenuItem(value: 'skip', child: Text('If SKU exists: Skip')),
                          DropdownMenuItem(value: 'update', child: Text('If SKU exists: Update')),
                          DropdownMenuItem(value: 'reject', child: Text('If SKU exists: Reject')),
                        ],
                        onChanged: uploading ? null : (val) {
                          if (val != null) setModalState(() => duplicateStrategy = val);
                        },
                      ),
                      TextButton.icon(
                        onPressed: uploading
                            ? null
                            : () {
                                Navigator.pop(ctx);
                                Navigator.push(
                                  this.context,
                                  MaterialPageRoute(builder: (_) => const ExcelCenterScreen()),
                                ).then((_) => this.context.read<CatalogProvider>().loadCatalog());
                              },
                        icon: const Icon(Icons.table_view_rounded, size: 16),
                        label: const Text('Excel (.xlsx) Import'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (resultSummary != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: resultSummary!['success'] == true ? AppColors.successLight : AppColors.dangerLight,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: resultSummary!['success'] == true ? AppColors.successBorder : AppColors.dangerBorder,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            resultSummary!['success'] == true
                                ? 'Batch complete: ${resultSummary!['imported_count']} added, ${resultSummary!['updated_count']} updated, ${resultSummary!['skipped_count']} skipped.'
                                : 'Validation errors found:',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                          ),
                          if (resultSummary!['errors'] is List && (resultSummary!['errors'] as List).isNotEmpty)
                            ...((resultSummary!['errors'] as List).take(4).map((e) => Text(
                                  '• Row ${e['row']}: ${e['error']}',
                                  style: const TextStyle(fontSize: 11, color: AppColors.danger),
                                ))),
                        ],
                      ),
                    ),
                  Expanded(
                    child: rows.isEmpty
                        ? const Center(
                            child: Text('Click "Pick Multiple Images" or "Add Row" to stage products.',
                                style: TextStyle(color: AppColors.slate500)),
                          )
                        : ListView.separated(
                            itemCount: rows.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 8),
                            itemBuilder: (_, idx) {
                              final r = rows[idx];
                              return Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: AppColors.slate50,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: AppColors.slate200),
                                ),
                                child: Wrap(
                                  spacing: 10,
                                  runSpacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    InkWell(
                                      onTap: uploading
                                          ? null
                                          : () async {
                                              final uri = await _pickSingleImageAsDataUri();
                                              if (uri != null) {
                                                setModalState(() => r.imageUrlCtrl.text = uri);
                                              }
                                            },
                                      child: Tooltip(
                                        message: 'Click to pick product image',
                                        child: ProductImageAvatar(
                                          imageUrl: r.imageUrlCtrl.text,
                                          fallbackLabel: r.nameCtrl.text.isEmpty ? '${idx + 1}' : r.nameCtrl.text,
                                          size: 46,
                                        ),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 170,
                                      child: TextField(
                                        controller: r.nameCtrl,
                                        decoration: const InputDecoration(labelText: 'Product Name *', isDense: true),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 115,
                                      child: TextField(
                                        controller: r.skuCtrl,
                                        decoration: const InputDecoration(labelText: 'SKU *', isDense: true),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 90,
                                      child: TextField(
                                        controller: r.priceCtrl,
                                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                        decoration: const InputDecoration(labelText: 'Price *', isDense: true),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 68,
                                      child: TextField(
                                        controller: r.gstCtrl,
                                        keyboardType: TextInputType.number,
                                        decoration: const InputDecoration(labelText: 'GST %', isDense: true),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 72,
                                      child: TextField(
                                        controller: r.stockCtrl,
                                        keyboardType: TextInputType.number,
                                        decoration: const InputDecoration(labelText: 'Stock', isDense: true),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 76,
                                      child: DropdownButtonFormField<String>(
                                        initialValue: r.unit,
                                        decoration: const InputDecoration(labelText: 'Unit', isDense: true),
                                        items: ['PCS', 'KG', 'LTR', 'BOX', 'MTR', 'PKT']
                                            .map((u) => DropdownMenuItem(value: u, child: Text(u, style: const TextStyle(fontSize: 12))))
                                            .toList(),
                                        onChanged: (v) {
                                          if (v != null) setModalState(() => r.unit = v);
                                        },
                                      ),
                                    ),
                                    SizedBox(
                                      width: 160,
                                      child: TextField(
                                        controller: r.imageUrlCtrl,
                                        onChanged: (_) => setModalState(() {}),
                                        decoration: const InputDecoration(labelText: 'Image URL (optional)', isDense: true),
                                      ),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger, size: 19),
                                      tooltip: 'Remove Row',
                                      onPressed: uploading
                                          ? null
                                          : () => setModalState(() {
                                                rows[idx].dispose();
                                                rows.removeAt(idx);
                                              }),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: uploading ? null : () => Navigator.pop(ctx),
                child: const Text('Close'),
              ),
              FilledButton.icon(
                onPressed: uploading || rows.isEmpty
                    ? null
                    : () async {
                        final products = <Product>[];
                        for (int i = 0; i < rows.length; i++) {
                          final r = rows[i];
                          final name = r.nameCtrl.text.trim();
                          final sku = r.skuCtrl.text.trim();
                          final price = double.tryParse(r.priceCtrl.text.trim());
                          if (name.isEmpty || sku.isEmpty || price == null || price < 0) {
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              SnackBar(
                                content: Text('Row ${i + 1}: Name, SKU, and valid Price are required.'),
                                backgroundColor: AppColors.danger,
                              ),
                            );
                            return;
                          }
                          final gst = double.tryParse(r.gstCtrl.text.trim()) ?? 0.0;
                          final stock = int.tryParse(r.stockCtrl.text.trim()) ?? 0;
                          products.add(Product(
                            id: '',
                            nameEn: name,
                            sku: sku,
                            unit: r.unit,
                            unitPriceCents: (price * 100).round(),
                            taxRateBasisPoints: (gst * 100).round(),
                            stockQuantity: stock,
                            imageUrl: r.imageUrlCtrl.text.trim(),
                          ));
                        }

                        setModalState(() => uploading = true);
                        try {
                          final res = await this.context.read<CatalogProvider>().bulkSaveProducts(
                                products,
                                duplicateStrategy: duplicateStrategy,
                              );
                          setModalState(() {
                            uploading = false;
                            resultSummary = res;
                          });
                        } catch (e) {
                          setModalState(() => uploading = false);
                          if (mounted) {
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              SnackBar(content: Text('Bulk upload failed: $e'), backgroundColor: AppColors.danger),
                            );
                          }
                        }
                      },
                icon: const Icon(Icons.cloud_upload_rounded, size: 17),
                label: Text(uploading ? 'Uploading...' : 'Upload ${rows.length} Product(s)'),
              ),
            ],
          );
        },
      ),
    ).then((_) {
      for (final r in rows) {
        r.dispose();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();
    final appState = context.watch<AppStateProvider>();
    final saasAuth = context.watch<SaasAuthProvider>();
    final sym = appState.businessProfile?.currencySymbol ?? '₹';

    final user = saasAuth.currentUser;
    final role = (user?.role ?? '').toUpperCase();
    final isOwner = !saasAuth.isAuthenticated ||
        role == 'VENDOR_OWNER' ||
        role == 'VENDOR_ADMIN' ||
        role == 'OWNER' ||
        role == 'SUPER_ADMIN';
    final canWriteCatalog = isOwner || saasAuth.hasPermission('catalog:write') || saasAuth.hasPermission('catalog:create');
    final hasExcelEntitlement = saasAuth.hasFeature('inventory.excel_import') || saasAuth.hasFeature('inventory.excel_export');
    final canExcel = hasExcelEntitlement && (canWriteCatalog || saasAuth.hasPermission('excel:import'));

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Responsive top action bar (prevents overlap or pushing Add Product off-screen)
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 12,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Master Inventory & Catalog',
                        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: Color(0xFF0F172A)),
                      ),
                      Text(
                        '${catalog.products.length} Products registered',
                        style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilterChip(
                        selected: _lowStockOnly,
                        label: Text(
                          'Low Stock (${catalog.lowStockCount})',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: _lowStockOnly ? Colors.red : const Color(0xFF64748B),
                          ),
                        ),
                        backgroundColor: Colors.white,
                        selectedColor: const Color(0xFFFEE2E2),
                        checkmarkColor: Colors.red,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(color: _lowStockOnly ? Colors.red : const Color(0xFFCBD5E1)),
                        ),
                        onSelected: (val) {
                          setState(() => _lowStockOnly = val);
                          catalog.loadCatalog(lowStockOnly: val);
                        },
                      ),
                      if (canExcel)
                        OutlinedButton.icon(
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const ExcelCenterScreen()),
                          ).then((_) => catalog.loadCatalog()),
                          icon: const Icon(Icons.table_view_rounded, size: 18),
                          label: const Text('Excel Operations', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF0F172A),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            side: const BorderSide(color: Color(0xFFCBD5E1)),
                          ),
                        ),
                      if (canWriteCatalog) ...[
                        OutlinedButton.icon(
                          onPressed: _openBulkUploadDialog,
                          icon: const Icon(Icons.collections_bookmark_rounded, size: 18),
                          label: const Text('Bulk Upload', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.primary,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            side: const BorderSide(color: AppColors.primaryBorder),
                          ),
                        ),
                        ElevatedButton.icon(
                          onPressed: () => _openProductDialog(),
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('Add Product', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0F172A),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Search bar
            TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                hintText: 'Search products by name, Tamil name, barcode or SKU...',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
              ),
              onChanged: (q) => catalog.loadCatalog(query: q, lowStockOnly: _lowStockOnly),
            ),
            const SizedBox(height: 16),

            // Products list
            Expanded(
              child: Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
                color: Colors.white,
                clipBehavior: Clip.antiAlias,
                child: catalog.isLoading
                    ? const BillingSkeletonLoader(
                        mode: SkeletonLayoutMode.list,
                        label: 'Loading Inventory...',
                      )
                    : catalog.products.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.inventory_2_outlined, size: 44, color: Color(0xFFCBD5E1)),
                                const SizedBox(height: 10),
                                const Text('No products in catalog.',
                                    style: TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                if (canWriteCatalog) ...[
                                  const SizedBox(height: 12),
                                  Wrap(
                                    spacing: 10,
                                    children: [
                                      ElevatedButton.icon(
                                        onPressed: () => _openProductDialog(),
                                        icon: const Icon(Icons.add_rounded, size: 16),
                                        label: const Text('Add First Product'),
                                      ),
                                      OutlinedButton.icon(
                                        onPressed: _openBulkUploadDialog,
                                        icon: const Icon(Icons.collections_bookmark_rounded, size: 16),
                                        label: const Text('Bulk Upload'),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          )
                        : ListView.separated(
                            itemCount: catalog.products.length,
                            separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                            itemBuilder: (context, index) {
                              final p = catalog.products[index];
                              final isLow = p.stockQuantity <= p.minStockAlert;
                              return Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                                child: Row(
                                  children: [
                                    ProductImageAvatar(
                                      imageUrl: p.imageUrl,
                                      fallbackLabel: p.nameEn,
                                      size: 44,
                                      borderRadius: 10,
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  p.nameEn,
                                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ),
                                              if (p.nameSecondary.isNotEmpty) ...[
                                                const SizedBox(width: 8),
                                                Flexible(
                                                  child: Text(
                                                    '• ${p.nameSecondary}',
                                                    style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            'SKU: ${p.sku.isEmpty ? "N/A" : p.sku}  |  Barcode: ${p.barcode.isEmpty ? "N/A" : p.barcode}  |  GST: ${(p.taxRateBasisPoints / 100).toStringAsFixed(0)}%',
                                            style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Wrap(
                                      spacing: 10,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          Money(p.unitPriceCents).format(symbol: sym),
                                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: Color(0xFF0F172A)),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                          decoration: BoxDecoration(
                                            color: isLow ? const Color(0xFFFEE2E2) : const Color(0xFFDCFCE7),
                                            borderRadius: BorderRadius.circular(20),
                                          ),
                                          child: Text(
                                            '${p.stockQuantity} ${p.unit}',
                                            style: TextStyle(
                                              fontWeight: FontWeight.w800,
                                              fontSize: 11,
                                              color: isLow ? const Color(0xFFDC2626) : const Color(0xFF16A34A),
                                            ),
                                          ),
                                        ),
                                        if (canWriteCatalog) ...[
                                          IconButton(
                                            icon: const Icon(Icons.edit_outlined, size: 18),
                                            tooltip: 'Edit Product',
                                            onPressed: () => _openProductDialog(p),
                                          ),
                                          IconButton(
                                            icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                                            tooltip: 'Archive Product',
                                            onPressed: () async {
                                              final confirm = await showDialog<bool>(
                                                context: context,
                                                builder: (ctx) => AlertDialog(
                                                  title: const Text('Deactivate Product?'),
                                                  content: Text('Remove ${p.nameEn} from active catalog? Historical invoices will remain safe.'),
                                                  actions: [
                                                    TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
                                                    ElevatedButton(
                                                      onPressed: () => Navigator.of(ctx).pop(true),
                                                      style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
                                                      child: const Text('Deactivate'),
                                                    ),
                                                  ],
                                                ),
                                              );
                                              if (confirm == true) {
                                                await catalog.deleteProduct(p.id);
                                              }
                                            },
                                          ),
                                        ],
                                      ],
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BulkProductDraft {
  final TextEditingController nameCtrl;
  final TextEditingController skuCtrl;
  final TextEditingController priceCtrl;
  final TextEditingController gstCtrl;
  final TextEditingController stockCtrl;
  final TextEditingController imageUrlCtrl;
  String unit = 'PCS';

  _BulkProductDraft({
    String name = '',
    String sku = '',
    String price = '',
    String gst = '18',
    String stock = '10',
    String imageUrl = '',
  })  : nameCtrl = TextEditingController(text: name),
        skuCtrl = TextEditingController(text: sku),
        priceCtrl = TextEditingController(text: price),
        gstCtrl = TextEditingController(text: gst),
        stockCtrl = TextEditingController(text: stock),
        imageUrlCtrl = TextEditingController(text: imageUrl);

  void dispose() {
    nameCtrl.dispose();
    skuCtrl.dispose();
    priceCtrl.dispose();
    gstCtrl.dispose();
    stockCtrl.dispose();
    imageUrlCtrl.dispose();
  }
}
