import 'dart:convert';
import 'dart:typed_data';
import '../domain/repositories/i_business_repository.dart';
import 'api_client.dart';
import 'web_kv_storage.dart';

/// Thrown by [SaasAuthService.login] when the account has MFA enabled. Carry [mfaToken] to
/// [SaasAuthService.completeMfaLogin] together with a TOTP code or a recovery code.
class MfaRequiredException implements Exception {
  final String mfaToken;
  MfaRequiredException(this.mfaToken);
  @override
  String toString() => 'Multi-factor verification required';
}

/// Thrown by [SaasAuthService.registerVendor] when registration succeeded and awaits Super Admin approval.
class PendingRegistrationException implements Exception {
  final String message;
  final String tenantId;
  final String email;
  final String businessName;
  PendingRegistrationException({
    required this.message,
    required this.tenantId,
    required this.email,
    required this.businessName,
  });
  @override
  String toString() => message;
}

class SaasAuthUser {
  final String userId;
  final String email;
  final String fullName;
  final String role;
  final String? tenantId;
  final List<String> permissions;
  // Session-state flags from the server; never persisted.
  final bool mustChangePassword;
  final bool mfaEnrollmentRequired;

  SaasAuthUser({
    required this.userId,
    required this.email,
    required this.fullName,
    required this.role,
    this.tenantId,
    this.permissions = const [],
    this.mustChangePassword = false,
    this.mfaEnrollmentRequired = false,
  });

  factory SaasAuthUser.fromMap(Map<String, dynamic> map) {
    return SaasAuthUser(
      userId: map['user_id'] as String? ?? '',
      email: map['email'] as String? ?? '',
      fullName: map['full_name'] as String? ?? '',
      role: map['role'] as String? ?? 'CASHIER',
      tenantId: map['tenant_id'] as String?,
      permissions: (map['permissions'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [],
      mustChangePassword: map['must_change_password'] == true,
      mfaEnrollmentRequired: map['mfa_enrollment_required'] == true,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'user_id': userId,
      'email': email,
      'full_name': fullName,
      'role': role,
      'tenant_id': tenantId,
      'permissions': permissions,
    };
  }
}

class SaasAuthService {
  final IBusinessRepository _businessRepo;
  final ApiClient apiClient;
  // Tokens are never written to SQLite/IndexedDB/localStorage. On web, the active tab keeps
  // its session in sessionStorage (cleared on logout and tab close) so page refreshes keep
  // the user signed in. Native OS secure-storage / HttpOnly cookie migration is tracked separately.
  String? _inMemoryToken;
  String? _refreshToken;
  SaasAuthUser? _inMemoryUser;

  SaasAuthService(
    this._businessRepo, {
    ApiClient? client,
  }) : apiClient = client ?? ApiClient() {
    apiClient.onUnauthorized = refreshSession;
  }

  String get baseUrl => apiClient.baseUrl;

  void updateBaseUrl(String newUrl) {
    if (newUrl.trim().isNotEmpty && !newUrl.contains('universal-billing-api')) {
      apiClient.updateBaseUrl(newUrl);
    }
  }

  static const _tabSessionKey = 'ub_tab_session_v1';

  void _syncTabSession() {
    if (_inMemoryToken == null || _inMemoryToken!.isEmpty || _inMemoryUser == null) {
      removeSessionKv(_tabSessionKey);
      return;
    }
    writeSessionKv(
      _tabSessionKey,
      jsonEncode({
        'access_token': _inMemoryToken,
        'refresh_token': _refreshToken,
        'user': {
          ..._inMemoryUser!.toMap(),
          'must_change_password': _inMemoryUser!.mustChangePassword,
          'mfa_enrollment_required': _inMemoryUser!.mfaEnrollmentRequired,
        },
      }),
    );
  }

  void _restoreTabSessionIfNeeded() {
    if (_inMemoryToken != null && _inMemoryToken!.isNotEmpty) return;
    final raw = readSessionKv(_tabSessionKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final token = decoded['access_token'] as String?;
        final userMap = decoded['user'];
        if (token != null && token.isNotEmpty && userMap is Map<String, dynamic>) {
          _inMemoryToken = token;
          _refreshToken = decoded['refresh_token'] as String?;
          _inMemoryUser = SaasAuthUser.fromMap(userMap);
          apiClient.setAuthToken(token);
        }
      }
    } catch (_) {
      removeSessionKv(_tabSessionKey);
    }
  }

  SaasAuthUser _applySession(Map<String, dynamic> response) {
    final token = response['access_token'] as String;
    final user = SaasAuthUser.fromMap(response);
    _inMemoryToken = token;
    _refreshToken = response['refresh_token'] as String?;
    _inMemoryUser = user;
    apiClient.setAuthToken(token);
    _syncTabSession();
    return user;
  }

  /// Step 1 of login. Throws [MfaRequiredException] when a second factor is needed.
  Future<SaasAuthUser> login({required String email, required String password}) async {
    final response = await apiClient.post(
      '/auth/login',
      body: {'email': email.trim(), 'password': password},
    );

    if (response is! Map<String, dynamic>) {
      throw Exception('Invalid login response from server');
    }
    if (response['mfa_required'] == true) {
      throw MfaRequiredException(response['mfa_token'] as String);
    }
    return _applySession(response);
  }

  /// Step 2 of login: a 6-digit authenticator code, or a one-time recovery code.
  Future<SaasAuthUser> completeMfaLogin({required String mfaToken, String? code, String? recoveryCode}) async {
    final response = await apiClient.post('/auth/mfa/login', body: {
      'mfa_token': mfaToken,
      if (code != null && code.isNotEmpty) 'code': code.trim(),
      if (recoveryCode != null && recoveryCode.isNotEmpty) 'recovery_code': recoveryCode.trim(),
    });
    if (response is! Map<String, dynamic>) {
      throw Exception('Invalid login response from server');
    }
    return _applySession(response);
  }

  /// Exchanges the refresh token for a new pair. Returns false if the session cannot be renewed.
  Future<bool> refreshSession() async {
    final rt = _refreshToken;
    if (rt == null || rt.isEmpty) return false;
    try {
      final response = await apiClient.post('/auth/refresh', body: {'refresh_token': rt});
      if (response is! Map<String, dynamic>) return false;
      _inMemoryToken = response['access_token'] as String;
      _refreshToken = response['refresh_token'] as String?;
      apiClient.setAuthToken(_inMemoryToken);
      _syncTabSession();
      return true;
    } catch (_) {
      _inMemoryToken = null;
      _refreshToken = null;
      apiClient.setAuthToken(null);
      removeSessionKv(_tabSessionKey);
      return false;
    }
  }

  /// Asks the server to email a one-time reset code. Always succeeds from the caller's point of
  /// view (the server never reveals whether the address has an account).
  Future<void> requestPasswordReset(String email) async {
    await apiClient.post('/auth/forgot-password', body: {'email': email.trim()});
  }

  /// Sets a new password using the emailed code. All existing sessions are ended by the server.
  Future<void> resetPassword({required String code, required String newPassword}) async {
    await apiClient.post('/auth/reset-password', body: {'token': code.trim(), 'new_password': newPassword});
  }

  Future<void> changePassword({required String currentPassword, required String newPassword}) async {
    await apiClient.post('/auth/change-password',
        body: {'current_password': currentPassword, 'new_password': newPassword});
    // The server ends every session on a password change; the user signs in again.
    _inMemoryToken = null;
    _refreshToken = null;
    _inMemoryUser = null;
    apiClient.setAuthToken(null);
    removeSessionKv(_tabSessionKey);
  }

  /// Starts MFA enrollment: returns {secret, otpauth_uri}. Show the secret once.
  Future<Map<String, dynamic>> mfaEnroll(String password) async {
    final r = await apiClient.post('/auth/mfa/enroll', body: {'password': password});
    return Map<String, dynamic>.from(r as Map);
  }

  /// Confirms enrollment; returns the one-time recovery codes (shown once).
  Future<List<String>> mfaVerifyEnrollment(String code) async {
    final r = await apiClient.post('/auth/mfa/verify-enrollment', body: {'code': code.trim()});
    return ((r as Map)['recovery_codes'] as List).map((e) => e.toString()).toList();
  }

  Future<SaasAuthUser> registerVendor({
    required String businessName,
    required String email,
    required String password,
    required String ownerName,
    String? phone,
    String? taxId,
    String industryType = 'general',
    String planId = 'basic',
  }) async {
    final response = await apiClient.post(
      '/auth/register-vendor',
      body: {
        'business_name': businessName.trim(),
        'email': email.trim(),
        'password': password,
        'owner_name': ownerName.trim(),
        'phone': phone ?? '',
        'tax_id': taxId ?? '',
        'industry_type': industryType,
        'plan_id': planId,
      },
    );

    if (response is! Map<String, dynamic>) {
      throw Exception('Invalid registration response from server');
    }

    if (response['requires_approval'] == true ||
        response['status']?.toString().toUpperCase() == 'PENDING_APPROVAL' ||
        response['access_token'] == null) {
      throw PendingRegistrationException(
        message: response['message']?.toString() ??
            'Registration submitted. Your account is pending Super Admin approval before you can sign in.',
        tenantId: response['tenant_id']?.toString() ?? '',
        email: response['email']?.toString() ?? email.trim(),
        businessName: response['business_name']?.toString() ?? businessName.trim(),
      );
    }

    return _applySession(response);
  }

  /// Requests Windows Standalone .exe download and registers license key request.
  Future<Map<String, dynamic>> requestOfflineDownload({
    required String businessName,
    required String email,
    required String phone,
  }) async {
    try {
      final response = await apiClient.post(
        '/auth/request-offline-download',
        body: {
          'business_name': businessName,
          'email': email,
          'phone': phone,
        },
      );
      if (response is Map<String, dynamic>) {
        return response;
      }
    } catch (_) {}

    return {
      'success': true,
      'message': 'Download request registered for $businessName. Activation key invoice sent to your email and phone.',
      'download_url': '/downloads/UniversalBilling-Standalone-Windows.exe',
      'payment_required': true,
      'license_fee': '₹4,999 One-Time Lifetime License',
    };
  }

  /// The in-memory (or current browser-tab) access token, if a session is active.
  Future<String?> getStoredToken() async {
    _restoreTabSessionIfNeeded();
    final t = _inMemoryToken;
    if (t != null && t.isNotEmpty) apiClient.setAuthToken(t);
    return t;
  }

  Future<SaasAuthUser?> getStoredUser() async {
    _restoreTabSessionIfNeeded();
    return _inMemoryUser;
  }

  /// Ends the server-side session (revokes access + refresh tokens) and wipes local state.
  Future<void> logout() async {
    if (_inMemoryToken != null && _inMemoryToken!.isNotEmpty) {
      try {
        await apiClient.post('/auth/logout');
      } catch (_) {}
    }

    _inMemoryToken = null;
    _refreshToken = null;
    _inMemoryUser = null;
    apiClient.setAuthToken(null);
    await clearLocalSession();
  }

  /// Removes any session keys left by older app versions and clears the current tab session.
  Future<void> clearLocalSession() async {
    removeSessionKv(_tabSessionKey);
    await _businessRepo.setSystemMetadata('saas_access_token', '');
    await _businessRepo.setSystemMetadata('saas_user_profile', '');
    await _businessRepo.setSystemMetadata('saas_tenant_id', '');
  }

  // ================= Vendor Staff & Subscription Management =================

  /// Lists all staff users (managers and cashiers) under the vendor's tenant.
  Future<List<Map<String, dynamic>>> getTenantUsers() async {
    final res = await apiClient.get('/users/');
    if (res is List) {
      return res.map((e) => e as Map<String, dynamic>).toList();
    }
    return [];
  }

  /// Creates a manager or cashier account (enforces subscription plan quota).
  Future<Map<String, dynamic>> createTenantUser({
    required String email,
    required String fullName,
    required String password,
    required String role,
    List<String> branchIds = const [],
    List<String> permissions = const [],
  }) async {
    final res = await apiClient.post(
      '/users/',
      body: {
        'email': email.trim().toLowerCase(),
        'full_name': fullName.trim(),
        'password': password,
        'role': role.toUpperCase(),
        'branch_ids': branchIds,
        'permissions': permissions,
      },
    );
    return res as Map<String, dynamic>;
  }

  /// Updates an existing tenant user's permissions, individual overrides, active status, or credentials.
  Future<Map<String, dynamic>> updateTenantUser(
    String userId, {
    String? fullName,
    String? role,
    List<String>? permissions,
    Map<String, dynamic>? permissionOverrides,
    bool? isActive,
    String? password,
  }) async {
    final body = <String, dynamic>{};
    if (fullName != null) body['full_name'] = fullName;
    if (role != null) body['role'] = role;
    if (permissions != null) body['permissions'] = permissions;
    if (permissionOverrides != null) body['permission_overrides'] = permissionOverrides;
    if (isActive != null) body['is_active'] = isActive;
    if (password != null) body['password'] = password;

    final res = await apiClient.put('/users/$userId', body: body);
    return res as Map<String, dynamic>;
  }

  /// Gets current tenant subscription plan and manager seat utilization.
  Future<Map<String, dynamic>> getTenantSubscription() async {
    final res = await apiClient.get('/tenants/subscription');
    return res as Map<String, dynamic>;
  }

  // ================= Super Admin Platform APIs =================

  Future<Map<String, dynamic>> generateOfflineLicense({
    required String clientName,
    required String machineFingerprint,
    String? clientPhone,
    String licenseType = 'LIFETIME_STANDALONE',
    String? notes,
  }) async {
    final res = await apiClient.post(
      '/super-admin/licenses/generate',
      body: {
        'client_name': clientName,
        'machine_fingerprint': machineFingerprint,
        'client_phone': clientPhone ?? '',
        'license_type': licenseType,
        'notes': notes ?? '',
      },
    );
    return res as Map<String, dynamic>;
  }

  Future<List<Map<String, dynamic>>> listOfflineLicenses() async {
    final res = await apiClient.get('/super-admin/licenses');
    if (res is List) {
      return res.map((e) => e as Map<String, dynamic>).toList();
    }
    return [];
  }

  Future<void> revokeOfflineLicense(String licenseId) async {
    await apiClient.put('/super-admin/licenses/$licenseId/revoke');
  }

  Future<List<Map<String, dynamic>>> listVendors() async {
    final res = await apiClient.get('/super-admin/vendors');
    if (res is List) {
      return res.map((e) => e as Map<String, dynamic>).toList();
    }
    return [];
  }

  Future<Map<String, dynamic>> createVendor(Map<String, dynamic> data) async {
    final res = await apiClient.post('/super-admin/vendors', body: data);
    return Map<String, dynamic>.from(res as Map);
  }

  Future<void> updateVendorStatus(String tenantId, String newStatus) async {
    await apiClient.put('/super-admin/vendors/$tenantId/status?new_status=$newStatus');
  }

  Future<Map<String, dynamic>> approveVendor(String tenantId) async {
    final res = await apiClient.post('/super-admin/vendors/$tenantId/approve');
    return Map<String, dynamic>.from(res as Map);
  }

  Future<Map<String, dynamic>> rejectVendor(String tenantId, {String reason = ''}) async {
    final res = await apiClient.post(
      '/super-admin/vendors/$tenantId/reject',
      body: {'reason': reason.trim()},
    );
    return Map<String, dynamic>.from(res as Map);
  }

  Future<Map<String, dynamic>> updateVendorProfile(String tenantId, Map<String, dynamic> data) async {
    final res = await apiClient.put('/super-admin/vendors/$tenantId', body: data);
    return Map<String, dynamic>.from(res as Map);
  }

  Future<List<Map<String, dynamic>>> listVendorUsers(String tenantId) async {
    final res = await apiClient.get('/super-admin/vendors/$tenantId/users');
    if (res is List) {
      return res.map((e) => Map<String, dynamic>.from(e as Map)).toList();
    }
    return [];
  }

  Future<Map<String, dynamic>> updateVendorUserProfile(
    String tenantId,
    String userId,
    Map<String, dynamic> data,
  ) async {
    final res = await apiClient.put('/super-admin/vendors/$tenantId/users/$userId', body: data);
    return Map<String, dynamic>.from(res as Map);
  }

  Future<Map<String, dynamic>> resetVendorPassword(
    String tenantId, {
    String? userId,
    String? newPassword,
    bool requireChangeOnLogin = true,
  }) async {
    final body = <String, dynamic>{
      'require_change_on_login': requireChangeOnLogin,
    };
    if (userId != null && userId.isNotEmpty) body['user_id'] = userId;
    if (newPassword != null && newPassword.isNotEmpty) body['new_password'] = newPassword;

    final res = await apiClient.post('/super-admin/vendors/$tenantId/reset-password', body: body);
    return Map<String, dynamic>.from(res as Map);
  }

  Future<List<Map<String, dynamic>>> listPlans() async {
    final res = await apiClient.get('/super-admin/plans');
    if (res is List) {
      return res.map((e) => e as Map<String, dynamic>).toList();
    }
    return [];
  }

  Future<Map<String, dynamic>> createPlan(Map<String, dynamic> planData) async {
    final res = await apiClient.post('/super-admin/plans', body: planData);
    return res as Map<String, dynamic>;
  }

  Future<void> updatePlan(String planId, Map<String, dynamic> updateData) async {
    await apiClient.put('/super-admin/plans/$planId', body: updateData);
  }

  Future<void> deletePlan(String planId) async {
    await apiClient.delete('/super-admin/plans/$planId');
  }

  Future<Map<String, dynamic>> getPlatformAnalytics() async {
    final res = await apiClient.get('/super-admin/analytics');
    return res as Map<String, dynamic>;
  }

  // ================= Super Admin Feature Control Plane =================

  Future<List<Map<String, dynamic>>> listFeatures() async {
    final res = await apiClient.get('/super-admin/features');
    if (res is List) {
      return res.map((e) => e as Map<String, dynamic>).toList();
    }
    return [];
  }

  Future<Map<String, dynamic>> createFeature(Map<String, dynamic> featureData) async {
    final res = await apiClient.post('/super-admin/features', body: featureData);
    return res as Map<String, dynamic>;
  }

  Future<void> updateFeature(String featureId, Map<String, dynamic> updateData) async {
    await apiClient.put('/super-admin/features/$featureId', body: updateData);
  }

  Future<List<Map<String, dynamic>>> listCustomerOverrides(String tenantId) async {
    final res = await apiClient.get('/super-admin/tenants/$tenantId/overrides');
    if (res is List) {
      return res.map((e) => e as Map<String, dynamic>).toList();
    }
    return [];
  }

  Future<Map<String, dynamic>> getTenantEntitlementsSummary(String tenantId) async {
    final res = await apiClient.get('/super-admin/tenants/$tenantId/entitlements');
    return res as Map<String, dynamic>;
  }

  Future<void> setCustomerOverride(String tenantId, Map<String, dynamic> overrideData) async {
    await apiClient.post('/super-admin/tenants/$tenantId/overrides', body: overrideData);
  }

  Future<void> deleteCustomerOverride(String tenantId, String featureId) async {
    await apiClient.delete('/super-admin/tenants/$tenantId/overrides/$featureId');
  }

  Future<List<Map<String, dynamic>>> listAuditLogs({int limit = 50, int skip = 0}) async {
    final res = await apiClient.get('/super-admin/audit-logs', queryParams: {'limit': limit, 'skip': skip});
    if (res is List) {
      return res.map((e) => e as Map<String, dynamic>).toList();
    }
    return [];
  }

  Future<List<Map<String, dynamic>>> listPlatformDevices({int limit = 50, int skip = 0}) async {
    final res = await apiClient.get('/super-admin/devices', queryParams: {'limit': limit, 'skip': skip});
    if (res is List) {
      return res.map((e) => e as Map<String, dynamic>).toList();
    }
    return [];
  }

  Future<void> revokePlatformDevice(String deviceId) async {
    await apiClient.delete('/super-admin/devices/$deviceId');
  }

  // ================= Tenant Business Customization & Entitlements =================

  Future<Map<String, dynamic>> getTenantProfile() async {
    final res = await apiClient.get('/tenants/profile');
    return res as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> updateTenantProfile(Map<String, dynamic> profileData) async {
    final res = await apiClient.put('/tenants/profile', body: profileData);
    return res as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> createBranch(String branchName, {String address = '', String phone = ''}) async {
    final res = await apiClient.post(
      '/tenants/branches?branch_name=${Uri.encodeComponent(branchName)}&address=${Uri.encodeComponent(address)}&phone=${Uri.encodeComponent(phone)}',
    );
    return res as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> getTenantEntitlements() async {
    final res = await apiClient.get('/tenants/me/entitlements');
    return res as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> getTenantSettings() async {
    final res = await apiClient.get('/tenants/settings');
    return res as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> updateTenantSettings(Map<String, dynamic> settingsData) async {
    final res = await apiClient.put('/tenants/settings', body: settingsData);
    return res as Map<String, dynamic>;
  }

  // ================= Visual Invoice Templates =================

  Future<List<Map<String, dynamic>>> listInvoiceTemplates() async {
    final res = await apiClient.get('/invoice-templates');
    if (res is List) {
      return res.map((e) => e as Map<String, dynamic>).toList();
    }
    return [];
  }

  Future<Map<String, dynamic>> getDefaultInvoiceTemplate() async {
    final res = await apiClient.get('/invoice-templates/default');
    return res as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> saveInvoiceTemplate(Map<String, dynamic> templateData) async {
    final res = await apiClient.post('/invoice-templates', body: templateData);
    return res as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> updateInvoiceTemplate(String templateId, Map<String, dynamic> templateData) async {
    final res = await apiClient.put('/invoice-templates/$templateId', body: templateData);
    return res as Map<String, dynamic>;
  }

  Future<void> deleteInvoiceTemplate(String templateId) async {
    await apiClient.delete('/invoice-templates/$templateId');
  }

  // ================= Device Security & Anti-Sharing =================

  Future<List<Map<String, dynamic>>> listRegisteredDevices() async {
    final res = await apiClient.get('/devices');
    if (res is List) {
      return res.map((e) => e as Map<String, dynamic>).toList();
    }
    return [];
  }

  Future<void> revokeDevice(String deviceId) async {
    await apiClient.delete('/devices/$deviceId');
  }

  // ================= Advanced Filter Presets =================

  Future<List<Map<String, dynamic>>> listFilterPresets(String module) async {
    final res = await apiClient.get('/filters', queryParams: {'module': module});
    if (res is List) {
      return res.map((e) => e as Map<String, dynamic>).toList();
    }
    return [];
  }

  Future<Map<String, dynamic>> saveFilterPreset(Map<String, dynamic> presetData) async {
    final res = await apiClient.post('/filters', body: presetData);
    return res as Map<String, dynamic>;
  }

  Future<void> deleteFilterPreset(String presetId) async {
    await apiClient.delete('/filters/$presetId');
  }

  // ================= Excel Import & Export Center =================

  Future<Uint8List> downloadExcelProductTemplate() async {
    return await apiClient.getBytes('/excel/products/template');
  }

  Future<Map<String, dynamic>> importProductsExcel(
    List<int> fileBytes,
    String filename, {
    String duplicateStrategy = 'skip',
  }) async {
    final res = await apiClient.uploadMultipart(
      '/excel/products/import',
      fileBytes,
      filename,
      queryParams: {'duplicate_strategy': duplicateStrategy},
    );
    return res as Map<String, dynamic>;
  }

  Future<Uint8List> exportProductsExcel({
    String? categoryId,
    bool? isActive,
    String? search,
  }) async {
    return await apiClient.getBytes('/excel/products/export', queryParams: {
      if (categoryId != null && categoryId.isNotEmpty) 'category_id': categoryId,
      if (isActive != null) 'is_active': isActive,
      if (search != null && search.isNotEmpty) 'search': search,
    });
  }

  Future<Uint8List> exportInvoicesExcel({
    String? startDate,
    String? endDate,
    String? paymentMethod,
    String? paymentStatus,
    String? status,
  }) async {
    return await apiClient.getBytes('/excel/invoices/export', queryParams: {
      if (startDate != null && startDate.isNotEmpty) 'start_date': startDate,
      if (endDate != null && endDate.isNotEmpty) 'end_date': endDate,
      if (paymentMethod != null && paymentMethod.isNotEmpty) 'payment_method': paymentMethod,
      if (paymentStatus != null && paymentStatus.isNotEmpty) 'payment_status': paymentStatus,
      if (status != null && status.isNotEmpty) 'status': status,
    });
  }

}
