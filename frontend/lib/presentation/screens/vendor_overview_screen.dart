import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../domain/models/invoice.dart';
import '../../domain/models/product.dart';
import '../../services/reports_service.dart';
import '../providers/app_state_provider.dart';
import '../providers/catalog_provider.dart';
import '../providers/sales_provider.dart';
import '../widgets/common/empty_state_view.dart';
import '../widgets/common/page_header.dart';
import '../widgets/common/stat_card.dart';
import '../widgets/common/status_badge.dart';

class VendorOverviewScreen extends StatefulWidget {
  final Function(String sectionId) onNavigate;

  const VendorOverviewScreen({super.key, required this.onNavigate});

  @override
  State<VendorOverviewScreen> createState() => _VendorOverviewScreenState();
}

class _VendorOverviewScreenState extends State<VendorOverviewScreen> {
  bool _isLoading = false;
  Map<String, dynamic>? _salesSummary;
  Map<String, dynamic>? _stockValuation;

  @override
  void initState() {
    super.initState();
    _loadMetrics();
  }

  Future<void> _loadMetrics() async {
    setState(() => _isLoading = true);
    final reportsService = context.read<ReportsService>();

    try {
      final futures = await Future.wait([
        reportsService.getSalesSummary().catchError((_) => <String, dynamic>{}),
        reportsService.getStockValuation().catchError((_) => <String, dynamic>{}),
      ]);

      if (mounted) {
        setState(() {
          _salesSummary = futures[0];
          _stockValuation = futures[1];
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final business = context.watch<AppStateProvider>().businessProfile;
    final catalog = context.watch<CatalogProvider>();
    final sales = context.watch<SalesProvider>();

    final currency = business?.currencySymbol ?? '₹';
    final totalSales = ((_salesSummary?['total_sales_cents'] ?? 0) / 100.0);
    final invoiceCount = _salesSummary?['invoice_count'] ?? sales.invoices.length;
    final lowStockItems = catalog.products.where((p) => p.isLowStock).toList();
    final totalRetail = ((_stockValuation?['total_retail_cents'] ?? 0) / 100.0);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header with Quick Actions
          PageHeader(
            title: business?.name ?? 'Store Overview',
            subtitle: 'Real-time performance, today\'s sales transactions, and inventory alerts',
            actions: [
              OutlinedButton.icon(
                onPressed: _loadMetrics,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Refresh'),
              ),
              FilledButton.icon(
                onPressed: () => widget.onNavigate('billing'),
                icon: const Icon(Icons.point_of_sale_rounded, size: 16),
                label: const Text('+ Quick POS Sale'),
              ),
            ],
          ),
          const SizedBox(height: 20),

          // Executive Metric Cards
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth > 1100 ? 4 : (constraints.maxWidth > 700 ? 2 : 1);
              return GridView.count(
                crossAxisCount: cols,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisSpacing: 16,
                mainAxisSpacing: 16,
                childAspectRatio: 1.8,
                children: [
                  DashboardStatCard(
                    title: 'Gross Revenue',
                    value: '$currency${totalSales.toStringAsFixed(2)}',
                    icon: Icons.currency_rupee_rounded,
                    iconColor: AppColors.success,
                    iconBg: AppColors.successLight,
                    subtitle: 'Tax: $currency${((_salesSummary?["tax_cents"] ?? 0) / 100.0).toStringAsFixed(2)}',
                    onTap: () => widget.onNavigate('reports'),
                  ),
                  DashboardStatCard(
                    title: 'Total Invoices Completed',
                    value: '$invoiceCount',
                    icon: Icons.receipt_long_rounded,
                    iconColor: AppColors.primary,
                    iconBg: AppColors.primaryLight,
                    subtitle: 'Avg Ticket: $currency${invoiceCount > 0 ? (totalSales / invoiceCount).toStringAsFixed(1) : "0.0"}',
                    onTap: () => widget.onNavigate('sales'),
                  ),
                  DashboardStatCard(
                    title: 'Inventory Valuation',
                    value: '$currency${totalRetail.toStringAsFixed(0)}',
                    icon: Icons.inventory_2_rounded,
                    iconColor: AppColors.purple,
                    iconBg: AppColors.purpleLight,
                    subtitle: '${catalog.products.length} active catalogue SKUs',
                    onTap: () => widget.onNavigate('inventory'),
                  ),
                  DashboardStatCard(
                    title: 'Low Stock Alerts',
                    value: '${lowStockItems.length}',
                    icon: Icons.warning_amber_rounded,
                    iconColor: lowStockItems.isNotEmpty ? AppColors.danger : AppColors.success,
                    iconBg: lowStockItems.isNotEmpty ? AppColors.dangerLight : AppColors.successLight,
                    subtitle: lowStockItems.isNotEmpty ? 'Immediate restock required' : 'All items well stocked',
                    onTap: () => widget.onNavigate('inventory'),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 24),

          // Two-Column Section: Recent Invoices & Low Stock Items
          LayoutBuilder(
            builder: (context, constraints) {
              final isWide = constraints.maxWidth >= 960;

              final recentInvoicesWidget = Card(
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
                          const Text('Recent Billing Ledger', style: AppTypography.h3),
                          TextButton(
                            onPressed: () => widget.onNavigate('sales'),
                            child: const Text('View All Invoices'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (sales.invoices.isEmpty)
                        const EmptyStateView(
                          icon: Icons.receipt_outlined,
                          title: 'No sales recorded yet',
                          description: 'Invoices created at the POS Billing Desk will appear here in real time.',
                        )
                      else
                        ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: sales.invoices.take(5).length,
                          separatorBuilder: (_, __) => const Divider(color: AppColors.slate200, height: 1),
                          itemBuilder: (context, idx) {
                            final inv = sales.invoices[idx];
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              leading: Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: AppColors.primaryLight,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Icon(Icons.receipt_rounded, size: 16, color: AppColors.primary),
                              ),
                              title: Text(inv.invoiceNumber, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                              subtitle: Text(
                                '${inv.paymentMethod.toUpperCase()} • ${inv.items.length} items',
                                style: const TextStyle(fontSize: 11, color: AppColors.slate500),
                              ),
                              trailing: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    '$currency${(inv.totalCents / 100.0).toStringAsFixed(2)}',
                                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: AppColors.slate900),
                                  ),
                                  StatusBadge(status: inv.status),
                                ],
                              ),
                            );
                          },
                        ),
                    ],
                  ),
                ),
              );

              final lowStockWidget = Card(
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
                              Icon(Icons.warning_amber_rounded, size: 18, color: AppColors.warning),
                              SizedBox(width: 8),
                              Text('Low Stock Inventory', style: AppTypography.h3),
                            ],
                          ),
                          TextButton(
                            onPressed: () => widget.onNavigate('inventory'),
                            child: const Text('Inventory Manager'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (lowStockItems.isEmpty)
                        const EmptyStateView(
                          icon: Icons.check_circle_outline_rounded,
                          title: 'Stock is healthy',
                          description: 'No products are currently under minimum reorder thresholds.',
                        )
                      else
                        ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: lowStockItems.take(5).length,
                          separatorBuilder: (_, __) => const Divider(color: AppColors.slate200, height: 1),
                          itemBuilder: (context, idx) {
                            final prod = lowStockItems[idx];
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              title: Text(prod.nameEn, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                              subtitle: Text(
                                'Barcode: ${prod.barcode.isNotEmpty ? prod.barcode : "N/A"} • Reorder at ${prod.minStockAlert}',
                                style: const TextStyle(fontSize: 11, color: AppColors.slate500),
                              ),
                              trailing: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: AppColors.dangerLight,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: AppColors.dangerBorder),
                                ),
                                child: Text(
                                  'Only ${prod.stockQuantity} left',
                                  style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.bold, fontSize: 11),
                                ),
                              ),
                            );
                          },
                        ),
                    ],
                  ),
                ),
              );

              if (isWide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: recentInvoicesWidget),
                    const SizedBox(width: 16),
                    Expanded(flex: 2, child: lowStockWidget),
                  ],
                );
              } else {
                return Column(
                  children: [
                    recentInvoicesWidget,
                    const SizedBox(height: 16),
                    lowStockWidget,
                  ],
                );
              }
            },
          ),
        ],
      ),
    );
  }
}
