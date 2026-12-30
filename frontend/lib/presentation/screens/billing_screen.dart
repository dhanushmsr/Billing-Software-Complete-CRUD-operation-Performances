import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../core/constants.dart';
import '../../core/financial.dart';
import '../../domain/models/invoice.dart';
import '../../domain/models/product.dart';
import '../../domain/repositories/i_invoice_repository.dart';
import '../../services/printing_service.dart';
import '../providers/app_state_provider.dart';
import '../providers/billing_provider.dart';
import '../providers/catalog_provider.dart';
import '../providers/sales_provider.dart';
import '../widgets/common/billing_skeleton_loader.dart';
import '../widgets/common/product_image_avatar.dart';

class BillingScreen extends StatefulWidget {
  const BillingScreen({super.key});

  @override
  State<BillingScreen> createState() => _BillingScreenState();
}

class _BillingScreenState extends State<BillingScreen> {
  final _searchCtrl = TextEditingController();
  final _customerNameCtrl = TextEditingController(text: 'Walking Customer');
  final _customerPhoneCtrl = TextEditingController();
  final _discountCtrl = TextEditingController();
  final _searchFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleGlobalKeyEvent);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleGlobalKeyEvent);
    _searchCtrl.dispose();
    _customerNameCtrl.dispose();
    _customerPhoneCtrl.dispose();
    _discountCtrl.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  bool _handleGlobalKeyEvent(KeyEvent event) {
    if (!mounted) return false;
    if (event is! KeyDownEvent) return false;
    // Do not intercept keys when a dialog/popup is open on top of BillingScreen
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;

    final key = event.logicalKey;
    final isCtrl = HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed;
    final billing = context.read<BillingProvider>();

    if (key == LogicalKeyboardKey.f1 || (isCtrl && key == LogicalKeyboardKey.keyF)) {
      _searchFocusNode.requestFocus();
      return true;
    }
    if (key == LogicalKeyboardKey.f2) {
      billing.setPaymentMethod('CASH');
      _handleCheckout();
      return true;
    }
    if (key == LogicalKeyboardKey.f3) {
      billing.setPaymentMethod('UPI');
      _handleCheckout();
      return true;
    }
    if (key == LogicalKeyboardKey.f4) {
      _showDiscountDialog();
      return true;
    }
    if (key == LogicalKeyboardKey.f8) {
      _handleHoldCart();
      return true;
    }
    if (key == LogicalKeyboardKey.f9) {
      _showHeldCartsModal();
      return true;
    }
    if (key == LogicalKeyboardKey.f10) {
      _handleReprintLastInvoice();
      return true;
    }
    if (isCtrl && (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter)) {
      _handleCheckout();
      return true;
    }
    if (key == LogicalKeyboardKey.escape) {
      billing.clearCart();
      _searchCtrl.clear();
      _customerNameCtrl.text = 'Walking Customer';
      _customerPhoneCtrl.clear();
      _discountCtrl.clear();
      context.read<CatalogProvider>().loadCatalog(query: '');
      _searchFocusNode.requestFocus();
      return true;
    }
    // Plain Enter when not focused inside a TextField triggers checkout if cart has items
    if ((key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) &&
        !_searchFocusNode.hasFocus &&
        FocusManager.instance.primaryFocus?.context?.widget is! EditableText &&
        !billing.isEmpty) {
      _handleCheckout();
      return true;
    }
    return false;
  }

  Future<void> _handleCheckout() async {
    final billing = context.read<BillingProvider>();
    if (billing.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cannot checkout: Cart is empty!')),
      );
      return;
    }

    final invoiceRepo = context.read<IInvoiceRepository>();
    final appState = context.read<AppStateProvider>();
    final catalog = context.read<CatalogProvider>();
    final sales = context.read<SalesProvider>();

    try {
      final invoice = await billing.finalizeInvoice(invoiceRepo);
      if (invoice != null && mounted) {
        // Refresh catalog and sales lists
        await catalog.loadCatalog();
        await sales.loadSales();

        _customerNameCtrl.text = 'Walking Customer';
        _customerPhoneCtrl.clear();
        _discountCtrl.clear();
        _searchCtrl.clear();
        _searchFocusNode.requestFocus();

        // Show Invoice Print Preview Dialog
        _showPrintDialog(invoice, appState);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error saving invoice: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _handleHoldCart() {
    final billing = context.read<BillingProvider>();
    if (billing.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cannot hold an empty cart.')),
      );
      return;
    }
    final customerName = _customerNameCtrl.text.trim();
    billing.holdCurrentCart(note: customerName);
    _customerNameCtrl.text = 'Walking Customer';
    _customerPhoneCtrl.clear();
    _discountCtrl.clear();
    _searchCtrl.clear();
    _searchFocusNode.requestFocus();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Cart held for $customerName. [Press F9 to recall]'),
        backgroundColor: const Color(0xFF0F172A),
      ),
    );
  }

  void _showHeldCartsModal() {
    final billing = context.read<BillingProvider>();
    if (billing.heldCarts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No held carts available.')),
      );
      return;
    }
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final sym = context.read<AppStateProvider>().businessProfile?.currencySymbol ?? '₹';
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Held Carts (${billing.heldCarts.length})',
                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                  ),
                  IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.of(ctx).pop()),
                ],
              ),
              const SizedBox(height: 10),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: billing.heldCarts.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, idx) {
                    final held = billing.heldCarts[idx];
                    return ListTile(
                      leading: const CircleAvatar(
                        backgroundColor: Color(0xFFF1F5F9),
                        child: Icon(Icons.shopping_bag_outlined, color: Color(0xFF0F172A)),
                      ),
                      title: Text(held.customerName, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                      subtitle: Text('${held.items.length} items • ${Money(held.totalCents).format(symbol: sym)}'),
                      trailing: ElevatedButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          billing.recallHeldCart(held.id);
                          _customerNameCtrl.text = held.customerName;
                          _customerPhoneCtrl.text = held.customerPhone;
                          _discountCtrl.text = (held.discountCents / 100).toStringAsFixed(2);
                        },
                        icon: const Icon(Icons.restore_rounded, size: 16),
                        label: const Text('Recall'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0F172A),
                          foregroundColor: Colors.white,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _handleReprintLastInvoice() {
    final billing = context.read<BillingProvider>();
    final appState = context.read<AppStateProvider>();
    if (billing.lastFinalizedInvoice == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No previous invoice finalized in this session.')),
      );
      return;
    }
    _showPrintDialog(billing.lastFinalizedInvoice!, appState);
  }

  void _showDiscountDialog() {
    final billing = context.read<BillingProvider>();
    final sym = context.read<AppStateProvider>().businessProfile?.currencySymbol ?? '₹';
    final ctrl = TextEditingController(text: (billing.discountCents / 100).toStringAsFixed(2));
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Apply Order Discount', style: TextStyle(fontWeight: FontWeight.w800)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: ctrl,
              keyboardType: TextInputType.number,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Discount Amount ($sym)',
                prefixText: sym,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              final d = double.tryParse(ctrl.text.trim()) ?? 0;
              final cents = (d * 100).round();
              billing.setDiscount(cents);
              _discountCtrl.text = (cents / 100).toStringAsFixed(2);
              Navigator.of(ctx).pop();
            },
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F172A), foregroundColor: Colors.white),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
  }

  void _showSplitPaymentDialog() {
    final billing = context.read<BillingProvider>();
    final totalCents = billing.totals.grandTotal.cents;
    final sym = context.read<AppStateProvider>().businessProfile?.currencySymbol ?? '₹';

    final cashCtrl = TextEditingController(text: (totalCents / 200).toStringAsFixed(2));
    final upiCtrl = TextEditingController(text: (totalCents / 200).toStringAsFixed(2));

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: const [
            Icon(Icons.call_split_rounded, color: Color(0xFF4F46E5)),
            SizedBox(width: 8),
            Text('Split Payment (Cash + UPI)', style: TextStyle(fontWeight: FontWeight.w800)),
          ],
        ),
        content: StatefulBuilder(
          builder: (context, setDialogState) {
            final cashVal = (double.tryParse(cashCtrl.text) ?? 0) * 100;
            final upiVal = (double.tryParse(upiCtrl.text) ?? 0) * 100;
            final sum = (cashVal + upiVal).round();
            final diff = totalCents - sum;

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Order Total: ${Money(totalCents).format(symbol: sym)}',
                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                const SizedBox(height: 16),
                TextField(
                  controller: cashCtrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Cash Amount ($sym)',
                    prefixIcon: const Icon(Icons.money_rounded),
                  ),
                  onChanged: (v) => setDialogState(() {}),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: upiCtrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'UPI QR Amount ($sym)',
                    prefixIcon: const Icon(Icons.qr_code_rounded),
                  ),
                  onChanged: (v) => setDialogState(() {}),
                ),
                const SizedBox(height: 12),
                if (diff != 0)
                  Text(
                    diff > 0
                        ? 'Remaining: ${Money(diff).format(symbol: sym)}'
                        : 'Excess: ${Money(-diff).format(symbol: sym)}',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: diff == 0 ? Colors.green : Colors.red,
                      fontSize: 12,
                    ),
                  ),
              ],
            );
          },
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () {
              final cashCents = ((double.tryParse(cashCtrl.text) ?? 0) * 100).round();
              final upiCents = ((double.tryParse(upiCtrl.text) ?? 0) * 100).round();
              if (cashCents + upiCents != totalCents) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Split amounts must exactly equal the total!'), backgroundColor: Colors.red),
                );
                return;
              }
              billing.setSplitPayment(cashCents: cashCents, upiCents: upiCents);
              Navigator.of(ctx).pop();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Split payment set: Cash + UPI.')),
              );
            },
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0F172A), foregroundColor: Colors.white),
            child: const Text('Confirm Split'),
          ),
        ],
      ),
    );
  }

  void _showPrintDialog(Invoice invoice, AppStateProvider appState) {
    final business = appState.businessProfile;
    if (business == null) return;

    ReceiptPaperSize selectedSize = ReceiptPaperSize.thermal80mm;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              title: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.check_circle_rounded, color: Colors.green, size: 28),
                      const SizedBox(width: 10),
                      Text(
                        'Invoice #${invoice.invoiceNumber}',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(ctx).pop(),
                  ),
                ],
              ),
              content: SizedBox(
                width: 450,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Grand Total: ${Money(invoice.totalCents).format(symbol: business.currencySymbol)}',
                              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                          Text('${invoice.items.length} Items',
                              style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text('Select Receipt Layout:', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<ReceiptPaperSize>(
                      initialValue: selectedSize,
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      items: ReceiptPaperSize.values.map((size) {
                        return DropdownMenuItem(value: size, child: Text(size.label, style: const TextStyle(fontSize: 13)));
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) setModalState(() => selectedSize = val);
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Close', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
                ElevatedButton.icon(
                  onPressed: () async {
                    Navigator.of(ctx).pop();
                    await PrintingService.printReceipt(
                      business: business,
                      invoice: invoice,
                      paperSize: selectedSize,
                    );
                  },
                  icon: const Icon(Icons.print_rounded, size: 18),
                  label: const Text('Print Now', style: TextStyle(fontWeight: FontWeight.w800)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0F172A),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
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
    final billing = context.watch<BillingProvider>();
    final appState = context.watch<AppStateProvider>();
    final sym = appState.businessProfile?.currencySymbol ?? '₹';

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _handleCheckout,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () => _searchFocusNode.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.f1): () => _searchFocusNode.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.f2): () {
          billing.setPaymentMethod('CASH');
          _handleCheckout();
        },
        const SingleActivator(LogicalKeyboardKey.f3): () {
          billing.setPaymentMethod('UPI');
          _handleCheckout();
        },
        const SingleActivator(LogicalKeyboardKey.f4): _showDiscountDialog,
        const SingleActivator(LogicalKeyboardKey.f8): _handleHoldCart,
        const SingleActivator(LogicalKeyboardKey.f9): _showHeldCartsModal,
        const SingleActivator(LogicalKeyboardKey.f10): _handleReprintLastInvoice,
        const SingleActivator(LogicalKeyboardKey.escape): () {
          billing.clearCart();
          _searchCtrl.clear();
          _customerNameCtrl.text = 'Walking Customer';
          _customerPhoneCtrl.clear();
          _discountCtrl.clear();
          _searchFocusNode.requestFocus();
        },
      },
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isDesktop = constraints.maxWidth >= 950;
            return Flex(
              direction: isDesktop ? Axis.horizontal : Axis.vertical,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Left / Main: Product catalog search and selection
                Expanded(
                  flex: isDesktop ? 6 : 5,
                  child: Container(
                    color: Colors.white,
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Search bar
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _searchCtrl,
                                focusNode: _searchFocusNode,
                                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                                decoration: InputDecoration(
                                  hintText: 'Search products by name, Tamil name, barcode or SKU [Ctrl+F]...',
                                  hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                                  suffixIcon: _searchCtrl.text.isNotEmpty
                                      ? IconButton(
                                          icon: const Icon(Icons.clear_rounded, size: 18),
                                          onPressed: () {
                                            _searchCtrl.clear();
                                            catalog.loadCatalog(query: '');
                                          },
                                        )
                                      : null,
                                  filled: true,
                                  fillColor: const Color(0xFFF8FAFC),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                                  ),
                                ),
                                onChanged: (query) {
                                  catalog.loadCatalog(query: query);
                                },
                                onSubmitted: (query) {
                                  final q = query.trim().toLowerCase();
                                  if (q.isEmpty) {
                                    if (!billing.isEmpty) _handleCheckout();
                                    return;
                                  }
                                  if (catalog.products.isNotEmpty) {
                                    final exact = catalog.products.where(
                                      (p) => p.barcode.toLowerCase() == q || p.sku.toLowerCase() == q,
                                    );
                                    final target = exact.isNotEmpty ? exact.first : catalog.products.first;
                                    billing.addItem(target);
                                    _searchCtrl.clear();
                                    catalog.loadCatalog(query: '');
                                  }
                                  _searchFocusNode.requestFocus();
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // Products grid / list
                        Expanded(
                          child: catalog.isLoading
                              ? const BillingSkeletonLoader(
                                  mode: SkeletonLayoutMode.grid,
                                  label: 'Loading Products...',
                                )
                              : catalog.products.isEmpty
                                  ? Center(
                                      child: Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: const [
                                          Icon(Icons.inventory_2_outlined, size: 48, color: Color(0xFFCBD5E1)),
                                          SizedBox(height: 10),
                                          Text('No products found',
                                              style: TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                                          Text('Add products in the Products tab first.',
                                              style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8))),
                                        ],
                                      ),
                                    )
                                  : GridView.builder(
                                      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                                        maxCrossAxisExtent: isDesktop ? 230 : 210,
                                        crossAxisSpacing: 10,
                                        mainAxisSpacing: 10,
                                        mainAxisExtent: 152,
                                      ),
                                      itemCount: catalog.products.length,
                                      itemBuilder: (context, index) {
                                        final product = catalog.products[index];
                                        return _buildProductCard(product, sym, () => billing.addItem(product));
                                      },
                                    ),
                        ),
                      ],
                    ),
                  ),
                ),

                const VerticalDivider(width: 1, color: Color(0xFFE2E8F0)),

                // Right: Cart & Checkout
                Expanded(
                  flex: isDesktop ? 4 : 5,
                  child: Container(
                    color: const Color(0xFFF8FAFC),
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Customer info inputs
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: TextField(
                                controller: _customerNameCtrl,
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                decoration: const InputDecoration(
                                  labelText: 'Customer Name',
                                  isDense: true,
                                  prefixIcon: Icon(Icons.person_outline, size: 18),
                                ),
                                onChanged: (v) => billing.setCustomerName(v),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 2,
                              child: TextField(
                                controller: _customerPhoneCtrl,
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                decoration: const InputDecoration(
                                  labelText: 'Phone',
                                  isDense: true,
                                  prefixIcon: Icon(Icons.phone_outlined, size: 16),
                                ),
                                onChanged: (v) => billing.setCustomerPhone(v),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),

                        // POS Quick Action Bar (Hold, Recall, Split, Reprint)
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                OutlinedButton.icon(
                                  onPressed: billing.isEmpty ? null : _handleHoldCart,
                                  icon: const Icon(Icons.pause_circle_outline, size: 16),
                                  label: const Text('Hold [F8]', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Badge(
                                  isLabelVisible: billing.heldCarts.isNotEmpty,
                                  label: Text('${billing.heldCarts.length}'),
                                  child: OutlinedButton.icon(
                                    onPressed: billing.heldCarts.isEmpty ? null : _showHeldCartsModal,
                                    icon: const Icon(Icons.restore_page_outlined, size: 16),
                                    label: const Text('Recall [F9]', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                OutlinedButton.icon(
                                  onPressed: billing.isEmpty ? null : _showSplitPaymentDialog,
                                  icon: const Icon(Icons.call_split_rounded, size: 16),
                                  label: Text(
                                    billing.isSplitPayment ? 'Split Active' : 'Split Pay',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: billing.isSplitPayment ? const Color(0xFF4F46E5) : null,
                                    ),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                ),
                                if (billing.lastFinalizedInvoice != null) ...[
                                  const SizedBox(width: 6),
                                  OutlinedButton.icon(
                                    onPressed: _handleReprintLastInvoice,
                                    icon: const Icon(Icons.history_rounded, size: 16),
                                    label: const Text('Reprint [F10]', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),

                        // Cart items list header
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0F172A),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            children: const [
                              Expanded(flex: 5, child: Text('ITEM', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 10))),
                              Expanded(flex: 3, child: Text('PRICE', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 10), textAlign: TextAlign.right)),
                              Expanded(flex: 4, child: Text('QTY', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 10), textAlign: TextAlign.center)),
                              Expanded(flex: 3, child: Text('TOTAL', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 10), textAlign: TextAlign.right)),
                              SizedBox(width: 24),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),

                        // Cart items list
                        Expanded(
                          child: billing.isEmpty
                              ? const Center(
                                  child: Text('Cart is empty.\nClick products to add.',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8), fontWeight: FontWeight.w600)),
                                )
                              : ListView.separated(
                                  itemCount: billing.cart.length,
                                  separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFE2E8F0)),
                                  itemBuilder: (context, index) {
                                    final item = billing.cart[index];
                                    return Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 4.0),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            flex: 5,
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(item.product.nameEn,
                                                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis),
                                                if (item.product.nameSecondary.isNotEmpty)
                                                  Text(item.product.nameSecondary,
                                                      style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)),
                                                      maxLines: 1),
                                              ],
                                            ),
                                          ),
                                          Expanded(
                                            flex: 3,
                                            child: Text(
                                              Money(item.unitPriceCents).format(symbol: sym),
                                              textAlign: TextAlign.right,
                                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                                            ),
                                          ),
                                          Expanded(
                                            flex: 4,
                                            child: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              child: Row(
                                                mainAxisAlignment: MainAxisAlignment.center,
                                                children: [
                                                  IconButton(
                                                    icon: const Icon(Icons.remove_circle_outline, size: 18),
                                                    padding: EdgeInsets.zero,
                                                    constraints: const BoxConstraints(),
                                                    onPressed: () => billing.changeQuantity(index, -1),
                                                  ),
                                                  Padding(
                                                    padding: const EdgeInsets.symmetric(horizontal: 4),
                                                    child: Text('${item.quantity}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12)),
                                                  ),
                                                  IconButton(
                                                    icon: const Icon(Icons.add_circle_outline, size: 18),
                                                    padding: EdgeInsets.zero,
                                                    constraints: const BoxConstraints(),
                                                    onPressed: () => billing.changeQuantity(index, 1),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                          Expanded(
                                            flex: 3,
                                            child: Text(
                                              Money(item.lineTotalCents).format(symbol: sym),
                                              textAlign: TextAlign.right,
                                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Color(0xFF4F46E5)),
                                            ),
                                          ),
                                          IconButton(
                                            icon: const Icon(Icons.delete_outline, size: 16, color: Colors.red),
                                            padding: EdgeInsets.zero,
                                            constraints: const BoxConstraints(),
                                            onPressed: () => billing.removeItem(index),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                        ),

                        // Totals summary
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: Column(
                            children: [
                              _buildRow('Subtotal', billing.totals.subtotal.format(symbol: sym)),
                              if (billing.totals.taxTotal.cents > 0)
                                _buildRow('GST / Tax', billing.totals.taxTotal.format(symbol: sym)),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text('Discount:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                  SizedBox(
                                    width: 100,
                                    height: 30,
                                    child: TextField(
                                      controller: _discountCtrl,
                                      keyboardType: TextInputType.number,
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                                      textAlign: TextAlign.right,
                                      decoration: InputDecoration(
                                        hintText: '0.00',
                                        isDense: true,
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                      ),
                                      onChanged: (val) {
                                        final d = double.tryParse(val) ?? 0;
                                        billing.setDiscount((d * 100).round());
                                      },
                                    ),
                                  ),
                                ],
                              ),
                              const Divider(height: 12),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text('GRAND TOTAL', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: Color(0xFF0F172A))),
                                  Text(billing.totals.grandTotal.format(symbol: sym),
                                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: Color(0xFF0F172A))),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),

                        // Payment Mode Selector (Cash [F2], UPI [F3], Card)
                        Container(
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: InkWell(
                                  onTap: () => billing.setPaymentMethod('CASH'),
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(vertical: 8),
                                    decoration: BoxDecoration(
                                      color: billing.paymentMethod == 'CASH' ? const Color(0xFF0F172A) : Colors.white,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: const Color(0xFFE2E8F0)),
                                    ),
                                    child: Center(
                                      child: Text(
                                        'Cash [F2]',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: billing.paymentMethod == 'CASH' ? Colors.white : const Color(0xFF475569),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: InkWell(
                                  onTap: () => billing.setPaymentMethod('UPI'),
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(vertical: 8),
                                    decoration: BoxDecoration(
                                      color: billing.paymentMethod == 'UPI' ? const Color(0xFF0F172A) : Colors.white,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: const Color(0xFFE2E8F0)),
                                    ),
                                    child: Center(
                                      child: Text(
                                        'UPI QR [F3]',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: billing.paymentMethod == 'UPI' ? Colors.white : const Color(0xFF475569),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: InkWell(
                                  onTap: () => billing.setPaymentMethod('CARD'),
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(vertical: 8),
                                    decoration: BoxDecoration(
                                      color: billing.paymentMethod == 'CARD' ? const Color(0xFF0F172A) : Colors.white,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: const Color(0xFFE2E8F0)),
                                    ),
                                    child: Center(
                                      child: Text(
                                        'Card',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w800,
                                          color: billing.paymentMethod == 'CARD' ? Colors.white : const Color(0xFF475569),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),

                        // Finalize button
                        ElevatedButton.icon(
                          onPressed: billing.isProcessing || billing.isEmpty ? null : _handleCheckout,
                          icon: billing.isProcessing
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.print_rounded, size: 20),
                          label: Text(
                            billing.isProcessing ? 'Saving...' : 'Finalize & Print [Ctrl+Enter]',
                            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0F172A),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildProductCard(Product product, String sym, VoidCallback onAdd) {
    return InkWell(
      onTap: onAdd,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (product.imageUrl.isNotEmpty) ...[
                  ProductImageAvatar(
                    imageUrl: product.imageUrl,
                    fallbackLabel: product.nameEn,
                    size: 40,
                    borderRadius: 8,
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product.nameEn,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Color(0xFF0F172A)),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (product.nameSecondary.isNotEmpty)
                        Text(
                          product.nameSecondary,
                          style: const TextStyle(fontSize: 10, color: Color(0xFF64748B)),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: product.stockQuantity <= product.minStockAlert ? const Color(0xFFFEE2E2) : const Color(0xFFE0F2FE),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${product.stockQuantity} ${product.unit}',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: product.stockQuantity <= product.minStockAlert ? const Color(0xFFDC2626) : const Color(0xFF0284C7),
                    ),
                  ),
                ),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    Money(product.unitPriceCents).format(symbol: sym),
                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: Color(0xFF4F46E5)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(color: const Color(0xFFEEF2FF), borderRadius: BorderRadius.circular(6)),
                  child: const Icon(Icons.add_rounded, size: 16, color: Color(0xFF4F46E5)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w600)),
          Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
        ],
      ),
    );
  }
}
