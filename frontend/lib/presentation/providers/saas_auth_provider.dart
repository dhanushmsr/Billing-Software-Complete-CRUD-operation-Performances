import 'package:flutter/material.dart';
import '../../services/saas_auth_service.dart';

class SaasAuthProvider extends ChangeNotifier {
  final SaasAuthService _authService;

  SaasAuthUser? _currentUser;
  String? _token;
  bool _isLoading = false;
  String? _errorMessage;
  Map<String, dynamic> _tenantEntitlements = {};
  String? _pendingMfaToken;
  bool _registrationPendingApproval = false;
  String? _pendingApprovalMessage;

  SaasAuthProvider(this._authService);

  /// Exposed for screens that call account-recovery endpoints before any session exists.
  SaasAuthService get authService => _authService;

  /// Set after a correct password when the account needs a second factor.
  bool get awaitingMfa => _pendingMfaToken != null;

  /// Set after registration succeeds and awaits Super Admin approval before login.
  bool get registrationPendingApproval => _registrationPendingApproval;
  String? get pendingApprovalMessage => _pendingApprovalMessage;

  void clearPendingApproval() {
    _registrationPendingApproval = false;
    _pendingApprovalMessage = null;
    notifyListeners();
  }

  /// True when the server requires a password change or Super Admin MFA enrollment before use.
  bool get securitySetupRequired =>
      isAuthenticated && ((_currentUser?.mustChangePassword ?? false) || (_currentUser?.mfaEnrollmentRequired ?? false));

  SaasAuthUser? get currentUser => _currentUser;
  String? get token => _token;
  bool get isAuthenticated => _token != null && _token!.isNotEmpty;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  Map<String, dynamic> get tenantEntitlements => _tenantEntitlements;

  /// Loads active feature entitlements and effective limits for this tenant.
  Future<void> loadTenantEntitlements() async {
    if (_token == null || _token!.isEmpty) return;
    try {
      if (_currentUser?.role == 'SUPER_ADMIN') {
        _tenantEntitlements = {
          'features': {'*': true}
        };
        return;
      }
      final data = await _authService.getTenantEntitlements();
      _tenantEntitlements = data;
      notifyListeners();
    } catch (_) {
      // Safe fallback if offline or unreachable
    }
  }

  /// Verifies whether the tenant's subscription plan or Super Admin customer override entitles this feature.
  bool hasFeature(String featureId) {
    if (!isAuthenticated) return true; // Offline standalone mode includes local capabilities
    if (_currentUser?.role == 'SUPER_ADMIN') return true;
    final features = _tenantEntitlements['features'] as Map<String, dynamic>?;
    if (features == null || features.isEmpty) {
      // If entitlements haven't finished loading yet, don't lock out standard features
      return true;
    }
    if (features['*'] == true) return true;
    if (features.containsKey(featureId)) {
      return features[featureId] == true;
    }
    // Also support prefix/suffix matching e.g. 'excel_import' <-> 'inventory.excel_import'
    for (final entry in features.entries) {
      if ((entry.key == featureId || entry.key.endsWith('.$featureId') || featureId.endsWith('.${entry.key}')) && entry.value == true) {
        return true;
      }
    }
    return false;
  }

  /// Verifies whether the current user account has the granular operational permission.
  bool hasPermission(String permission) {
    if (!isAuthenticated || _currentUser == null) return true; // Offline standalone has full local authority
    final role = _currentUser!.role.toUpperCase();
    if (role == 'SUPER_ADMIN' || role == 'VENDOR_OWNER' || role == 'VENDOR_ADMIN' || role == 'OWNER') {
      return true; // Business owners and platform admins possess complete authority
    }
    final perms = _currentUser!.permissions;
    if (perms.contains('*')) return true;
    if (perms.contains(permission)) return true;
    final prefix = permission.contains(':') ? '${permission.split(':').first}:*' : '';
    if (prefix.isNotEmpty && perms.contains(prefix)) return true;
    return false;
  }

  Future<void> checkExistingSession() async {
    _isLoading = true;
    notifyListeners();

    try {
      _token = await _authService.getStoredToken();
      if (_token != null && _token!.isNotEmpty) {
        _currentUser = await _authService.getStoredUser();
        await loadTenantEntitlements();
      }
    } catch (_) {
      _token = null;
      _currentUser = null;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<bool> login(String email, String password) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      _currentUser = await _authService.login(email: email, password: password);
      _token = await _authService.getStoredToken();
      _pendingMfaToken = null;
      if (!securitySetupRequired) await loadTenantEntitlements();
      _isLoading = false;
      notifyListeners();
      return true;
    } on MfaRequiredException catch (m) {
      _pendingMfaToken = m.mfaToken;
      _isLoading = false;
      notifyListeners();
      return false;
    } catch (e) {
      final msg = e.toString().replaceAll('Exception: ', '').trim();
      if (msg.contains('Failed to fetch') || msg.contains('ClientException')) {
        _errorMessage = 'Unable to reach backend API. Please check your internet connection or server availability.';
      } else {
        _errorMessage = msg;
      }
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Completes a login that is waiting on MFA with an authenticator code or a recovery code.
  Future<bool> completeMfa({String? code, String? recoveryCode}) async {
    final token = _pendingMfaToken;
    if (token == null) return false;
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();
    try {
      _currentUser = await _authService.completeMfaLogin(mfaToken: token, code: code, recoveryCode: recoveryCode);
      _token = await _authService.getStoredToken();
      _pendingMfaToken = null;
      if (!securitySetupRequired) await loadTenantEntitlements();
      _isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = e.toString().replaceAll('Exception: ', '').trim();
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  void cancelMfa() {
    _pendingMfaToken = null;
    notifyListeners();
  }

  /// Changes the password; the server then ends all sessions, so the user is signed out locally.
  Future<void> changePassword(String current, String next) async {
    await _authService.changePassword(currentPassword: current, newPassword: next);
    _currentUser = null;
    _token = null;
    _tenantEntitlements = {};
    notifyListeners();
  }

  Future<Map<String, dynamic>> startMfaEnrollment(String password) => _authService.mfaEnroll(password);

  /// Verifies the first code. On success MFA is on and the enrollment-required flag clears.
  Future<List<String>> finishMfaEnrollment(String code) async {
    final codes = await _authService.mfaVerifyEnrollment(code);
    final u = _currentUser;
    if (u != null) {
      _currentUser = SaasAuthUser(
        userId: u.userId, email: u.email, fullName: u.fullName, role: u.role,
        tenantId: u.tenantId, permissions: u.permissions,
        mustChangePassword: u.mustChangePassword, mfaEnrollmentRequired: false,
      );
    }
    notifyListeners();
    return codes;
  }

  Future<bool> registerVendor({
    required String businessName,
    required String email,
    required String password,
    required String ownerName,
    String? phone,
    String? taxId,
    String industryType = 'general',
    String planId = 'basic',
  }) async {
    _isLoading = true;
    _errorMessage = null;
    _registrationPendingApproval = false;
    _pendingApprovalMessage = null;
    notifyListeners();

    try {
      _currentUser = await _authService.registerVendor(
        businessName: businessName,
        email: email,
        password: password,
        ownerName: ownerName,
        phone: phone,
        taxId: taxId,
        industryType: industryType,
        planId: planId,
      );
      _token = await _authService.getStoredToken();
      await loadTenantEntitlements();
      _isLoading = false;
      notifyListeners();
      return true;
    } on PendingRegistrationException catch (p) {
      _currentUser = null;
      _token = null;
      _registrationPendingApproval = true;
      _pendingApprovalMessage = p.message;
      _isLoading = false;
      notifyListeners();
      return false;
    } catch (e) {
      final msg = e.toString().replaceAll('Exception: ', '').trim();
      if (msg.contains('Failed to fetch') || msg.contains('ClientException')) {
        _errorMessage = 'Unable to reach backend API. Please check your internet connection or server availability.';
      } else {
        _errorMessage = msg;
      }
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Logs out by notifying the backend to revoke token and completely wiping all local storage.
  Future<void> logout() async {
    _isLoading = true;
    notifyListeners();

    try {
      await _authService.logout();
    } finally {
      // Clear in-memory state
      _currentUser = null;
      _token = null;
      _pendingMfaToken = null;
      _registrationPendingApproval = false;
      _pendingApprovalMessage = null;
      _errorMessage = null;
      _tenantEntitlements = {};
      _isLoading = false;
      notifyListeners();
    }
  }
}
