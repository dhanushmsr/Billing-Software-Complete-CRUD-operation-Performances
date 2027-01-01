import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../domain/models/business_profile.dart';
import '../../services/saas_auth_service.dart';
import '../providers/app_state_provider.dart';
import '../widgets/common/page_header.dart';
import '../widgets/common/status_badge.dart';

class CustomizationCenterScreen extends StatefulWidget {
  const CustomizationCenterScreen({super.key});

  @override
  State<CustomizationCenterScreen> createState() => _CustomizationCenterScreenState();
}

class _CustomizationCenterScreenState extends State<CustomizationCenterScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = true;
  bool _isSaving = false;

  // Business Profile Controllers
  final _businessNameCtrl = TextEditingController();
  final _legalNameCtrl = TextEditingController();
  final _logoUrlCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _websiteCtrl = TextEditingController();
  final _taxIdCtrl = TextEditingController();
  String _currencyCode = 'INR';
  String _currencySymbol = '₹';
  String _dateFormat = 'DD/MM/YYYY';
  String _timezone = 'Asia/Kolkata';
  String _language = 'en';
  String _industryType = 'general';
  List<Map<String, dynamic>> _branches = [];

  // Inventory Settings Controllers & State
  String _trackingMode = 'ENABLED'; // ENABLED, DISABLED, SELECTIVE
  bool _allowNegativeStock = false;
  bool _autoOutOfStock = true;
  bool _lowStockAlerts = true;
  bool _purchaseBasedUpdates = true;
  bool _returnBasedRestoration = true;
  final _lowStockThresholdCtrl = TextEditingController(text: '10');

  // Billing Settings Controllers & State
  final _invoicePrefixCtrl = TextEditingController(text: 'INV');
  final _invoiceSeqStartCtrl = TextEditingController(text: '1');
  bool _taxInclusiveDefault = true;
  bool _allowCashDiscount = true;
  final _maxDiscountPercentCtrl = TextEditingController(text: '20');
  final Set<String> _enabledPaymentMethods = {'CASH', 'UPI', 'CARD', 'CREDIT'};
  final _gracePeriodCtrl = TextEditingController(text: '60');
  bool _requireApprovalForEdit = true;
  bool _allowCancellationVoid = true;
  final _returnPolicyDaysCtrl = TextEditingController(text: '7');
  final _defaultPaymentTermsCtrl = TextEditingController(text: 'Payment due upon invoice receipt');

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _loadCustomizationData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _businessNameCtrl.dispose();
    _legalNameCtrl.dispose();
    _logoUrlCtrl.dispose();
    _addressCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _websiteCtrl.dispose();
    _taxIdCtrl.dispose();
    _lowStockThresholdCtrl.dispose();
    _invoicePrefixCtrl.dispose();
    _invoiceSeqStartCtrl.dispose();
    _maxDiscountPercentCtrl.dispose();
    _gracePeriodCtrl.dispose();
    _returnPolicyDaysCtrl.dispose();
    _defaultPaymentTermsCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCustomizationData() async {
    setState(() => _isLoading = true);
    final appState = context.read<AppStateProvider>();
    final isSaas = appState.appMode == AppMode.onlineSaas;

    try {
      if (isSaas) {
        final authService = context.read<SaasAuthService>();
        final profile = await authService.getTenantProfile().catchError((_) => <String, dynamic>{});
        final settings = await authService.getTenantSettings().catchError((_) => <String, dynamic>{});

        if (profile.isNotEmpty) {
          _businessNameCtrl.text = profile['business_name'] ?? '';
          _legalNameCtrl.text = profile['legal_name'] ?? '';
          _logoUrlCtrl.text = profile['logo_url'] ?? '';
          _addressCtrl.text = profile['address'] ?? '';
          _phoneCtrl.text = profile['phone'] ?? '';
          _emailCtrl.text = profile['email'] ?? '';
          _websiteCtrl.text = profile['website'] ?? '';
          _taxIdCtrl.text = profile['tax_id'] ?? '';
          _currencyCode = profile['currency_code'] ?? 'INR';
          _currencySymbol = profile['currency_symbol'] ?? '₹';
          _dateFormat = profile['date_format'] ?? 'DD/MM/YYYY';
          _timezone = profile['timezone'] ?? 'Asia/Kolkata';
          _language = profile['language'] ?? 'en';
          _industryType = profile['industry_type'] ?? 'general';
          _branches = List<Map<String, dynamic>>.from(profile['branches'] ?? []);
        }

        if (settings.isNotEmpty) {
          final inv = settings['inventory_settings'] as Map<String, dynamic>? ?? {};
          _trackingMode = inv['tracking_mode'] ?? 'ENABLED';
          _allowNegativeStock = inv['allow_negative_stock'] ?? false;
          _autoOutOfStock = inv['auto_out_of_stock'] ?? true;
          _lowStockAlerts = inv['low_stock_alerts'] ?? true;
          _purchaseBasedUpdates = inv['purchase_based_updates'] ?? true;
          _returnBasedRestoration = inv['return_based_restoration'] ?? true;
          _lowStockThresholdCtrl.text = (inv['low_stock_threshold'] ?? 10).toString();

          final bill = settings['billing_settings'] as Map<String, dynamic>? ?? {};
          _invoicePrefixCtrl.text = bill['invoice_prefix'] ?? 'INV';
          _invoiceSeqStartCtrl.text = (bill['invoice_sequence_start'] ?? 1).toString();
          _taxInclusiveDefault = bill['tax_inclusive_default'] ?? true;
          _allowCashDiscount = bill['allow_cash_discount'] ?? true;
          _maxDiscountPercentCtrl.text = (bill['max_cash_discount_percent'] ?? 20).toString();
          if (bill['payment_methods'] is List) {
            _enabledPaymentMethods.clear();
            _enabledPaymentMethods.addAll(List<String>.from(bill['payment_methods']));
          }
          _gracePeriodCtrl.text = (bill['grace_period_minutes'] ?? 60).toString();
          _requireApprovalForEdit = bill['require_approval_to_edit_finalized'] ?? true;
          _allowCancellationVoid = bill['allow_cancellation_void'] ?? true;
          _returnPolicyDaysCtrl.text = (bill['return_policy_days'] ?? 7).toString();
          _defaultPaymentTermsCtrl.text = bill['default_payment_terms'] ?? 'Payment due upon invoice receipt';
        }
      } else {
        // Standalone offline profile from provider
        final bp = appState.businessProfile;
        if (bp != null) {
          _businessNameCtrl.text = bp.name;
          _legalNameCtrl.text = bp.legalName;
          _addressCtrl.text = bp.address;
          _phoneCtrl.text = bp.phone;
          _taxIdCtrl.text = bp.taxId;
          _currencyCode = bp.currencyCode;
          _currencySymbol = bp.currencySymbol;
        }
      }
    } catch (_) {}

    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _saveAllSettings() async {
    setState(() => _isSaving = true);
    final appState = context.read<AppStateProvider>();
    final isSaas = appState.appMode == AppMode.onlineSaas;

    try {
      if (isSaas) {
        final authService = context.read<SaasAuthService>();

        // 1. Save Profile
        await authService.updateTenantProfile({
          'business_name': _businessNameCtrl.text.trim(),
          'legal_name': _legalNameCtrl.text.trim(),
          'logo_url': _logoUrlCtrl.text.trim(),
          'address': _addressCtrl.text.trim(),
          'phone': _phoneCtrl.text.trim(),
          'email': _emailCtrl.text.trim(),
          'website': _websiteCtrl.text.trim(),
          'tax_id': _taxIdCtrl.text.trim(),
          'currency_code': _currencyCode,
          'currency_symbol': _currencySymbol,
          'date_format': _dateFormat,
          'timezone': _timezone,
          'language': _language,
          'industry_type': _industryType,
        });

        // 2. Save Business Customization Settings
        await authService.updateTenantSettings({
          'inventory_settings': {
            'tracking_mode': _trackingMode,
            'allow_negative_stock': _allowNegativeStock,
            'auto_out_of_stock': _autoOutOfStock,
            'low_stock_alerts': _lowStockAlerts,
            'purchase_based_updates': _purchaseBasedUpdates,
            'return_based_restoration': _returnBasedRestoration,
            'low_stock_threshold': int.tryParse(_lowStockThresholdCtrl.text.trim()) ?? 10,
          },
          'billing_settings': {
            'invoice_prefix': _invoicePrefixCtrl.text.trim().toUpperCase(),
            'invoice_sequence_start': int.tryParse(_invoiceSeqStartCtrl.text.trim()) ?? 1,
            'tax_inclusive_default': _taxInclusiveDefault,
            'allow_cash_discount': _allowCashDiscount,
            'max_cash_discount_percent': int.tryParse(_maxDiscountPercentCtrl.text.trim()) ?? 20,
            'payment_methods': _enabledPaymentMethods.toList(),
            'grace_period_minutes': int.tryParse(_gracePeriodCtrl.text.trim()) ?? 60,
            'require_approval_to_edit_finalized': _requireApprovalForEdit,
            'allow_cancellation_void': _allowCancellationVoid,
            'return_policy_days': int.tryParse(_returnPolicyDaysCtrl.text.trim()) ?? 7,
            'default_payment_terms': _defaultPaymentTermsCtrl.text.trim(),
          },
        });
      }

      // Update local profile
      await appState.saveBusinessProfile(
        BusinessProfile(
          id: appState.businessProfile?.id ?? 'default',
          name: _businessNameCtrl.text.trim(),
          legalName: _legalNameCtrl.text.trim(),
          address: _addressCtrl.text.trim(),
          phone: _phoneCtrl.text.trim(),
          taxId: _taxIdCtrl.text.trim(),
          currencyCode: _currencyCode,
          currencySymbol: _currencySymbol,
        ),
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Customization settings saved successfully!'),
            backgroundColor: AppColors.slate900,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save settings: $e'), backgroundColor: AppColors.danger),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.slate50,
      appBar: AppBar(
        title: const Text('Business Customization Center', style: AppTypography.h2),
        backgroundColor: Color(0xFF0D0D10),
        elevation: 0,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: FilledButton.icon(
              onPressed: _isSaving ? null : _saveAllSettings,
              icon: _isSaving
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : const Icon(Icons.check_rounded, size: 16),
              label: Text(_isSaving ? 'Saving...' : 'Save Settings'),
            ),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          labelColor: AppColors.primary,
          unselectedLabelColor: AppColors.slate600,
          indicatorColor: AppColors.primary,
          tabs: const [
            Tab(icon: Icon(Icons.business_rounded), text: 'Business Profile & Branches'),
            Tab(icon: Icon(Icons.inventory_2_rounded), text: 'Inventory & Stock Rules'),
            Tab(icon: Icon(Icons.receipt_long_rounded), text: 'Billing & POS Policies'),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildProfileTab(),
                _buildInventoryTab(),
                _buildBillingTab(),
              ],
            ),
    );
  }

  // ==========================================
  // TAB 1: BUSINESS PROFILE & BRANCHES
  // ==========================================
  Widget _buildProfileTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const PageHeader(
                title: 'Business Identity & Regional Format',
                subtitle: 'Configure legal entity details, taxes, currency, and multi-branch physical locations',
              ),
              const SizedBox(height: 20),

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
                      const Text('Company Legal Entity', style: AppTypography.h3),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _businessNameCtrl,
                              decoration: const InputDecoration(labelText: 'Trade / Business Name *'),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: TextField(
                              controller: _legalNameCtrl,
                              decoration: const InputDecoration(labelText: 'Registered Legal Entity Name'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _taxIdCtrl,
                              decoration: const InputDecoration(labelText: 'GSTIN / Tax ID'),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: TextField(
                              controller: _logoUrlCtrl,
                              decoration: const InputDecoration(labelText: 'Brand Logo URL (PNG/SVG)'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _addressCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(labelText: 'Registered Commercial Address'),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _phoneCtrl,
                              decoration: const InputDecoration(labelText: 'Official Phone Number'),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: TextField(
                              controller: _emailCtrl,
                              decoration: const InputDecoration(labelText: 'Official Email Address'),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: TextField(
                              controller: _websiteCtrl,
                              decoration: const InputDecoration(labelText: 'Website'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // Regional & Localization Settings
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
                      const Text('Regional & Currency Configuration', style: AppTypography.h3),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: _currencyCode,
                              decoration: const InputDecoration(labelText: 'Currency'),
                              items: const [
                                DropdownMenuItem(value: 'INR', child: Text('INR (₹) - Indian Rupee')),
                                DropdownMenuItem(value: 'USD', child: Text('USD (\$) - US Dollar')),
                                DropdownMenuItem(value: 'EUR', child: Text('EUR (€) - Euro')),
                                DropdownMenuItem(value: 'GBP', child: Text('GBP (£) - British Pound')),
                                DropdownMenuItem(value: 'AED', child: Text('AED (د.إ) - UAE Dirham')),
                              ],
                              onChanged: (val) {
                                if (val != null) {
                                  setState(() {
                                    _currencyCode = val;
                                    if (val == 'INR') _currencySymbol = '₹';
                                    if (val == 'USD') _currencySymbol = '\$';
                                    if (val == 'EUR') _currencySymbol = '€';
                                    if (val == 'GBP') _currencySymbol = '£';
                                    if (val == 'AED') _currencySymbol = 'AED';
                                  });
                                }
                              },
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: _dateFormat,
                              decoration: const InputDecoration(labelText: 'Date Format'),
                              items: const [
                                DropdownMenuItem(value: 'DD/MM/YYYY', child: Text('DD/MM/YYYY (e.g. 24/11/2026)')),
                                DropdownMenuItem(value: 'MM/DD/YYYY', child: Text('MM/DD/YYYY (e.g. 11/24/2026)')),
                                DropdownMenuItem(value: 'YYYY-MM-DD', child: Text('YYYY-MM-DD (ISO 8601)')),
                              ],
                              onChanged: (val) => setState(() => _dateFormat = val ?? 'DD/MM/YYYY'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: _timezone,
                              decoration: const InputDecoration(labelText: 'Operational Timezone'),
                              items: const [
                                DropdownMenuItem(value: 'Asia/Kolkata', child: Text('Asia/Kolkata (IST +5:30)')),
                                DropdownMenuItem(value: 'UTC', child: Text('UTC (Universal Standard)')),
                                DropdownMenuItem(value: 'America/New_York', child: Text('America/New_York (EST)')),
                                DropdownMenuItem(value: 'Europe/London', child: Text('Europe/London (GMT)')),
                                DropdownMenuItem(value: 'Asia/Dubai', child: Text('Asia/Dubai (GST +4:00)')),
                              ],
                              onChanged: (val) => setState(() => _timezone = val ?? 'Asia/Kolkata'),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              value: _language,
                              decoration: const InputDecoration(labelText: 'Primary UI Language'),
                              items: const [
                                DropdownMenuItem(value: 'en', child: Text('English')),
                                DropdownMenuItem(value: 'ta', child: Text('Tamil (தமிழ்)')),
                                DropdownMenuItem(value: 'hi', child: Text('Hindi (हिन्दी)')),
                                DropdownMenuItem(value: 'es', child: Text('Spanish (Español)')),
                              ],
                              onChanged: (val) => setState(() => _language = val ?? 'en'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // Multi-Branch Management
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
                          const Text('Branch Stores & Locations', style: AppTypography.h3),
                          OutlinedButton.icon(
                            onPressed: _showAddBranchDialog,
                            icon: const Icon(Icons.add_rounded, size: 16),
                            label: const Text('Add Branch'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (_branches.isEmpty)
                        const Text('Primary branch created automatically upon registration.', style: TextStyle(color: AppColors.slate500, fontSize: 13))
                      else
                        ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: _branches.length,
                          separatorBuilder: (_, __) => const Divider(),
                          itemBuilder: (ctx, i) {
                            final b = _branches[i];
                            final isMain = b['is_primary'] == true || b['is_main'] == true;
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: CircleAvatar(
                                backgroundColor: isMain ? AppColors.primaryLight : AppColors.slate100,
                                child: Icon(Icons.storefront_rounded, size: 18, color: isMain ? AppColors.primary : AppColors.slate600),
                              ),
                              title: Row(
                                children: [
                                  Text(b['name'] ?? 'Branch Store', style: const TextStyle(fontWeight: FontWeight.bold)),
                                  if (isMain) ...[
                                    const SizedBox(width: 8),
                                    const StatusBadge(status: 'PRIMARY'),
                                  ],
                                ],
                              ),
                              subtitle: Text(b['address']?.isNotEmpty == true ? b['address'] : 'No address provided', style: const TextStyle(fontSize: 12)),
                            );
                          },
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

  void _showAddBranchDialog() {
    final nameCtrl = TextEditingController();
    final addressCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('Add Branch Location', style: AppTypography.h3),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Branch Name *')),
              const SizedBox(height: 12),
              TextField(controller: addressCtrl, decoration: const InputDecoration(labelText: 'Branch Address')),
              const SizedBox(height: 12),
              TextField(controller: phoneCtrl, decoration: const InputDecoration(labelText: 'Branch Phone')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              if (nameCtrl.text.trim().isEmpty) return;
              Navigator.pop(ctx);
              try {
                final authService = context.read<SaasAuthService>();
                final newBranch = await authService.createBranch(
                  nameCtrl.text.trim(),
                  address: addressCtrl.text.trim(),
                  phone: phoneCtrl.text.trim(),
                );
                setState(() => _branches.add(newBranch));
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Branch "${nameCtrl.text.trim()}" created'), backgroundColor: AppColors.slate900),
                  );
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger));
                }
              }
            },
            child: const Text('Create Branch'),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // TAB 2: INVENTORY & STOCK RULES
  // ==========================================
  Widget _buildInventoryTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const PageHeader(
                title: 'Inventory & Stock Automation Rules',
                subtitle: 'Control whether sales deduct stock, allow negative quantities, set low-stock thresholds, and review movements',
              ),
              const SizedBox(height: 20),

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
                      const Text('Inventory Tracking Mode', style: AppTypography.h3),
                      const SizedBox(height: 8),
                      const Text(
                        'Choose how stock quantities are tracked across your catalog and invoices.',
                        style: TextStyle(color: AppColors.slate600, fontSize: 13),
                      ),
                      const SizedBox(height: 16),
                      RadioListTile<String>(
                        title: const Text('Strict Inventory Tracking Enabled (Recommended)', style: TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: const Text('Finalized sales deduct inventory automatically. Out-of-stock transitions occur at zero. Sales check stock before issuing.'),
                        value: 'ENABLED',
                        groupValue: _trackingMode,
                        onChanged: (v) => setState(() => _trackingMode = v!),
                      ),
                      RadioListTile<String>(
                        title: const Text('Inventory Tracking Disabled', style: TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: const Text('Selling products will NOT decrement stock. Sales will not be blocked by availability. No out-of-stock warnings displayed.'),
                        value: 'DISABLED',
                        groupValue: _trackingMode,
                        onChanged: (v) => setState(() => _trackingMode = v!),
                      ),
                      RadioListTile<String>(
                        title: const Text('Selective Product-Level Tracking', style: TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: const Text('Each product has its own individual "Track Inventory" switch. Only items marked for tracking decrement stock.'),
                        value: 'SELECTIVE',
                        groupValue: _trackingMode,
                        onChanged: (v) => setState(() => _trackingMode = v!),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // Stock Validation & Limits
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
                      const Text('Stock Safeguards & Thresholds', style: AppTypography.h3),
                      const SizedBox(height: 16),
                      SwitchListTile(
                        title: const Text('Allow Negative Stock Quantities', style: TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: const Text('Allow cashiers to issue bills even when physical inventory counts drop below zero.'),
                        value: _allowNegativeStock,
                        onChanged: (v) => setState(() => _allowNegativeStock = v),
                        contentPadding: EdgeInsets.zero,
                      ),
                      const Divider(),
                      SwitchListTile(
                        title: const Text('Automatic OUT_OF_STOCK Transition', style: TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: const Text('Mark item as OUT_OF_STOCK when remaining quantity hits zero or below.'),
                        value: _autoOutOfStock,
                        onChanged: (v) => setState(() => _autoOutOfStock = v),
                        contentPadding: EdgeInsets.zero,
                      ),
                      const Divider(),
                      SwitchListTile(
                        title: const Text('Low-Stock Warning Alerts on POS Desk', style: TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: const Text('Warn billing cashiers when adding items with stock at or below the minimum threshold.'),
                        value: _lowStockAlerts,
                        onChanged: (v) => setState(() => _lowStockAlerts = v),
                        contentPadding: EdgeInsets.zero,
                      ),
                      const Divider(),
                      SwitchListTile(
                        title: const Text('Restore Stock Quantities on Bill Returns / Voids', style: TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: const Text('Automatically replenish stock quantities when a finalized invoice is returned or voided.'),
                        value: _returnBasedRestoration,
                        onChanged: (v) => setState(() => _returnBasedRestoration = v),
                        contentPadding: EdgeInsets.zero,
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _lowStockThresholdCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Default Minimum Stock Alert Threshold',
                          hintText: '10',
                          helperText: 'Items with quantity at or below this number trigger low-stock alerts',
                        ),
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

  // ==========================================
  // TAB 3: BILLING & POS POLICIES
  // ==========================================
  Widget _buildBillingTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const PageHeader(
                title: 'Point of Sale & Billing Configuration',
                subtitle: 'Configure invoice numbering, cash discounts, payment methods, grace periods, and returns',
              ),
              const SizedBox(height: 20),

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
                      const Text('Invoice Numbering & Tax Default', style: AppTypography.h3),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _invoicePrefixCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Invoice Prefix',
                                hintText: 'INV',
                                helperText: 'E.g. INV-202611-0001',
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: TextField(
                              controller: _invoiceSeqStartCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Sequence Counter Start',
                                hintText: '1',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      SwitchListTile(
                        title: const Text('Tax-Inclusive Pricing by Default', style: TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: const Text('When enabled, shelf prices entered at checkout already include GST/VAT tax.'),
                        value: _taxInclusiveDefault,
                        onChanged: (v) => setState(() => _taxInclusiveDefault = v),
                        contentPadding: EdgeInsets.zero,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // Payment Methods & Discounts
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
                      const Text('Payment Methods & Cash Discounts', style: AppTypography.h3),
                      const SizedBox(height: 16),
                      const Text('Enabled Payment Channels at Checkout:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: ['CASH', 'UPI', 'CARD', 'CREDIT'].map((method) {
                          final isSelected = _enabledPaymentMethods.contains(method);
                          return FilterChip(
                            label: Text(method),
                            selected: isSelected,
                            onSelected: (val) {
                              setState(() {
                                if (val) {
                                  _enabledPaymentMethods.add(method);
                                } else if (_enabledPaymentMethods.length > 1) {
                                  _enabledPaymentMethods.remove(method);
                                }
                              });
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 16),
                      SwitchListTile(
                        title: const Text('Allow Cash Discounts', style: TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: const Text('Allow cashiers/managers to apply flat rupee or percentage discounts at POS.'),
                        value: _allowCashDiscount,
                        onChanged: (v) => setState(() => _allowCashDiscount = v),
                        contentPadding: EdgeInsets.zero,
                      ),
                      if (_allowCashDiscount) ...[
                        const SizedBox(height: 8),
                        TextField(
                          controller: _maxDiscountPercentCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Maximum Cash Discount Limit (%)',
                            hintText: '20',
                            helperText: 'Discounts higher than this percentage require Store Owner override',
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),

              // Invoice Editing & Audit Policies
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
                      const Text('Corrections, Voids & Return Policies', style: AppTypography.h3),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _gracePeriodCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Finalized Bill Edit Grace Window (Minutes)',
                                hintText: '60',
                                helperText: 'After this window, finalized bills cannot be altered',
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: TextField(
                              controller: _returnPolicyDaysCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Return Policy Window (Days)',
                                hintText: '7',
                                helperText: 'Valid days after purchase for non-destructive returns',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      SwitchListTile(
                        title: const Text('Require Store Owner Approval to Edit Finalized Bills', style: TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: const Text('Managers cannot modify already printed/paid receipts without owner override.'),
                        value: _requireApprovalForEdit,
                        onChanged: (v) => setState(() => _requireApprovalForEdit = v),
                        contentPadding: EdgeInsets.zero,
                      ),
                      const Divider(),
                      SwitchListTile(
                        title: const Text('Allow Invoice Cancellation and Voids', style: TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: const Text('Keep immutable void audit records while restoring inventory quantities.'),
                        value: _allowCancellationVoid,
                        onChanged: (v) => setState(() => _allowCancellationVoid = v),
                        contentPadding: EdgeInsets.zero,
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _defaultPaymentTermsCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Default Payment Terms & Notice',
                        ),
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
