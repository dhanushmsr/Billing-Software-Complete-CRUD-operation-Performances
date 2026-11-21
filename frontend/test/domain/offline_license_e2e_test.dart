import 'package:flutter_test/flutter_test.dart';
import 'package:universal_billing/domain/models/business_profile.dart';
import 'package:universal_billing/domain/repositories/i_business_repository.dart';
import 'package:universal_billing/services/offline_license_service.dart';

class MockBusinessRepository implements IBusinessRepository {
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
  group('Offline Standalone .exe One-Time Activation & Cryptographic Hardware Binding Tests', () {
    late MockBusinessRepository businessRepo;
    late OfflineLicenseService licenseService;

    setUp(() {
      businessRepo = MockBusinessRepository();
      licenseService = OfflineLicenseService(businessRepo);
    });

    test('Fresh installation is unactivated by default', () async {
      final isActivated = await licenseService.isActivated();
      expect(isActivated, isFalse);
    });

    test('Derives a valid machine fingerprint formatted as MCH-XXXX-YYYY-ZZZZ', () async {
      final fingerprint = await licenseService.getMachineFingerprint();
      expect(fingerprint.startsWith('MCH-'), isTrue);
      final parts = fingerprint.split('-');
      expect(parts.length, 4);
      expect(parts[1].length, 4);
      expect(parts[2].length, 4);
      expect(parts[3].length, 4);
    });

    test('Admin generates key matching client machine ID; activation succeeds with tamper seal', () async {
      // 1. Client extracts machine ID
      final machineId = await licenseService.getMachineFingerprint();

      // 2. Admin dashboard calculates one-time activation code
      final validKey = OfflineLicenseService.generateKeyForMachine(machineId);
      expect(validKey.startsWith('SBILL-'), isTrue);
      expect(validKey.split('-').length, 5);

      // 3. Client enters key offline
      final activated = await licenseService.activateWithKey(validKey);
      expect(activated, isTrue);

      // 4. Client verifies activation status 100% offline
      final isNowActivated = await licenseService.isActivated();
      expect(isNowActivated, isTrue);

      // 5. Verify tamper seal was persisted
      final seal = await businessRepo.getSystemMetadata('license_tamper_seal');
      expect(seal, isNotNull);
      expect(seal!.length, 64); // SHA-256 hex string
    });

    test('Invalid activation key is rejected', () async {
      final activated = await licenseService.activateWithKey('SBILL-FAKE-0000-KEYY-9999');
      expect(activated, isFalse);

      final isActivated = await licenseService.isActivated();
      expect(isActivated, isFalse);
    });

    test('Key generated for Machine B is rejected on Machine A (Machine Binding Enforced)', () async {
      // Key generated for a different customer's computer
      const differentMachine = 'MCH-DIFF-EREN-T001';
      final foreignKey = OfflineLicenseService.generateKeyForMachine(differentMachine);

      final activated = await licenseService.activateWithKey(foreignKey);
      expect(activated, isFalse);

      final isActivated = await licenseService.isActivated();
      expect(isActivated, isFalse);
    });

    test('Direct database tampering is detected and fails verification', () async {
      final machineId = await licenseService.getMachineFingerprint();
      final validKey = OfflineLicenseService.generateKeyForMachine(machineId);

      // Legitimate activation
      await licenseService.activateWithKey(validKey);
      expect(await licenseService.isActivated(), isTrue);

      // Attacker tampers directly with the SQLite database values
      await businessRepo.setSystemMetadata('license_tamper_seal', 'MODIFIED_ILLEGAL_SEAL_HASH');
      expect(await licenseService.isActivated(), isFalse);

      // Attacker tries to change machine ID to spoof another machine
      await businessRepo.setSystemMetadata('license_machine_id', 'MCH-HACK-ER00-0000');
      expect(await licenseService.isActivated(), isFalse);
    });
  });
}
