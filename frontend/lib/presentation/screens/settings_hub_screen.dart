import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants.dart';
import '../../services/saas_auth_service.dart';
import '../providers/app_state_provider.dart';
import '../providers/saas_auth_provider.dart';
import 'backup_screen.dart';
import 'customization_center_screen.dart';
import 'industry_settings_screen.dart';
import 'invoice_designer_screen.dart';
import 'mode_select_screen.dart';
import 'offline_setup_screen.dart';
import 'saas_login_screen.dart';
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
          _buildActionTile(
            context,
            icon: Icons.tune_rounded,
            iconColor: const Color(0xFF0284C7),
            iconBg: const Color(0xFFE0F2FE),
            title: 'Business Customization Center',
            subtitle: 'Configure company legal profile, multi-branch stores, inventory tracking rules, and billing/POS policies',
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const CustomizationCenterScreen()),
              );
            },
          ),
          const SizedBox(height: 12),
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
            _buildActionTile(
              context,
              icon: Icons.devices_rounded,
              iconColor: const Color(0xFF0D9488),
              iconBg: const Color(0xFFCCFBF1),
              title: 'Device Terminals & Security',
              subtitle: 'View authorized POS terminals, inspect device hardware fingerprints, and revoke compromised devices',
              onTap: () => _showDeviceManagementDialog(context),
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
          if (context.watch<SaasAuthProvider>().isAuthenticated) ...[
            _buildActionTile(
              context,
              icon: Icons.password_rounded,
              iconColor: const Color(0xFF0284C7),
              iconBg: const Color(0xFFE0F2FE),
              title: 'Update Account Password',
              subtitle: 'Change your current or temporary password to a new personal password',
              onTap: () => _showChangePasswordDialog(context),
            ),
            const SizedBox(height: 12),
          ],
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

  void _showChangePasswordDialog(BuildContext context) {
    final currentCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    bool obscure = true;
    bool saving = false;
    String? errorMsg;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Row(
            children: [
              Icon(Icons.password_rounded, color: Color(0xFF0284C7)),
              SizedBox(width: 10),
              Text('Update Password', style: TextStyle(fontWeight: FontWeight.bold)),
            ],
          ),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Enter your current (or temporary) password and choose a new password (min 10 characters with mixed case, digits, or symbols).',
                  style: TextStyle(fontSize: 12, color: Colors.black54),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: currentCtrl,
                  obscureText: obscure,
                  decoration: const InputDecoration(labelText: 'Current Password *', isDense: true),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: newCtrl,
                  obscureText: obscure,
                  decoration: InputDecoration(
                    labelText: 'New Password *',
                    isDense: true,
                    suffixIcon: IconButton(
                      icon: Icon(obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18),
                      onPressed: () => setModalState(() => obscure = !obscure),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: confirmCtrl,
                  obscureText: obscure,
                  decoration: const InputDecoration(labelText: 'Confirm New Password *', isDense: true),
                ),
                if (errorMsg != null) ...[
                  const SizedBox(height: 10),
                  Text(errorMsg!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: saving ? null : () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (currentCtrl.text.isEmpty || newCtrl.text.isEmpty) {
                        setModalState(() => errorMsg = 'All fields are required.');
                        return;
                      }
                      if (newCtrl.text != confirmCtrl.text) {
                        setModalState(() => errorMsg = 'New passwords do not match.');
                        return;
                      }
                      setModalState(() {
                        saving = true;
                        errorMsg = null;
                      });
                      try {
                        await context.read<SaasAuthProvider>().changePassword(currentCtrl.text, newCtrl.text);
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Password updated! Please sign in with your new password.'),
                              backgroundColor: Colors.green,
                            ),
                          );
                          Navigator.of(context).pushAndRemoveUntil(
                            MaterialPageRoute(builder: (_) => const SaasLoginScreen()),
                            (route) => false,
                          );
                        }
                      } catch (e) {
                        setModalState(() {
                          saving = false;
                          errorMsg = e.toString().replaceAll('Exception: ', '');
                        });
                      }
                    },
              child: Text(saving ? 'Updating...' : 'Update Password'),
            ),
          ],
        ),
      ),
    ).then((_) {
      currentCtrl.dispose();
      newCtrl.dispose();
      confirmCtrl.dispose();
    });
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

  void _showDeviceManagementDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Row(
                children: [
                  Icon(Icons.devices_rounded, color: Color(0xFF0D9488)),
                  SizedBox(width: 10),
                  Text('Registered POS Terminals & Devices', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                ],
              ),
              content: SizedBox(
                width: 550,
                child: FutureBuilder<List<Map<String, dynamic>>>(
                  future: context.read<SaasAuthService>().listRegisteredDevices(),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator()));
                    }
                    if (snapshot.hasError) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Text('Error loading devices: ${snapshot.error}', style: const TextStyle(color: Colors.red)),
                        ),
                      );
                    }
                    final devices = snapshot.data ?? [];
                    if (devices.isEmpty) {
                      return const Center(
                        child: Padding(
                          padding: EdgeInsets.all(40),
                          child: Text('No registered devices found for this store.'),
                        ),
                      );
                    }
                    return ListView.separated(
                      shrinkWrap: true,
                      itemCount: devices.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final d = devices[index];
                        final isActive = d['is_active'] != false;
                        final devName = d['device_name'] as String? ?? 'Terminal POS';
                        final ip = d['ip_address'] as String? ?? 'Unknown IP';
                        final fp = d['hardware_fingerprint'] as String? ?? d['device_id'] ?? '';
                        final shortFp = fp.length > 20 ? '${fp.substring(0, 10)}...${fp.substring(fp.length - 8)}' : fp;

                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                          leading: CircleAvatar(
                            backgroundColor: isActive ? const Color(0xFFCCFBF1) : Colors.grey.shade200,
                            child: Icon(
                              Icons.computer_rounded,
                              color: isActive ? const Color(0xFF0D9488) : Colors.grey,
                            ),
                          ),
                          title: Row(
                            children: [
                              Text(devName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                decoration: BoxDecoration(
                                  color: isActive ? const Color(0xFFECFDF5) : const Color(0xFFFEF2F2),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  isActive ? 'ACTIVE' : 'REVOKED',
                                  style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w800,
                                    color: isActive ? Colors.green.shade800 : Colors.red.shade800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          subtitle: Text(
                            'IP: $ip • Fingerprint: $shortFp',
                            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                          ),
                          trailing: isActive
                              ? TextButton(
                                  onPressed: () async {
                                    try {
                                      await context.read<SaasAuthService>().revokeDevice(d['device_id']);
                                      setDialogState(() {});
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(content: Text('Device access revoked successfully!'), backgroundColor: Colors.green),
                                      );
                                    } catch (e) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('Failed to revoke device: $e'), backgroundColor: Colors.red),
                                      );
                                    }
                                  },
                                  child: const Text('Revoke', style: TextStyle(color: Colors.red, fontSize: 12)),
                                )
                              : null,
                        );
                      },
                    );
                  },
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
              ],
            );
          },
        );
      },
    );
  }
}
