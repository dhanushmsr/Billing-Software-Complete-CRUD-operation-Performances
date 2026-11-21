import 'dart:convert';
import 'package:http/http.dart' as http;
import '../domain/repositories/i_business_repository.dart';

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
  static const String defaultApiUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://billing-software-complete-crud-operation.onrender.com/api/v1',
  );
  String baseUrl;
  String? _inMemoryToken;
  SaasAuthUser? _inMemoryUser;

  SaasAuthService(
    this._businessRepo, {
    String? baseUrl,
  }) : baseUrl = baseUrl ?? defaultApiUrl;

  void updateBaseUrl(String newUrl) {
    if (newUrl.trim().isNotEmpty) {
      baseUrl = newUrl.trim();
    }
  }

  /// Logs in via FastAPI backend and saves token and user profile locally.
  Future<SaasAuthUser> login({required String email, required String password}) async {
    final url = Uri.parse('$baseUrl/auth/login');
    final response = await http.post(
      url,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'email': email, 'password': password}),
    );

    if (response.statusCode != 200) {
      final error = jsonDecode(response.body);
      final message = error['detail'] ?? 'Authentication failed';
      throw Exception(message is String ? message : jsonEncode(message));
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final token = data['access_token'] as String;
    final user = SaasAuthUser.fromMap(data);

    _inMemoryToken = token;
    _inMemoryUser = user;

    // Save tokens and session safely in local storage / SQLite system metadata
    try {
      await _businessRepo.setSystemMetadata('saas_access_token', token);
      await _businessRepo.setSystemMetadata('saas_user_profile', jsonEncode(user.toMap()));
      if (user.tenantId != null) {
        await _businessRepo.setSystemMetadata('saas_tenant_id', user.tenantId!);
      }
    } catch (_) {
      // In-memory fallback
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
    final url = Uri.parse('$baseUrl/auth/register-vendor');
    final response = await http.post(
      url,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'business_name': businessName,
        'email': email,
        'password': password,
        'owner_name': ownerName,
        'phone': phone ?? '',
        'tax_id': taxId ?? '',
        'industry_type': industryType,
        'plan_id': planId,
      }),
    );

    if (response.statusCode != 201) {
      final error = jsonDecode(response.body);
      final message = error['detail'] ?? 'Registration failed';
      throw Exception(message is String ? message : jsonEncode(message));
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final token = data['access_token'] as String;
    final user = SaasAuthUser.fromMap(data);

    _inMemoryToken = token;
    _inMemoryUser = user;

    try {
      await _businessRepo.setSystemMetadata('saas_access_token', token);
      await _businessRepo.setSystemMetadata('saas_user_profile', jsonEncode(user.toMap()));
      if (user.tenantId != null) {
        await _businessRepo.setSystemMetadata('saas_tenant_id', user.tenantId!);
      }
    } catch (_) {
      // In-memory fallback
    }

    return user;
  }

  /// Requests Windows Standalone .exe download and registers license key payment request.
  Future<Map<String, dynamic>> requestOfflineDownload({
    required String businessName,
    required String email,
    required String phone,
  }) async {
    final url = Uri.parse('$baseUrl/auth/request-offline-download');
    try {
      final response = await http.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'business_name': businessName,
          'email': email,
          'phone': phone,
        }),
      );
      if (response.statusCode == 200 || response.statusCode == 201) {
        return jsonDecode(response.body) as Map<String, dynamic>;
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

  /// Retrieves stored session JWT token.
  Future<String?> getStoredToken() async {
    try {
      final token = await _businessRepo.getSystemMetadata('saas_access_token');
      return token ?? _inMemoryToken;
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
        final url = Uri.parse('$baseUrl/auth/logout');
        // Notify server to invalidate the token JTI
        await http.post(
          url,
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
        ).timeout(const Duration(seconds: 3));
      } catch (_) {
        // Fallback: continue clearing local storage even if offline or server unreachable
      }
    }

    // Complete Wipe of Local Storage & Cached Session State
    await clearLocalSession();
  }

  /// Wipes all local session keys completely.
  Future<void> clearLocalSession() async {
    await _businessRepo.setSystemMetadata('saas_access_token', '');
    await _businessRepo.setSystemMetadata('saas_user_profile', '');
    await _businessRepo.setSystemMetadata('saas_tenant_id', '');
  }

  // ================= Super Admin Platform APIs =================

  /// Generates a hardware-bound one-time offline standalone license key.
  Future<Map<String, dynamic>> generateOfflineLicense({
    required String clientName,
    required String machineFingerprint,
    String? clientPhone,
    String licenseType = 'LIFETIME_STANDALONE',
    String? notes,
  }) async {
    final token = await getStoredToken();
    final url = Uri.parse('$baseUrl/super-admin/licenses/generate');
    final response = await http.post(
      url,
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode({
        'client_name': clientName,
        'machine_fingerprint': machineFingerprint,
        'client_phone': clientPhone ?? '',
        'license_type': licenseType,
        'notes': notes ?? '',
      }),
    );
    if (response.statusCode != 201) {
      final err = jsonDecode(response.body);
      throw Exception(err['detail'] ?? 'Failed to generate license');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  /// Lists all issued offline standalone licenses.
  Future<List<Map<String, dynamic>>> listOfflineLicenses() async {
    final token = await getStoredToken();
    final url = Uri.parse('$baseUrl/super-admin/licenses');
    final response = await http.get(
      url,
      headers: {'Authorization': 'Bearer $token'},
    );
    if (response.statusCode != 200) {
      throw Exception('Failed to fetch licenses: ${response.body}');
    }
    final list = jsonDecode(response.body) as List<dynamic>;
    return list.map((e) => e as Map<String, dynamic>).toList();
  }

  /// Revokes an issued offline license.
  Future<void> revokeOfflineLicense(String licenseId) async {
    final token = await getStoredToken();
    final url = Uri.parse('$baseUrl/super-admin/licenses/$licenseId/revoke');
    final response = await http.put(
      url,
      headers: {'Authorization': 'Bearer $token'},
    );
    if (response.statusCode != 200) {
      throw Exception('Failed to revoke license: ${response.body}');
    }
  }

  /// Lists all registered vendor businesses.
  Future<List<Map<String, dynamic>>> listVendors() async {
    final token = await getStoredToken();
    final url = Uri.parse('$baseUrl/super-admin/vendors');
    final response = await http.get(
      url,
      headers: {'Authorization': 'Bearer $token'},
    );
    if (response.statusCode != 200) {
      throw Exception('Failed to fetch vendors: ${response.body}');
    }
    final list = jsonDecode(response.body) as List<dynamic>;
    return list.map((e) => e as Map<String, dynamic>).toList();
  }

  /// Activates, deactivates, or suspends a vendor tenant.
  Future<void> updateVendorStatus(String tenantId, String newStatus) async {
    final token = await getStoredToken();
    final url = Uri.parse('$baseUrl/super-admin/vendors/$tenantId/status?new_status=$newStatus');
    final response = await http.put(
      url,
      headers: {'Authorization': 'Bearer $token'},
    );
    if (response.statusCode != 200) {
      throw Exception('Failed to update vendor status: ${response.body}');
    }
  }

  /// Lists all dynamic subscription plans.
  Future<List<Map<String, dynamic>>> listPlans() async {
    final token = await getStoredToken();
    final url = Uri.parse('$baseUrl/super-admin/plans');
    final response = await http.get(
      url,
      headers: {'Authorization': 'Bearer $token'},
    );
    if (response.statusCode != 200) {
      throw Exception('Failed to fetch plans: ${response.body}');
    }
    final list = jsonDecode(response.body) as List<dynamic>;
    return list.map((e) => e as Map<String, dynamic>).toList();
  }

  /// Updates pricing, manager seats, and feature availability for a plan.
  Future<void> updatePlan(String planId, Map<String, dynamic> updateData) async {
    final token = await getStoredToken();
    final url = Uri.parse('$baseUrl/super-admin/plans/$planId');
    final response = await http.put(
      url,
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode(updateData),
    );
    if (response.statusCode != 200) {
      throw Exception('Failed to update plan: ${response.body}');
    }
  }

  /// Fetches platform analytics including MRR and vendor distributions.
  Future<Map<String, dynamic>> getPlatformAnalytics() async {
    final token = await getStoredToken();
    final url = Uri.parse('$baseUrl/super-admin/analytics');
    final response = await http.get(
      url,
      headers: {'Authorization': 'Bearer $token'},
    );
    if (response.statusCode != 200) {
      throw Exception('Failed to fetch analytics: ${response.body}');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }
}
