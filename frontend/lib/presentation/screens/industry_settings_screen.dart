import 'package:flutter/material.dart';
import '../../domain/models/industry_config.dart';

class IndustrySettingsScreen extends StatefulWidget {
  final IndustryType initialType;
  final Function(IndustryType newType)? onIndustryChanged;

  const IndustrySettingsScreen({
    super.key,
    this.initialType = IndustryType.general,
    this.onIndustryChanged,
  });

  @override
  State<IndustrySettingsScreen> createState() => _IndustrySettingsScreenState();
}

class _IndustrySettingsScreenState extends State<IndustrySettingsScreen> {
  late IndustryType _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialType;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Industry Modules & Templates', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        backgroundColor: Color(0xFF0D0D10),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFFF8FAFC)),
          tooltip: 'Back to Settings',
          onPressed: () => Navigator.maybePop(context),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            'Select Business Industry',
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text(
            'Enabling an industry activates specialized metadata fields (batches, sizes, tables, IMEI, wholesale pricing) on products and invoices without altering core ledger stability.',
            style: TextStyle(color: const Color(0xFF9CA3AF)),
          ),
          const SizedBox(height: 24),
          _buildIndustryCard(
            type: IndustryType.general,
            icon: Icons.store,
            title: 'General Retail & Service',
            description: 'Standard product catalog with barcode scanning, discounts, and flexible custom fields.',
            features: ['Standard Inventory', 'Cash/UPI/Card Billing', 'Custom Meta Fields'],
          ),
          const SizedBox(height: 12),
          _buildIndustryCard(
            type: IndustryType.pharmacy,
            icon: Icons.local_pharmacy,
            title: 'Pharmacy & Healthcare',
            description: 'Strict batch and expiry date tracking, manufacturer details, and prescription requirement indicators.',
            features: ['Batch Numbers', 'Expiry Date Tracking', 'Manufacturer & Composition', 'Schedule Drug Rx Checks'],
          ),
          const SizedBox(height: 12),
          _buildIndustryCard(
            type: IndustryType.supermarket,
            icon: Icons.shopping_cart,
            title: 'Supermarket & Grocery',
            description: 'Barcode integration, weighed items with kilogram/gram conversions, and promotional bulk discounts.',
            features: ['Barcode POS Scanner', 'Weighed / Fractional Units', 'Bulk Promotions', 'Quick Price Check'],
          ),
          const SizedBox(height: 12),
          _buildIndustryCard(
            type: IndustryType.fashion,
            icon: Icons.checkroom,
            title: 'Fashion & Apparel',
            description: 'Multi-variant matrix management by size, color, and style codes with variant-level stock allocation.',
            features: ['Sizes (S, M, L, XL, etc.)', 'Color Palette Tracking', 'Style & Season Codes', 'Variant Inventory'],
          ),
          const SizedBox(height: 12),
          _buildIndustryCard(
            type: IndustryType.restaurant,
            icon: Icons.restaurant,
            title: 'Restaurant & F&B',
            description: 'Table management, Kitchen Order Tickets (KOT), course sequencing (Starter/Main/Dessert), and dietary tags.',
            features: ['Table Floor Plan & Orders', 'Kitchen Order Tickets (KOT)', 'Course Sequencing', 'Veg / Non-Veg Badges'],
          ),
          const SizedBox(height: 12),
          _buildIndustryCard(
            type: IndustryType.electronics,
            icon: Icons.devices,
            title: 'Electronics & Appliances',
            description: 'Individual Serial Number & IMEI recording, warranty duration tracking, and repair service notes.',
            features: ['Serial Number & IMEI Tracking', 'Warranty Expiry Tracker', 'Service History', 'Brand Authorization'],
          ),
          const SizedBox(height: 12),
          _buildIndustryCard(
            type: IndustryType.wholesale,
            icon: Icons.warehouse,
            title: 'Wholesale & B2B Distribution',
            description: 'Tiered volume pricing, customer credit ledger, credit limit caps, and bulk box/carton billing.',
            features: ['Tiered Volume Pricing', 'Customer Credit Accounts', 'Credit Limit Enforcement', 'B2B GST E-Way Ready'],
          ),
        ],
      ),
    );
  }

  Widget _buildIndustryCard({
    required IndustryType type,
    required IconData icon,
    required String title,
    required String description,
    required List<String> features,
  }) {
    final isSelected = _selected == type;
    final theme = Theme.of(context);

    return InkWell(
      onTap: () {
        setState(() => _selected = type);
        widget.onIndustryChanged?.call(type);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Switched to ${type.displayName} module'),
            duration: const Duration(seconds: 2),
          ),
        );
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? theme.colorScheme.primary : Colors.grey.shade300,
            width: isSelected ? 2 : 1,
          ),
          color: isSelected ? theme.colorScheme.primary.withAlpha(32) : const Color(0xFF0D0D10),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isSelected ? theme.colorScheme.primary : const Color(0xFF17171D),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                icon,
                color: isSelected ? Colors.white : const Color(0xFFD6DBE4),
                size: 28,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        title,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                      const Spacer(),
                      if (isSelected)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primary,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Text(
                            'ACTIVE',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(description, style: TextStyle(color: const Color(0xFFC2C8D3), fontSize: 13)),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: features.map((feat) {
                      return Chip(
                        label: Text(feat, style: const TextStyle(fontSize: 11)),
                        backgroundColor: isSelected ? theme.colorScheme.primary.withAlpha(30) : const Color(0xFF17171D),
                        padding: EdgeInsets.zero,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
