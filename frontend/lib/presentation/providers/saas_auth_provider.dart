import 'package:flutter/material.dart';
import '../../services/saas_auth_service.dart';

class SaasAuthProvider extends ChangeNotifier {
  final SaasAuthService _authService;

  SaasAuthUser? _currentUser;
  String? _token;
  bool _isLoading = false;
  String? _errorMessage;
  Map<String, dynamic> _tenantEntitlements = {};

  SaasAuthProvider(this._authService);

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
      await loadTenantEntitlements();
      _isLoading = false;
      notifyListeners();
      return true;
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
      _errorMessage = null;
      _tenantEntitlements = {};
      _isLoading = false;
      notifyListeners();
    }
  }
}
