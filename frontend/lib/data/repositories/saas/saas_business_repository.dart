import '../../../domain/models/business_profile.dart';
import '../../../domain/repositories/i_business_repository.dart';
import '../../../services/api_client.dart';

class SaasBusinessRepository implements IBusinessRepository {
  final ApiClient _apiClient;
  final IBusinessRepository _localMetadataRepo;

  SaasBusinessRepository(this._apiClient, this._localMetadataRepo);

  @override
  Future<BusinessProfile?> getProfile() async {
    try {
      final response = await _apiClient.get('/tenants/profile');
      if (response is Map<String, dynamic>) {
        return BusinessProfile(
          id: response['tenant_id'] as String? ?? 'saas-tenant',
          name: response['business_name'] as String? ?? '',
          legalName: response['legal_name'] as String? ?? '',
          address: response['address'] as String? ?? '',
          phone: response['phone'] as String? ?? '',
          email: response['email'] as String? ?? '',
          taxId: response['tax_id'] as String? ?? '',
          currencyCode: response['currency_code'] as String? ?? 'INR',
          currencySymbol: response['currency_symbol'] as String? ?? '₹',
          invoiceFooter: 'Thank you for your business!',
        );
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<void> saveProfile(BusinessProfile profile) async {
    await _apiClient.put('/tenants/profile', body: {
      'business_name': profile.name,
      'legal_name': profile.legalName,
      'address': profile.address,
      'phone': profile.phone,
      'tax_id': profile.taxId,
      'currency_code': profile.currencyCode,
      'currency_symbol': profile.currencySymbol,
    });
  }

  @override
  Future<bool> hasCompletedSetup() async {
    final profile = await getProfile();
    return profile != null && profile.name.trim().isNotEmpty;
  }

  @override
  Future<String?> getSystemMetadata(String key) async {
    return await _localMetadataRepo.getSystemMetadata(key);
  }

  @override
  Future<void> setSystemMetadata(String key, String value) async {
    await _localMetadataRepo.setSystemMetadata(key, value);
  }
}
