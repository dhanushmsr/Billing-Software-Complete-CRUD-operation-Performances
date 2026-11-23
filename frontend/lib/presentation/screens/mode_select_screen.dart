import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants.dart';
import '../../services/io_utils.dart';
import '../../services/offline_license_service.dart';
import '../../services/saas_auth_service.dart';
import '../providers/app_state_provider.dart';
import '../providers/catalog_provider.dart';
import 'offline_activation_screen.dart';
import 'offline_setup_screen.dart';
import 'saas_login_screen.dart';
import 'standalone_main_shell.dart';

class ModeSelectScreen extends StatelessWidget {
  const ModeSelectScreen({super.key});

  Future<void> _launchOfflineMode(BuildContext context) async {
    final appState = context.read<AppStateProvider>();
    await appState.selectMode(AppMode.offlineStandalone);
    if (context.mounted) {
      context.read<CatalogProvider>().loadCatalog();
    }

    final licenseService = context.read<OfflineLicenseService>();
    final isActivated = await licenseService.isActivated();

    if (!context.mounted) return;

    if (!isActivated) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const OfflineActivationScreen()),
      );
    } else {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => appState.isSetupComplete ? const StandaloneMainShell() : const OfflineSetupScreen(),
        ),
      );
    }
  }

  void _showDownloadExeModal(BuildContext context) {
    final formKey = GlobalKey<FormState>();
    final bizCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    bool isSubmitting = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
              contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF059669).withAlpha(30),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.download_for_offline_rounded, color: Color(0xFF059669), size: 28),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Download Standalone .EXE',
                          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: Color(0xFF0F172A)),
                        ),
                        Text(
                          'Windows Offline Edition • Lifetime Single PC',
                          style: TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Form(
                  key: formKey,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF3C7),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFFDE68A)),
                          ),
                          child: const Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(Icons.lock_clock_rounded, color: Color(0xFFB45309), size: 20),
                              SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Payment Required for Lifetime Key:\nThis installer runs offline bound to your PC. To receive your hardware activation key and tax invoice (₹4,999 One-Time), please provide your contact details.',
                                  style: TextStyle(color: Color(0xFF92400E), fontSize: 11, height: 1.4, fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: bizCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Business / Shop Name',
                            prefixIcon: Icon(Icons.store_rounded),
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter business name' : null,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: emailCtrl,
                          keyboardType: TextInputType.emailAddress,
                          decoration: const InputDecoration(
                            labelText: 'Email Address (For Key & Invoice)',
                            prefixIcon: Icon(Icons.email_outlined),
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          validator: (v) => (v == null || !v.contains('@')) ? 'Enter a valid email' : null,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: phoneCtrl,
                          keyboardType: TextInputType.phone,
                          decoration: const InputDecoration(
                            labelText: 'Mobile Phone / WhatsApp Number',
                            prefixIcon: Icon(Icons.phone_android_rounded),
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          validator: (v) => (v == null || v.trim().length < 8) ? 'Enter valid phone number' : null,
                        ),
                        const SizedBox(height: 20),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: isSubmitting ? null : () => Navigator.pop(dialogCtx),
                              child: const Text('Cancel'),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.icon(
                              onPressed: isSubmitting
                                  ? null
                                  : () async {
                                      if (!formKey.currentState!.validate()) return;
                                      setModalState(() => isSubmitting = true);

                                      final result = await context.read<SaasAuthService>().requestOfflineDownload(
                                            businessName: bizCtrl.text.trim(),
                                            email: emailCtrl.text.trim(),
                                            phone: phoneCtrl.text.trim(),
                                          );

                                      final downloadUrl = result['download_url'] as String? ??
                                          'https://github.com/dhanushmsr/Billing-Software-Complete-CRUD-operation-Performances/releases/download/v1.0.0/UniversalBilling-Standalone-Windows.exe';

                                      // Trigger browser binary download
                                      triggerDownloadOrOpenUrl(downloadUrl, filename: 'UniversalBilling-Standalone-Windows.exe');

                                      if (!context.mounted) return;
                                      Navigator.pop(dialogCtx);

                                      _showDownloadCompletedAlert(
                                        context,
                                        bizName: bizCtrl.text.trim(),
                                        email: emailCtrl.text.trim(),
                                        phone: phoneCtrl.text.trim(),
                                      );
                                    },
                              icon: isSubmitting
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                    )
                                  : const Icon(Icons.download_rounded, size: 18),
                              label: const Text('Download .EXE & Request Key'),
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFF0F172A),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showDownloadCompletedAlert(
    BuildContext context, {
    required String bizName,
    required String email,
    required String phone,
  }) {
    showDialog(
      context: context,
      builder: (alertCtx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Row(
            children: [
              Icon(Icons.check_circle_rounded, color: Color(0xFF10B981), size: 30),
              SizedBox(width: 12),
              Text('Download Initiated!', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'UniversalBilling-Standalone-Windows.exe is downloading.',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0F172A)),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('• Business: $bizName', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text('• Email: $email', style: const TextStyle(fontSize: 12)),
                    const SizedBox(height: 4),
                    Text('• Phone: $phone', style: const TextStyle(fontSize: 12)),
                    const SizedBox(height: 8),
                    const Text(
                      'Payment & Activation Instructions Dispatched:\nWe sent an invoice for ₹4,999 One-Time Lifetime License to your email & WhatsApp. Once you launch the .exe on your shop PC, copy your Machine Fingerprint and enter the key sent to you.',
                      style: TextStyle(fontSize: 11, color: Color(0xFF475569), height: 1.4),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(alertCtx),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF0F172A),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text('OK, Understood'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24.0),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Header
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: theme.colorScheme.primary.withAlpha(50),
                        blurRadius: 20,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: const Icon(Icons.receipt_long_rounded, size: 48, color: Colors.white),
                ),
                const SizedBox(height: 20),
                Text(
                  'UNIVERSAL BILLING PLATFORM',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.2,
                    color: const Color(0xFF0F172A),
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  'Select your deployment mode to begin. You can migrate local data to the cloud at any time.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: const Color(0xFF64748B),
                    fontWeight: FontWeight.w500,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 40),

                // Mode Cards Row
                LayoutBuilder(
                  builder: (context, constraints) {
                    final isNarrow = constraints.maxWidth < 750;
                    if (isNarrow) {
                      return Column(
                        children: [
                          _buildModeCard(
                            context: context,
                            title: 'Offline Standalone Mode',
                            tag: 'SINGLE OPERATOR • 100% OFFLINE',
                            tagColor: const Color(0xFF059669),
                            description:
                                'Complete local billing for a single shop owner. Operates entirely without internet on local SQLite. No server or cloud setup required.',
                            features: [
                              'Works 100% offline without internet',
                              'Direct local SQLite database',
                              'No SaaS subscriptions or manager seats',
                              'High-speed POS & thermal receipt printing',
                              'Local backup & restore with SHA256 integrity',
                            ],
                            buttonLabel: 'Download Windows Standalone (.exe)',
                            isPrimary: true,
                            icon: Icons.storefront_rounded,
                            onTap: () => _showDownloadExeModal(context),
                            secondaryButtonLabel: 'Launch Web Sandbox Preview',
                            onSecondaryTap: () => _launchOfflineMode(context),
                          ),
                          const SizedBox(height: 24),
                          _buildModeCard(
                            context: context,
                            title: 'Online SaaS Cloud Mode',
                            tag: 'MULTI-USER • CLOUD SCALED',
                            tagColor: const Color(0xFF4F46E5),
                            description:
                                'Multi-tenant cloud platform for teams and multi-branch businesses. Requires FastAPI backend and MongoDB Atlas connection.',
                            features: [
                              'Multi-tenant cloud storage on MongoDB Atlas',
                              'Super Admin, Vendor, and Manager roles',
                              'Granular permissions & branch assignment',
                              'Dynamic subscription tiers (Basic, Pro, Pro Max)',
                              'Payment gateway & Razorpay webhook integration',
                            ],
                            buttonLabel: 'Connect to Online SaaS',
                            isPrimary: false,
                            icon: Icons.cloud_done_rounded,
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(builder: (_) => const SaasLoginScreen()),
                              );
                            },
                          ),
                        ],
                      );
                    }

                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _buildModeCard(
                            context: context,
                            title: 'Offline Standalone Mode',
                            tag: 'SINGLE OPERATOR • 100% OFFLINE',
                            tagColor: const Color(0xFF059669),
                            description:
                                'Complete local billing for a single shop owner. Operates entirely without internet on local SQLite. No server or cloud setup required.',
                            features: [
                              'Works 100% offline without internet',
                              'Direct local SQLite database',
                              'No SaaS subscriptions or manager seats',
                              'High-speed POS & thermal receipt printing',
                              'Local backup & restore with SHA256 integrity',
                            ],
                            buttonLabel: 'Download Windows Standalone (.exe)',
                            isPrimary: true,
                            icon: Icons.storefront_rounded,
                            onTap: () => _showDownloadExeModal(context),
                            secondaryButtonLabel: 'Launch Web Sandbox Preview',
                            onSecondaryTap: () => _launchOfflineMode(context),
                          ),
                        ),
                        const SizedBox(width: 24),
                        Expanded(
                          child: _buildModeCard(
                            context: context,
                            title: 'Online SaaS Cloud Mode',
                            tag: 'MULTI-USER • CLOUD SCALED',
                            tagColor: const Color(0xFF4F46E5),
                            description:
                                'Multi-tenant cloud platform for teams and multi-branch businesses. Requires FastAPI backend and MongoDB Atlas connection.',
                            features: [
                              'Multi-tenant cloud storage on MongoDB Atlas',
                              'Super Admin, Vendor, and Manager roles',
                              'Granular permissions & branch assignment',
                              'Dynamic subscription tiers (Basic, Pro, Pro Max)',
                              'Payment gateway & Razorpay webhook integration',
                            ],
                            buttonLabel: 'Connect to Online SaaS',
                            isPrimary: false,
                            icon: Icons.cloud_done_rounded,
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(builder: (_) => const SaasLoginScreen()),
                              );
                            },
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildModeCard({
    required BuildContext context,
    required String title,
    required String tag,
    required Color tagColor,
    required String description,
    required List<String> features,
    required String buttonLabel,
    required bool isPrimary,
    required IconData icon,
    required VoidCallback onTap,
    String? secondaryButtonLabel,
    VoidCallback? onSecondaryTap,
  }) {
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: isPrimary ? const Color(0xFF10B981) : const Color(0xFFE2E8F0),
          width: isPrimary ? 2 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(isPrimary ? 12 : 6),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: tagColor.withAlpha(25),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: tagColor, size: 28),
              ),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: tagColor.withAlpha(25),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    tag,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      color: tagColor,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Text(
            title,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            description,
            style: const TextStyle(
              fontSize: 13,
              color: Color(0xFF64748B),
              height: 1.4,
            ),
          ),
          const SizedBox(height: 20),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 16),
          ...features.map((f) => Padding(
                padding: const EdgeInsets.only(bottom: 8.0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.check_circle_rounded, size: 16, color: tagColor),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        f,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF334155),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              )),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: onTap,
              icon: Icon(isPrimary ? Icons.download_rounded : Icons.login_rounded, size: 18),
              label: Text(
                buttonLabel,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, letterSpacing: 0.3),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: isPrimary ? const Color(0xFF0F172A) : const Color(0xFF4F46E5),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                elevation: 0,
              ),
            ),
          ),
          if (secondaryButtonLabel != null && onSecondaryTap != null) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: onSecondaryTap,
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  side: BorderSide(color: Colors.grey.shade300),
                ),
                child: Text(
                  secondaryButtonLabel,
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: Colors.grey.shade700),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
