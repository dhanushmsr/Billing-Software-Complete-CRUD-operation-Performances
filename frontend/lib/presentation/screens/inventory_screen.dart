import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import '../../core/financial.dart';
import '../../domain/models/product.dart';
import '../providers/app_state_provider.dart';
import '../providers/catalog_provider.dart';
import '../providers/saas_auth_provider.dart';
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

  void _openProductDialog([Product? existing]) {
    final nameEnCtrl = TextEditingController(text: existing?.nameEn ?? '');
    final nameSecCtrl = TextEditingController(text: existing?.nameSecondary ?? '');
    final skuCtrl = TextEditingController(text: existing?.sku ?? '');
    final barcodeCtrl = TextEditingController(text: existing?.barcode ?? '');
    final priceCtrl = TextEditingController(
      text: existing != null ? (existing.unitPriceCents / 100.0).toStringAsFixed(2) : '',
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
    String selectedUnit = existing?.unit ?? 'PCS';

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
                width: 500,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: nameEnCtrl,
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
                              decoration: const InputDecoration(labelText: 'SKU Code', hintText: 'SKU-001'),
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
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'Selling Price *', hintText: '0.00'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: gstCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'GST %', hintText: '18'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: selectedUnit,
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
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'Current Stock Qty', hintText: '0'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: minStockCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'Low Stock Alert Threshold', hintText: '10'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: () async {
                    if (nameEnCtrl.text.trim().isEmpty) return;
                    final price = double.tryParse(priceCtrl.text) ?? 0.0;
                    final gst = double.tryParse(gstCtrl.text) ?? 0.0;
                    final stock = int.tryParse(stockCtrl.text) ?? 0;
                    final minStock = int.tryParse(minStockCtrl.text) ?? 10;

                    final product = Product(
                      id: existing?.id ?? const Uuid().v4(),
                      nameEn: nameEnCtrl.text.trim(),
                      nameSecondary: nameSecCtrl.text.trim(),
                      sku: skuCtrl.text.trim(),
                      barcode: barcodeCtrl.text.trim(),
                      unit: selectedUnit,
                      unitPriceCents: (price * 100).round(),
                      taxRateBasisPoints: (gst * 100).round(),
                      stockQuantity: stock,
                      minStockAlert: minStock,
                    );

                    await context.read<CatalogProvider>().saveProduct(product);
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0F172A),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: const Text('Save Product'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();
    final appState = context.watch<AppStateProvider>();
    final saasAuth = context.watch<SaasAuthProvider>();
    final sym = appState.businessProfile?.currencySymbol ?? '₹';

    final user = saasAuth.currentUser;
    final isOwner = !saasAuth.isAuthenticated || (user?.role == 'VENDOR_OWNER' || user?.role == 'VENDOR_ADMIN' || user?.role == 'SUPER_ADMIN');
    final canWriteCatalog = isOwner || saasAuth.hasPermission('catalog:write');
    final hasExcelEntitlement = saasAuth.hasFeature('inventory.excel_import') || saasAuth.hasFeature('inventory.excel_export');
    final canExcel = hasExcelEntitlement && (canWriteCatalog || saasAuth.hasPermission('excel:import'));

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top action bar
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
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
                Row(
                  children: [
                    // Low stock filter chip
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
                    if (canExcel) ...[
                      const SizedBox(width: 8),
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
                    ],
                    if (canWriteCatalog) ...[
                      const SizedBox(width: 8),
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

            // Products table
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
                    ? const Center(child: CircularProgressIndicator())
                    : catalog.products.isEmpty
                        ? const Center(
                            child: Text('No products in catalog.',
                                style: TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                          )
                        : ListView.separated(
                            itemCount: catalog.products.length,
                            separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                            itemBuilder: (context, index) {
                              final p = catalog.products[index];
                              final isLow = p.stockQuantity <= p.minStockAlert;
                              return ListTile(
                                contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                                title: Row(
                                  children: [
                                    Text(p.nameEn, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                                    if (p.nameSecondary.isNotEmpty) ...[
                                      const SizedBox(width: 8),
                                      Text('• ${p.nameSecondary}', style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                                    ],
                                  ],
                                ),
                                subtitle: Text(
                                  'SKU: ${p.sku.isEmpty ? "N/A" : p.sku}  |  Barcode: ${p.barcode.isEmpty ? "N/A" : p.barcode}  |  GST: ${(p.taxRateBasisPoints / 100).toStringAsFixed(0)}%',
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      Money(p.unitPriceCents).format(symbol: sym),
                                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14, color: Color(0xFF0F172A)),
                                    ),
                                    const SizedBox(width: 20),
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
                                      const SizedBox(width: 12),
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
