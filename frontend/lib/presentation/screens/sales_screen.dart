import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/financial.dart';
import '../../domain/models/invoice.dart';
import '../../domain/models/invoice_item.dart';
import '../../services/printing_service.dart';
import '../providers/app_state_provider.dart';
import '../providers/catalog_provider.dart';
import '../providers/sales_provider.dart';
import '../providers/saas_auth_provider.dart';
import '../widgets/common/billing_skeleton_loader.dart';

class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key});

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<SalesProvider>().loadSales();
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _showInvoiceDetails(Invoice invoice) {
    final appState = context.read<AppStateProvider>();
    final sym = appState.businessProfile?.currencySymbol ?? '₹';

    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Bill #${invoice.invoiceNumber}',
                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: invoice.status == 'COMPLETED'
                      ? const Color(0xFFDCFCE7)
                      : invoice.status == 'RETURNED'
                          ? const Color(0xFFFEF3C7)
                          : const Color(0xFFFEE2E2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  invoice.status,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: invoice.status == 'COMPLETED'
                        ? const Color(0xFF16A34A)
                        : invoice.status == 'RETURNED'
                            ? const Color(0xFFD97706)
                            : const Color(0xFFDC2626),
                  ),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 550,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Date: ${DateFormat('dd-MM-yyyy hh:mm a').format(invoice.invoiceDate)}',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                  ),
                  Text(
                    'Customer: ${invoice.customerName} (${invoice.customerPhone.isEmpty ? "No phone" : invoice.customerPhone})',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 14),
                  const Divider(height: 1),
                  const SizedBox(height: 10),
                  // Items table
                  ...invoice.items.map((it) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4.0),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 5,
                              child: Text(it.productName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text('${it.quantity}x', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
                            ),
                            Expanded(
                              flex: 3,
                              child: Text(
                                Money(it.lineTotalCents).format(symbol: sym),
                                textAlign: TextAlign.right,
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                      )),
                  const SizedBox(height: 10),
                  const Divider(height: 1),
                  const SizedBox(height: 10),
                  _buildSummaryLine('Subtotal', Money(invoice.subtotalCents).format(symbol: sym)),
                  if (invoice.taxCents > 0)
                    _buildSummaryLine('GST / Tax', Money(invoice.taxCents).format(symbol: sym)),
                  if (invoice.discountCents > 0)
                    _buildSummaryLine('Discount', '- ${Money(invoice.discountCents).format(symbol: sym)}'),
                  const Divider(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Grand Total', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                      Text(Money(invoice.totalCents).format(symbol: sym),
                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: Color(0xFF4F46E5))),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            // Return action (Gated by Store Owner or Staff 'billing:return' permission)
            if (invoice.status == 'COMPLETED' &&
                (!context.read<SaasAuthProvider>().isAuthenticated ||
                    context.read<SaasAuthProvider>().currentUser?.role == 'VENDOR_OWNER' ||
                    context.read<SaasAuthProvider>().currentUser?.role == 'VENDOR_ADMIN' ||
                    context.read<SaasAuthProvider>().currentUser?.role == 'SUPER_ADMIN' ||
                    context.read<SaasAuthProvider>().hasPermission('billing:return')))
              TextButton.icon(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  _showReturnDialog(invoice);
                },
                icon: const Icon(Icons.keyboard_return_rounded, size: 16, color: Colors.orange),
                label: const Text('Process Return', style: TextStyle(color: Colors.orange, fontWeight: FontWeight.w700)),
              ),
            // Reprint action
            ElevatedButton.icon(
              onPressed: () async {
                Navigator.of(ctx).pop();
                final b = appState.businessProfile;
                if (b != null) {
                  await PrintingService.printReceipt(business: b, invoice: invoice);
                }
              },
              icon: const Icon(Icons.print_rounded, size: 16),
              label: const Text('Reprint', style: TextStyle(fontWeight: FontWeight.w800)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0F172A),
                foregroundColor: Colors.white,
              ),
            ),
          ],
        );
      },
    );
  }

  void _showReturnDialog(Invoice invoice) {
    final notesCtrl = TextEditingController();
    final returnQuantities = <String, int>{};
    for (var it in invoice.items) {
      returnQuantities[it.id] = it.quantity; // default full return
    }

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              title: Text('Return / Exchange on Bill #${invoice.invoiceNumber}',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              content: SizedBox(
                width: 480,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Select items and quantities to return. Returned items will be safely restocked into inventory.',
                      style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                    ),
                    const SizedBox(height: 12),
                    ...invoice.items.map((it) {
                      final q = returnQuantities[it.id] ?? 0;
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4.0),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(child: Text(it.productName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
                            Row(
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.remove_circle_outline, size: 18),
                                  onPressed: q > 0 ? () => setModalState(() => returnQuantities[it.id] = q - 1) : null,
                                ),
                                Text('$q / ${it.quantity}', style: const TextStyle(fontWeight: FontWeight.w900)),
                                IconButton(
                                  icon: const Icon(Icons.add_circle_outline, size: 18),
                                  onPressed: q < it.quantity ? () => setModalState(() => returnQuantities[it.id] = q + 1) : null,
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    }),
                    const SizedBox(height: 12),
                    TextField(
                      controller: notesCtrl,
                      decoration: const InputDecoration(labelText: 'Reason for return / note'),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: () async {
                    final returnItems = <InvoiceItem>[];
                    for (var it in invoice.items) {
                      final q = returnQuantities[it.id] ?? 0;
                      if (q > 0) {
                        returnItems.add(InvoiceItem(
                          id: it.id,
                          invoiceId: invoice.id,
                          productId: it.productId,
                          productName: it.productName,
                          quantity: q,
                          unitPriceCents: it.unitPriceCents,
                          taxRateBasisPoints: it.taxRateBasisPoints,
                          taxCents: (it.taxCents * q / it.quantity).round(),
                          lineTotalCents: (it.lineTotalCents * q / it.quantity).round(),
                        ));
                      }
                    }

                    if (returnItems.isNotEmpty) {
                      final salesProv = context.read<SalesProvider>();
                      final catalogProv = context.read<CatalogProvider>();
                      await salesProv.processReturn(
                        invoiceId: invoice.id,
                        items: returnItems,
                        notes: notesCtrl.text.trim(),
                      );
                      await catalogProv.loadCatalog();
                    }
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  },
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.orange, foregroundColor: Colors.white),
                  child: const Text('Confirm Return'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildSummaryLine(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
          Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sales = context.watch<SalesProvider>();
    final appState = context.watch<AppStateProvider>();
    final sym = appState.businessProfile?.currencySymbol ?? '₹';
    final stats = sales.dailyStats;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // KPI Summary Cards
            Row(
              children: [
                Expanded(
                  child: _buildKpiCard(
                    title: 'Gross Revenue',
                    value: stats != null ? Money(stats.totalRevenueCents).format(symbol: sym) : '$sym 0.00',
                    color: const Color(0xFF0F172A),
                    icon: Icons.currency_rupee_rounded,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: _buildKpiCard(
                    title: 'GST Collected',
                    value: stats != null ? Money(stats.totalTaxCents).format(symbol: sym) : '$sym 0.00',
                    color: const Color(0xFFD97706),
                    icon: Icons.receipt_long_rounded,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: _buildKpiCard(
                    title: 'Net Income',
                    value: stats != null ? Money(stats.netIncomeCents).format(symbol: sym) : '$sym 0.00',
                    color: const Color(0xFF16A34A),
                    icon: Icons.trending_up_rounded,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: _buildKpiCard(
                    title: 'Total Invoices',
                    value: stats != null ? '${stats.invoiceCount}' : '0',
                    color: const Color(0xFF4F46E5),
                    icon: Icons.point_of_sale_rounded,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),

            // Search & Date filter
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    decoration: InputDecoration(
                      hintText: 'Search by Bill #, Customer Name or Phone Number...',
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
                    onChanged: (q) => sales.loadSales(query: q),
                  ),
                ),
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  onPressed: () async {
                    final d = await showDatePicker(
                      context: context,
                      initialDate: sales.selectedDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2030),
                    );
                    if (d != null) {
                      sales.loadSales(date: d);
                    }
                  },
                  icon: const Icon(Icons.calendar_today_rounded, size: 16),
                  label: Text(DateFormat('dd-MM-yyyy').format(sales.selectedDate),
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Invoices list
            Expanded(
              child: Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
                color: Colors.white,
                clipBehavior: Clip.antiAlias,
                child: sales.isLoading
                    ? const BillingSkeletonLoader(
                        mode: SkeletonLayoutMode.list,
                        label: 'Loading Invoices...',
                      )
                    : sales.invoices.isEmpty
                        ? const Center(
                            child: Text('No sales records found for this period.',
                                style: TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                          )
                        : ListView.separated(
                            itemCount: sales.invoices.length,
                            separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                            itemBuilder: (context, index) {
                              final inv = sales.invoices[index];
                              return ListTile(
                                onTap: () => _showInvoiceDetails(inv),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                                leading: Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEEF2FF),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: const Icon(Icons.receipt_rounded, color: Color(0xFF4F46E5), size: 20),
                                ),
                                title: Row(
                                  children: [
                                    Text(inv.invoiceNumber, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14)),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        '• ${inv.customerName}',
                                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                                subtitle: Text(
                                  '${DateFormat('dd-MM-yyyy hh:mm a').format(inv.invoiceDate)}  |  ${inv.customerPhone.isEmpty ? "N/A" : inv.customerPhone}  |  ${inv.items.length} items',
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      Money(inv.totalCents).format(symbol: sym),
                                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: Color(0xFF0F172A)),
                                    ),
                                    const SizedBox(width: 16),
                                    const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8)),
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

  Widget _buildKpiCard({
    required String title,
    required String value,
    required Color color,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(title, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B), letterSpacing: 0.5)),
              Icon(icon, size: 20, color: color),
            ],
          ),
          const SizedBox(height: 8),
          Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: color)),
        ],
      ),
    );
  }
}
