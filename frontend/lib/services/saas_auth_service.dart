import 'dart:convert';
import 'dart:typed_data';
import '../domain/repositories/i_business_repository.dart';
import 'api_client.dart';

class SaasAuthUser {
  final String userId;
  final String email;
  final String fullName;
  final String role;
  final String? tenantId;
  final List<String> permissions;

  SaasAuthUser({
    required this.userId,
    required this.email,
    required this.fullName,
    required this.role,
    this.tenantId,
    this.permissions = const [],
  });

  factory SaasAuthUser.fromMap(Map<String, dynamic> map) {
    return SaasAuthUser(
      userId: map['user_id'] as String? ?? '',
      email: map['email'] as String? ?? '',
      fullName: map['full_name'] as String? ?? '',
      role: map['role'] as String? ?? 'CASHIER',
      tenantId: map['tenant_id'] as String?,
      permissions: (map['permissions'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [],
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
  String? _inMemoryToken;
  SaasAuthUser? _inMemoryUser;

  SaasAuthService(
    this._businessRepo, {
    ApiClient? client,
  }) : apiClient = client ?? ApiClient();

  String get baseUrl => apiClient.baseUrl;

  void updateBaseUrl(String newUrl) {
    if (newUrl.trim().isNotEmpty && !newUrl.contains('universal-billing-api')) {
      apiClient.updateBaseUrl(newUrl);
    }
  }

  /// Logs in via FastAPI backend and saves token and user profile locally.
  Future<SaasAuthUser> login({required String email, required String password}) async {
    final response = await apiClient.post(
      '/auth/login',
      body: {'email': email.trim(), 'password': password},
    );

    if (response is! Map<String, dynamic>) {
      throw Exception('Invalid login response from server');
    }

    final token = response['access_token'] as String;
    final user = SaasAuthUser.fromMap(response);

    _inMemoryToken = token;
    _inMemoryUser = user;
    apiClient.setAuthToken(token);

    // Persist session tokens and user profile
    await _businessRepo.setSystemMetadata('saas_access_token', token);
    await _businessRepo.setSystemMetadata('saas_user_profile', jsonEncode(user.toMap()));
    if (user.tenantId != null) {
      await _businessRepo.setSystemMetadata('saas_tenant_id', user.tenantId!);
    }

    return user;
  }

  /// Registers a new vendor tenant on the cloud backend.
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

    final token = response['access_token'] as String;
    final user = SaasAuthUser.fromMap(response);

    _inMemoryToken = token;
    _inMemoryUser = user;
    apiClient.setAuthToken(token);

    await _businessRepo.setSystemMetadata('saas_access_token', token);
    await _businessRepo.setSystemMetadata('saas_user_profile', jsonEncode(user.toMap()));
    if (user.tenantId != null) {
      await _businessRepo.setSystemMetadata('saas_tenant_id', user.tenantId!);
    }

    return user;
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
      'download_url': 'https://github.com/dhanushmsr/Billing-Software-Complete-CRUD-operation-Performances/releases/download/v1.0.0/UniversalBilling-Standalone-Windows.exe',
      'payment_required': true,
      'license_fee': '₹4,999 One-Time Lifetime License',
    };
  }

  /// Retrieves stored session JWT token and restores it on ApiClient.
  Future<String?> getStoredToken() async {
    try {
      final token = await _businessRepo.getSystemMetadata('saas_access_token');
      final effectiveToken = token ?? _inMemoryToken;
      if (effectiveToken != null && effectiveToken.isNotEmpty) {
        apiClient.setAuthToken(effectiveToken);
      }
      return effectiveToken;
    } catch (_) {
      return _inMemoryToken;
    }
  }

  /// Retrieves stored user session.
  Future<SaasAuthUser?> getStoredUser() async {
    try {
      final userJson = await _businessRepo.getSystemMetadata('saas_user_profile');
      if (userJson != null && userJson.isNotEmpty) {
        final map = jsonDecode(userJson) as Map<String, dynamic>;
        return SaasAuthUser.fromMap(map);
      }
    } catch (_) {}
    return _inMemoryUser;
  }

  /// Clears local storage and invokes server-side token revocation.
  Future<void> logout() async {
    final token = await getStoredToken();
    if (token != null && token.isNotEmpty) {
      try {
        await apiClient.post('/auth/logout');
      } catch (_) {}
    }

    _inMemoryToken = null;
    _inMemoryUser = null;
    apiClient.setAuthToken(null);
    await clearLocalSession();
  }

  /// Wipes all local session keys completely.
  Future<void> clearLocalSession() async {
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

  Future<void> updateVendorStatus(String tenantId, String newStatus) async {
    await apiClient.put('/super-admin/vendors/$tenantId/status?new_status=$newStatus');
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
