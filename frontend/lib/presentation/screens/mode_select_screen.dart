import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants.dart';
import '../../services/offline_license_service.dart';
import '../providers/app_state_provider.dart';
import 'offline_activation_screen.dart';
import 'offline_setup_screen.dart';
import 'saas_login_screen.dart';
import 'standalone_main_shell.dart';

class ModeSelectScreen extends StatelessWidget {
  const ModeSelectScreen({super.key});

  Future<void> _launchOfflineMode(BuildContext context) async {
    final appState = context.read<AppStateProvider>();
    await appState.selectMode(AppMode.offlineStandalone);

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
                            buttonLabel: 'Launch Offline Standalone',
                            isPrimary: true,
                            icon: Icons.storefront_rounded,
                            onTap: () => _launchOfflineMode(context),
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
                            buttonLabel: 'Launch Offline Standalone',
                            isPrimary: true,
                            icon: Icons.storefront_rounded,
                            onTap: () => _launchOfflineMode(context),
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
            child: ElevatedButton(
              onPressed: onTap,
              style: ElevatedButton.styleFrom(
                backgroundColor: isPrimary ? const Color(0xFF0F172A) : const Color(0xFF4F46E5),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                elevation: 0,
              ),
              child: Text(
                buttonLabel,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, letterSpacing: 0.3),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
