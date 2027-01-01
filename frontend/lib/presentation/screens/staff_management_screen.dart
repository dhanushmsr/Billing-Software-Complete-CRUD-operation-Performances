import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../services/saas_auth_service.dart';
import '../providers/saas_auth_provider.dart';

class StaffManagementScreen extends StatefulWidget {
  const StaffManagementScreen({super.key});

  @override
  State<StaffManagementScreen> createState() => _StaffManagementScreenState();
}

class _StaffManagementScreenState extends State<StaffManagementScreen> {
  bool _isLoading = true;
  List<Map<String, dynamic>> _users = [];
  Map<String, dynamic>? _subscription;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    final authService = context.read<SaasAuthService>();
    try {
      final users = await authService.getTenantUsers();
      final sub = await authService.getTenantSubscription();
      if (mounted) {
        setState(() {
          _users = users;
          _subscription = sub;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  void _showAddUserDialog() {
    final formKey = GlobalKey<FormState>();
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final passwordCtrl = TextEditingController();
    String selectedRole = 'MANAGER';
    final selectedPermissions = <String>{
      'catalog:read',
      'catalog:write',
      'billing:create',
      'billing:read',
      'reports:view',
    };

    final maxManagers = (_subscription?['max_managers'] as num?)?.toInt() ?? 2;
    final currentManagers = _users.where((u) => u['role'] == 'MANAGER' && u['is_active'] == true).length;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final isManagerLimitReached = selectedRole == 'MANAGER' && currentManagers >= maxManagers;

            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF4F46E5).withAlpha(25),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.person_add_rounded, color: Color(0xFF4F46E5)),
                  ),
                  const SizedBox(width: 12),
                  const Text('Add Staff Member', style: TextStyle(fontWeight: FontWeight.bold)),
                ],
              ),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Form(
                  key: formKey,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (isManagerLimitReached)
                          Container(
                            margin: const EdgeInsets.only(bottom: 16),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF2F2),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFFFCA5A5)),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.warning_amber_rounded, color: Color(0xFFDC2626)),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Plan seat quota reached ($currentManagers/$maxManagers managers). Upgrade subscription tier to add more managers.',
                                    style: const TextStyle(fontSize: 12, color: Color(0xFF991B1B)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        TextFormField(
                          controller: nameCtrl,
                          decoration: const InputDecoration(labelText: 'Full Name *', prefixIcon: Icon(Icons.badge_outlined)),
                          validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: emailCtrl,
                          decoration: const InputDecoration(labelText: 'Email Address *', prefixIcon: Icon(Icons.email_outlined)),
                          validator: (v) => v == null || !v.contains('@') ? 'Valid email required' : null,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: passwordCtrl,
                          obscureText: true,
                          decoration: const InputDecoration(labelText: 'Password *', prefixIcon: Icon(Icons.lock_outline)),
                          validator: (v) => v == null || v.length < 6 ? 'Min 6 characters' : null,
                        ),
                        const SizedBox(height: 16),
                        const Text('Staff Role', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        const SizedBox(height: 6),
                        SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(value: 'MANAGER', label: Text('Store Manager'), icon: Icon(Icons.manage_accounts_outlined)),
                            ButtonSegment(value: 'CASHIER', label: Text('Billing Cashier'), icon: Icon(Icons.point_of_sale_outlined)),
                          ],
                          selected: {selectedRole},
                          onSelectionChanged: (set) {
                            setDialogState(() {
                              selectedRole = set.first;
                              if (selectedRole == 'CASHIER') {
                                selectedPermissions.clear();
                                selectedPermissions.addAll(['billing:create', 'billing:read', 'catalog:read']);
                              } else {
                                selectedPermissions.addAll(['catalog:write', 'reports:view', 'inventory:view']);
                              }
                            });
                          },
                        ),
                        const SizedBox(height: 16),
                        const Text('Assigned Permissions', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            'billing:create',
                            'billing:read',
                            'billing:return',
                            'billing:void',
                            'billing:edit_finalized',
                            'catalog:read',
                            'catalog:write',
                            'inventory:adjust',
                            'excel:import',
                            'excel:export',
                            'reports:view',
                          ].map((perm) {
                            final isSelected = selectedPermissions.contains(perm);
                            return FilterChip(
                              label: Text(perm, style: const TextStyle(fontSize: 11)),
                              selected: isSelected,
                              onSelected: (sel) {
                                setDialogState(() {
                                  if (sel) {
                                    selectedPermissions.add(perm);
                                  } else {
                                    selectedPermissions.remove(perm);
                                  }
                                });
                              },
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogCtx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF4F46E5),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: isManagerLimitReached
                      ? null
                      : () async {
                          if (!formKey.currentState!.validate()) return;
                          try {
                            await context.read<SaasAuthService>().createTenantUser(
                                  email: emailCtrl.text.trim(),
                                  fullName: nameCtrl.text.trim(),
                                  password: passwordCtrl.text,
                                  role: selectedRole,
                                  permissions: selectedPermissions.toList(),
                                );
                            if (mounted) {
                              Navigator.pop(dialogCtx);
                              _loadData();
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Staff member created successfully!'),
                                  backgroundColor: Colors.green,
                                ),
                              );
                            }
                          } catch (e) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(e.toString().replaceAll('Exception: ', '')),
                                backgroundColor: Colors.red,
                              ),
                            );
                          }
                        },
                  child: const Text('Save Staff Account'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentUser = context.watch<SaasAuthProvider>().currentUser;
    final role = currentUser?.role.toUpperCase() ?? '';
    final isOwner = role == 'VENDOR_OWNER' || role == 'VENDOR_ADMIN' || role == 'OWNER' || role == 'SUPER_ADMIN';

    if (!isOwner) {
      return Scaffold(
        backgroundColor: const Color(0xFFF8FAFC),
        appBar: AppBar(
          title: const Text('Staff & Permissions', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
          backgroundColor: Colors.white,
          elevation: 0,
        ),
        body: Center(
          child: Container(
            padding: const EdgeInsets.all(24),
            constraints: const BoxConstraints(maxWidth: 450),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.gpp_bad_rounded, size: 54, color: Color(0xFFEF4444)),
                SizedBox(height: 16),
                Text('Access Restricted', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                SizedBox(height: 8),
                Text(
                  'Only Business Owners have authority to manage team members and edit employee permissions. Please contact your administrator.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFF64748B), fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final maxManagers = (_subscription?['max_managers'] as num?)?.toInt() ?? 2;
    final planName = _subscription?['plan_name'] as String? ?? 'Basic Business';
    final currentManagers = _users.where((u) => u['role'] == 'MANAGER' && u['is_active'] == true).length;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Staff & Manager Management', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
        backgroundColor: Colors.white,
        elevation: 0,
        leading: Navigator.canPop(context)
            ? IconButton(
                icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF0F172A)),
                tooltip: 'Back',
                onPressed: () => Navigator.maybePop(context),
              )
            : null,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loadData,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.cloud_off_rounded, size: 48, color: Colors.red),
                      const SizedBox(height: 12),
                      Text(_error!, style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 12),
                      ElevatedButton(onPressed: _loadData, child: const Text('Retry')),
                    ],
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(24),
                  children: [
                    // Subscription Plan & Seat Utilization Card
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
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFF4F46E5).withAlpha(20),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Icon(Icons.workspace_premium_rounded, color: Color(0xFF4F46E5), size: 32),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '$planName Tier',
                                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: Color(0xFF0F172A)),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Manager Seat Quota: $currentManagers of $maxManagers accounts allocated',
                                    style: TextStyle(
                                      color: currentManagers >= maxManagers ? Colors.red : Colors.grey.shade700,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF4F46E5),
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              onPressed: _showAddUserDialog,
                              icon: const Icon(Icons.add_rounded),
                              label: const Text('Add Staff'),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    const Text('Team Accounts', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    const SizedBox(height: 12),
                    if (_users.isEmpty)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.all(40),
                          child: Text('No manager or cashier accounts added yet.'),
                        ),
                      )
                    else
                      ..._users.map((u) {
                        final role = u['role'] as String? ?? 'CASHIER';
                        final isOwner = role == 'VENDOR_OWNER';
                        final isManager = role == 'MANAGER';
                        final permissions = (u['permissions'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [];

                        return Card(
                          elevation: 0,
                          margin: const EdgeInsets.only(bottom: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                CircleAvatar(
                                  backgroundColor: isOwner
                                      ? const Color(0xFFFEF3C7)
                                      : isManager
                                          ? const Color(0xFFEEF2FF)
                                          : const Color(0xFFECFDF5),
                                  child: Icon(
                                    isOwner
                                        ? Icons.stars_rounded
                                        : isManager
                                            ? Icons.manage_accounts_rounded
                                            : Icons.point_of_sale_rounded,
                                    color: isOwner
                                        ? const Color(0xFFD97706)
                                        : isManager
                                            ? const Color(0xFF4F46E5)
                                            : const Color(0xFF059669),
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Text(
                                            u['full_name'] as String? ?? '',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                          ),
                                          const SizedBox(width: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: isOwner
                                                  ? const Color(0xFFFEF3C7)
                                                  : isManager
                                                      ? const Color(0xFFEEF2FF)
                                                      : const Color(0xFFECFDF5),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              role,
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w800,
                                                color: isOwner
                                                    ? const Color(0xFFD97706)
                                                    : isManager
                                                        ? const Color(0xFF4F46E5)
                                                        : const Color(0xFF059669),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        u['email'] as String? ?? '',
                                        style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
                                      ),
                                      if (permissions.isNotEmpty) ...[
                                        const SizedBox(height: 8),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          children: permissions
                                              .map((p) => Chip(
                                                    label: Text(p, style: const TextStyle(fontSize: 10)),
                                                    padding: EdgeInsets.zero,
                                                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                                    visualDensity: VisualDensity.compact,
                                                  ))
                                              .toList(),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                if (!isOwner) ...[
                                  const SizedBox(width: 8),
                                  OutlinedButton.icon(
                                    onPressed: () => _showEditUserDialog(u),
                                    icon: const Icon(Icons.tune_rounded, size: 14),
                                    label: const Text('Edit Permissions', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                                    style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      }),
                  ],
                ),
    );
  }

  void _showEditUserDialog(Map<String, dynamic> user) {
    final nameCtrl = TextEditingController(text: user['full_name'] as String? ?? '');
    final passwordCtrl = TextEditingController();
    String selectedRole = user['role'] as String? ?? 'CASHIER';
    bool isActive = user['is_active'] != false;
    final currentPermissions = (user['permissions'] as List<dynamic>?)?.map((e) => e.toString()).toSet() ?? <String>{};

    const availablePermissions = [
      'billing:create',
      'billing:read',
      'billing:return',
      'billing:void',
      'billing:edit_finalized',
      'catalog:read',
      'catalog:write',
      'inventory:adjust',
      'excel:import',
      'excel:export',
      'reports:view',
    ];

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Row(
                children: [
                  const Icon(Icons.manage_accounts_rounded, color: Color(0xFF4F46E5)),
                  const SizedBox(width: 10),
                  Text('Edit Staff: ', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                ],
              ),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 500),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextFormField(
                        controller: nameCtrl,
                        decoration: const InputDecoration(labelText: 'Full Name', prefixIcon: Icon(Icons.badge_outlined)),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: passwordCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(labelText: 'Reset Password (leave empty to keep current)', prefixIcon: Icon(Icons.lock_outline)),
                      ),
                      const SizedBox(height: 16),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Account Active', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        subtitle: Text(isActive ? 'User can log in to the POS workspace' : 'Access blocked'),
                        value: isActive,
                        onChanged: (val) => setDialogState(() => isActive = val),
                      ),
                      const Divider(),
                      const SizedBox(height: 8),
                      const Text('Staff Role', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 6),
                      SegmentedButton<String>(
                        segments: const [
                          ButtonSegment(value: 'MANAGER', label: Text('Manager'), icon: Icon(Icons.manage_accounts_outlined)),
                          ButtonSegment(value: 'CASHIER', label: Text('Cashier'), icon: Icon(Icons.point_of_sale_outlined)),
                        ],
                        selected: {selectedRole},
                        onSelectionChanged: (set) => setDialogState(() => selectedRole = set.first),
                      ),
                      const SizedBox(height: 16),
                      const Text('Granular Permissions', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: availablePermissions.map((perm) {
                          final isSelected = currentPermissions.contains(perm);
                          return FilterChip(
                            label: Text(perm, style: const TextStyle(fontSize: 11)),
                            selected: isSelected,
                            onSelected: (sel) {
                              setDialogState(() {
                                if (sel) {
                                  currentPermissions.add(perm);
                                } else {
                                  currentPermissions.remove(perm);
                                }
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
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF4F46E5), foregroundColor: Colors.white),
                  onPressed: () async {
                    try {
                      await context.read<SaasAuthService>().updateTenantUser(
                            user['user_id'],
                            fullName: nameCtrl.text.trim(),
                            role: selectedRole,
                            permissions: currentPermissions.toList(),
                            isActive: isActive,
                            password: passwordCtrl.text.trim().isNotEmpty ? passwordCtrl.text.trim() : null,
                          );
                      if (mounted) {
                        Navigator.pop(ctx);
                        _loadData();
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Staff permissions updated successfully!'), backgroundColor: Colors.green),
                        );
                      }
                    } catch (e) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(e.toString().replaceAll('Exception: ', '')), backgroundColor: Colors.red),
                        );
                      }
                    }
                  },
                  child: const Text('Save Changes'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
