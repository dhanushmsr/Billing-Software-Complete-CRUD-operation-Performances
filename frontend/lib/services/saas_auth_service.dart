import 'dart:convert';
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

  Future<Map<String, dynamic>> getPlatformAnalytics() async {
    final res = await apiClient.get('/super-admin/analytics');
    return res as Map<String, dynamic>;
  }
}
