import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../core/theme/app_colors.dart';
import '../../providers/catalog_provider.dart';

class GlobalSearchDialog extends StatefulWidget {
  final Function(String routeId) onNavigate;

  const GlobalSearchDialog({super.key, required this.onNavigate});

  @override
  State<GlobalSearchDialog> createState() => _GlobalSearchDialogState();
}

class _GlobalSearchDialogState extends State<GlobalSearchDialog> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();
    final matchedProducts = _query.isEmpty
        ? []
        : catalog.products
            .where((p) =>
                p.nameEn.toLowerCase().contains(_query.toLowerCase()) ||
                (p.barcode.isNotEmpty && p.barcode.contains(_query)) ||
                (p.sku.isNotEmpty && p.sku.toLowerCase().contains(_query.toLowerCase())))
            .take(5)
            .toList();

    return Dialog(
      backgroundColor: const Color(0xFF0D0D10),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580, maxHeight: 480),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: TextField(
                controller: _searchCtrl,
                autofocus: true,
                onChanged: (val) => setState(() => _query = val.trim()),
                decoration: InputDecoration(
                  hintText: 'Search products, invoices, or jump to page...',
                  prefixIcon: const Icon(Icons.search_rounded, color: AppColors.slate500),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: AppColors.slate50,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
            ),
            const Divider(height: 1, color: AppColors.slate200),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  if (_query.isNotEmpty && matchedProducts.isNotEmpty) ...[
                    const Padding(
                      padding: EdgeInsets.only(left: 8, bottom: 6),
                      child: Text(
                        'MATCHED PRODUCTS',
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AppColors.slate400),
                      ),
                    ),
                    for (final prod in matchedProducts)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.inventory_2_outlined, size: 18, color: AppColors.primary),
                        title: Text(prod.nameEn, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                        subtitle: Text('Barcode: ${prod.barcode.isNotEmpty ? prod.barcode : "N/A"} • Price: ₹${(prod.unitPriceCents / 100.0).toStringAsFixed(2)}', style: const TextStyle(fontSize: 11)),
                        trailing: Text('Stock: ${prod.stockQuantity}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: prod.isLowStock ? AppColors.danger : AppColors.success)),
                        onTap: () {
                          Navigator.pop(context);
                          widget.onNavigate('inventory');
                        },
                      ),
                    const SizedBox(height: 12),
                  ],

                  const Padding(
                    padding: EdgeInsets.only(left: 8, bottom: 6),
                    child: Text(
                      'QUICK ACTIONS & NAVIGATION',
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AppColors.slate400),
                    ),
                  ),
                  _buildNavTile('overview', 'Dashboard Overview', Icons.dashboard_outlined),
                  _buildNavTile('billing', 'POS Billing Desk', Icons.point_of_sale_rounded),
                  _buildNavTile('products', 'Product Inventory', Icons.inventory_2_outlined),
                  _buildNavTile('sales', 'Sales Ledger & Invoices', Icons.analytics_outlined),
                  _buildNavTile('reports', 'Reports & Analytics', Icons.bar_chart_rounded),
                  _buildNavTile('staff', 'Team Members & Quota', Icons.people_outline_rounded),
                  _buildNavTile('settings', 'Store Settings', Icons.settings_outlined),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNavTile(String id, String label, IconData icon) {
    return ListTile(
      dense: true,
      leading: Icon(icon, size: 18, color: AppColors.slate600),
      title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: AppColors.slate800)),
      trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 12, color: AppColors.slate400),
      onTap: () {
        Navigator.pop(context);
        widget.onNavigate(id);
      },
    );
  }
}
