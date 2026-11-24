import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../navigation/nav_item.dart';
import '../providers/app_state_provider.dart';
import '../providers/billing_provider.dart';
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
  String _activeSection = 'overview';
  bool _isSidebarCollapsed = false;

  @override
  void initState() {
    super.initState();
    // Default cashiers directly to billing desk, owners/managers to overview
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final user = context.read<SaasAuthProvider>().currentUser;
      if (user?.role.toUpperCase() == 'CASHIER') {
        setState(() => _activeSection = 'billing');
      }
    });
  }

  List<NavGroup> _buildNavGroups(bool isSaas, String role) {
    final r = role.toUpperCase();
    final isCashier = isSaas && (r == 'CASHIER');
    final isOwner = !isSaas || (r == 'VENDOR_OWNER' || r == 'VENDOR_ADMIN' || r == 'OWNER' || r == 'SUPER_ADMIN');

    final groups = <NavGroup>[];

    // 1. Intelligence / Overview Group (Hidden for plain Cashiers)
    if (!isCashier) {
      groups.add(
        const NavGroup(
          title: 'Intelligence',
          items: [
            NavItem(id: 'overview', label: 'Store Overview', icon: Icons.dashboard_outlined, activeIcon: Icons.dashboard_rounded),
            NavItem(id: 'reports', label: 'Reports & Analytics', icon: Icons.bar_chart_outlined, activeIcon: Icons.bar_chart_rounded),
          ],
        ),
      );
    }

    // 2. Sales & POS Operations
    groups.add(
      NavGroup(
        title: 'Operations',
        items: [
          const NavItem(id: 'billing', label: 'POS Billing Desk', icon: Icons.point_of_sale_outlined, activeIcon: Icons.point_of_sale_rounded, badge: 'POS', badgeColor: AppColors.primary),
          const NavItem(id: 'sales', label: 'Sales Ledger & Invoices', icon: Icons.receipt_long_outlined, activeIcon: Icons.receipt_long_rounded),
          const NavItem(id: 'inventory', label: 'Product Inventory', icon: Icons.inventory_2_outlined, activeIcon: Icons.inventory_2_rounded),
          if (!isCashier)
            const NavItem(id: 'excel', label: 'Excel Import / Export', icon: Icons.table_view_outlined, activeIcon: Icons.table_view_rounded),
        ],
      ),
    );

    // 3. Management & Team (Only for Store Owners)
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
      mgmtItems.add(
        const NavItem(id: 'designer', label: 'Invoice Designer', icon: Icons.design_services_outlined, activeIcon: Icons.design_services_rounded),
      );
      mgmtItems.add(
        const NavItem(id: 'settings', label: 'Store Settings Hub', icon: Icons.settings_outlined, activeIcon: Icons.settings_rounded),
      );

      groups.add(NavGroup(title: 'Administration', items: mgmtItems));
    }

    return groups;
  }

  Widget _buildActiveScreen() {
    switch (_activeSection) {
      case 'overview':
        return VendorOverviewScreen(onNavigate: (sec) => setState(() => _activeSection = sec));
      case 'billing':
        return const BillingScreen();
      case 'inventory':
        return const InventoryScreen();
      case 'excel':
        return const ExcelCenterScreen();
      case 'sales':
        return const SalesScreen();
      case 'reports':
        return ReportsScreen(onBack: () => setState(() => _activeSection = 'overview'));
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

    final navGroups = _buildNavGroups(isSaas, role);

    final isCashier = isSaas && (role.toUpperCase() == 'CASHIER');
    final homeSection = isCashier ? 'billing' : 'overview';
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
                      setState(() => _activeSection = id);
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
                  onItemSelected: (id) => setState(() => _activeSection = id),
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
                          onBack: canGoBack ? () => setState(() => _activeSection = homeSection) : null,
                          quickAction: _activeSection != 'billing'
                              ? FilledButton.icon(
                                  onPressed: () => setState(() => _activeSection = 'billing'),
                                  icon: const Icon(Icons.point_of_sale_rounded, size: 16),
                                  label: const Text('+ Quick POS Sale'),
                                )
                              : null,
                        ),
                        Expanded(child: _buildActiveScreen()),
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
          setState(() => _activeSection = routeId);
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
