import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../core/constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../services/saas_auth_service.dart';
import '../../services/web_kv_storage.dart';
import '../navigation/nav_item.dart';
import '../providers/app_state_provider.dart';
import '../providers/saas_auth_provider.dart';
import '../widgets/common/billing_skeleton_loader.dart';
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
  static const _validSections = {
    'overview',
    'vendors',
    'plans',
    'features',
    'overrides',
    'licenses',
    'devices',
    'audit',
    'settings',
  };

  String _activeSection = 'overview';
  bool _isSidebarCollapsed = false;
  bool _isLoading = false;

  // Data State
  List<Map<String, dynamic>> _licenses = [];
  List<Map<String, dynamic>> _vendors = [];
  List<Map<String, dynamic>> _plans = [];
  List<Map<String, dynamic>> _features = [];
  List<Map<String, dynamic>> _auditLogs = [];
  List<Map<String, dynamic>> _platformDevices = [];
  Map<String, dynamic>? _analytics;

  // Overrides state
  String? _selectedVendorForOverride;
  List<Map<String, dynamic>> _vendorOverrides = [];
  Map<String, dynamic>? _vendorEntitlements;
  bool _isLoadingOverrides = false;

  // Search & Filter state
  String _vendorSearchQuery = '';
  String _vendorStatusFilter = 'ALL';
  String _featureSearchQuery = '';
  String _featureModuleFilter = 'ALL';
  String _featureStatusFilter = 'ALL';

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
    final hashSec = getUrlHashSection();
    final savedSec = (hashSec != null && _validSections.contains(hashSec))
        ? hashSec
        : readWebKv('ub_admin_section');
    if (savedSec != null && _validSections.contains(savedSec)) {
      _activeSection = savedSec;
    }
    _loadAllData();
  }

  void _selectSection(String id) {
    setState(() => _activeSection = id);
    writeWebKv('ub_admin_section', id);
    setUrlHashSection(id);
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
        authService.listFeatures().catchError((_) => <Map<String, dynamic>>[]),
        authService.listAuditLogs().catchError((_) => <Map<String, dynamic>>[]),
        authService.listPlatformDevices().catchError((_) => <Map<String, dynamic>>[]),
      ]);

      if (mounted) {
        setState(() {
          _licenses = futures[0] as List<Map<String, dynamic>>;
          _vendors = futures[1] as List<Map<String, dynamic>>;
          _plans = futures[2] as List<Map<String, dynamic>>;
          _analytics = futures[3] as Map<String, dynamic>;
          _features = futures[4] as List<Map<String, dynamic>>;
          _auditLogs = futures[5] as List<Map<String, dynamic>>;
          _platformDevices = futures[6] as List<Map<String, dynamic>>;
          if (_selectedVendorForOverride == null && _vendors.isNotEmpty) {
            _selectedVendorForOverride = _vendors.first['tenant_id'] as String?;
          }
          _isLoading = false;
        });

        if (_selectedVendorForOverride != null) {
          _loadTenantOverrides(_selectedVendorForOverride!);
        }
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _loadTenantOverrides(String tenantId) async {
    setState(() => _isLoadingOverrides = true);
    final authService = context.read<SaasAuthService>();
    try {
      final overrides = await authService.listCustomerOverrides(tenantId).catchError((_) => <Map<String, dynamic>>[]);
      final entitlements = await authService.getTenantEntitlementsSummary(tenantId).catchError((_) => <String, dynamic>{});
      if (mounted) {
        setState(() {
          _vendorOverrides = overrides;
          _vendorEntitlements = entitlements;
          _isLoadingOverrides = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingOverrides = false);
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
          NavItem(id: 'features', label: 'Feature Management', icon: Icons.featured_play_list_outlined, activeIcon: Icons.featured_play_list_rounded, badge: _features.isNotEmpty ? '${_features.length}' : null),
          NavItem(id: 'overrides', label: 'Customer Overrides', icon: Icons.tune_rounded, activeIcon: Icons.tune_rounded),
          NavItem(id: 'licenses', label: 'Offline Licenses', icon: Icons.vpn_key_outlined, activeIcon: Icons.vpn_key_rounded, badge: _licenses.isNotEmpty ? '${_licenses.length}' : null),
          NavItem(id: 'devices', label: 'Device Security', icon: Icons.devices_rounded, activeIcon: Icons.devices_rounded, badge: _platformDevices.isNotEmpty ? '${_platformDevices.length}' : null),
        ],
      ),
      NavGroup(
        title: 'System & Audit',
        items: [
          NavItem(id: 'audit', label: 'Audit Logs', icon: Icons.history_edu_outlined, activeIcon: Icons.history_edu_rounded),
          NavItem(id: 'settings', label: 'Platform Config', icon: Icons.admin_panel_settings_outlined, activeIcon: Icons.admin_panel_settings_rounded),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final saasAuth = context.watch<SaasAuthProvider>();
    final user = saasAuth.currentUser;

    final navGroups = _getNavGroups();

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 900;

        return Scaffold(
          backgroundColor: AppColors.slate50,
          drawer: isDesktop
              ? null
              : Drawer(
                  backgroundColor: AppColors.slate900,
                  child: EnterpriseSidebar(
                    groups: navGroups,
                    activeItemId: _activeSection,
                    onItemSelected: (id) {
                      _selectSection(id);
                      Navigator.pop(context);
                    },
                    isCollapsed: false,
                    onToggleCollapse: () {},
                    brandTitle: 'SUPER ADMIN CONTROL',
                    subtitle: 'Universal Billing Platform',
                    userName: user?.fullName ?? 'Platform Super Admin',
                    userRole: 'ROOT SUPER ADMIN',
                    onLogout: () => _handleLogout(context),
                  ),
                ),
          body: Row(
            children: [
              if (isDesktop)
                EnterpriseSidebar(
                  groups: navGroups,
                  activeItemId: _activeSection,
                  onItemSelected: (id) => _selectSection(id),
                  isCollapsed: _isSidebarCollapsed,
                  onToggleCollapse: () => setState(() => _isSidebarCollapsed = !_isSidebarCollapsed),
                  brandTitle: 'SUPER ADMIN CONTROL',
                  subtitle: 'Universal Billing Platform',
                  userName: user?.fullName ?? 'Platform Super Admin',
                  userRole: 'ROOT SUPER ADMIN',
                  onLogout: () => _handleLogout(context),
                ),
              Expanded(
                child: Builder(
                  builder: (scaffoldCtx) {
                    return Column(
                      children: [
                        EnterpriseTopbar(
                          pageTitle: _getPageTitle(),
                          breadcrumbs: ['Platform', _getPageTitle()],
                          onToggleSidebar: () {
                            if (isDesktop) {
                              setState(() => _isSidebarCollapsed = !_isSidebarCollapsed);
                            } else {
                              Scaffold.of(scaffoldCtx).openDrawer();
                            }
                          },
                          onSearchTriggered: () => _openSearchDialog(context),
                          modeLabel: 'SUPER ADMIN • CLOUD ROOT',
                          isOnline: true,
                          onBack: _activeSection != 'overview' ? () => _selectSection('overview') : null,
                          quickAction: _activeSection == 'plans'
                              ? FilledButton.icon(
                                  onPressed: () => _showCreatePlanDialog(context),
                                  icon: const Icon(Icons.add_rounded, size: 16),
                                  label: const Text('New Plan'),
                                )
                              : _activeSection == 'features'
                                  ? FilledButton.icon(
                                      onPressed: () => _showCreateFeatureDialog(context),
                                      icon: const Icon(Icons.add_rounded, size: 16),
                                      label: const Text('New Feature'),
                                    )
                                  : _activeSection == 'overrides'
                                      ? FilledButton.icon(
                                          onPressed: () => _showAddOverrideDialog(context),
                                          icon: const Icon(Icons.add_rounded, size: 16),
                                          label: const Text('Grant Override'),
                                        )
                                      : null,
                        ),
                        Expanded(
                          child: _isLoading
                              ? const BillingSkeletonLoader(
                                  mode: SkeletonLayoutMode.dashboard,
                                  label: 'Loading Platform Data...',
                                )
                              : RefreshIndicator(
                                  onRefresh: _loadAllData,
                                  child: SingleChildScrollView(
                                    physics: const AlwaysScrollableScrollPhysics(),
                                    padding: EdgeInsets.all(isDesktop ? 24 : 16),
                                    child: _buildCurrentSection(),
                                  ),
                                ),
                        ),
                      ],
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

  String _getPageTitle() {
    switch (_activeSection) {
      case 'overview':
        return 'Executive Overview & Platform Analytics';
      case 'vendors':
        return 'Vendor Management & Tenants';
      case 'plans':
        return 'Subscription Plans & Entitlements';
      case 'features':
        return 'Platform Feature Management';
      case 'overrides':
        return 'Customer Feature Overrides & Limits';
      case 'licenses':
        return 'Offline Standalone Activation Keys';
      case 'devices':
        return 'Device Security & Terminal Quotas';
      case 'audit':
        return 'Platform Audit Trail & Security Events';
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
      case 'features':
        return _buildFeaturesSection();
      case 'overrides':
        return _buildCustomerOverridesSection();
      case 'licenses':
        return _buildLicensesSection();
      case 'devices':
        return _buildDevicesSection();
      case 'audit':
        return _buildAuditLogsSection();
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
    final pendingVendors = _vendors.where((v) => (v['status'] ?? '').toString().toUpperCase() == 'PENDING_APPROVAL').length;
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
        if (pendingVendors > 0) ...[
          _buildPendingApprovalBanner(pendingVendors),
          const SizedBox(height: 16),
        ],

        // KPI Metric Cards Grid
        LayoutBuilder(
          builder: (context, constraints) {
            final count = constraints.maxWidth > 1100 ? 4 : (constraints.maxWidth > 700 ? 2 : 1);
            return GridView(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: count,
                crossAxisSpacing: 16,
                mainAxisSpacing: 16,
                mainAxisExtent: 156,
              ),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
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
                      onPressed: () => _selectSection('vendors'),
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
            OutlinedButton.icon(
              onPressed: _loadAllData,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Refresh Vendors'),
            ),
            FilledButton.icon(
              onPressed: () => _showAddVendorDialog(context),
              icon: const Icon(Icons.add_business_rounded, size: 16),
              label: const Text('Add Vendor'),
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
            child: LayoutBuilder(
              builder: (context, filterConstraints) {
                final isNarrow = filterConstraints.maxWidth < 600;

                final searchField = TextField(
                  onChanged: (val) => setState(() => _vendorSearchQuery = val),
                  decoration: InputDecoration(
                    hintText: 'Search vendors by business name, email, or tenant ID...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 18, color: AppColors.slate400),
                    isDense: true,
                    fillColor: AppColors.slate50,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                  ),
                );

                final statusDropdown = DropdownButton<String>(
                  value: _vendorStatusFilter,
                  underline: const SizedBox.shrink(),
                  items: const [
                    DropdownMenuItem(value: 'ALL', child: Text('All Statuses')),
                    DropdownMenuItem(value: 'PENDING_APPROVAL', child: Text('Pending Approval')),
                    DropdownMenuItem(value: 'ACTIVE', child: Text('Active Only')),
                    DropdownMenuItem(value: 'TRIAL', child: Text('Trial Only')),
                    DropdownMenuItem(value: 'REJECTED', child: Text('Rejected Only')),
                    DropdownMenuItem(value: 'SUSPENDED', child: Text('Suspended Only')),
                  ],
                  onChanged: (val) {
                    if (val != null) setState(() => _vendorStatusFilter = val);
                  },
                );

                if (isNarrow) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      searchField,
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Status Filter:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.slate600)),
                          statusDropdown,
                        ],
                      ),
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(child: searchField),
                    const SizedBox(width: 16),
                    statusDropdown,
                  ],
                );
              },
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
                        final vendorStatus = (v['status'] ?? 'ACTIVE').toString().toUpperCase();
                        final isSuspended = vendorStatus == 'SUSPENDED';
                        final isPending = vendorStatus == 'PENDING_APPROVAL';
                        final isRejected = vendorStatus == 'REJECTED';
                        return DataRow(cells: [
                          DataCell(
                            Row(
                              children: [
                                CircleAvatar(
                                  radius: 14,
                                  backgroundColor: isPending ? AppColors.warningLight : AppColors.primaryLight,
                                  child: Text(
                                    (v['business_name'] ?? 'V')[0].toUpperCase(),
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: isPending ? AppColors.warning : AppColors.primary,
                                    ),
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
                          DataCell(StatusBadge(
                            status: vendorStatus,
                            label: isPending ? 'PENDING APPROVAL' : null,
                          )),
                          DataCell(
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (isPending || isRejected)
                                  IconButton(
                                    icon: const Icon(Icons.check_circle_rounded, size: 19, color: AppColors.success),
                                    tooltip: 'Approve Vendor Access',
                                    onPressed: () => _approveVendor(context, v),
                                  ),
                                if (isPending)
                                  IconButton(
                                    icon: const Icon(Icons.cancel_rounded, size: 19, color: AppColors.danger),
                                    tooltip: 'Reject Registration',
                                    onPressed: () => _rejectVendor(context, v),
                                  ),
                                IconButton(
                                  icon: const Icon(Icons.info_outline_rounded, size: 18, color: AppColors.primary),
                                  tooltip: 'Inspect Details',
                                  onPressed: () => _showVendorDetailsModal(context, v),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined, size: 18, color: AppColors.slate700),
                                  tooltip: 'Edit Vendor Profile & Users',
                                  onPressed: () => _showEditVendorDialog(context, v),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.lock_reset_rounded, size: 18, color: AppColors.warning),
                                  tooltip: 'Reset Vendor Password',
                                  onPressed: () => _showResetVendorPasswordDialog(context, v),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.tune_rounded, size: 18, color: AppColors.purple),
                                  tooltip: 'Configure Entitlements & Overrides',
                                  onPressed: () {
                                    setState(() {
                                      _selectedVendorForOverride = v['tenant_id'];
                                      _activeSection = 'overrides';
                                    });
                                    _loadTenantOverrides(v['tenant_id']);
                                  },
                                ),
                                if (!isPending)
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
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _showResetVendorPasswordDialog(context, v);
            },
            child: const Text('Reset Password'),
          ),
          OutlinedButton(
            onPressed: () {
              Navigator.pop(ctx);
              _showEditVendorDialog(context, v);
            },
            child: const Text('Edit Profile'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  void _showEditVendorDialog(BuildContext context, Map<String, dynamic> v) {
    final tenantId = (v['tenant_id'] ?? '').toString();
    final bizCtrl = TextEditingController(text: (v['business_name'] ?? '').toString());
    final legalCtrl = TextEditingController(text: (v['legal_name'] ?? '').toString());
    final emailCtrl = TextEditingController(text: (v['email'] ?? '').toString());
    final phoneCtrl = TextEditingController(text: (v['phone'] ?? '').toString());
    final addrCtrl = TextEditingController(text: (v['address'] ?? '').toString());
    final taxCtrl = TextEditingController(text: (v['tax_id'] ?? '').toString());
    String selectedPlan = (v['plan_id'] ?? 'basic').toString();
    String selectedStatus = (v['status'] ?? 'ACTIVE').toString().toUpperCase();
    String selectedIndustry = (v['industry_type'] ?? 'general').toString();

    final planIds = _plans.map((p) => (p['plan_id'] ?? '').toString()).where((id) => id.isNotEmpty).toList();
    if (!planIds.contains(selectedPlan)) {
      planIds.insert(0, selectedPlan);
    }

    bool saving = false;
    bool loadingUsers = true;
    List<Map<String, dynamic>> vendorUsers = [];
    bool initialized = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          if (!initialized) {
            initialized = true;
            context.read<SaasAuthService>().listVendorUsers(tenantId).then((users) {
              if (ctx.mounted) {
                setModalState(() {
                  vendorUsers = users;
                  loadingUsers = false;
                });
              }
            }).catchError((_) {
              if (ctx.mounted) {
                setModalState(() => loadingUsers = false);
              }
            });
          }

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.edit_note_rounded, color: AppColors.primary, size: 24),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Edit Vendor: ${v['business_name'] ?? tenantId}',
                    style: AppTypography.h2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 580,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Business Profile & Subscription', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: AppColors.slate800)),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: bizCtrl,
                            decoration: const InputDecoration(labelText: 'Business Name *', isDense: true),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: legalCtrl,
                            decoration: const InputDecoration(labelText: 'Legal Name', isDense: true),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: emailCtrl,
                            decoration: const InputDecoration(labelText: 'Contact Email *', isDense: true),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: phoneCtrl,
                            decoration: const InputDecoration(labelText: 'Phone', isDense: true),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: addrCtrl,
                      decoration: const InputDecoration(labelText: 'Business Address', isDense: true),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: taxCtrl,
                            decoration: const InputDecoration(labelText: 'Tax ID / GSTIN', isDense: true),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: ['general', 'retail', 'grocery', 'pharmacy', 'electronics', 'fashion', 'restaurant', 'wholesale']
                                    .contains(selectedIndustry)
                                ? selectedIndustry
                                : 'general',
                            decoration: const InputDecoration(labelText: 'Industry Type', isDense: true),
                            items: const [
                              DropdownMenuItem(value: 'general', child: Text('General')),
                              DropdownMenuItem(value: 'retail', child: Text('Retail')),
                              DropdownMenuItem(value: 'grocery', child: Text('Grocery / Supermarket')),
                              DropdownMenuItem(value: 'pharmacy', child: Text('Pharmacy')),
                              DropdownMenuItem(value: 'electronics', child: Text('Electronics')),
                              DropdownMenuItem(value: 'fashion', child: Text('Fashion & Apparel')),
                              DropdownMenuItem(value: 'restaurant', child: Text('Restaurant / Cafe')),
                              DropdownMenuItem(value: 'wholesale', child: Text('Wholesale')),
                            ],
                            onChanged: (val) {
                              if (val != null) setModalState(() => selectedIndustry = val);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: selectedPlan,
                            decoration: const InputDecoration(labelText: 'Subscription Plan', isDense: true),
                            items: planIds
                                .map((id) => DropdownMenuItem(value: id, child: Text(id.toUpperCase())))
                                .toList(),
                            onChanged: (val) {
                              if (val != null) setModalState(() => selectedPlan = val);
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: ['ACTIVE', 'PENDING_APPROVAL', 'TRIAL', 'REJECTED', 'INACTIVE', 'SUSPENDED'].contains(selectedStatus) ? selectedStatus : 'ACTIVE',
                            decoration: const InputDecoration(labelText: 'Account Status', isDense: true),
                            items: const [
                              DropdownMenuItem(value: 'PENDING_APPROVAL', child: Text('PENDING_APPROVAL')),
                              DropdownMenuItem(value: 'ACTIVE', child: Text('ACTIVE')),
                              DropdownMenuItem(value: 'TRIAL', child: Text('TRIAL')),
                              DropdownMenuItem(value: 'REJECTED', child: Text('REJECTED')),
                              DropdownMenuItem(value: 'INACTIVE', child: Text('INACTIVE')),
                              DropdownMenuItem(value: 'SUSPENDED', child: Text('SUSPENDED')),
                            ],
                            onChanged: (val) {
                              if (val != null) setModalState(() => selectedStatus = val);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    const Divider(),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Vendor Users & Password Reset', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: AppColors.slate800)),
                        TextButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            _showResetVendorPasswordDialog(context, v);
                          },
                          icon: const Icon(Icons.lock_reset_rounded, size: 16),
                          label: const Text('Reset Owner Password'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (loadingUsers)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    else if (vendorUsers.isEmpty)
                      const Text('No user accounts found for this vendor.', style: TextStyle(fontSize: 12, color: AppColors.slate500))
                    else
                      ...vendorUsers.map((u) => Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: AppColors.slate50,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: AppColors.slate200),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${u['full_name'] ?? ''} (${u['role'] ?? ''})',
                                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      Text(
                                        u['email'] ?? '',
                                        style: const TextStyle(fontSize: 11, color: AppColors.slate500),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined, size: 16),
                                  tooltip: 'Edit User',
                                  onPressed: () => _showEditVendorUserDialog(
                                    context,
                                    tenantId,
                                    u,
                                    onSaved: (updated) {
                                      setModalState(() {
                                        final idx = vendorUsers.indexWhere((x) => x['user_id'] == updated['user_id']);
                                        if (idx >= 0) vendorUsers[idx] = updated;
                                      });
                                    },
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.lock_reset_rounded, size: 17, color: AppColors.warning),
                                  tooltip: 'Reset Password for ${u['email']}',
                                  onPressed: () => _showResetVendorPasswordDialog(
                                    context,
                                    v,
                                    targetUser: u,
                                  ),
                                ),
                              ],
                            ),
                          )),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: saving ? null : () => Navigator.pop(ctx), child: const Text('Cancel')),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        if (bizCtrl.text.trim().isEmpty || emailCtrl.text.trim().isEmpty) return;
                        setModalState(() => saving = true);
                        try {
                          await context.read<SaasAuthService>().updateVendorProfile(tenantId, {
                            'business_name': bizCtrl.text.trim(),
                            'legal_name': legalCtrl.text.trim(),
                            'email': emailCtrl.text.trim(),
                            'phone': phoneCtrl.text.trim(),
                            'address': addrCtrl.text.trim(),
                            'tax_id': taxCtrl.text.trim(),
                            'industry_type': selectedIndustry,
                            'plan_id': selectedPlan,
                            'status': selectedStatus,
                          });
                          if (ctx.mounted) Navigator.pop(ctx);
                          await _loadAllData();
                          if (mounted) {
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              const SnackBar(content: Text('Vendor profile updated successfully'), backgroundColor: AppColors.slate900),
                            );
                          }
                        } catch (e) {
                          setModalState(() => saving = false);
                          if (mounted) {
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              SnackBar(content: Text('Update failed: $e'), backgroundColor: AppColors.danger),
                            );
                          }
                        }
                      },
                child: Text(saving ? 'Saving...' : 'Save Changes'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showEditVendorUserDialog(
    BuildContext context,
    String tenantId,
    Map<String, dynamic> user, {
    required ValueChanged<Map<String, dynamic>> onSaved,
  }) {
    final nameCtrl = TextEditingController(text: (user['full_name'] ?? '').toString());
    final emailCtrl = TextEditingController(text: (user['email'] ?? '').toString());
    bool isActive = user['is_active'] != false;
    bool saving = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Edit User (${user['role'] ?? 'USER'})', style: AppTypography.h2),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Full Name *', isDense: true),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: emailCtrl,
                  decoration: const InputDecoration(labelText: 'Email Address *', isDense: true),
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Account Active', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  value: isActive,
                  onChanged: (val) => setModalState(() => isActive = val),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: saving ? null : () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      setModalState(() => saving = true);
                      try {
                        final updated = await context.read<SaasAuthService>().updateVendorUserProfile(
                          tenantId,
                          user['user_id'].toString(),
                          {
                            'full_name': nameCtrl.text.trim(),
                            'email': emailCtrl.text.trim(),
                            'is_active': isActive,
                          },
                        );
                        onSaved(updated);
                        if (ctx.mounted) Navigator.pop(ctx);
                      } catch (e) {
                        setModalState(() => saving = false);
                        if (mounted) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger),
                          );
                        }
                      }
                    },
              child: Text(saving ? 'Saving...' : 'Save User'),
            ),
          ],
        ),
      ),
    );
  }

  void _showAddVendorDialog(BuildContext context) {
    final bizCtrl = TextEditingController();
    final ownerCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final addrCtrl = TextEditingController();
    final taxCtrl = TextEditingController();
    final pwCtrl = TextEditingController();
    String selectedPlan = _plans.isNotEmpty ? (_plans.first['plan_id'] ?? 'basic').toString() : 'basic';
    String selectedIndustry = 'general';
    bool autoGeneratePw = true;
    bool requireChange = false;
    bool obscure = true;
    bool saving = false;
    String? createdTempPw;
    String? createdEmail;

    final planIds = _plans.map((p) => (p['plan_id'] ?? '').toString()).where((id) => id.isNotEmpty).toList();
    if (planIds.isEmpty) planIds.add('basic');
    if (!planIds.contains(selectedPlan)) selectedPlan = planIds.first;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.add_business_rounded, color: AppColors.primary, size: 24),
              const SizedBox(width: 10),
              const Expanded(child: Text('Add New Vendor', style: AppTypography.h2)),
            ],
          ),
          content: SizedBox(
            width: 540,
            child: SingleChildScrollView(
              child: createdTempPw != null
                  ? Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.successLight,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.successBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Vendor created for ${createdEmail ?? ""}',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: AppColors.slate900),
                          ),
                          const SizedBox(height: 6),
                          const Text('Temporary Password (copy and share securely):', style: TextStyle(fontSize: 11, color: AppColors.slate600)),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: SelectableText(
                                  createdTempPw!,
                                  style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w900, fontSize: 15),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.copy_rounded, size: 18),
                                tooltip: 'Copy Password',
                                onPressed: () {
                                  Clipboard.setData(ClipboardData(text: createdTempPw!));
                                  ScaffoldMessenger.of(this.context).showSnackBar(
                                    const SnackBar(content: Text('Temporary password copied to clipboard')),
                                  );
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: bizCtrl,
                                decoration: const InputDecoration(labelText: 'Business Name *', isDense: true),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                controller: ownerCtrl,
                                decoration: const InputDecoration(labelText: 'Owner Name *', isDense: true),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: emailCtrl,
                                keyboardType: TextInputType.emailAddress,
                                decoration: const InputDecoration(labelText: 'Owner Email *', isDense: true),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                controller: phoneCtrl,
                                decoration: const InputDecoration(labelText: 'Phone', isDense: true),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: addrCtrl,
                          decoration: const InputDecoration(labelText: 'Business Address', isDense: true),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: taxCtrl,
                                decoration: const InputDecoration(labelText: 'Tax ID / GSTIN', isDense: true),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: selectedIndustry,
                                decoration: const InputDecoration(labelText: 'Industry', isDense: true),
                                items: const [
                                  DropdownMenuItem(value: 'general', child: Text('General')),
                                  DropdownMenuItem(value: 'retail', child: Text('Retail')),
                                  DropdownMenuItem(value: 'grocery', child: Text('Grocery / Supermarket')),
                                  DropdownMenuItem(value: 'pharmacy', child: Text('Pharmacy')),
                                  DropdownMenuItem(value: 'electronics', child: Text('Electronics')),
                                  DropdownMenuItem(value: 'fashion', child: Text('Fashion & Apparel')),
                                  DropdownMenuItem(value: 'restaurant', child: Text('Restaurant / Cafe')),
                                  DropdownMenuItem(value: 'wholesale', child: Text('Wholesale')),
                                ],
                                onChanged: (v) {
                                  if (v != null) setModalState(() => selectedIndustry = v);
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          initialValue: selectedPlan,
                          decoration: const InputDecoration(labelText: 'Subscription Plan', isDense: true),
                          items: planIds.map((id) => DropdownMenuItem(value: id, child: Text(id.toUpperCase()))).toList(),
                          onChanged: (v) {
                            if (v != null) setModalState(() => selectedPlan = v);
                          },
                        ),
                        const SizedBox(height: 10),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Auto-generate temporary password', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                          value: autoGeneratePw,
                          onChanged: (val) => setModalState(() => autoGeneratePw = val),
                        ),
                        if (!autoGeneratePw) ...[
                          TextField(
                            controller: pwCtrl,
                            obscureText: obscure,
                            decoration: InputDecoration(
                              labelText: 'Initial Password (min 8 chars) *',
                              isDense: true,
                              suffixIcon: IconButton(
                                icon: Icon(obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18),
                                onPressed: () => setModalState(() => obscure = !obscure),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                        ],
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Require password change on first login', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                          value: requireChange,
                          onChanged: (val) => setModalState(() => requireChange = val),
                        ),
                      ],
                    ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: Text(createdTempPw != null ? 'Done' : 'Cancel'),
            ),
            if (createdTempPw == null)
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        if (bizCtrl.text.trim().isEmpty || ownerCtrl.text.trim().isEmpty || emailCtrl.text.trim().isEmpty) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            const SnackBar(content: Text('Business Name, Owner Name, and Email are required.'), backgroundColor: AppColors.danger),
                          );
                          return;
                        }
                        if (!autoGeneratePw && pwCtrl.text.trim().length < 8) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            const SnackBar(content: Text('Password must be at least 8 characters.'), backgroundColor: AppColors.danger),
                          );
                          return;
                        }
                        setModalState(() => saving = true);
                        try {
                          final payload = <String, dynamic>{
                            'business_name': bizCtrl.text.trim(),
                            'owner_name': ownerCtrl.text.trim(),
                            'email': emailCtrl.text.trim(),
                            'phone': phoneCtrl.text.trim(),
                            'address': addrCtrl.text.trim(),
                            'tax_id': taxCtrl.text.trim(),
                            'industry_type': selectedIndustry,
                            'plan_id': selectedPlan,
                            'require_change_on_login': requireChange,
                          };
                          if (!autoGeneratePw) {
                            payload['password'] = pwCtrl.text.trim();
                          }
                          final res = await this.context.read<SaasAuthService>().createVendor(payload);
                          await _loadAllData();
                          if (res['temporary_password'] != null) {
                            setModalState(() {
                              createdTempPw = res['temporary_password'].toString();
                              createdEmail = res['email']?.toString();
                              saving = false;
                            });
                          } else {
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (mounted) {
                              ScaffoldMessenger.of(this.context).showSnackBar(
                                const SnackBar(content: Text('Vendor created successfully'), backgroundColor: AppColors.slate900),
                              );
                            }
                          }
                        } catch (e) {
                          setModalState(() => saving = false);
                          if (mounted) {
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              SnackBar(content: Text('Failed to create vendor: $e'), backgroundColor: AppColors.danger),
                            );
                          }
                        }
                      },
                child: Text(saving ? 'Creating...' : 'Create Vendor'),
              ),
          ],
        ),
      ),
    );
  }

  void _showResetVendorPasswordDialog(
    BuildContext context,
    Map<String, dynamic> vendor, {
    Map<String, dynamic>? targetUser,
  }) {
    final tenantId = (vendor['tenant_id'] ?? '').toString();
    final newPwCtrl = TextEditingController();
    bool autoGenerate = true;
    bool requireChange = false;
    bool obscure = true;
    bool submitting = false;
    String? generatedTemp;
    String? resetEmail;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.lock_reset_rounded, color: AppColors.warning, size: 24),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  targetUser != null
                      ? 'Reset Password: ${targetUser['email']}'
                      : 'Reset Password: ${vendor['business_name']}',
                  style: AppTypography.h2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (generatedTemp != null) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.successLight,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.successBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Password reset for ${resetEmail ?? "vendor user"}',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: AppColors.slate900),
                        ),
                        const SizedBox(height: 6),
                        const Text('Temporary Password (copy and share securely):', style: TextStyle(fontSize: 11, color: AppColors.slate600)),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Expanded(
                              child: SelectableText(
                                generatedTemp!,
                                style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w900, fontSize: 15),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.copy_rounded, size: 18),
                              tooltip: 'Copy Password',
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: generatedTemp!));
                                ScaffoldMessenger.of(this.context).showSnackBar(
                                  const SnackBar(content: Text('Temporary password copied to clipboard')),
                                );
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ] else ...[
                  Text(
                    targetUser != null
                        ? 'Resetting credentials for ${targetUser['full_name']} (${targetUser['role']}). Active sessions will be revoked.'
                        : 'Resets the primary Vendor Owner / Admin account password for ${vendor['business_name']}. Active sessions will be revoked.',
                    style: const TextStyle(fontSize: 12, color: AppColors.slate600),
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Auto-generate strong temporary password', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    value: autoGenerate,
                    onChanged: (val) => setModalState(() => autoGenerate = val),
                  ),
                  if (!autoGenerate) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: newPwCtrl,
                      obscureText: obscure,
                      decoration: InputDecoration(
                        labelText: 'New Password (min 8 chars, mixed case, digit, symbol)',
                        isDense: true,
                        suffixIcon: IconButton(
                          icon: Icon(obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18),
                          onPressed: () => setModalState(() => obscure = !obscure),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Require password change on next login', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    value: requireChange,
                    onChanged: (val) => setModalState(() => requireChange = val),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.pop(ctx),
              child: Text(generatedTemp != null ? 'Done' : 'Cancel'),
            ),
            if (generatedTemp == null)
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: AppColors.warning, foregroundColor: Colors.white),
                onPressed: submitting
                    ? null
                    : () async {
                        if (!autoGenerate && newPwCtrl.text.trim().length < 8) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            const SnackBar(content: Text('Password must be at least 8 characters'), backgroundColor: AppColors.danger),
                          );
                          return;
                        }
                        setModalState(() => submitting = true);
                        try {
                          final res = await context.read<SaasAuthService>().resetVendorPassword(
                            tenantId,
                            userId: targetUser?['user_id']?.toString(),
                            newPassword: autoGenerate ? null : newPwCtrl.text.trim(),
                            requireChangeOnLogin: requireChange,
                          );
                          if (res['temporary_password'] != null) {
                            setModalState(() {
                              generatedTemp = res['temporary_password'].toString();
                              resetEmail = res['email']?.toString();
                              submitting = false;
                            });
                          } else {
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (mounted) {
                              ScaffoldMessenger.of(this.context).showSnackBar(
                                SnackBar(
                                  content: Text(res['message']?.toString() ?? 'Password reset successfully'),
                                  backgroundColor: AppColors.slate900,
                                ),
                              );
                            }
                          }
                        } catch (e) {
                          setModalState(() => submitting = false);
                          if (mounted) {
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              SnackBar(content: Text('Reset failed: $e'), backgroundColor: AppColors.danger),
                            );
                          }
                        }
                      },
                child: Text(submitting ? 'Resetting...' : 'Reset Password'),
              ),
          ],
        ),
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

  Widget _buildPendingApprovalBanner(int pendingCount) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.warningLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.warningBorder),
      ),
      child: Row(
        children: [
          const Icon(Icons.hourglass_top_rounded, color: AppColors.warning, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '$pendingCount new vendor registration${pendingCount == 1 ? '' : 's'} waiting for Super Admin approval.',
              style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.slate900),
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: AppColors.warning),
            onPressed: () {
              setState(() {
                _activeSection = 'vendors';
                _vendorStatusFilter = 'PENDING_APPROVAL';
              });
            },
            icon: const Icon(Icons.fact_check_outlined, size: 16),
            label: Text('Review Pending ($pendingCount)'),
          ),
        ],
      ),
    );
  }

  Future<void> _approveVendor(BuildContext context, Map<String, dynamic> v) async {
    final tenantId = v['tenant_id'];
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Approve ${v["business_name"]}?'),
        content: const Text(
          'Approving this business activates their account and allows the owner and staff to sign in immediately.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: AppColors.success),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.check_circle_rounded, size: 16),
            label: const Text('Approve Account'),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      setState(() => _isLoading = true);
      try {
        await context.read<SaasAuthService>().approveVendor(tenantId);
        await _loadAllData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('${v["business_name"]} approved and activated'),
              backgroundColor: AppColors.success,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          setState(() => _isLoading = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger),
          );
        }
      }
    }
  }

  Future<void> _rejectVendor(BuildContext context, Map<String, dynamic> v) async {
    final tenantId = v['tenant_id'];
    final reasonCtrl = TextEditingController();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Reject ${v["business_name"]}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('This vendor will be blocked from logging into the platform.'),
            const SizedBox(height: 12),
            TextField(
              controller: reasonCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Reason (Optional)',
                hintText: 'Shown to the registrant when they try to sign in',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.cancel_rounded, size: 16),
            label: const Text('Reject Registration'),
          ),
        ],
      ),
    );
    final reason = reasonCtrl.text.trim();
    reasonCtrl.dispose();

    if (confirm == true && mounted) {
      setState(() => _isLoading = true);
      try {
        await context.read<SaasAuthService>().rejectVendor(tenantId, reason: reason);
        await _loadAllData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('${v["business_name"]} registration rejected'),
              backgroundColor: AppColors.slate900,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          setState(() => _isLoading = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger),
          );
        }
      }
    }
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
              final cardWidth = (constraints.maxWidth - (cols - 1) * 16) / cols;
              return Wrap(
                spacing: 16,
                runSpacing: 16,
                children: _plans
                    .map((p) => SizedBox(width: cardWidth, child: _buildPlanCard(p)))
                    .toList(),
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
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _showEditPlanDialog(context, p),
                    icon: const Icon(Icons.edit_outlined, size: 14),
                    label: const Text('Edit Pricing & Quota'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(38)),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: () => _deletePlanConfirm(context, planId, p['name'] ?? planId),
                  icon: const Icon(Icons.delete_outline_rounded, size: 18, color: AppColors.danger),
                  tooltip: 'Archive or Delete Plan',
                ),
              ],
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
                LayoutBuilder(
                  builder: (context, formConstraints) {
                    final isNarrow = formConstraints.maxWidth < 650;

                    final clientNameField = TextField(
                      controller: _clientNameCtrl,
                      decoration: const InputDecoration(labelText: 'Client / Business Name', hintText: 'e.g. Acme Retailers'),
                    );

                    final fingerprintField = TextField(
                      controller: _machineFingerprintCtrl,
                      decoration: const InputDecoration(labelText: 'Machine Fingerprint', hintText: 'MCH-XXXX-YYYY-ZZZZ'),
                    );

                    final phoneField = TextField(
                      controller: _clientPhoneCtrl,
                      decoration: const InputDecoration(labelText: 'Client Phone (Optional)'),
                    );

                    final durationDropdown = DropdownButtonFormField<String>(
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
                    );

                    if (isNarrow) {
                      return Column(
                        children: [
                          clientNameField,
                          const SizedBox(height: 12),
                          fingerprintField,
                          const SizedBox(height: 12),
                          phoneField,
                          const SizedBox(height: 12),
                          durationDropdown,
                        ],
                      );
                    }

                    return Column(
                      children: [
                        Row(
                          children: [
                            Expanded(child: clientNameField),
                            const SizedBox(width: 12),
                            Expanded(child: fingerprintField),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(child: phoneField),
                            const SizedBox(width: 12),
                            Expanded(child: durationDropdown),
                          ],
                        ),
                      ],
                    );
                  },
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

  Future<void> _deletePlanConfirm(BuildContext context, String planId, String planName) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Delete or Archive "$planName"?'),
        content: const Text(
          'If active tenants are currently subscribed to this plan, the plan will be safely archived (hidden from new subscriptions without breaking existing tenants). If no tenants use it, it will be deleted permanently.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm Deletion / Archive'),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      setState(() => _isLoading = true);
      try {
        await context.read<SaasAuthService>().deletePlan(planId);
        await _loadAllData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Plan "$planName" updated successfully'), backgroundColor: AppColors.slate900),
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
  // SECTION: FEATURE MANAGEMENT
  // ==========================================
  Widget _buildFeaturesSection() {
    final filtered = _features.where((f) {
      final matchesSearch = _featureSearchQuery.isEmpty ||
          (f['name'] ?? '').toString().toLowerCase().contains(_featureSearchQuery.toLowerCase()) ||
          (f['feature_id'] ?? '').toString().toLowerCase().contains(_featureSearchQuery.toLowerCase()) ||
          (f['description'] ?? '').toString().toLowerCase().contains(_featureSearchQuery.toLowerCase());

      final matchesModule = _featureModuleFilter == 'ALL' ||
          (f['module'] ?? '').toString().toLowerCase() == _featureModuleFilter.toLowerCase();

      final isEnabled = f['is_enabled'] ?? true;
      final matchesStatus = _featureStatusFilter == 'ALL' ||
          (_featureStatusFilter == 'ENABLED' && isEnabled) ||
          (_featureStatusFilter == 'DISABLED' && !isEnabled);

      return matchesSearch && matchesModule && matchesStatus;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageHeader(
          title: 'Platform Feature Management',
          subtitle: 'Dynamically register, configure, globally enable/disable modular capabilities and plan assignments',
          actions: [
            FilledButton.icon(
              onPressed: () => _showCreateFeatureDialog(context),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Register Feature'),
            ),
          ],
        ),
        const SizedBox(height: 20),

        // Search & Filters Card
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: AppColors.slate200),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 16,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: TextField(
                    decoration: InputDecoration(
                      hintText: 'Search features by name or ID...',
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                      isDense: true,
                    ),
                    onChanged: (val) => setState(() => _featureSearchQuery = val),
                  ),
                ),
                DropdownButton<String>(
                  value: _featureModuleFilter,
                  underline: const SizedBox(),
                  borderRadius: BorderRadius.circular(8),
                  items: const [
                    DropdownMenuItem(value: 'ALL', child: Text('All Modules')),
                    DropdownMenuItem(value: 'billing', child: Text('Billing')),
                    DropdownMenuItem(value: 'inventory', child: Text('Inventory')),
                    DropdownMenuItem(value: 'invoicing', child: Text('Invoicing')),
                    DropdownMenuItem(value: 'reports', child: Text('Reports')),
                    DropdownMenuItem(value: 'management', child: Text('Management')),
                    DropdownMenuItem(value: 'security', child: Text('Security')),
                  ],
                  onChanged: (val) => setState(() => _featureModuleFilter = val ?? 'ALL'),
                ),
                DropdownButton<String>(
                  value: _featureStatusFilter,
                  underline: const SizedBox(),
                  borderRadius: BorderRadius.circular(8),
                  items: const [
                    DropdownMenuItem(value: 'ALL', child: Text('All Statuses')),
                    DropdownMenuItem(value: 'ENABLED', child: Text('Globally Enabled')),
                    DropdownMenuItem(value: 'DISABLED', child: Text('Globally Disabled')),
                  ],
                  onChanged: (val) => setState(() => _featureStatusFilter = val ?? 'ALL'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),

        if (filtered.isEmpty)
          const EmptyStateView(
            icon: Icons.featured_play_list_outlined,
            title: 'No features found',
            description: 'No features match your current search and filter criteria.',
          )
        else
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: AppColors.slate200),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  headingRowColor: MaterialStateProperty.all(AppColors.slate100),
                  columnSpacing: 24,
                  columns: const [
                    DataColumn(label: Text('FEATURE NAME & ID', style: AppTypography.caption)),
                    DataColumn(label: Text('MODULE', style: AppTypography.caption)),
                    DataColumn(label: Text('DESCRIPTION', style: AppTypography.caption)),
                    DataColumn(label: Text('INCLUDED IN PLANS', style: AppTypography.caption)),
                    DataColumn(label: Text('GLOBAL STATUS', style: AppTypography.caption)),
                    DataColumn(label: Text('ACTIONS', style: AppTypography.caption)),
                  ],
                  rows: filtered.map((f) {
                    final featureId = f['feature_id'] ?? '';
                    final isEnabled = f['is_enabled'] ?? true;
                    final defaultPlans = List<String>.from(f['default_plans'] ?? []);

                    return DataRow(cells: [
                      DataCell(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(f['name'] ?? featureId, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                            Text(featureId, style: const TextStyle(fontSize: 11, fontFamily: 'monospace', color: AppColors.slate500)),
                          ],
                        ),
                      ),
                      DataCell(StatusBadge(status: f['module'] ?? 'core')),
                      DataCell(
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 240),
                          child: Text(
                            f['description'] ?? '',
                            style: const TextStyle(fontSize: 12, color: AppColors.slate600),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      DataCell(
                        Row(
                          children: ['basic', 'pro', 'pro_max'].map((pId) {
                            final included = defaultPlans.contains(pId);
                            return Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: FilterChip(
                                label: Text(pId, style: TextStyle(fontSize: 10, fontWeight: included ? FontWeight.bold : FontWeight.normal)),
                                selected: included,
                                onSelected: (sel) => _toggleFeatureOnPlan(featureId, pId, sel, defaultPlans),
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      DataCell(
                        Switch(
                          value: isEnabled,
                          onChanged: (val) => _toggleFeatureGlobal(featureId, val),
                        ),
                      ),
                      DataCell(
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: 18, color: AppColors.primary),
                          tooltip: 'Edit Feature Definition',
                          onPressed: () => _showEditFeatureDialog(context, f),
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

  Future<void> _toggleFeatureGlobal(String featureId, bool enabled) async {
    try {
      await context.read<SaasAuthService>().updateFeature(featureId, {'is_enabled': enabled});
      await _loadAllData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Feature "$featureId" is now ${enabled ? "Globally Enabled" : "Globally Disabled"}'),
            backgroundColor: AppColors.slate900,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger));
      }
    }
  }

  Future<void> _toggleFeatureOnPlan(String featureId, String planId, bool include, List<String> currentPlans) async {
    final updated = List<String>.from(currentPlans);
    if (include && !updated.contains(planId)) {
      updated.add(planId);
    } else if (!include && updated.contains(planId)) {
      updated.remove(planId);
    }

    try {
      await context.read<SaasAuthService>().updateFeature(featureId, {'default_plans': updated});
      await _loadAllData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Updated plan assignments for "$featureId"'),
            backgroundColor: AppColors.slate900,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger));
      }
    }
  }

  void _showCreateFeatureDialog(BuildContext context) {
    final idCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    String module = 'billing';
    final selectedPlans = <String>{'pro', 'pro_max'};

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Register New Feature', style: AppTypography.h2),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: idCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Feature Identifier (e.g. inventory.stock_alert)',
                      hintText: 'module.feature_name',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Display Name (e.g. Advanced Stock Alert)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: descCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Description',
                      hintText: 'What capabilities does this feature grant?',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: module,
                    decoration: const InputDecoration(labelText: 'Functional Module'),
                    items: const [
                      DropdownMenuItem(value: 'billing', child: Text('Billing')),
                      DropdownMenuItem(value: 'inventory', child: Text('Inventory')),
                      DropdownMenuItem(value: 'invoicing', child: Text('Invoicing')),
                      DropdownMenuItem(value: 'reports', child: Text('Reports')),
                      DropdownMenuItem(value: 'management', child: Text('Management')),
                      DropdownMenuItem(value: 'security', child: Text('Security')),
                    ],
                    onChanged: (val) => setDlgState(() => module = val ?? 'billing'),
                  ),
                  const SizedBox(height: 14),
                  const Text('Include in Default Subscription Plans:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: ['basic', 'pro', 'pro_max'].map((pId) {
                      final sel = selectedPlans.contains(pId);
                      return FilterChip(
                        label: Text(pId),
                        selected: sel,
                        onSelected: (v) {
                          setDlgState(() {
                            if (v) selectedPlans.add(pId); else selectedPlans.remove(pId);
                          });
                        },
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                final id = idCtrl.text.trim();
                final name = nameCtrl.text.trim();
                if (id.isEmpty || name.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Feature ID and Name are required'), backgroundColor: AppColors.danger),
                  );
                  return;
                }

                Navigator.pop(ctx);
                setState(() => _isLoading = true);
                try {
                  await context.read<SaasAuthService>().createFeature({
                    'feature_id': id,
                    'name': name,
                    'description': descCtrl.text.trim(),
                    'module': module,
                    'is_enabled': true,
                    'default_plans': selectedPlans.toList(),
                  });
                  await _loadAllData();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Feature "$name" registered successfully'), backgroundColor: AppColors.slate900),
                    );
                  }
                } catch (e) {
                  if (mounted) {
                    setState(() => _isLoading = false);
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger));
                  }
                }
              },
              child: const Text('Register Feature'),
            ),
          ],
        ),
      ),
    );
  }

  void _showEditFeatureDialog(BuildContext context, Map<String, dynamic> f) {
    final featureId = f['feature_id'] ?? '';
    final nameCtrl = TextEditingController(text: f['name'] ?? '');
    final descCtrl = TextEditingController(text: f['description'] ?? '');
    String module = f['module'] ?? 'billing';
    final selectedPlans = Set<String>.from(f['default_plans'] ?? []);

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Edit: $featureId', style: AppTypography.h3),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Display Name'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: descCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Description'),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: module,
                    decoration: const InputDecoration(labelText: 'Functional Module'),
                    items: const [
                      DropdownMenuItem(value: 'billing', child: Text('Billing')),
                      DropdownMenuItem(value: 'inventory', child: Text('Inventory')),
                      DropdownMenuItem(value: 'invoicing', child: Text('Invoicing')),
                      DropdownMenuItem(value: 'reports', child: Text('Reports')),
                      DropdownMenuItem(value: 'management', child: Text('Management')),
                      DropdownMenuItem(value: 'security', child: Text('Security')),
                    ],
                    onChanged: (val) => setDlgState(() => module = val ?? 'billing'),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    children: ['basic', 'pro', 'pro_max'].map((pId) {
                      final sel = selectedPlans.contains(pId);
                      return FilterChip(
                        label: Text(pId),
                        selected: sel,
                        onSelected: (v) {
                          setDlgState(() {
                            if (v) selectedPlans.add(pId); else selectedPlans.remove(pId);
                          });
                        },
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                Navigator.pop(ctx);
                setState(() => _isLoading = true);
                try {
                  await context.read<SaasAuthService>().updateFeature(featureId, {
                    'name': nameCtrl.text.trim(),
                    'description': descCtrl.text.trim(),
                    'module': module,
                    'default_plans': selectedPlans.toList(),
                  });
                  await _loadAllData();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Feature "$featureId" updated'), backgroundColor: AppColors.slate900),
                    );
                  }
                } catch (e) {
                  if (mounted) {
                    setState(() => _isLoading = false);
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger));
                  }
                }
              },
              child: const Text('Save Changes'),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================
  // SECTION: CUSTOMER FEATURE OVERRIDES
  // ==========================================
  Widget _buildCustomerOverridesSection() {
    final selectedVendor = _vendors.firstWhere(
      (v) => v['tenant_id'] == _selectedVendorForOverride,
      orElse: () => _vendors.isNotEmpty ? _vendors.first : <String, dynamic>{},
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageHeader(
          title: 'Customer Feature Overrides & Entitlements',
          subtitle: 'Grant or revoke custom feature entitlements, temporary promotional access, and override limits per tenant',
          actions: [
            FilledButton.icon(
              onPressed: _selectedVendorForOverride != null ? () => _showAddOverrideDialog(context) : null,
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Grant Override'),
            ),
          ],
        ),
        const SizedBox(height: 20),

        // Business Selector Card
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
                const Text('Select Business / Vendor Workspace:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: _selectedVendorForOverride,
                  decoration: InputDecoration(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  items: _vendors.map((v) {
                    return DropdownMenuItem<String>(
                      value: v['tenant_id'] as String?,
                      child: Text('${v["business_name"]} (${v["tenant_id"]}) • Plan: ${v["plan_id"]}'),
                    );
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setState(() => _selectedVendorForOverride = val);
                      _loadTenantOverrides(val);
                    }
                  },
                ),
                if (selectedVendor.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.slate50,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.slate200),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Plan: ${selectedVendor["plan_id"] ?? "basic"}', style: const TextStyle(fontWeight: FontWeight.bold)),
                        Text('Status: ${selectedVendor["status"] ?? "ACTIVE"}', style: const TextStyle(color: AppColors.success, fontWeight: FontWeight.bold)),
                        if (_vendorEntitlements != null)
                          Text('Effective Features: ${(_vendorEntitlements!["effective_features"] as List?)?.length ?? 0}', style: const TextStyle(color: AppColors.primary, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),

        if (_isLoadingOverrides)
          const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
        else if (_vendorOverrides.isEmpty)
          const EmptyStateView(
            icon: Icons.tune_rounded,
            title: 'No Customer Overrides',
            description: 'This vendor operates strictly under default subscription plan entitlements. Click "Grant Override" to grant custom features or limits.',
          )
        else
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: AppColors.slate200),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  headingRowColor: MaterialStateProperty.all(AppColors.slate100),
                  columnSpacing: 24,
                  columns: const [
                    DataColumn(label: Text('FEATURE ID', style: AppTypography.caption)),
                    DataColumn(label: Text('OVERRIDE STATUS', style: AppTypography.caption)),
                    DataColumn(label: Text('CUSTOM LIMIT', style: AppTypography.caption)),
                    DataColumn(label: Text('EXPIRY', style: AppTypography.caption)),
                    DataColumn(label: Text('REASON & AUDIT NOTE', style: AppTypography.caption)),
                    DataColumn(label: Text('ACTIONS', style: AppTypography.caption)),
                  ],
                  rows: _vendorOverrides.map((ovr) {
                    final featureId = ovr['feature_id'] ?? '';
                    final isEnabled = ovr['is_enabled'] ?? true;
                    final limit = ovr['custom_limit'];
                    final expiry = ovr['expires_at'];

                    return DataRow(cells: [
                      DataCell(Text(featureId, style: const TextStyle(fontWeight: FontWeight.bold, fontFamily: 'monospace'))),
                      DataCell(
                        StatusBadge(status: isEnabled ? 'ACTIVE' : 'INACTIVE'),
                      ),
                      DataCell(Text(limit != null ? '$limit units' : 'Plan Default')),
                      DataCell(Text(expiry != null ? expiry.toString().split('T').first : 'No Expiry (Permanent)')),
                      DataCell(
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 200),
                          child: Text(ovr['reason'] ?? '', style: const TextStyle(fontSize: 12), overflow: TextOverflow.ellipsis),
                        ),
                      ),
                      DataCell(
                        TextButton.icon(
                          icon: const Icon(Icons.restart_alt_rounded, size: 16, color: AppColors.danger),
                          label: const Text('Reset to Default', style: TextStyle(color: AppColors.danger, fontSize: 12)),
                          onPressed: () => _resetCustomerOverride(featureId),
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

  Future<void> _resetCustomerOverride(String featureId) async {
    if (_selectedVendorForOverride == null) return;
    try {
      await context.read<SaasAuthService>().deleteCustomerOverride(_selectedVendorForOverride!, featureId);
      await _loadTenantOverrides(_selectedVendorForOverride!);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Override for "$featureId" reset to plan defaults'), backgroundColor: AppColors.slate900),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger));
      }
    }
  }

  void _showAddOverrideDialog(BuildContext context) {
    if (_selectedVendorForOverride == null) return;
    String selectedFeature = _features.isNotEmpty ? (_features.first['feature_id'] ?? 'billing.core') : 'billing.core';
    bool isEnabled = true;
    final limitCtrl = TextEditingController();
    final reasonCtrl = TextEditingController(text: 'Super Admin Administrative Grant');
    final daysCtrl = TextEditingController(text: '30');
    bool hasExpiry = false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Grant / Revoke Customer Override', style: AppTypography.h3),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<String>(
                    value: selectedFeature,
                    decoration: const InputDecoration(labelText: 'Target Feature'),
                    items: _features.map((f) {
                      final fid = f['feature_id'] as String;
                      return DropdownMenuItem<String>(
                        value: fid,
                        child: Text('${f["name"]} ($fid)'),
                      );
                    }).toList(),
                    onChanged: (val) => setDlgState(() => selectedFeature = val ?? selectedFeature),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Access State:'),
                      ChoiceChip(
                        label: const Text('Grant Access (Enable)'),
                        selected: isEnabled,
                        onSelected: (v) => setDlgState(() => isEnabled = true),
                      ),
                      ChoiceChip(
                        label: const Text('Revoke (Disable)'),
                        selected: !isEnabled,
                        onSelected: (v) => setDlgState(() => isEnabled = false),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: limitCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Custom Quota / Limit (Optional)',
                      hintText: 'Leave empty for plan default',
                    ),
                  ),
                  const SizedBox(height: 12),
                  CheckboxListTile(
                    title: const Text('Set Temporary Access Expiration'),
                    value: hasExpiry,
                    onChanged: (val) => setDlgState(() => hasExpiry = val ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                  ),
                  if (hasExpiry)
                    TextField(
                      controller: daysCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Expires in Days (from now)',
                        hintText: '30',
                      ),
                    ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: reasonCtrl,
                    decoration: const InputDecoration(labelText: 'Reason for Audit Trail'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                Navigator.pop(ctx);
                setState(() => _isLoadingOverrides = true);
                try {
                  DateTime? expiresAt;
                  if (hasExpiry) {
                    final days = int.tryParse(daysCtrl.text.trim()) ?? 30;
                    expiresAt = DateTime.now().add(Duration(days: days));
                  }

                  final customLimit = int.tryParse(limitCtrl.text.trim());

                  await context.read<SaasAuthService>().setCustomerOverride(_selectedVendorForOverride!, {
                    'feature_id': selectedFeature,
                    'is_enabled': isEnabled,
                    'custom_limit': customLimit,
                    'expires_at': expiresAt?.toIso8601String(),
                    'reason': reasonCtrl.text.trim(),
                  });
                  await _loadTenantOverrides(_selectedVendorForOverride!);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Override for "$selectedFeature" applied'), backgroundColor: AppColors.slate900),
                    );
                  }
                } catch (e) {
                  if (mounted) {
                    setState(() => _isLoadingOverrides = false);
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger));
                  }
                }
              },
              child: const Text('Apply Override'),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================
  // SECTION: DEVICE SECURITY
  // ==========================================
  Widget _buildDevicesSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PageHeader(
          title: 'Device Security & Terminal Quotas',
          subtitle: 'Audit approved terminals, inspect hardware fingerprints, and enforce maximum device seats',
        ),
        const SizedBox(height: 20),

        if (_platformDevices.isEmpty)
          const EmptyStateView(
            icon: Icons.devices_rounded,
            title: 'No Registered Devices',
            description: 'No active terminal hardware registrations found in the platform.',
          )
        else
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: AppColors.slate200),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  headingRowColor: MaterialStateProperty.all(AppColors.slate100),
                  columnSpacing: 24,
                  columns: const [
                    DataColumn(label: Text('TERMINAL NAME', style: AppTypography.caption)),
                    DataColumn(label: Text('TENANT ID', style: AppTypography.caption)),
                    DataColumn(label: Text('OS / CLIENT', style: AppTypography.caption)),
                    DataColumn(label: Text('FINGERPRINT', style: AppTypography.caption)),
                    DataColumn(label: Text('LAST ACTIVE', style: AppTypography.caption)),
                    DataColumn(label: Text('STATUS', style: AppTypography.caption)),
                    DataColumn(label: Text('ACTIONS', style: AppTypography.caption)),
                  ],
                  rows: _platformDevices.map((d) {
                    final deviceId = d['device_id'] ?? '';
                    final isActive = d['is_active'] ?? true;

                    return DataRow(cells: [
                      DataCell(Text(d['device_name'] ?? 'Terminal', style: const TextStyle(fontWeight: FontWeight.bold))),
                      DataCell(Text(d['tenant_id'] ?? 'N/A', style: const TextStyle(fontFamily: 'monospace', fontSize: 11))),
                      DataCell(Text('${d["os_type"] ?? "WINDOWS"} • ${d["client_version"] ?? "1.0"}')),
                      DataCell(Text(d['device_fingerprint'] ?? '', style: const TextStyle(fontFamily: 'monospace', fontSize: 11))),
                      DataCell(Text(d['last_seen_at'] != null ? d['last_seen_at'].toString().split('.').first : 'N/A')),
                      DataCell(StatusBadge(status: isActive ? 'ACTIVE' : 'REVOKED')),
                      DataCell(
                        isActive
                            ? TextButton.icon(
                                icon: const Icon(Icons.block_rounded, size: 16, color: AppColors.danger),
                                label: const Text('Revoke', style: TextStyle(color: AppColors.danger)),
                                onPressed: () => _revokePlatformDeviceConfirm(deviceId, d['device_name'] ?? 'Terminal'),
                              )
                            : const Text('Revoked', style: TextStyle(color: AppColors.slate400, fontSize: 12)),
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

  Future<void> _revokePlatformDeviceConfirm(String deviceId, String deviceName) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Revoke Device "$deviceName"?'),
        content: const Text(
          'Revoking this terminal will immediately block access and prevent this client from connecting or billing until re-registered.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Revoke Terminal'),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      setState(() => _isLoading = true);
      try {
        await context.read<SaasAuthService>().revokePlatformDevice(deviceId);
        await _loadAllData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Device "$deviceName" access revoked'), backgroundColor: AppColors.slate900),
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
  // SECTION: AUDIT LOGS
  // ==========================================
  Widget _buildAuditLogsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageHeader(
          title: 'Platform Audit Trail & Security Events',
          subtitle: 'Immutable record of administrative actions, customer overrides, license issuances, and security events',
          actions: [
            OutlinedButton.icon(
              onPressed: _loadAllData,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Refresh Logs'),
            ),
          ],
        ),
        const SizedBox(height: 20),

        if (_auditLogs.isEmpty)
          const EmptyStateView(
            icon: Icons.history_edu_outlined,
            title: 'No Audit Records',
            description: 'Audit logs will record platform security events and administrative actions.',
          )
        else
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: AppColors.slate200),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  headingRowColor: MaterialStateProperty.all(AppColors.slate100),
                  columnSpacing: 24,
                  columns: const [
                    DataColumn(label: Text('ACTION', style: AppTypography.caption)),
                    DataColumn(label: Text('RESOURCE', style: AppTypography.caption)),
                    DataColumn(label: Text('TENANT', style: AppTypography.caption)),
                    DataColumn(label: Text('DETAILS', style: AppTypography.caption)),
                    DataColumn(label: Text('TIMESTAMP', style: AppTypography.caption)),
                  ],
                  rows: _auditLogs.map((log) {
                    final action = log['action'] ?? 'LOG';
                    return DataRow(cells: [
                      DataCell(StatusBadge(status: action)),
                      DataCell(Text(log['resource'] ?? 'system', style: const TextStyle(fontWeight: FontWeight.w600))),
                      DataCell(Text(log['tenant_id'] ?? 'platform', style: const TextStyle(fontFamily: 'monospace', fontSize: 11))),
                      DataCell(
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 320),
                          child: Text(log['details'] ?? '', style: const TextStyle(fontSize: 12), maxLines: 2, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                      DataCell(Text(log['created_at'] != null ? log['created_at'].toString().split('.').first : 'N/A', style: const TextStyle(fontSize: 12))),
                    ]);
                  }).toList(),
                ),
              ),
            ),
          ),
      ],
    );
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
          if (['overview', 'vendors', 'plans', 'features', 'overrides', 'licenses', 'devices', 'audit', 'settings'].contains(routeId)) {
            _selectSection(routeId);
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
