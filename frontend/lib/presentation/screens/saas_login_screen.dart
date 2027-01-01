import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../core/constants.dart';
import '../../services/remember_me_storage.dart';
import '../providers/app_state_provider.dart';
import '../providers/catalog_provider.dart';
import '../providers/saas_auth_provider.dart';
import 'mode_select_screen.dart';
import 'security_setup_screen.dart';
import 'standalone_main_shell.dart';
import 'super_admin_screen.dart';

class SaasLoginScreen extends StatefulWidget {
  const SaasLoginScreen({super.key});

  @override
  State<SaasLoginScreen> createState() => _SaasLoginScreenState();
}

class _SaasLoginScreenState extends State<SaasLoginScreen> {
  final _formKey = GlobalKey<FormState>();
  bool _isRegistering = false;
  bool _obscurePassword = true;
  bool _rememberMe = true;

  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _bizNameCtrl = TextEditingController();
  final _ownerNameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _taxIdCtrl = TextEditingController();

  String _selectedIndustry = 'general';
  String _selectedPlan = 'basic';

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    _loadSavedCredentials();
  }

  Future<void> _loadSavedCredentials() async {
    final saved = await loadRememberedCredentials();
    if (!mounted || saved == null) return;
    setState(() {
      _emailCtrl.text = saved['email'] ?? '';
      _rememberMe = true;
    });
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (!mounted || event is! KeyDownEvent) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      // If an EditableText is focused, onFieldSubmitted handles it unless it's not a TextFormField
      if (FocusManager.instance.primaryFocus?.context?.widget is EditableText) {
        return false;
      }
      final auth = context.read<SaasAuthProvider>();
      if (!auth.isLoading) {
        _handleSubmit();
        return true;
      }
    }
    return false;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _bizNameCtrl.dispose();
    _ownerNameCtrl.dispose();
    _phoneCtrl.dispose();
    _taxIdCtrl.dispose();
    super.dispose();
  }

  /// Two-step dialog: request an emailed code, then enter the code with a new password.
  Future<void> _showForgotPassword() async {
    final service = context.read<SaasAuthProvider>().authService;
    final emailCtrl = TextEditingController(text: _emailCtrl.text.trim());
    final codeCtrl = TextEditingController();
    final pwCtrl = TextEditingController();
    var codeSent = false;
    var busy = false;
    String? message;
    String? error;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          Future<void> run(Future<void> Function() action) async {
            setLocal(() {
              busy = true;
              error = null;
            });
            try {
              await action();
            } catch (e) {
              setLocal(() => error = e.toString().replaceAll('Exception: ', ''));
            } finally {
              setLocal(() => busy = false);
            }
          }

          return AlertDialog(
            title: const Text('Reset password'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!codeSent) ...[
                  const Text('Enter your account email. If it exists, we will send a one-time reset code.'),
                  const SizedBox(height: 12),
                  TextField(
                    controller: emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(labelText: 'Email', border: OutlineInputBorder()),
                  ),
                ] else ...[
                  Text(message ?? 'Enter the code from the email and choose a new password.'),
                  const SizedBox(height: 12),
                  TextField(
                    controller: codeCtrl,
                    decoration: const InputDecoration(labelText: 'Reset code', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: pwCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'New password', border: OutlineInputBorder()),
                  ),
                ],
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(error!, style: const TextStyle(color: Colors.red)),
                  ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
              FilledButton(
                onPressed: busy
                    ? null
                    : () => run(() async {
                          if (!codeSent) {
                            await service.requestPasswordReset(emailCtrl.text);
                            setLocal(() {
                              codeSent = true;
                              message = 'If that account exists, a code was emailed. It expires in 30 minutes.';
                            });
                          } else {
                            await service.resetPassword(code: codeCtrl.text, newPassword: pwCtrl.text);
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                                content: Text('Password updated. Please sign in with your new password.'),
                                backgroundColor: Colors.green,
                              ));
                            }
                          }
                        }),
                child: Text(codeSent ? 'Set new password' : 'Send code'),
              ),
            ],
          );
        },
      ),
    );
    emailCtrl.dispose();
    codeCtrl.dispose();
    pwCtrl.dispose();
  }

  /// Second-factor prompt: authenticator code, or a one-time recovery code. Allows retries.
  Future<bool> _promptForMfa(SaasAuthProvider auth) async {
    final ctrl = TextEditingController();
    var useRecovery = false;
    String? error;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Two-step verification'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(useRecovery
                  ? 'Enter one of your one-time recovery codes.'
                  : 'Enter the 6-digit code from your authenticator app.'),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                autofocus: true,
                keyboardType: useRecovery ? TextInputType.text : TextInputType.number,
                decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  labelText: useRecovery ? 'Recovery code' : 'Authenticator code',
                  errorText: error,
                ),
              ),
              TextButton(
                onPressed: () => setLocal(() {
                  useRecovery = !useRecovery;
                  ctrl.clear();
                  error = null;
                }),
                child: Text(useRecovery ? 'Use authenticator code' : 'Use a recovery code'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                final v = ctrl.text.trim();
                if (v.isEmpty) return;
                final done = await auth.completeMfa(code: useRecovery ? null : v, recoveryCode: useRecovery ? v : null);
                if (done) {
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } else {
                  setLocal(() => error = 'That code was not accepted. Try again.');
                }
              },
              child: const Text('Verify'),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
    if (ok != true) {
      auth.cancelMfa();
      return false;
    }
    return true;
  }

  Future<void> _handleSubmit() async {
    if (!_formKey.currentState!.validate()) return;

    final authProvider = context.read<SaasAuthProvider>();
    bool success;

    if (_isRegistering) {
      success = await authProvider.registerVendor(
        businessName: _bizNameCtrl.text.trim(),
        email: _emailCtrl.text.trim(),
        password: _passwordCtrl.text.trim(),
        ownerName: _ownerNameCtrl.text.trim(),
        phone: _phoneCtrl.text.trim(),
        taxId: _taxIdCtrl.text.trim(),
        industryType: _selectedIndustry,
        planId: _selectedPlan,
      );
    } else {
      success = await authProvider.login(
        _emailCtrl.text.trim(),
        _passwordCtrl.text.trim(),
      );
    }

    if (!mounted) return;
    if (!success && authProvider.awaitingMfa) {
      success = await _promptForMfa(authProvider);
      if (!mounted) return;
      if (!success && !authProvider.awaitingMfa && authProvider.errorMessage == null) return; // cancelled
    }
    if (!success && authProvider.registrationPendingApproval) {
      final pendingMsg = authProvider.pendingApprovalMessage ??
          'Your registration has been submitted and is pending Super Admin approval before you can sign in.';
      authProvider.clearPendingApproval();
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.hourglass_top_rounded, color: Color(0xFFD97706)),
              SizedBox(width: 10),
              Expanded(child: Text('Approval Pending')),
            ],
          ),
          content: Text(pendingMsg),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Back to Sign In'),
            ),
          ],
        ),
      );
      if (mounted) {
        setState(() {
          _isRegistering = false;
          _passwordCtrl.clear();
        });
      }
      return;
    }
    if (success) {
      if (_rememberMe) {
        await saveRememberedCredentials(_emailCtrl.text.trim());
      } else {
        await clearRememberedCredentials();
      }
      if (!mounted) return;
      final appState = context.read<AppStateProvider>();
      await appState.selectMode(AppMode.onlineSaas);
      if (mounted && !authProvider.securitySetupRequired) {
        context.read<CatalogProvider>().loadCatalog();
      }
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_isRegistering ? 'Vendor registered successfully!' : 'Login successful!'),
          backgroundColor: Colors.green,
        ),
      );
      if (authProvider.securitySetupRequired) {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (_) => const SecuritySetupScreen()),
          (route) => false,
        );
      } else if (authProvider.currentUser?.role == 'SUPER_ADMIN') {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (_) => const SuperAdminScreen()),
          (route) => false,
        );
      } else {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (_) => const StandaloneMainShell()),
          (route) => false,
        );
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(authProvider.errorMessage ?? 'Authentication failed'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final authProvider = context.watch<SaasAuthProvider>();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Online SaaS Portal', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        elevation: 0,
        backgroundColor: Colors.white,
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
            constraints: const BoxConstraints(maxWidth: 480),
            child: Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Form(
                  key: _formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.cloud_done_rounded, color: Colors.white, size: 24),
                            SizedBox(width: 10),
                            Text(
                              'UNIVERSAL CLOUD SAAS',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w900,
                                fontSize: 14,
                                letterSpacing: 0.8,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        _isRegistering ? 'Register New Business' : 'Sign in to Workspace',
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 22, color: Color(0xFF0F172A)),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _isRegistering
                            ? 'Create your multi-branch enterprise vendor tenant on the cloud'
                            : 'Super Admin, Vendor Owner, Manager, or Cashier sign in',
                        style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 24),
                      if (_isRegistering) ...[
                        TextFormField(
                          controller: _bizNameCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Business / Company Name',
                            prefixIcon: Icon(Icons.store_rounded),
                            border: OutlineInputBorder(),
                          ),
                          validator: (v) => v?.trim().isEmpty == true ? 'Required' : null,
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _ownerNameCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Owner Full Name',
                            prefixIcon: Icon(Icons.person_rounded),
                            border: OutlineInputBorder(),
                          ),
                          validator: (v) => v?.trim().isEmpty == true ? 'Required' : null,
                        ),
                        const SizedBox(height: 14),
                        TextFormField(
                          controller: _taxIdCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Tax ID / GSTIN (Optional)',
                            prefixIcon: Icon(Icons.receipt_rounded),
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      TextFormField(
                        controller: _emailCtrl,
                        keyboardType: TextInputType.emailAddress,
                        textInputAction: TextInputAction.next,
                        onFieldSubmitted: (_) {
                          if (_passwordCtrl.text.isNotEmpty && !authProvider.isLoading) {
                            _handleSubmit();
                          } else {
                            FocusScope.of(context).nextFocus();
                          }
                        },
                        decoration: InputDecoration(
                          labelText: _isRegistering ? 'Email Address' : 'Email Address or Username',
                          prefixIcon: const Icon(Icons.person_outline_rounded),
                          border: const OutlineInputBorder(),
                        ),
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) {
                            return _isRegistering ? 'Enter valid business email' : 'Enter email or username';
                          }
                          if (_isRegistering && !v.contains('@')) {
                            return 'Enter a valid email address';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _passwordCtrl,
                        obscureText: _obscurePassword,
                        textInputAction: TextInputAction.done,
                        onFieldSubmitted: (_) {
                          if (!authProvider.isLoading) _handleSubmit();
                        },
                        decoration: InputDecoration(
                          labelText: 'Password',
                          prefixIcon: const Icon(Icons.lock_outline_rounded),
                          suffixIcon: IconButton(
                            icon: Icon(_obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18),
                            onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                          ),
                          border: const OutlineInputBorder(),
                        ),
                        validator: (v) {
                          if (v == null || v.isEmpty) {
                            return 'Enter password';
                          }
                          if (_isRegistering && v.length < 6) {
                            return 'Minimum 6 characters for new account';
                          }
                          return null;
                        },
                      ),
                      if (!_isRegistering) ...[
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            InkWell(
                              onTap: () => setState(() => _rememberMe = !_rememberMe),
                              borderRadius: BorderRadius.circular(6),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Checkbox(
                                    value: _rememberMe,
                                    onChanged: (v) => setState(() => _rememberMe = v ?? false),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  const Text('Remember me', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
                                ],
                              ),
                            ),
                            TextButton(
                              onPressed: _showForgotPassword,
                              child: const Text('Forgot password?', style: TextStyle(fontSize: 13)),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 18),
                      FilledButton(
                        onPressed: authProvider.isLoading ? null : _handleSubmit,
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          backgroundColor: const Color(0xFF0F172A),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        child: authProvider.isLoading
                            ? const SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                              )
                            : Text(
                                _isRegistering ? 'Create Tenant & Get Started' : 'Sign In',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                              ),
                      ),
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: () {
                          setState(() => _isRegistering = !_isRegistering);
                        },
                        child: Text(
                          _isRegistering
                              ? 'Already have an account? Sign In'
                              : 'Don\'t have an account? Register your Business',
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                        ),
                      ),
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
                        icon: const Icon(Icons.arrow_back_rounded, size: 14, color: Color(0xFF64748B)),
                        label: const Text(
                          'Switch to Offline Standalone Mode',
                          style: TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
