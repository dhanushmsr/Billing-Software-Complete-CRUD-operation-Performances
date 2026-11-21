import 'package:flutter_test/flutter_test.dart';
import 'package:universal_billing/domain/models/business_profile.dart';
import 'package:universal_billing/domain/repositories/i_business_repository.dart';
import 'package:universal_billing/services/saas_auth_service.dart';

class MockBusinessRepo implements IBusinessRepository {
  final Map<String, String> _metadata = {};
  BusinessProfile? _profile;

  @override
  Future<BusinessProfile?> getProfile() async => _profile;

  @override
  Future<bool> hasCompletedSetup() async => _profile != null;

  @override
  Future<void> saveProfile(BusinessProfile profile) async {
    _profile = profile;
  }

  @override
  Future<String?> getSystemMetadata(String key) async => _metadata[key];

  @override
  Future<void> setSystemMetadata(String key, String value) async {
    _metadata[key] = value;
  }
}

void main() {
  group('SaasAuthService Local Storage & Session Tests', () {
    late MockBusinessRepo repo;
    late SaasAuthService authService;

    setUp(() {
      repo = MockBusinessRepo();
      authService = SaasAuthService(repo);
    });

    test('Initial session is empty', () async {
      final token = await authService.getStoredToken();
      final user = await authService.getStoredUser();

      expect(token, isNull);
      expect(user, isNull);
    });

    test('ClearLocalSession wipes all auth tokens and tenant ID from local storage', () async {
      await repo.setSystemMetadata('saas_access_token', 'jwt-test-token-12345');
      await repo.setSystemMetadata('saas_tenant_id', 'tnt-test-999');
      await repo.setSystemMetadata('saas_user_profile', '{"user_id":"u1","email":"a@b.com","full_name":"Test","role":"VENDOR_OWNER"}');

      // Verify stored
      expect(await authService.getStoredToken(), 'jwt-test-token-12345');
      final storedUser = await authService.getStoredUser();
      expect(storedUser?.email, 'a@b.com');

      // Execute complete wipe
      await authService.clearLocalSession();

      // Verify completely wiped
      expect(await authService.getStoredToken(), isEmpty);
      expect(await authService.getStoredUser(), isNull);
      expect(await repo.getSystemMetadata('saas_tenant_id'), isEmpty);
    });

    test('SaasAuthUser serializes and deserializes properly', () {
      final user = SaasAuthUser(
        userId: 'u-100',
        email: 'owner@store.com',
        fullName: 'Store Owner',
        role: 'VENDOR_OWNER',
        tenantId: 'tnt-xyz',
        permissions: ['billing:create', 'catalog:write'],
      );

      final map = user.toMap();
      final reconstructed = SaasAuthUser.fromMap(map);

      expect(reconstructed.userId, 'u-100');
      expect(reconstructed.email, 'owner@store.com');
      expect(reconstructed.role, 'VENDOR_OWNER');
      expect(reconstructed.tenantId, 'tnt-xyz');
      expect(reconstructed.permissions, contains('billing:create'));
    });
  });
}
