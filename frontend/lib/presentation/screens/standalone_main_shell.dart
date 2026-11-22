import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants.dart';
import '../providers/app_state_provider.dart';
import '../providers/billing_provider.dart';
import '../providers/saas_auth_provider.dart';
import 'billing_screen.dart';
import 'inventory_screen.dart';
import 'mode_select_screen.dart';
import 'sales_screen.dart';
import 'settings_hub_screen.dart';

class StandaloneMainShell extends StatefulWidget {
  const StandaloneMainShell({super.key});

  @override
  State<StandaloneMainShell> createState() => _StandaloneMainShellState();
}

class _StandaloneMainShellState extends State<StandaloneMainShell> {
  int _selectedIndex = 0;

  final List<Widget> _screens = const [
    BillingScreen(),
    InventoryScreen(),
    SalesScreen(),
    SettingsHubScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppStateProvider>();
    final saasAuth = context.watch<SaasAuthProvider>();
    final isSaas = appState.appMode == AppMode.onlineSaas;
    final business = appState.businessProfile;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        titleSpacing: 20,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Row(
                children: [
                  Icon(Icons.point_of_sale_rounded, color: Colors.white, size: 18),
                  SizedBox(width: 8),
                  Text(
                    'SMARTBILL',
                    style: TextStyle(fontWeight: FontWeight.w900, color: Colors.white, fontSize: 13, letterSpacing: 0.8),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Text(
              business?.name ?? 'Universal Billing',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: Color(0xFF0F172A)),
            ),
          ],
        ),
        actions: [
          Container(
            margin: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: isSaas ? const Color(0xFFEEF2FF) : const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: isSaas ? const Color(0xFFC7D2FE) : const Color(0xFFA7F3D0)),
            ),
            child: Row(
              children: [
                Icon(
                  isSaas ? Icons.cloud_done_rounded : Icons.wifi_off_rounded,
                  size: 14,
                  color: isSaas ? const Color(0xFF4F46E5) : const Color(0xFF059669),
                ),
                const SizedBox(width: 6),
                Text(
                  isSaas ? 'ONLINE SAAS • ${saasAuth.currentUser?.role ?? "CLOUD"}' : 'OFFLINE STANDALONE • LOCAL',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: isSaas ? const Color(0xFF4F46E5) : const Color(0xFF059669),
                    letterSpacing: 0.5,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Logout & Wipe Session',
            icon: const Icon(Icons.logout_rounded, color: Color(0xFFEF4444)),
            onPressed: () => _confirmLogout(context),
          ),
          const SizedBox(width: 8),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: Color(0xFFE2E8F0)),
        ),
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 800;

          if (isWide) {
            return Row(
              children: [
                NavigationRail(
                  selectedIndex: _selectedIndex,
                  onDestinationSelected: (idx) => setState(() => _selectedIndex = idx),
                  labelType: NavigationRailLabelType.all,
                  backgroundColor: Colors.white,
                  selectedIconTheme: const IconThemeData(color: Color(0xFF0F172A)),
                  unselectedIconTheme: const IconThemeData(color: Color(0xFF94A3B8)),
                  selectedLabelTextStyle: const TextStyle(
                    color: Color(0xFF0F172A),
                    fontWeight: FontWeight.w900,
                    fontSize: 11,
                  ),
                  unselectedLabelTextStyle: const TextStyle(
                    color: Color(0xFF64748B),
                    fontWeight: FontWeight.w600,
                    fontSize: 11,
                  ),
                  destinations: const [
                    NavigationRailDestination(
                      icon: Icon(Icons.receipt_long_outlined),
                      selectedIcon: Icon(Icons.receipt_long_rounded),
                      label: Text('Billing Desk'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.inventory_2_outlined),
                      selectedIcon: Icon(Icons.inventory_2_rounded),
                      label: Text('Products'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.analytics_outlined),
                      selectedIcon: Icon(Icons.analytics_rounded),
                      label: Text('Sales Ledger'),
                    ),
                    NavigationRailDestination(
                      icon: Icon(Icons.settings_outlined),
                      selectedIcon: Icon(Icons.settings_rounded),
                      label: Text('Settings'),
                    ),
                  ],
                ),
                const VerticalDivider(width: 1, color: Color(0xFFE2E8F0)),
                Expanded(child: _screens[_selectedIndex]),
              ],
            );
          } else {
            return _screens[_selectedIndex];
          }
        },
      ),
      bottomNavigationBar: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 800) {
            return NavigationBar(
              selectedIndex: _selectedIndex,
              onDestinationSelected: (idx) => setState(() => _selectedIndex = idx),
              backgroundColor: Colors.white,
              indicatorColor: const Color(0xFFEEF2FF),
              destinations: const [
                NavigationDestination(icon: Icon(Icons.receipt_long_rounded), label: 'Billing'),
                NavigationDestination(icon: Icon(Icons.inventory_2_rounded), label: 'Products'),
                NavigationDestination(icon: Icon(Icons.analytics_rounded), label: 'Sales'),
                NavigationDestination(icon: Icon(Icons.settings_rounded), label: 'Settings'),
              ],
            );
          }
          return const SizedBox.shrink();
        },
      ),
    );
  }

  Future<void> _confirmLogout(BuildContext context) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.logout_rounded, color: Color(0xFFEF4444)),
            SizedBox(width: 12),
            Text('Sign Out & Clear Session', style: TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Are you sure you want to sign out?',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
            ),
            SizedBox(height: 8),
            Text(
              'This will terminate your server-side session, revoke your active access token, and completely wipe cached authentication tokens and local user storage.',
              style: TextStyle(fontSize: 13, color: Colors.black87, height: 1.4),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Logout & Wipe Storage'),
          ),
        ],
      ),
    );

    if (confirm == true && context.mounted) {
      // 1. Invalidate session on server and wipe local token storage
      final saasAuth = context.read<SaasAuthProvider>();
      await saasAuth.logout();

      // 2. Clear in-memory cart
      context.read<BillingProvider>().clearCart();

      // 3. Reset app mode in AppStateProvider
      final appState = context.read<AppStateProvider>();
      await appState.selectMode(AppMode.notConfigured);

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Session terminated and local storage cleared successfully.'),
            backgroundColor: Color(0xFF0F172A),
          ),
        );
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const ModeSelectScreen()),
          (route) => false,
        );
      }
    }
  }
}
