import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/saas_auth_provider.dart';
import 'saas_login_screen.dart';
import 'standalone_main_shell.dart';
import 'super_admin_screen.dart';

/// Shown right after sign-in when the server requires (a) a password change (temporary or
/// reset credentials) and/or (b) MFA enrollment (mandatory for Super Admin accounts).
class SecuritySetupScreen extends StatefulWidget {
  const SecuritySetupScreen({super.key});

  @override
  State<SecuritySetupScreen> createState() => _SecuritySetupScreenState();
}

class _SecuritySetupScreenState extends State<SecuritySetupScreen> {
  final _currentCtrl = TextEditingController();
  final _newCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  final _passwordForMfaCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();

  bool _busy = false;
  String? _error;
  String? _secret;
  List<String>? _recoveryCodes;

  @override
  void dispose() {
    _currentCtrl.dispose();
    _newCtrl.dispose();
    _confirmCtrl.dispose();
    _passwordForMfaCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceAll('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _goToLogin() {
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const SaasLoginScreen()),
      (route) => false,
    );
  }

  Future<void> _changePassword(SaasAuthProvider auth) => _run(() async {
        if (_newCtrl.text != _confirmCtrl.text) throw Exception('New passwords do not match');
        await auth.changePassword(_currentCtrl.text, _newCtrl.text);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Password updated! Please sign in with your new password.'), backgroundColor: Colors.green),
          );
          _goToLogin();
        }
      });

  Future<void> _startMfa(SaasAuthProvider auth) => _run(() async {
        final r = await auth.startMfaEnrollment(_passwordForMfaCtrl.text);
        setState(() => _secret = r['secret'] as String);
      });

  Future<void> _finishMfa(SaasAuthProvider auth) => _run(() async {
        final codes = await auth.finishMfaEnrollment(_codeCtrl.text);
        setState(() => _recoveryCodes = codes);
      });

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<SaasAuthProvider>();
    final user = auth.currentUser;
    final needsPassword = user?.mustChangePassword ?? false;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Secure your account'),
        actions: [
          TextButton(
            onPressed: () async {
              await auth.logout();
              _goToLogin();
            },
            child: const Text('Sign out'),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(_error!, style: const TextStyle(color: Colors.red)),
                ),
              if (!auth.isAuthenticated) ...[
                const Text('Your session has ended.', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                FilledButton(onPressed: _goToLogin, child: const Text('Back to Sign In')),
              ] else if (needsPassword)
                ..._passwordStep(auth)
              else
                ..._mfaStep(auth),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _passwordStep(SaasAuthProvider auth) => [
        const Text('Choose a new password', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        const Text('Your current password is temporary. At least 10 characters, mixing three of: lowercase, '
            'uppercase, digits, symbols. You will be signed out and must sign in again.'),
        const SizedBox(height: 16),
        TextField(controller: _currentCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Current (temporary) password', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: _newCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'New password', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: _confirmCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Confirm new password', border: OutlineInputBorder())),
        const SizedBox(height: 16),
        FilledButton(onPressed: _busy ? null : () => _changePassword(auth), child: const Text('Change password')),
      ];

  List<Widget> _mfaStep(SaasAuthProvider auth) {
    if (_recoveryCodes != null) {
      return [
        const Text('Save your recovery codes', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        const Text('Each code works once if you lose your authenticator. They will not be shown again.'),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(border: Border.all(color: Colors.black26), borderRadius: BorderRadius.circular(8)),
          child: SelectableText(_recoveryCodes!.join('\n'), style: const TextStyle(fontFamily: 'monospace', fontSize: 16)),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => Clipboard.setData(ClipboardData(text: _recoveryCodes!.join('\n'))),
          icon: const Icon(Icons.copy),
          label: const Text('Copy codes'),
        ),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: () {
            final isSuper = auth.currentUser?.role == 'SUPER_ADMIN';
            Navigator.of(context).pushAndRemoveUntil(
              MaterialPageRoute(builder: (_) => isSuper ? const SuperAdminScreen() : const StandaloneMainShell()),
              (route) => false,
            );
          },
          child: const Text("I've saved them — continue"),
        ),
      ];
    }
    return [
      const Text('Set up two-step verification', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      const Text('Super Admin accounts must use an authenticator app (Google Authenticator, Microsoft '
          'Authenticator, Authy, 1Password…).'),
      const SizedBox(height: 16),
      if (_secret == null) ...[
        TextField(controller: _passwordForMfaCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Confirm your password', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        FilledButton(onPressed: _busy ? null : () => _startMfa(auth), child: const Text('Continue')),
      ] else ...[
        const Text('In your authenticator app choose “Enter a setup key” and type this key (time-based):'),
        const SizedBox(height: 8),
        SelectableText(_secret!, style: const TextStyle(fontFamily: 'monospace', fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 16),
        TextField(controller: _codeCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Enter the 6-digit code to confirm', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        FilledButton(onPressed: _busy ? null : () => _finishMfa(auth), child: const Text('Verify and enable')),
      ],
    ];
  }
}
