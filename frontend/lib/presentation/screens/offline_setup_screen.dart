import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import '../../core/constants.dart';
import '../../domain/models/business_profile.dart';
import '../../domain/models/category.dart';
import '../../domain/repositories/i_catalog_repository.dart';
import '../providers/app_state_provider.dart';
import '../providers/catalog_provider.dart';
import 'mode_select_screen.dart';
import 'standalone_main_shell.dart';

class OfflineSetupScreen extends StatefulWidget {
  const OfflineSetupScreen({super.key});

  @override
  State<OfflineSetupScreen> createState() => _OfflineSetupScreenState();
}

class _OfflineSetupScreenState extends State<OfflineSetupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _legalNameCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _taxIdCtrl = TextEditingController();
  final _currencySymbolCtrl = TextEditingController(text: '₹');
  final _footerCtrl = TextEditingController(text: 'Thank you for your business! Visit again.');
  final _pinCtrl = TextEditingController(text: '1234');
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    final profile = context.read<AppStateProvider>().businessProfile;
    if (profile != null) {
      _nameCtrl.text = profile.name;
      _legalNameCtrl.text = profile.legalName;
      _addressCtrl.text = profile.address;
      _phoneCtrl.text = profile.phone;
      _emailCtrl.text = profile.email;
      _taxIdCtrl.text = profile.taxId;
      _currencySymbolCtrl.text = profile.currencySymbol;
      _footerCtrl.text = profile.invoiceFooter;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _legalNameCtrl.dispose();
    _addressCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _taxIdCtrl.dispose();
    _currencySymbolCtrl.dispose();
    _footerCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleSave() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);
    try {
      final appState = context.read<AppStateProvider>();
      final catalogRepo = context.read<ICatalogRepository>();

      final existingId = appState.businessProfile?.id;
      final profileId = (existingId != null && existingId.isNotEmpty) ? existingId : const Uuid().v4();

      final pinHash = _pinCtrl.text.isNotEmpty
          ? sha256.convert(utf8.encode('salt_smartbill_${_pinCtrl.text.trim()}')).toString()
          : '';

      final profile = BusinessProfile(
        id: profileId,
        name: _nameCtrl.text.trim(),
        legalName: _legalNameCtrl.text.trim(),
        address: _addressCtrl.text.trim(),
        phone: _phoneCtrl.text.trim(),
        email: _emailCtrl.text.trim(),
        taxId: _taxIdCtrl.text.trim(),
        currencyCode: 'INR',
        currencySymbol: _currencySymbolCtrl.text.trim().isEmpty ? '₹' : _currencySymbolCtrl.text.trim(),
        invoiceFooter: _footerCtrl.text.trim(),
        adminPinHash: pinHash,
      );

      await appState.saveBusinessProfile(profile);

      // Create default category if none exist
      final categories = await catalogRepo.getCategories();
      if (categories.isEmpty) {
        await catalogRepo.saveCategory(Category(
          id: const Uuid().v4(),
          name: 'General',
          description: 'Default store category',
        ));
      }

      if (mounted) {
        context.read<CatalogProvider>().loadCatalog();
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const StandaloneMainShell()),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error saving setup: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text(
          'Offline Business Profile Setup',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF0F172A)),
          tooltip: 'Back',
          onPressed: () {
            if (Navigator.of(context).canPop()) {
              Navigator.of(context).pop();
            } else {
              final appState = context.read<AppStateProvider>();
              appState.selectMode(AppMode.notConfigured);
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(builder: (_) => const ModeSelectScreen()),
                (route) => false,
              );
            }
          },
        ),
        backgroundColor: Colors.white,
        elevation: 0,
        foregroundColor: const Color(0xFF0F172A),
        centerTitle: false,
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 32.0),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
                side: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              color: Colors.white,
              child: Padding(
                padding: const EdgeInsets.all(32.0),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0F172A),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.store_rounded, color: Colors.white, size: 24),
                          ),
                          const SizedBox(width: 14),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: const [
                              Text(
                                'Store Identification & Tax Settings',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                              Text(
                                'These details will appear on thermal & A4 invoices.',
                                style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 28),
                      const Divider(height: 1, color: Color(0xFFF1F5F9)),
                      const SizedBox(height: 24),

                      // Store Name
                      _buildTextField(
                        controller: _nameCtrl,
                        label: 'Shop / Business Name *',
                        hint: 'e.g. Smart Retail Supermarket',
                        icon: Icons.storefront_outlined,
                        validator: (v) => v == null || v.trim().isEmpty ? 'Business name is required' : null,
                      ),
                      const SizedBox(height: 16),

                      // Legal Name
                      _buildTextField(
                        controller: _legalNameCtrl,
                        label: 'Legal Entity Name (Optional)',
                        hint: 'e.g. Smart Retail Solutions Pvt. Ltd.',
                        icon: Icons.business_outlined,
                      ),
                      const SizedBox(height: 16),

                      // Address
                      _buildTextField(
                        controller: _addressCtrl,
                        label: 'Business Address *',
                        hint: 'Street, City, State, Pincode',
                        icon: Icons.location_on_outlined,
                        maxLines: 2,
                        validator: (v) => v == null || v.trim().isEmpty ? 'Address is required' : null,
                      ),
                      const SizedBox(height: 16),

                      // Phone & Email
                      Row(
                        children: [
                          Expanded(
                            child: _buildTextField(
                              controller: _phoneCtrl,
                              label: 'Contact Phone',
                              hint: '9876543210',
                              icon: Icons.phone_outlined,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: _buildTextField(
                              controller: _emailCtrl,
                              label: 'Email Address',
                              hint: 'contact@myshop.com',
                              icon: Icons.email_outlined,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // GSTIN & Currency
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: _buildTextField(
                              controller: _taxIdCtrl,
                              label: 'GSTIN / Tax ID',
                              hint: '33AABCS1429B1Z8',
                              icon: Icons.verified_outlined,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            flex: 1,
                            child: _buildTextField(
                              controller: _currencySymbolCtrl,
                              label: 'Currency Symbol',
                              hint: '₹',
                              icon: Icons.currency_rupee_rounded,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Invoice Footer Note
                      _buildTextField(
                        controller: _footerCtrl,
                        label: 'Invoice Footer Note',
                        hint: 'Thank you for your purchase!',
                        icon: Icons.notes_outlined,
                      ),
                      const SizedBox(height: 16),

                      // Admin Local Security PIN
                      _buildTextField(
                        controller: _pinCtrl,
                        label: 'Local Admin Security PIN',
                        hint: '1234',
                        icon: Icons.lock_outline_rounded,
                        isPassword: true,
                      ),
                      const SizedBox(height: 32),

                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: _isSaving ? null : _handleSave,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF0F172A),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 18),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            elevation: 0,
                          ),
                          child: _isSaving
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Text(
                                  'Complete Setup & Open Billing Desk',
                                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    int maxLines = 1,
    bool isPassword = false,
    String? Function(String?)? validator,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: Color(0xFF334155),
          ),
        ),
        const SizedBox(height: 6),
        TextFormField(
          controller: controller,
          maxLines: maxLines,
          obscureText: isPassword,
          validator: validator,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8), fontWeight: FontWeight.normal),
            prefixIcon: Icon(icon, size: 18, color: const Color(0xFF64748B)),
            filled: true,
            fillColor: const Color(0xFFF8FAFC),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFF4F46E5), width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}
