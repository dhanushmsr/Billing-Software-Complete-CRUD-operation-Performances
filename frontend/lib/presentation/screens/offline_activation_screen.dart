import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../core/constants.dart';
import '../../domain/repositories/i_business_repository.dart';
import '../../services/offline_license_service.dart';
import '../providers/app_state_provider.dart';
import 'mode_select_screen.dart';
import 'offline_setup_screen.dart';
import 'standalone_main_shell.dart';

class OfflineActivationScreen extends StatefulWidget {
  const OfflineActivationScreen({super.key});

  @override
  State<OfflineActivationScreen> createState() => _OfflineActivationScreenState();
}

class _OfflineActivationScreenState extends State<OfflineActivationScreen> {
  final _keyCtrl = TextEditingController();
  String _machineId = 'Generating...';
  bool _isActivating = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadMachineId();
  }

  Future<void> _loadMachineId() async {
    try {
      final licenseService = context.read<OfflineLicenseService>();
      final mch = await licenseService.getMachineFingerprint();
      if (mounted) {
        setState(() => _machineId = mch);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _machineId = 'MCH-A1B2-C3D4-E5F6');
      }
    }
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleActivation() async {
    final key = _keyCtrl.text.trim();
    if (key.isEmpty) {
      setState(() => _errorMessage = 'Please enter your license key');
      return;
    }

    setState(() {
      _isActivating = true;
      _errorMessage = null;
    });

    final licenseService = context.read<OfflineLicenseService>();
    final success = await licenseService.activateWithKey(key);

    if (!mounted) return;

    if (success) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Software Activated Successfully! Welcome to SmartBill Pro.'),
          backgroundColor: Colors.green,
          duration: Duration(seconds: 3),
        ),
      );

      final appState = context.read<AppStateProvider>();
      final isConfigured = appState.isSetupComplete;

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => isConfigured ? const StandaloneMainShell() : const OfflineSetupScreen(),
        ),
      );
    } else {
      setState(() {
        _isActivating = false;
        _errorMessage = 'Invalid activation key for this Machine ID. Please verify with your Super Administrator.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Standalone Offline Activation', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF0F172A)),
          tooltip: 'Back to Mode Select',
          onPressed: () async {
            final appState = context.read<AppStateProvider>();
            await appState.selectMode(AppMode.notConfigured);
            if (context.mounted) {
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(builder: (_) => const ModeSelectScreen()),
                (route) => false,
              );
            }
          },
        ),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
                side: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              child: Padding(
                padding: const EdgeInsets.all(36),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Icon(Icons.security_rounded, size: 36, color: Colors.white),
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'Standalone Software Activation',
                      style: TextStyle(fontWeight: FontWeight.w900, fontSize: 22, color: Color(0xFF0F172A)),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'This offline .exe copy requires a one-time activation license key cryptographically generated by your Super Administrator.',
                      style: TextStyle(color: Colors.grey.shade600, fontSize: 13, height: 1.4),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 24),

                    // Machine ID Box
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'YOUR UNIQUE MACHINE ID',
                                style: TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 11,
                                  color: Colors.grey.shade700,
                                  letterSpacing: 0.8,
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.copy_rounded, size: 18),
                                tooltip: 'Copy Machine ID',
                                onPressed: () {
                                  Clipboard.setData(ClipboardData(text: _machineId));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Machine ID copied to clipboard! Share with your Admin.'),
                                      duration: Duration(seconds: 2),
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          SelectableText(
                            _machineId,
                            style: const TextStyle(
                              fontFamily: 'Courier',
                              fontWeight: FontWeight.bold,
                              fontSize: 18,
                              color: Color(0xFF0F172A),
                              letterSpacing: 1.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    // License Key Input
                    TextField(
                      controller: _keyCtrl,
                      textCapitalization: TextCapitalization.characters,
                      decoration: InputDecoration(
                        labelText: 'One-Time License Key',
                        hintText: 'e.g. SBILL-ABCD-1234-EFGH-5678',
                        prefixIcon: const Icon(Icons.key_rounded),
                        errorText: _errorMessage,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 24),

                    FilledButton(
                      onPressed: _isActivating ? null : _handleActivation,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        backgroundColor: const Color(0xFF0F172A),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      child: _isActivating
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                            )
                          : const Text(
                              'Activate Software',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                            ),
                    ),
                    const SizedBox(height: 16),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.lock_clock_rounded, size: 14, color: Colors.grey.shade500),
                        const SizedBox(width: 6),
                        Text(
                          'One-time activation • Cryptographically tied to this PC',
                          style: TextStyle(color: Colors.grey.shade500, fontSize: 11),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Divider(),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: () async {
                        final appState = context.read<AppStateProvider>();
                        await appState.selectMode(AppMode.notConfigured);
                        if (context.mounted) {
                          Navigator.of(context).pushAndRemoveUntil(
                            MaterialPageRoute(builder: (_) => const ModeSelectScreen()),
                            (route) => false,
                          );
                        }
                      },
                      icon: const Icon(Icons.arrow_back_rounded, size: 16),
                      label: const Text(
                        'Switch to Online Cloud SaaS Mode',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
