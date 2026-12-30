import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../services/reports_service.dart';
import '../providers/app_state_provider.dart';
import '../widgets/common/billing_skeleton_loader.dart';
import '../widgets/common/page_header.dart';
import '../widgets/common/stat_card.dart';

class ReportsScreen extends StatefulWidget {
  final VoidCallback? onBack;

  const ReportsScreen({super.key, this.onBack});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  bool _isLoading = false;
  Map<String, dynamic>? _salesSummary;
  Map<String, dynamic>? _stockValuation;
  String _selectedRange = 'ALL';

  @override
  void initState() {
    super.initState();
    _loadReports();
  }

  Future<void> _loadReports() async {
    setState(() => _isLoading = true);
    final reportsService = context.read<ReportsService>();

    String? start;
    String? end;
    final now = DateTime.now();

    if (_selectedRange == 'TODAY') {
      final ymd = "${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}";
      start = ymd;
      end = ymd;
    } else if (_selectedRange == 'MONTH') {
      start = "${now.year}-${now.month.toString().padLeft(2, '0')}-01";
      end = "${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}";
    }

    try {
      final futures = await Future.wait([
        reportsService.getSalesSummary(startDate: start, endDate: end).catchError((_) => <String, dynamic>{}),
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
    final currency = business?.currencySymbol ?? '₹';

    final totalSales = ((_salesSummary?['total_sales_cents'] ?? 0) / 100.0);
    final subtotal = ((_salesSummary?['subtotal_cents'] ?? 0) / 100.0);
    final tax = ((_salesSummary?['tax_cents'] ?? 0) / 100.0);
    final cgst = ((_salesSummary?['cgst_cents'] ?? 0) / 100.0);
    final sgst = ((_salesSummary?['sgst_cents'] ?? 0) / 100.0);
    final discount = ((_salesSummary?['discount_cents'] ?? 0) / 100.0);
    final count = _salesSummary?['invoice_count'] ?? 0;

    final retailVal = ((_stockValuation?['total_retail_cents'] ?? 0) / 100.0);
    final totalUnits = _stockValuation?['total_units'] ?? 0;
    final skuCount = _stockValuation?['sku_count'] ?? 0;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PageHeader(
            title: 'Reports & Business Intelligence',
            subtitle: 'Aggregate revenue ledger, tax compliance (CGST/SGST), discount totals, and stock valuation',
            onBack: widget.onBack,
            actions: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'TODAY', label: Text('Today')),
                  ButtonSegment(value: 'MONTH', label: Text('This Month')),
                  ButtonSegment(value: 'ALL', label: Text('All Time')),
                ],
                selected: {_selectedRange},
                onSelectionChanged: (val) {
                  setState(() => _selectedRange = val.first);
                  _loadReports();
                },
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _loadReports,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Refresh'),
              ),
            ],
          ),
          const SizedBox(height: 20),

          if (_isLoading)
            const SizedBox(
              height: 420,
              child: BillingSkeletonLoader(
                mode: SkeletonLayoutMode.dashboard,
                label: 'Crunching Analytics...',
              ),
            )
          else ...[
            // Revenue Cards
            LayoutBuilder(
              builder: (context, constraints) {
                final cols = constraints.maxWidth > 900 ? 3 : 1;
                return GridView(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 16,
                    mainAxisExtent: 156,
                  ),
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    DashboardStatCard(
                      title: 'Total Gross Invoiced',
                      value: '$currency${totalSales.toStringAsFixed(2)}',
                      icon: Icons.payments_rounded,
                      iconColor: AppColors.success,
                      iconBg: AppColors.successLight,
                      subtitle: '$count total orders completed',
                    ),
                    DashboardStatCard(
                      title: 'Net Taxable Subtotal',
                      value: '$currency${subtotal.toStringAsFixed(2)}',
                      icon: Icons.account_balance_wallet_rounded,
                      iconColor: AppColors.primary,
                      iconBg: AppColors.primaryLight,
                      subtitle: 'Excluding taxes & discounts',
                    ),
                    DashboardStatCard(
                      title: 'Total Taxes Collected',
                      value: '$currency${tax.toStringAsFixed(2)}',
                      icon: Icons.receipt_long_rounded,
                      iconColor: AppColors.purple,
                      iconBg: AppColors.purpleLight,
                      subtitle: 'CGST: $currency${cgst.toStringAsFixed(2)} • SGST: $currency${sgst.toStringAsFixed(2)}',
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 20),

            // Detailed Tax & Discount Breakdown Card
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
                    const Text('Taxation & Discount Breakdown', style: AppTypography.h3),
                    const SizedBox(height: 16),
                    _buildReportRow('Central GST (CGST)', '$currency${cgst.toStringAsFixed(2)}', '50% of total tax'),
                    const Divider(color: AppColors.slate200),
                    _buildReportRow('State GST (SGST)', '$currency${sgst.toStringAsFixed(2)}', '50% of total tax'),
                    const Divider(color: AppColors.slate200),
                    _buildReportRow('Total Promotional Discounts', '$currency${discount.toStringAsFixed(2)}', 'Deducted from retail prices'),
                    const Divider(color: AppColors.slate200),
                    _buildReportRow('Average Invoice Value', '$currency${count > 0 ? (totalSales / count).toStringAsFixed(2) : "0.00"}', 'Gross total / completed orders'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            // Inventory Valuation Card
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
                    const Text('Inventory Stock Valuation', style: AppTypography.h3),
                    const SizedBox(height: 16),
                    _buildReportRow('Total Retail Inventory Value', '$currency${retailVal.toStringAsFixed(2)}', 'Based on active unit prices'),
                    const Divider(color: AppColors.slate200),
                    _buildReportRow('Total In-Stock Units', '$totalUnits units', 'Across all physical warehouse bins'),
                    const Divider(color: AppColors.slate200),
                    _buildReportRow('Catalogued SKUs', '$skuCount products', 'Active product records in database'),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildReportRow(String label, String value, String hint) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppColors.slate800)),
              Text(hint, style: const TextStyle(fontSize: 11, color: AppColors.slate500)),
            ],
          ),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: AppColors.slate900)),
        ],
      ),
    );
  }
}
