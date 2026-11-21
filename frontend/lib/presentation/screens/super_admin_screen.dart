import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../services/saas_auth_service.dart';
import '../providers/saas_auth_provider.dart';

class SuperAdminScreen extends StatefulWidget {
  const SuperAdminScreen({super.key});

  @override
  State<SuperAdminScreen> createState() => _SuperAdminScreenState();
}

class _SuperAdminScreenState extends State<SuperAdminScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = false;

  // Licenses Tab State
  List<Map<String, dynamic>> _licenses = [];
  final _clientNameCtrl = TextEditingController();
  final _clientPhoneCtrl = TextEditingController();
  final _machineFingerprintCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  String _selectedLicenseType = 'LIFETIME_STANDALONE';
  String? _lastGeneratedKey;

  // Vendors Tab State
  List<Map<String, dynamic>> _vendors = [];

  // Plans Tab State
  List<Map<String, dynamic>> _plans = [];

  // Analytics State
  Map<String, dynamic>? _analytics;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _loadAllData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _clientNameCtrl.dispose();
    _clientPhoneCtrl.dispose();
    _machineFingerprintCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAllData() async {
    setState(() => _isLoading = true);
    final authService = context.read<SaasAuthService>();
    try {
      final futures = await Future.wait([
        authService.listOfflineLicenses().catchError((_) => <Map<String, dynamic>>[]),
        authService.listVendors().catchError((_) => <Map<String, dynamic>>[]),
        authService.listPlans().catchError((_) => <Map<String, dynamic>>[]),
        authService.getPlatformAnalytics().catchError((_) => <String, dynamic>{}),
      ]);

      if (mounted) {
        setState(() {
          _licenses = futures[0] as List<Map<String, dynamic>>;
          _vendors = futures[1] as List<Map<String, dynamic>>;
          _plans = futures[2] as List<Map<String, dynamic>>;
          _analytics = futures[3] as Map<String, dynamic>;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _handleGenerateLicense() async {
    final clientName = _clientNameCtrl.text.trim();
    final machineId = _machineFingerprintCtrl.text.trim();

    if (clientName.isEmpty || machineId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter Client Name and Machine ID (MCH-XXXX-YYYY-ZZZZ)'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    setState(() => _isLoading = true);
    final authService = context.read<SaasAuthService>();
    try {
      final result = await authService.generateOfflineLicense(
        clientName: clientName,
        machineFingerprint: machineId,
        clientPhone: _clientPhoneCtrl.text.trim(),
        licenseType: _selectedLicenseType,
        notes: _notesCtrl.text.trim(),
      );

      final key = result['license_key'] as String? ?? '';
      setState(() {
        _lastGeneratedKey = key;
        _clientNameCtrl.clear();
        _clientPhoneCtrl.clear();
        _machineFingerprintCtrl.clear();
        _notesCtrl.clear();
      });

      // Refresh list
      final updatedLicenses = await authService.listOfflineLicenses();
      setState(() {
        _licenses = updatedLicenses;
        _isLoading = false;
      });

      if (mounted) {
        _showGeneratedKeyDialog(key, clientName, machineId);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error generating license: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _showGeneratedKeyDialog(String key, String clientName, String machineId) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: const [
            Icon(Icons.vpn_key_rounded, color: Color(0xFF4F46E5), size: 28),
            SizedBox(width: 12),
            Text('License Key Generated', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('One-Time Standalone Activation Key for $clientName:'),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: SelectableText(
                      key,
                      style: const TextStyle(
                        color: Colors.greenAccent,
                        fontWeight: FontWeight.w900,
                        fontSize: 16,
                        fontFamily: 'monospace',
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.copy_rounded, color: Colors.white, size: 20),
                    tooltip: 'Copy Key',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: key));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('License key copied to clipboard!')),
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text('Machine Bound: $machineId', style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
            const SizedBox(height: 6),
            const Text(
              '⚠️ This key is cryptographically tied to this specific PC and cannot be used anywhere else.',
              style: TextStyle(fontSize: 11, color: Colors.orange, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0F172A),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  Future<void> _handleRevokeLicense(String licenseId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revoke License?'),
        content: const Text('This will permanently invalidate this offline license on the cloud record.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final authService = context.read<SaasAuthService>();
      try {
        await authService.revokeOfflineLicense(licenseId);
        _loadAllData();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Revocation failed: $e'), backgroundColor: Colors.red),
          );
        }
      }
    }
  }

  Future<void> _handleToggleVendorStatus(String tenantId, String currentStatus) async {
    final newStatus = currentStatus == 'ACTIVE' ? 'SUSPENDED' : 'ACTIVE';
    final authService = context.read<SaasAuthService>();
    try {
      await authService.updateVendorStatus(tenantId, newStatus);
      _loadAllData();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Update failed: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        elevation: 0,
        title: Row(
          children: const [
            Icon(Icons.shield_rounded, color: Color(0xFF6366F1), size: 24),
            SizedBox(width: 10),
            Text(
              'Super Admin Platform Control Plane',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh Data',
            onPressed: _loadAllData,
          ),
          IconButton(
            icon: const Icon(Icons.logout_rounded),
            tooltip: 'Logout',
            onPressed: () async {
              final authProvider = context.read<SaasAuthProvider>();
              await authProvider.logout();
              if (mounted) {
                Navigator.of(context).pop();
              }
            },
          ),
          const SizedBox(width: 8),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: const Color(0xFF6366F1),
          indicatorWeight: 3,
          labelColor: Colors.white,
          unselectedLabelColor: const Color(0xFF94A3B8),
          tabs: const [
            Tab(icon: Icon(Icons.key_rounded, size: 20), text: 'Offline .exe Licenses'),
            Tab(icon: Icon(Icons.storefront_rounded, size: 20), text: 'Vendors'),
            Tab(icon: Icon(Icons.card_membership_rounded, size: 20), text: 'Plans & Pricing'),
            Tab(icon: Icon(Icons.bar_chart_rounded, size: 20), text: 'Platform Analytics'),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildLicensesTab(),
                _buildVendorsTab(),
                _buildPlansTab(),
                _buildAnalyticsTab(),
              ],
            ),
    );
  }

  // 1. OFFLINE .EXE LICENSES TAB
  Widget _buildLicensesTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Generator Card
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(20.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: const [
                      Icon(Icons.lock_person_rounded, color: Color(0xFF4F46E5), size: 24),
                      SizedBox(width: 10),
                      Text(
                        'Generate Machine-Bound One-Time License Key',
                        style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'The offline standalone .exe displays a unique hardware Machine ID (MCH-XXXX-YYYY-ZZZZ). '
                    'Enter it below to generate a cryptographically bound one-time activation code.',
                    style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                  ),
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 16,
                    runSpacing: 16,
                    children: [
                      SizedBox(
                        width: 280,
                        child: TextField(
                          controller: _clientNameCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Client / Store Name *',
                            hintText: 'e.g. Modern Mart',
                            prefixIcon: Icon(Icons.store_rounded, size: 20),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 280,
                        child: TextField(
                          controller: _clientPhoneCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Client Phone',
                            hintText: 'e.g. +91 9876543210',
                            prefixIcon: Icon(Icons.phone_rounded, size: 20),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 320,
                        child: TextField(
                          controller: _machineFingerprintCtrl,
                          style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w800),
                          decoration: const InputDecoration(
                            labelText: 'Machine Fingerprint ID *',
                            hintText: 'MCH-XXXX-YYYY-ZZZZ',
                            prefixIcon: Icon(Icons.computer_rounded, size: 20),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 250,
                        child: DropdownButtonFormField<String>(
                          initialValue: _selectedLicenseType,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'License Tier',
                            prefixIcon: Icon(Icons.verified_rounded, size: 20),
                          ),
                          items: const [
                            DropdownMenuItem(value: 'LIFETIME_STANDALONE', child: Text('Lifetime Standalone', overflow: TextOverflow.ellipsis)),
                            DropdownMenuItem(value: 'ANNUAL', child: Text('Annual Support', overflow: TextOverflow.ellipsis)),
                            DropdownMenuItem(value: 'TRIAL_14_DAYS', child: Text('14-Day Trial', overflow: TextOverflow.ellipsis)),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _selectedLicenseType = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      SizedBox(
                        width: 450,
                        child: TextField(
                          controller: _notesCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Internal Notes',
                            hintText: 'e.g. Paid in full via Bank Transfer #TXN9901',
                            prefixIcon: Icon(Icons.notes_rounded, size: 20),
                          ),
                        ),
                      ),
                      ElevatedButton.icon(
                        onPressed: _handleGenerateLicense,
                        icon: const Icon(Icons.key_rounded, size: 18),
                        label: const Text('Generate Activation Code', style: TextStyle(fontWeight: FontWeight.w900)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0F172A),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),

          // Licenses Issued History
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Issued Licenses (${_licenses.length})', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
              OutlinedButton.icon(
                onPressed: _loadAllData,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Refresh'),
              ),
            ],
          ),
          const SizedBox(height: 12),

          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            child: _licenses.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(32.0),
                    child: Center(
                      child: Text('No offline licenses generated yet.', style: TextStyle(color: Color(0xFF64748B))),
                    ),
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _licenses.length,
                    separatorBuilder: (_, _) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                    itemBuilder: (context, index) {
                      final item = _licenses[index];
                      final isRevoked = item['status'] == 'REVOKED';
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: isRevoked ? Colors.red.shade50 : Colors.indigo.shade50,
                          child: Icon(
                            isRevoked ? Icons.block_rounded : Icons.vpn_key_rounded,
                            color: isRevoked ? Colors.red : const Color(0xFF4F46E5),
                            size: 20,
                          ),
                        ),
                        title: Row(
                          children: [
                            Text(
                              item['client_name'] ?? 'Unknown Store',
                              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: isRevoked ? Colors.red.shade100 : Colors.green.shade100,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                item['status'] ?? 'ISSUED',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: isRevoked ? Colors.red.shade800 : Colors.green.shade800,
                                ),
                              ),
                            ),
                          ],
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 4),
                            SelectableText(
                              'Key: ${item['license_key']}',
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            Text(
                              'Machine: ${item['machine_fingerprint']} | Phone: ${item['client_phone'] ?? 'N/A'}',
                              style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                            ),
                          ],
                        ),
                        trailing: isRevoked
                            ? const Text('Revoked', style: TextStyle(color: Colors.red, fontWeight: FontWeight.w700))
                            : IconButton(
                                icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                                tooltip: 'Revoke License',
                                onPressed: () => _handleRevokeLicense(item['license_id'] as String),
                              ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  // 2. VENDORS TAB
  Widget _buildVendorsTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Registered Vendors (${_vendors.length})', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(height: 12),
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            child: _vendors.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(32.0),
                    child: Center(child: Text('No vendors registered yet.')),
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: _vendors.length,
                    separatorBuilder: (_, _) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                    itemBuilder: (context, index) {
                      final v = _vendors[index];
                      final isActive = v['status'] == 'ACTIVE';
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: isActive ? Colors.green.shade50 : Colors.red.shade50,
                          child: Icon(
                            Icons.storefront_rounded,
                            color: isActive ? Colors.green : Colors.red,
                            size: 20,
                          ),
                        ),
                        title: Text(
                          v['business_name'] ?? 'Vendor',
                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14),
                        ),
                        subtitle: Text(
                          'Email: ${v['email']} | Plan: ${(v['plan_id'] ?? 'basic').toUpperCase()} | Industry: ${v['industry_type'] ?? 'general'}',
                          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        ),
                        trailing: ElevatedButton(
                          onPressed: () => _handleToggleVendorStatus(v['tenant_id'] as String, v['status'] as String? ?? 'ACTIVE'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: isActive ? Colors.orange.shade800 : Colors.green.shade700,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          child: Text(isActive ? 'Suspend' : 'Activate', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  // 3. PLANS TAB
  Widget _buildPlansTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Dynamic Subscription Tiers', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(height: 6),
          const Text(
            'Control plan pricing, manager accounts allowed, and active features directly from the cloud backend.',
            style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 16),
          _plans.isEmpty
              ? const Center(child: Text('No plans loaded'))
              : Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  children: _plans.map((p) {
                    final price = (p['price_cents'] as num? ?? 0) / 100;
                    return Container(
                      width: 280,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                p['name'] ?? 'Plan',
                                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEEF2FF),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  p['plan_id'].toString().toUpperCase(),
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 10, color: Color(0xFF4F46E5)),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            '₹${price.toStringAsFixed(0)} / mo',
                            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 24, color: Color(0xFF0F172A)),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Max Managers: ${p['max_managers'] ?? 2}',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: Color(0xFF475569)),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            p['description'] ?? '',
                            style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ],
      ),
    );
  }

  // 4. PLATFORM ANALYTICS TAB
  Widget _buildAnalyticsTab() {
    final totalVendors = _analytics?['total_vendors'] ?? _vendors.length;
    final activeVendors = _analytics?['active_vendors'] ?? _vendors.where((v) => v['status'] == 'ACTIVE').length;
    final mrrFormatted = _analytics?['platform_mrr_formatted'] ?? '₹0.00';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Platform Growth & Recurring Revenue', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(height: 16),
          Wrap(
            spacing: 16,
            runSpacing: 16,
            children: [
              _buildMetricCard('Total Vendors', '$totalVendors', Icons.business_center_rounded, const Color(0xFF4F46E5)),
              _buildMetricCard('Active Stores', '$activeVendors', Icons.check_circle_rounded, Colors.green),
              _buildMetricCard('Platform MRR', mrrFormatted, Icons.payments_rounded, const Color(0xFF0F172A)),
              _buildMetricCard('Offline Licenses', '${_licenses.length}', Icons.vpn_key_rounded, Colors.orange),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMetricCard(String title, String value, IconData icon, Color color) {
    return Container(
      width: 220,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: Color(0xFF64748B))),
              Icon(icon, color: color, size: 20),
            ],
          ),
          const SizedBox(height: 12),
          Text(value, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 22, color: color)),
        ],
      ),
    );
  }
}
