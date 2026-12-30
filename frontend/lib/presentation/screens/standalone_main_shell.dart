import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../services/web_kv_storage.dart';
import '../navigation/nav_item.dart';
import '../providers/app_state_provider.dart';
import '../providers/billing_provider.dart';
import '../providers/catalog_provider.dart';
import '../providers/saas_auth_provider.dart';
import '../widgets/navigation/enterprise_sidebar.dart';
import '../widgets/navigation/enterprise_topbar.dart';
import '../widgets/navigation/global_search_dialog.dart';
import 'billing_screen.dart';
import 'customization_center_screen.dart';
import 'excel_center_screen.dart';
import 'inventory_screen.dart';
import 'invoice_designer_screen.dart';
import 'mode_select_screen.dart';
import 'reports_screen.dart';
import 'sales_screen.dart';
import 'settings_hub_screen.dart';
import 'staff_management_screen.dart';
import 'vendor_overview_screen.dart';

class StandaloneMainShell extends StatefulWidget {
  const StandaloneMainShell({super.key});

  @override
  State<StandaloneMainShell> createState() => _StandaloneMainShellState();
}

class _StandaloneMainShellState extends State<StandaloneMainShell> {
  static const _validSections = {
    'overview',
    'billing',
    'sales',
    'inventory',
    'excel',
    'reports',
    'staff',
    'customization',
    'designer',
    'settings',
  };

  String _activeSection = 'overview';
  bool _isSidebarCollapsed = false;

  @override
  void initState() {
    super.initState();
    final hashSec = getUrlHashSection();
    final savedSec = (hashSec != null && _validSections.contains(hashSec))
        ? hashSec
        : readWebKv('ub_vendor_section');
    if (savedSec != null && _validSections.contains(savedSec)) {
      _activeSection = savedSec;
    }
    // Default cashiers directly to billing desk if no saved section
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final auth = context.read<SaasAuthProvider>();
      final user = auth.currentUser;
      if (savedSec == null && user?.role.toUpperCase() == 'CASHIER') {
        _selectSection('billing');
      }
      if (auth.isAuthenticated) {
        context.read<CatalogProvider>().loadCatalog();
      }
    });
  }

  void _selectSection(String id) {
    setState(() => _activeSection = id);
    writeWebKv('ub_vendor_section', id);
    setUrlHashSection(id);
  }

  List<NavGroup> _buildNavGroups(bool isSaas, String role, SaasAuthProvider saasAuth) {
    final r = role.toUpperCase();
    final isOwner = !isSaas || (r == 'VENDOR_OWNER' || r == 'VENDOR_ADMIN' || r == 'OWNER' || r == 'SUPER_ADMIN');

    final groups = <NavGroup>[];

    // 1. Intelligence / Overview Group
    // Enforces Super Admin feature entitlement ('reports.advanced') and Staff permission ('reports:view')
    final canViewReports = isOwner || saasAuth.hasPermission('reports:view');
    final hasAdvancedReports = saasAuth.hasFeature('reports.advanced');

    if (canViewReports) {
      final intelItems = <NavItem>[
        const NavItem(id: 'overview', label: 'Store Overview', icon: Icons.dashboard_outlined, activeIcon: Icons.dashboard_rounded),
      ];
      if (hasAdvancedReports) {
        intelItems.add(
          const NavItem(id: 'reports', label: 'Reports & Analytics', icon: Icons.bar_chart_outlined, activeIcon: Icons.bar_chart_rounded),
        );
      }
      groups.add(NavGroup(title: 'Intelligence', items: intelItems));
    }

    // 2. Sales & POS Operations
    final canCreateBilling = isOwner || saasAuth.hasPermission('billing:create') || saasAuth.hasPermission('billing:*');
    final canReadBilling = isOwner || saasAuth.hasPermission('billing:read') || saasAuth.hasPermission('billing:*');
    final canReadCatalog = isOwner || saasAuth.hasPermission('catalog:read') || saasAuth.hasPermission('catalog:*');
    final canWriteCatalog = isOwner || saasAuth.hasPermission('catalog:write') || saasAuth.hasPermission('catalog:*');
    final hasCoreInventory = saasAuth.hasFeature('inventory.core');
    final hasExcelEntitlement = saasAuth.hasFeature('inventory.excel_import') || saasAuth.hasFeature('inventory.excel_export');

    final opItems = <NavItem>[];
    if (canCreateBilling || canReadBilling) {
      opItems.add(const NavItem(
        id: 'billing',
        label: 'POS Billing Desk',
        icon: Icons.point_of_sale_outlined,
        activeIcon: Icons.point_of_sale_rounded,
        badge: 'POS',
        badgeColor: AppColors.primary,
      ));
    }
    if (canReadBilling) {
      opItems.add(const NavItem(
        id: 'sales',
        label: 'Sales Ledger & Invoices',
        icon: Icons.receipt_long_outlined,
        activeIcon: Icons.receipt_long_rounded,
      ));
    }
    if (hasCoreInventory && canReadCatalog) {
      opItems.add(const NavItem(
        id: 'inventory',
        label: 'Product Inventory',
        icon: Icons.inventory_2_outlined,
        activeIcon: Icons.inventory_2_rounded,
      ));
    }
    if (hasCoreInventory && hasExcelEntitlement && (canWriteCatalog || saasAuth.hasPermission('excel:import'))) {
      opItems.add(const NavItem(
        id: 'excel',
        label: 'Excel Import / Export',
        icon: Icons.table_view_outlined,
        activeIcon: Icons.table_view_rounded,
      ));
    }

    if (opItems.isNotEmpty) {
      groups.add(NavGroup(title: 'Operations', items: opItems));
    }

    // 3. Management & Team (Strictly for Business Owners / Admins; hidden from managers & cashiers)
    if (isOwner) {
      final mgmtItems = <NavItem>[];
      if (isSaas) {
        mgmtItems.add(
          const NavItem(id: 'staff', label: 'Staff & Permissions', icon: Icons.people_outline_rounded, activeIcon: Icons.people_alt_rounded),
        );
      }
      mgmtItems.add(
        const NavItem(id: 'customization', label: 'Customization Center', icon: Icons.tune_outlined, activeIcon: Icons.tune_rounded),
      );
      if (saasAuth.hasFeature('invoice.custom_designer')) {
        mgmtItems.add(
          const NavItem(id: 'designer', label: 'Invoice Designer', icon: Icons.design_services_outlined, activeIcon: Icons.design_services_rounded),
        );
      }
      mgmtItems.add(
        const NavItem(id: 'settings', label: 'Store Settings Hub', icon: Icons.settings_outlined, activeIcon: Icons.settings_rounded),
      );

      groups.add(NavGroup(title: 'Administration', items: mgmtItems));
    }

    return groups;
  }

  bool _isSectionAllowed(String sectionId, bool isSaas, String role, SaasAuthProvider saasAuth) {
    final r = role.toUpperCase();
    final isOwner = !isSaas || (r == 'VENDOR_OWNER' || r == 'VENDOR_ADMIN' || r == 'OWNER' || r == 'SUPER_ADMIN');

    switch (sectionId) {
      case 'overview':
        return isOwner || saasAuth.hasPermission('reports:view');
      case 'reports':
        return (isOwner || saasAuth.hasPermission('reports:view')) && saasAuth.hasFeature('reports.advanced');
      case 'billing':
        return isOwner || saasAuth.hasPermission('billing:create') || saasAuth.hasPermission('billing:read');
      case 'sales':
        return isOwner || saasAuth.hasPermission('billing:read');
      case 'inventory':
        return saasAuth.hasFeature('inventory.core') && (isOwner || saasAuth.hasPermission('catalog:read') || saasAuth.hasPermission('inventory:adjust'));
      case 'excel':
        return saasAuth.hasFeature('inventory.core') &&
            (saasAuth.hasFeature('inventory.excel_import') || saasAuth.hasFeature('inventory.excel_export')) &&
            (isOwner || saasAuth.hasPermission('catalog:write') || saasAuth.hasPermission('excel:import'));
      case 'staff':
      case 'customization':
      case 'settings':
        return isOwner;
      case 'designer':
        return isOwner && saasAuth.hasFeature('invoice.custom_designer');
      default:
        return true;
    }
  }

  String _getFirstAllowedSection(bool isSaas, String role, SaasAuthProvider saasAuth) {
    const candidateSections = ['overview', 'billing', 'sales', 'inventory', 'reports'];
    for (final sec in candidateSections) {
      if (_isSectionAllowed(sec, isSaas, role, saasAuth)) {
        return sec;
      }
    }
    return 'billing';
  }

  Widget _buildActiveScreen(bool isSaas, String role, SaasAuthProvider saasAuth) {
    if (!_isSectionAllowed(_activeSection, isSaas, role, saasAuth)) {
      final fallback = _getFirstAllowedSection(isSaas, role, saasAuth);
      if (fallback != _activeSection) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _selectSection(fallback);
        });
      }
      return const Center(child: CircularProgressIndicator());
    }

    switch (_activeSection) {
      case 'overview':
        return VendorOverviewScreen(onNavigate: (sec) => _selectSection(sec));
      case 'billing':
        return const BillingScreen();
      case 'inventory':
        return const InventoryScreen();
      case 'excel':
        return const ExcelCenterScreen();
      case 'sales':
        return const SalesScreen();
      case 'reports':
        return ReportsScreen(onBack: () => _selectSection('overview'));
      case 'staff':
        return const StaffManagementScreen();
      case 'customization':
        return const CustomizationCenterScreen();
      case 'designer':
        return const InvoiceDesignerScreen();
      case 'settings':
        return const SettingsHubScreen();
      default:
        return const BillingScreen();
    }
  }

  String _getPageTitle() {
    switch (_activeSection) {
      case 'overview':
        return 'Executive Overview';
      case 'billing':
        return 'POS Billing & Quick Checkout';
      case 'inventory':
        return 'Catalogue & Stock Management';
      case 'excel':
        return 'Excel Bulk Operations & Ledgers';
      case 'sales':
        return 'Sales History & Invoices';
      case 'reports':
        return 'Business Reports & Analytics';
      case 'staff':
        return 'Team Members & Seat Quota';
      case 'customization':
        return 'Business Customization Center';
      case 'designer':
        return 'Visual Invoice Template Designer';
      case 'settings':
        return 'Store Settings Hub';
      default:
        return 'Universal Billing';
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppStateProvider>();
    final saasAuth = context.watch<SaasAuthProvider>();
    final isSaas = appState.appMode == AppMode.onlineSaas;
    final user = saasAuth.currentUser;
    final business = appState.businessProfile;
    final role = isSaas ? (user?.role ?? 'CASHIER') : 'LOCAL_ADMIN';

    final navGroups = _buildNavGroups(isSaas, role, saasAuth);

    final homeSection = _isSectionAllowed('overview', isSaas, role, saasAuth) ? 'overview' : 'billing';
    final canGoBack = _activeSection != homeSection;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 1024;

        return Scaffold(
          backgroundColor: AppColors.slate50,
          drawer: isWide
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
                    brandTitle: business?.name ?? 'UNIVERSAL BILLING',
                    subtitle: isSaas ? 'SaaS Multi-Tenant Cloud' : 'Offline Standalone',
                    userName: user?.fullName ?? business?.name ?? 'Store User',
                    userRole: role,
                    onLogout: () => _confirmLogout(context),
                  ),
                ),
          body: Row(
            children: [
              if (isWide)
                EnterpriseSidebar(
                  groups: navGroups,
                  activeItemId: _activeSection,
                  onItemSelected: (id) => _selectSection(id),
                  isCollapsed: _isSidebarCollapsed,
                  onToggleCollapse: () => setState(() => _isSidebarCollapsed = !_isSidebarCollapsed),
                  brandTitle: business?.name ?? 'UNIVERSAL BILLING',
                  subtitle: isSaas ? 'SaaS Multi-Tenant Cloud' : 'Offline Standalone',
                  userName: user?.fullName ?? business?.name ?? 'Store User',
                  userRole: role,
                  onLogout: () => _confirmLogout(context),
                ),
              Expanded(
                child: Builder(
                  builder: (scaffoldCtx) {
                    return Column(
                      children: [
                        EnterpriseTopbar(
                          pageTitle: _getPageTitle(),
                          breadcrumbs: [
                            business?.name ?? 'Store',
                            isSaas ? 'Cloud SaaS' : 'Standalone',
                            _getPageTitle(),
                          ],
                          onToggleSidebar: () {
                            if (isWide) {
                              setState(() => _isSidebarCollapsed = !_isSidebarCollapsed);
                            } else {
                              Scaffold.of(scaffoldCtx).openDrawer();
                            }
                          },
                          onSearchTriggered: () => _openSearchDialog(context),
                          modeLabel: isSaas ? 'ONLINE SAAS • $role' : 'OFFLINE STANDALONE • LOCAL',
                          isOnline: isSaas,
                          onBack: canGoBack ? () => _selectSection(homeSection) : null,
                          quickAction: _activeSection != 'billing'
                              ? FilledButton.icon(
                                  onPressed: () => _selectSection('billing'),
                                  icon: const Icon(Icons.point_of_sale_rounded, size: 16),
                                  label: const Text('+ Quick POS Sale'),
                                )
                              : null,
                        ),
                        Expanded(child: _buildActiveScreen(isSaas, role, saasAuth)),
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

  void _openSearchDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => GlobalSearchDialog(
        onNavigate: (routeId) {
          _selectSection(routeId);
        },
      ),
    );
  }

  Future<void> _confirmLogout(BuildContext context) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.logout_rounded, color: AppColors.danger, size: 22),
            const SizedBox(width: 10),
            Text('Sign Out & Clear Session', style: AppTypography.h2),
          ],
        ),
        content: Text(
          'This will revoke your active authentication token, wipe local cached session credentials, and safely return to the mode selection screen.',
          style: AppTypography.bodyRegular,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sign Out & Wipe'),
          ),
        ],
      ),
    );

    if (confirm == true && context.mounted) {
      final saasAuth = context.read<SaasAuthProvider>();
      await saasAuth.logout();
      context.read<BillingProvider>().clearCart();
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
}
