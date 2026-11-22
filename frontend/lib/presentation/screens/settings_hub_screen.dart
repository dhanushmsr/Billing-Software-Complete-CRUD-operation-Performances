import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants.dart';
import '../../domain/models/industry_config.dart';
import '../providers/app_state_provider.dart';
import '../providers/saas_auth_provider.dart';
import 'backup_screen.dart';
import 'industry_settings_screen.dart';
import 'invoice_designer_screen.dart';
import 'mode_select_screen.dart';
import 'offline_setup_screen.dart';
import 'staff_management_screen.dart';

class SettingsHubScreen extends StatelessWidget {
  const SettingsHubScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final business = context.watch<AppStateProvider>().businessProfile;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.settings_suggest_rounded, color: Colors.white, size: 24),
              ),
              const SizedBox(width: 16),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Settings & Customization',
                    style: TextStyle(fontWeight: FontWeight.w900, fontSize: 20, color: Color(0xFF0F172A)),
                  ),
                  Text(
                    'Configure business details, industry modules, invoice layouts, and data backups',
                    style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 24),

          // Business Profile Summary Card
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 28,
                    backgroundColor: const Color(0xFFEEF2FF),
                    child: Text(
                      (business?.name.isNotEmpty == true ? business!.name[0] : 'B').toUpperCase(),
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 22, color: Color(0xFF4338CA)),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          business?.name ?? 'Store Profile',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Tax/GSTIN: ${business?.taxId.isNotEmpty == true ? business!.taxId : "Not Set"} • Currency: ${business?.currencySymbol ?? "₹"} (${business?.currencyCode ?? "INR"})',
                          style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                        ),
                        if (business?.phone.isNotEmpty == true)
                          Text('Phone: ${business!.phone}', style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const OfflineSetupScreen()),
                      );
                    },
                    icon: const Icon(Icons.edit_outlined, size: 16),
                    label: const Text('Edit Profile'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),

          // Settings Options Grid / List
          if (context.watch<AppStateProvider>().appMode == AppMode.onlineSaas) ...[
            _buildActionTile(
              context,
              icon: Icons.people_alt_rounded,
              iconColor: const Color(0xFF4F46E5),
              iconBg: const Color(0xFFEEF2FF),
              title: 'Staff & Team Permissions',
              subtitle: 'Manage Store Managers, Billing Cashiers, seat quota, and branch permissions',
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const StaffManagementScreen()),
                );
              },
            ),
            const SizedBox(height: 12),
          ],
          _buildActionTile(
            context,
            icon: Icons.receipt_long_rounded,
            iconColor: const Color(0xFF2563EB),
            iconBg: const Color(0xFFEFF6FF),
            title: 'Invoice & Receipt Designer',
            subtitle: 'Customize 58mm/80mm thermal receipts, A4/A5 documents, UPI QR code, tax breakdown, and columns',
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const InvoiceDesignerScreen()),
              );
            },
          ),
          const SizedBox(height: 12),
          _buildActionTile(
            context,
            icon: Icons.category_rounded,
            iconColor: const Color(0xFF7C3AED),
            iconBg: const Color(0xFFF5F3FF),
            title: 'Industry Modules & Templates',
            subtitle: 'Activate Pharmacy (batches, expiry), Supermarket (barcodes, weights), Fashion, Restaurant (tables, KOT), Electronics (IMEI/SN), Wholesale',
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const IndustrySettingsScreen()),
              );
            },
          ),
          const SizedBox(height: 12),
          _buildActionTile(
            context,
            icon: Icons.security_rounded,
            iconColor: const Color(0xFF059669),
            iconBg: const Color(0xFFECFDF5),
            title: 'Database Backup & Disaster Recovery',
            subtitle: 'Generate SHA256-verified local JSON snapshots, export to external drive, and restore safely',
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const BackupScreen()),
              );
            },
          ),
          const SizedBox(height: 12),
          _buildActionTile(
            context,
            icon: Icons.cloud_upload_rounded,
            iconColor: const Color(0xFFEA580C),
            iconBg: const Color(0xFFFFF7ED),
            title: 'Cloud SaaS Migration Assistant',
            subtitle: 'Seamlessly upgrade from offline standalone to cloud multi-tenant SaaS workspace',
            onTap: () {
              _showMigrationDialog(context);
            },
          ),
          const SizedBox(height: 12),
          _buildActionTile(
            context,
            icon: Icons.logout_rounded,
            iconColor: const Color(0xFFEF4444),
            iconBg: const Color(0xFFFEF2F2),
            title: 'Sign Out & Clear Storage',
            subtitle: 'Revoke server access token, wipe cached credentials, and reset local workspace session',
            onTap: () {
              _handleLogout(context);
            },
          ),
        ],
      ),
    );
  }

  Future<void> _handleLogout(BuildContext context) async {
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

  Widget _buildActionTile(
    BuildContext context, {
    required IconData icon,
    required Color iconColor,
    required Color iconBg,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: iconColor, size: 26),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: Color(0xFF0F172A)),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(color: Colors.grey.shade600, fontSize: 13, height: 1.3),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              const Icon(Icons.chevron_right_rounded, color: Color(0xFF94A3B8)),
            ],
          ),
        ),
      ),
    );
  }

  void _showMigrationDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.cloud_upload_rounded, color: Color(0xFFEA580C)),
            SizedBox(width: 12),
            Text('Upgrade to Cloud SaaS', style: TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Online SaaS mode enables multi-branch management, manager & cashier accounts with granular permissions, and dynamic subscription plans.',
              style: TextStyle(fontSize: 13, height: 1.4),
            ),
            SizedBox(height: 12),
            Text(
              'Your existing offline SQLite products, categories, and sales history can be exported with cryptographic SHA256 integrity and uploaded directly to your cloud tenant.',
              style: TextStyle(fontSize: 13, color: Colors.black87, height: 1.4),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Connect your SaaS account in the Online Portal to sync.')),
              );
            },
            child: const Text('Connect Cloud Tenant'),
          ),
        ],
      ),
    );
  }
}
