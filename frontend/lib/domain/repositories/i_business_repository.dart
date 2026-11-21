import '../models/business_profile.dart';

abstract class IBusinessRepository {
  Future<BusinessProfile?> getProfile();
  Future<void> saveProfile(BusinessProfile profile);
  Future<bool> hasCompletedSetup();
  Future<String?> getSystemMetadata(String key);
  Future<void> setSystemMetadata(String key, String value);
}
