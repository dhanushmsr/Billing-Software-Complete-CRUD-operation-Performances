import 'package:flutter/material.dart';
import '../../services/saas_auth_service.dart';

class SaasAuthProvider extends ChangeNotifier {
  final SaasAuthService _authService;

  SaasAuthUser? _currentUser;
  String? _token;
  bool _isLoading = false;
  String? _errorMessage;

  SaasAuthProvider(this._authService);

  SaasAuthUser? get currentUser => _currentUser;
  String? get token => _token;
  bool get isAuthenticated => _token != null && _token!.isNotEmpty;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  Future<void> checkExistingSession() async {
    _isLoading = true;
    notifyListeners();

    try {
      _token = await _authService.getStoredToken();
      if (_token != null && _token!.isNotEmpty) {
        _currentUser = await _authService.getStoredUser();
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
      _isLoading = false;
      notifyListeners();
    }
  }
}
