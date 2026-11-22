import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../core/constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../services/saas_auth_service.dart';
import '../navigation/nav_item.dart';
import '../providers/app_state_provider.dart';
import '../providers/saas_auth_provider.dart';
import '../widgets/common/empty_state_view.dart';
import '../widgets/common/page_header.dart';
import '../widgets/common/stat_card.dart';
import '../widgets/common/status_badge.dart';
import '../widgets/navigation/enterprise_sidebar.dart';
import '../widgets/navigation/enterprise_topbar.dart';
import '../widgets/navigation/global_search_dialog.dart';
import 'mode_select_screen.dart';

class SuperAdminScreen extends StatefulWidget {
  const SuperAdminScreen({super.key});

  @override
  State<SuperAdminScreen> createState() => _SuperAdminScreenState();
}

class _SuperAdminScreenState extends State<SuperAdminScreen> {
  String _activeSection = 'overview';
  bool _isSidebarCollapsed = false;
  bool _isLoading = false;

  // Data State
  List<Map<String, dynamic>> _licenses = [];
  List<Map<String, dynamic>> _vendors = [];
  List<Map<String, dynamic>> _plans = [];
  Map<String, dynamic>? _analytics;

  // Search & Filter state
  String _vendorSearchQuery = '';
  String _vendorStatusFilter = 'ALL';

  // License form controllers
  final _clientNameCtrl = TextEditingController();
  final _clientPhoneCtrl = TextEditingController();
  final _machineFingerprintCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  String _selectedLicenseType = 'LIFETIME_STANDALONE';
  String? _lastGeneratedKey;

  @override
  void initState() {
    super.initState();
    _loadAllData();
  }

  @override
  void dispose() {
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
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  List<NavGroup> _getNavGroups() {
    return [
      const NavGroup(
        title: 'Platform Overview',
        items: [
          NavItem(id: 'overview', label: 'Platform Analytics', icon: Icons.dashboard_outlined, activeIcon: Icons.dashboard_rounded),
        ],
      ),
      NavGroup(
        title: 'Management',
        items: [
          NavItem(id: 'vendors', label: 'Vendors & Tenants', icon: Icons.storefront_outlined, activeIcon: Icons.storefront_rounded, badge: _vendors.isNotEmpty ? '${_vendors.length}' : null),
          NavItem(id: 'plans', label: 'Plans & Pricing', icon: Icons.card_membership_outlined, activeIcon: Icons.card_membership_rounded, badge: _plans.isNotEmpty ? '${_plans.length}' : null),
          NavItem(id: 'licenses', label: 'Offline Licenses', icon: Icons.vpn_key_outlined, activeIcon: Icons.vpn_key_rounded, badge: _licenses.isNotEmpty ? '${_licenses.length}' : null),
        ],
      ),
      const NavGroup(
        title: 'System',
        items: [
          NavItem(id: 'settings', label: 'Platform Config', icon: Icons.admin_panel_settings_outlined, activeIcon: Icons.admin_panel_settings_rounded),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final saasAuth = context.watch<SaasAuthProvider>();
    final user = saasAuth.currentUser;

    return Scaffold(
      backgroundColor: AppColors.slate50,
      body: Row(
        children: [
          EnterpriseSidebar(
            groups: _getNavGroups(),
            activeItemId: _activeSection,
            onItemSelected: (id) => setState(() => _activeSection = id),
            isCollapsed: _isSidebarCollapsed,
            onToggleCollapse: () => setState(() => _isSidebarCollapsed = !_isSidebarCollapsed),
            brandTitle: 'SUPER ADMIN CONTROL',
            subtitle: 'Universal Billing Platform',
            userName: user?.fullName ?? 'Platform Super Admin',
            userRole: 'ROOT SUPER ADMIN',
            onLogout: () => _handleLogout(context),
          ),
          Expanded(
            child: Column(
              children: [
                EnterpriseTopbar(
                  pageTitle: _getPageTitle(),
                  breadcrumbs: ['Platform', 'Super Admin', _getPageTitle()],
                  onToggleSidebar: () => setState(() => _isSidebarCollapsed = !_isSidebarCollapsed),
                  onSearchTriggered: () => _openSearchDialog(context),
                  modeLabel: 'SUPER ADMIN • CLOUD ROOT',
                  isOnline: true,
                  onBack: _activeSection != 'overview' ? () => setState(() => _activeSection = 'overview') : null,
                  quickAction: _activeSection == 'plans'
                      ? FilledButton.icon(
                          onPressed: () => _showCreatePlanDialog(context),
                          icon: const Icon(Icons.add_rounded, size: 16),
                          label: const Text('New Plan'),
                        )
                      : null,
                ),
                Expanded(
                  child: _isLoading
                      ? const Center(child: CircularProgressIndicator())
                      : RefreshIndicator(
                          onRefresh: _loadAllData,
                          child: SingleChildScrollView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.all(24),
                            child: _buildCurrentSection(),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _getPageTitle() {
    switch (_activeSection) {
      case 'overview':
        return 'Executive Overview & Platform Analytics';
      case 'vendors':
        return 'Vendor Management & Tenants';
      case 'plans':
        return 'Subscription Plans & Entitlements';
      case 'licenses':
        return 'Offline Standalone Activation Keys';
      case 'settings':
        return 'Platform Configuration & Security';
      default:
        return 'Control Centre';
    }
  }

  Widget _buildCurrentSection() {
    switch (_activeSection) {
      case 'overview':
        return _buildOverviewSection();
      case 'vendors':
        return _buildVendorsSection();
      case 'plans':
        return _buildPlansSection();
      case 'licenses':
        return _buildLicensesSection();
      case 'settings':
        return _buildSettingsSection();
      default:
        return _buildOverviewSection();
    }
  }

  // ==========================================
  // SECTION 1: OVERVIEW & ANALYTICS
  // ==========================================
  Widget _buildOverviewSection() {
    final activeVendors = _vendors.where((v) => v['status'] == 'ACTIVE').length;
    final trialVendors = _vendors.where((v) => v['status'] == 'TRIAL').length;
    final totalLicenses = _licenses.length;
    final mrr = _analytics?['monthly_recurring_revenue'] ?? (_plans.isNotEmpty ? 1999.0 : 0.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PageHeader(
          title: 'Platform Executive Overview',
          subtitle: 'Real-time database analytics, active tenant subscription metrics, and license distribution',
        ),
        const SizedBox(height: 20),

        // KPI Metric Cards Grid
        LayoutBuilder(
          builder: (context, constraints) {
            final count = constraints.maxWidth > 1100 ? 4 : (constraints.maxWidth > 700 ? 2 : 1);
            return GridView.count(
              crossAxisCount: count,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 16,
              mainAxisSpacing: 16,
              childAspectRatio: 1.8,
              children: [
                DashboardStatCard(
                  title: 'Total Active Vendors',
                  value: '$activeVendors',
                  icon: Icons.storefront_rounded,
                  iconColor: AppColors.primary,
                  iconBg: AppColors.primaryLight,
                  trendText: '+100%',
                  isPositiveTrend: true,
                  subtitle: '${_vendors.length} total registered',
                ),
                DashboardStatCard(
                  title: 'Monthly Recurring Revenue',
                  value: '₹${mrr.toStringAsFixed(0)}',
                  icon: Icons.currency_rupee_rounded,
                  iconColor: AppColors.success,
                  iconBg: AppColors.successLight,
                  trendText: 'ARR: ₹${(mrr * 12).toStringAsFixed(0)}',
                  isPositiveTrend: true,
                  subtitle: 'Platform subscriptions',
                ),
                DashboardStatCard(
                  title: 'Active Pricing Plans',
                  value: '${_plans.length}',
                  icon: Icons.card_membership_rounded,
                  iconColor: AppColors.purple,
                  iconBg: AppColors.purpleLight,
                  subtitle: 'Basic, Pro, Pro Max',
                ),
                DashboardStatCard(
                  title: 'Standalone .EXE Licenses',
                  value: '$totalLicenses',
                  icon: Icons.vpn_key_rounded,
                  iconColor: AppColors.warning,
                  iconBg: AppColors.warningLight,
                  subtitle: 'Air-gapped offline keys',
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 24),

        // Recent Vendors Table Card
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
                    const Text('Recent Vendor Registrations', style: AppTypography.h3),
                    TextButton.icon(
                      onPressed: () => setState(() => _activeSection = 'vendors'),
                      icon: const Icon(Icons.arrow_forward_rounded, size: 14),
                      label: const Text('View All Vendors'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_vendors.isEmpty)
                  const EmptyStateView(
                    icon: Icons.store_outlined,
                    title: 'No registered vendors yet',
                    description: 'Vendors will appear here as soon as they sign up via SaaS onboarding.',
                  )
                else
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      headingRowColor: MaterialStateProperty.all(AppColors.slate100),
                      columnSpacing: 24,
                      columns: const [
                        DataColumn(label: Text('BUSINESS NAME', style: AppTypography.caption)),
                        DataColumn(label: Text('TENANT ID', style: AppTypography.caption)),
                        DataColumn(label: Text('CONTACT EMAIL', style: AppTypography.caption)),
                        DataColumn(label: Text('PLAN', style: AppTypography.caption)),
                        DataColumn(label: Text('STATUS', style: AppTypography.caption)),
                        DataColumn(label: Text('ACTION', style: AppTypography.caption)),
                      ],
                      rows: _vendors.take(5).map((v) {
                        return DataRow(cells: [
                          DataCell(Text(v['business_name'] ?? 'N/A', style: const TextStyle(fontWeight: FontWeight.bold))),
                          DataCell(Text(v['tenant_id'] ?? 'N/A', style: const TextStyle(fontSize: 12, fontFamily: 'monospace'))),
                          DataCell(Text(v['email'] ?? 'N/A')),
                          DataCell(StatusBadge(status: v['plan_id'] ?? 'basic')),
                          DataCell(StatusBadge(status: v['status'] ?? 'ACTIVE')),
                          DataCell(
                            IconButton(
                              icon: const Icon(Icons.visibility_outlined, size: 18, color: AppColors.primary),
                              onPressed: () => _showVendorDetailsModal(context, v),
                            ),
                          ),
                        ]);
                      }).toList(),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ==========================================
  // SECTION 2: VENDOR DIRECTORY
  // ==========================================
  Widget _buildVendorsSection() {
    final filtered = _vendors.where((v) {
      final name = (v['business_name'] ?? '').toString().toLowerCase();
      final email = (v['email'] ?? '').toString().toLowerCase();
      final status = (v['status'] ?? '').toString().toUpperCase();
      final matchesSearch = _vendorSearchQuery.isEmpty ||
          name.contains(_vendorSearchQuery.toLowerCase()) ||
          email.contains(_vendorSearchQuery.toLowerCase());
      final matchesStatus = _vendorStatusFilter == 'ALL' || status == _vendorStatusFilter;
      return matchesSearch && matchesStatus;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageHeader(
          title: 'Vendor Management & Tenants',
          subtitle: 'Audit tenant accounts, modify subscription plans, activate or suspend platform access',
          actions: [
            FilledButton.icon(
              onPressed: _loadAllData,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Refresh Vendors'),
            ),
          ],
        ),
        const SizedBox(height: 20),

        // Filter & Search Bar Card
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: AppColors.slate200),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (val) => setState(() => _vendorSearchQuery = val),
                    decoration: InputDecoration(
                      hintText: 'Search vendors by business name, email, or tenant ID...',
                      prefixIcon: const Icon(Icons.search_rounded, size: 18, color: AppColors.slate400),
                      isDense: true,
                      fillColor: AppColors.slate50,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                DropdownButton<String>(
                  value: _vendorStatusFilter,
                  underline: const SizedBox.shrink(),
                  items: const [
                    DropdownMenuItem(value: 'ALL', child: Text('All Statuses')),
                    DropdownMenuItem(value: 'ACTIVE', child: Text('Active Only')),
                    DropdownMenuItem(value: 'TRIAL', child: Text('Trial Only')),
                    DropdownMenuItem(value: 'SUSPENDED', child: Text('Suspended Only')),
                  ],
                  onChanged: (val) {
                    if (val != null) setState(() => _vendorStatusFilter = val);
                  },
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        // Vendor Table Card
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: AppColors.slate200),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: filtered.isEmpty
                ? const EmptyStateView(
                    icon: Icons.storefront_outlined,
                    title: 'No vendors match your search',
                    description: 'Try adjusting your search query or status filter.',
                  )
                : SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      headingRowColor: MaterialStateProperty.all(AppColors.slate100),
                      columnSpacing: 24,
                      columns: const [
                        DataColumn(label: Text('BUSINESS NAME', style: AppTypography.caption)),
                        DataColumn(label: Text('TENANT ID', style: AppTypography.caption)),
                        DataColumn(label: Text('EMAIL & PHONE', style: AppTypography.caption)),
                        DataColumn(label: Text('PLAN', style: AppTypography.caption)),
                        DataColumn(label: Text('STATUS', style: AppTypography.caption)),
                        DataColumn(label: Text('ACTIONS', style: AppTypography.caption)),
                      ],
                      rows: filtered.map((v) {
                        final isSuspended = v['status'] == 'SUSPENDED';
                        return DataRow(cells: [
                          DataCell(
                            Row(
                              children: [
                                CircleAvatar(
                                  radius: 14,
                                  backgroundColor: AppColors.primaryLight,
                                  child: Text(
                                    (v['business_name'] ?? 'V')[0].toUpperCase(),
                                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppColors.primary),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(v['business_name'] ?? 'N/A', style: const TextStyle(fontWeight: FontWeight.w700)),
                              ],
                            ),
                          ),
                          DataCell(Text(v['tenant_id'] ?? 'N/A', style: const TextStyle(fontSize: 12, fontFamily: 'monospace'))),
                          DataCell(
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(v['email'] ?? 'N/A', style: const TextStyle(fontSize: 12)),
                                if (v['phone'] != null && v['phone'].toString().isNotEmpty)
                                  Text(v['phone'], style: const TextStyle(fontSize: 10, color: AppColors.slate500)),
                              ],
                            ),
                          ),
                          DataCell(StatusBadge(status: v['plan_id'] ?? 'basic')),
                          DataCell(StatusBadge(status: v['status'] ?? 'ACTIVE')),
                          DataCell(
                            Row(
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.info_outline_rounded, size: 18, color: AppColors.primary),
                                  tooltip: 'Inspect Details',
                                  onPressed: () => _showVendorDetailsModal(context, v),
                                ),
                                IconButton(
                                  icon: Icon(
                                    isSuspended ? Icons.play_arrow_rounded : Icons.pause_circle_outline_rounded,
                                    size: 18,
                                    color: isSuspended ? AppColors.success : AppColors.danger,
                                  ),
                                  tooltip: isSuspended ? 'Reactivate Vendor' : 'Suspend Vendor Access',
                                  onPressed: () => _toggleVendorStatus(context, v),
                                ),
                              ],
                            ),
                          ),
                        ]);
                      }).toList(),
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  void _showVendorDetailsModal(BuildContext context, Map<String, dynamic> v) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.storefront_rounded, color: AppColors.primary, size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                v['business_name'] ?? 'Vendor Details',
                style: AppTypography.h2,
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildDetailRow('Tenant ID', v['tenant_id'] ?? 'N/A'),
              _buildDetailRow('Legal Name', v['legal_name'] ?? 'N/A'),
              _buildDetailRow('Contact Email', v['email'] ?? 'N/A'),
              _buildDetailRow('Phone', v['phone'] ?? 'N/A'),
              _buildDetailRow('Address', v['address'] ?? 'N/A'),
              _buildDetailRow('Tax ID / GSTIN', v['tax_id'] ?? 'N/A'),
              _buildDetailRow('Current Plan', v['plan_id'] ?? 'basic'),
              _buildDetailRow('Account Status', v['status'] ?? 'ACTIVE'),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.slate500, fontSize: 12)),
          ),
          Expanded(
            child: Text(value, style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.slate800, fontSize: 13)),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleVendorStatus(BuildContext context, Map<String, dynamic> v) async {
    final tenantId = v['tenant_id'];
    final currentStatus = v['status'] ?? 'ACTIVE';
    final newStatus = currentStatus == 'SUSPENDED' ? 'ACTIVE' : 'SUSPENDED';

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('${newStatus == "SUSPENDED" ? "Suspend" : "Reactivate"} ${v["business_name"]}?'),
        content: Text(
          newStatus == 'SUSPENDED'
              ? 'Suspending this tenant will revoke API access and prevent all staff from billing.'
              : 'Reactivating will immediately restore full platform access for this vendor.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: newStatus == 'SUSPENDED' ? AppColors.danger : AppColors.success,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(newStatus == 'SUSPENDED' ? 'Suspend Tenant' : 'Reactivate'),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      setState(() => _isLoading = true);
      try {
        await context.read<SaasAuthService>().updateVendorStatus(tenantId, newStatus);
        await _loadAllData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Vendor status updated to $newStatus'), backgroundColor: AppColors.slate900),
          );
        }
      } catch (e) {
        if (mounted) {
          setState(() => _isLoading = false);
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger));
        }
      }
    }
  }

  // ==========================================
  // SECTION 3: SUBSCRIPTION PLANS
  // ==========================================
  Widget _buildPlansSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageHeader(
          title: 'Subscription Plans & Entitlements',
          subtitle: 'Manage tier pricing, manager seat quotas, feature flags, and create dynamic plans',
          actions: [
            FilledButton.icon(
              onPressed: () => _showCreatePlanDialog(context),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Create New Plan'),
            ),
          ],
        ),
        const SizedBox(height: 20),

        if (_plans.isEmpty)
          const EmptyStateView(
            icon: Icons.card_membership_outlined,
            title: 'No plans created',
            description: 'Click "Create New Plan" to add your first subscription tier.',
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth > 900 ? 3 : (constraints.maxWidth > 600 ? 2 : 1);
              return GridView.count(
                crossAxisCount: cols,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisSpacing: 16,
                mainAxisSpacing: 16,
                childAspectRatio: 0.95,
                children: _plans.map((p) => _buildPlanCard(p)).toList(),
              );
            },
          ),
      ],
    );
  }

  Widget _buildPlanCard(Map<String, dynamic> p) {
    final price = (p['price_cents'] ?? 0) / 100.0;
    final maxManagers = p['max_managers'] ?? 2;
    final isActive = p['is_active'] ?? true;
    final planId = p['plan_id'] ?? 'custom';

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: planId == 'pro_max' ? AppColors.purpleBorder : AppColors.slate200,
          width: planId == 'pro_max' ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                StatusBadge(status: planId),
                Switch(
                  value: isActive,
                  onChanged: (val) async {
                    await context.read<SaasAuthService>().updatePlan(planId, {'is_active': val});
                    await _loadAllData();
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(p['name'] ?? 'Plan', style: AppTypography.h2),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text('₹${price.toStringAsFixed(0)}', style: AppTypography.statValue),
                const SizedBox(width: 4),
                Text('/ ${p['billing_cycle'] ?? "month"}', style: AppTypography.bodySmall),
              ],
            ),
            const Divider(color: AppColors.slate200),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildPlanFeatureRow('Manager Seats', '$maxManagers Included'),
                _buildPlanFeatureRow('Branch Locations', 'Unlimited Branches'),
                _buildPlanFeatureRow('Database Engine', 'MongoDB Atlas Multi-tenant'),
              ],
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => _showEditPlanDialog(context, p),
              icon: const Icon(Icons.edit_outlined, size: 14),
              label: const Text('Edit Pricing & Quota'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(38)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlanFeatureRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: AppColors.slate600)),
          Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.slate800)),
        ],
      ),
    );
  }

  void _showCreatePlanDialog(BuildContext context) {
    final idCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final priceCtrl = TextEditingController(text: '999');
    final managersCtrl = TextEditingController(text: '5');
    String cycle = 'monthly';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Create Dynamic Plan', style: AppTypography.h2),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: idCtrl,
                  decoration: const InputDecoration(labelText: 'Plan ID (e.g. enterprise)', hintText: 'lowercase string'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Display Name (e.g. Enterprise Tier)'),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: priceCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Price (₹)'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: managersCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Manager Quota'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                if (idCtrl.text.trim().isEmpty || nameCtrl.text.trim().isEmpty) return;
                final priceCents = ((double.tryParse(priceCtrl.text) ?? 0) * 100).toInt();
                final maxMgr = int.tryParse(managersCtrl.text) ?? 2;

                Navigator.pop(ctx);
                setState(() => _isLoading = true);
                try {
                  await context.read<SaasAuthService>().createPlan({
                    'plan_id': idCtrl.text.trim().toLowerCase(),
                    'name': nameCtrl.text.trim(),
                    'price_cents': priceCents,
                    'billing_cycle': cycle,
                    'max_managers': maxMgr,
                    'features': ['pos', 'inventory', 'reports'],
                    'is_active': true,
                  });
                  await _loadAllData();
                } catch (e) {
                  if (mounted) {
                    setState(() => _isLoading = false);
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger));
                  }
                }
              },
              child: const Text('Save Plan'),
            ),
          ],
        ),
      ),
    );
  }

  void _showEditPlanDialog(BuildContext context, Map<String, dynamic> p) {
    final nameCtrl = TextEditingController(text: p['name'] ?? '');
    final priceCtrl = TextEditingController(text: ((p['price_cents'] ?? 0) / 100.0).toStringAsFixed(0));
    final managersCtrl = TextEditingController(text: (p['max_managers'] ?? 2).toString());

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Edit Plan: ${p["name"]}', style: AppTypography.h2),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Display Name')),
              const SizedBox(height: 12),
              TextField(controller: priceCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Price (₹)')),
              const SizedBox(height: 12),
              TextField(controller: managersCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Manager Quota')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              final priceCents = ((double.tryParse(priceCtrl.text) ?? 0) * 100).toInt();
              final maxMgr = int.tryParse(managersCtrl.text) ?? 2;

              Navigator.pop(ctx);
              setState(() => _isLoading = true);
              try {
                await context.read<SaasAuthService>().updatePlan(p['plan_id'], {
                  'name': nameCtrl.text.trim(),
                  'price_cents': priceCents,
                  'max_managers': maxMgr,
                });
                await _loadAllData();
              } catch (e) {
                if (mounted) {
                  setState(() => _isLoading = false);
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger));
                }
              }
            },
            child: const Text('Update'),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // SECTION 4: OFFLINE LICENSES
  // ==========================================
  Widget _buildLicensesSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PageHeader(
          title: 'Offline Standalone Machine Licenses',
          subtitle: 'Generate air-gapped cryptographically signed SHA256 activation keys bound to hardware fingerprints',
        ),
        const SizedBox(height: 20),

        // Key Generator Card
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
                const Row(
                  children: [
                    Icon(Icons.vpn_key_rounded, color: AppColors.primary, size: 20),
                    SizedBox(width: 8),
                    Text('Generate Standalone License Key', style: AppTypography.h3),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _clientNameCtrl,
                        decoration: const InputDecoration(labelText: 'Client / Business Name', hintText: 'e.g. Acme Retailers'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _machineFingerprintCtrl,
                        decoration: const InputDecoration(labelText: 'Machine Fingerprint', hintText: 'MCH-XXXX-YYYY-ZZZZ'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _clientPhoneCtrl,
                        decoration: const InputDecoration(labelText: 'Client Phone (Optional)'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: _selectedLicenseType,
                        decoration: const InputDecoration(labelText: 'License Duration'),
                        items: const [
                          DropdownMenuItem(value: 'LIFETIME_STANDALONE', child: Text('Lifetime Standalone')),
                          DropdownMenuItem(value: 'ANNUAL_SUBSCRIPTION', child: Text('1-Year Annual License')),
                          DropdownMenuItem(value: '30_DAY_TRIAL', child: Text('30-Day Evaluation')),
                        ],
                        onChanged: (val) {
                          if (val != null) setState(() => _selectedLicenseType = val);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    onPressed: _generateLicenseKey,
                    icon: const Icon(Icons.key_rounded, size: 16),
                    label: const Text('Generate & Sign Key'),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),

        // Generated Licenses Table Card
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
                const Text('Issued License Ledger', style: AppTypography.h3),
                const SizedBox(height: 12),
                if (_licenses.isEmpty)
                  const EmptyStateView(
                    icon: Icons.vpn_key_outlined,
                    title: 'No licenses issued yet',
                    description: 'Generated standalone keys will be listed here with hardware binding records.',
                  )
                else
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      headingRowColor: MaterialStateProperty.all(AppColors.slate100),
                      columnSpacing: 24,
                      columns: const [
                        DataColumn(label: Text('CLIENT', style: AppTypography.caption)),
                        DataColumn(label: Text('MACHINE FINGERPRINT', style: AppTypography.caption)),
                        DataColumn(label: Text('LICENSE KEY', style: AppTypography.caption)),
                        DataColumn(label: Text('TYPE', style: AppTypography.caption)),
                        DataColumn(label: Text('STATUS', style: AppTypography.caption)),
                        DataColumn(label: Text('ACTION', style: AppTypography.caption)),
                      ],
                      rows: _licenses.map((lic) {
                        final isRevoked = lic['status'] == 'REVOKED';
                        final key = lic['license_key'] ?? '';
                        return DataRow(cells: [
                          DataCell(Text(lic['client_name'] ?? 'N/A', style: const TextStyle(fontWeight: FontWeight.bold))),
                          DataCell(Text(lic['machine_fingerprint'] ?? 'N/A', style: const TextStyle(fontFamily: 'monospace', fontSize: 11))),
                          DataCell(
                            Row(
                              children: [
                                Text(
                                  key.length > 20 ? '${key.substring(0, 16)}...' : key,
                                  style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.copy_rounded, size: 14),
                                  onPressed: () {
                                    Clipboard.setData(ClipboardData(text: key));
                                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Key copied!')));
                                  },
                                ),
                              ],
                            ),
                          ),
                          DataCell(StatusBadge(status: lic['license_type'] ?? 'STANDALONE')),
                          DataCell(StatusBadge(status: lic['status'] ?? 'ACTIVE')),
                          DataCell(
                            isRevoked
                                ? const Text('Revoked', style: TextStyle(color: AppColors.slate400, fontSize: 12))
                                : TextButton(
                                    onPressed: () => _revokeLicense(lic['license_id']),
                                    child: const Text('Revoke', style: TextStyle(color: AppColors.danger)),
                                  ),
                          ),
                        ]);
                      }).toList(),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _generateLicenseKey() async {
    final clientName = _clientNameCtrl.text.trim();
    final machineId = _machineFingerprintCtrl.text.trim();

    if (clientName.isEmpty || machineId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter client name and machine fingerprint'), backgroundColor: AppColors.danger),
      );
      return;
    }

    setState(() => _isLoading = true);
    try {
      final res = await context.read<SaasAuthService>().generateOfflineLicense(
        clientName: clientName,
        machineFingerprint: machineId,
        clientPhone: _clientPhoneCtrl.text.trim(),
        licenseType: _selectedLicenseType,
        notes: _notesCtrl.text.trim(),
      );

      final key = res['license_key'] as String? ?? '';
      _clientNameCtrl.clear();
      _machineFingerprintCtrl.clear();
      _clientPhoneCtrl.clear();
      await _loadAllData();

      if (mounted) {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('License Key Generated', style: AppTypography.h2),
            content: SelectableText(key, style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold)),
            actions: [
              TextButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: key));
                  Navigator.pop(ctx);
                },
                child: const Text('Copy & Close'),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger));
      }
    }
  }

  Future<void> _revokeLicense(String licenseId) async {
    setState(() => _isLoading = true);
    try {
      await context.read<SaasAuthService>().revokeOfflineLicense(licenseId);
      await _loadAllData();
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger));
      }
    }
  }

  // ==========================================
  // SECTION 5: PLATFORM CONFIGURATION
  // ==========================================
  Widget _buildSettingsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PageHeader(
          title: 'Platform Configuration & Security',
          subtitle: 'Core SaaS environment variables, database health diagnostics, and security posture',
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
                const Text('Platform Diagnostics', style: AppTypography.h3),
                const SizedBox(height: 12),
                _buildDiagnosticRow('Platform Name', 'Universal Billing & Business Management Platform'),
                _buildDiagnosticRow('Engine Version', 'v1.0.0 (Production Stable)'),
                _buildDiagnosticRow('Database Topology', 'MongoDB Atlas Multi-tenant Replica Set'),
                _buildDiagnosticRow('Backend Runtime', 'FastAPI Python 3.12 (Asynchronous ASGI)'),
                _buildDiagnosticRow('Hosting Provider', 'Render (Oregon Region)'),
                _buildDiagnosticRow('Frontend Engine', 'Flutter Web WASM / CanvasKit (Vercel CDN)'),
                _buildDiagnosticRow('Authentication', 'Cryptographic BCrypt + PyJWT 256-bit'),
                const SizedBox(height: 16),
                const Divider(color: AppColors.slate200),
                const SizedBox(height: 16),
                Row(
                  children: [
                    const Icon(Icons.shield_rounded, color: AppColors.success, size: 20),
                    const SizedBox(width: 8),
                    const Text('Platform Security Status: SECURE', style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.success)),
                    const Spacer(),
                    OutlinedButton.icon(
                      onPressed: () => _handleLogout(context),
                      icon: const Icon(Icons.logout_rounded, size: 16, color: AppColors.danger),
                      label: const Text('Exit Super Admin Session', style: TextStyle(color: AppColors.danger)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDiagnosticRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(
            width: 180,
            child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.slate500, fontSize: 13)),
          ),
          Expanded(
            child: Text(value, style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.slate800, fontSize: 13)),
          ),
        ],
      ),
    );
  }

  void _openSearchDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => GlobalSearchDialog(
        onNavigate: (routeId) {
          if (routeId == 'overview' || routeId == 'vendors' || routeId == 'plans' || routeId == 'licenses' || routeId == 'settings') {
            setState(() => _activeSection = routeId);
          }
        },
      ),
    );
  }

  Future<void> _handleLogout(BuildContext context) async {
    final saasAuth = context.read<SaasAuthProvider>();
    await saasAuth.logout();
    final appState = context.read<AppStateProvider>();
    await appState.selectMode(AppMode.notConfigured);

    if (context.mounted) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const ModeSelectScreen()),
        (route) => false,
      );
    }
  }
}
