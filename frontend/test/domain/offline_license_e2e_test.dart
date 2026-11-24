import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:universal_billing/domain/models/business_profile.dart';
import 'package:universal_billing/domain/repositories/i_business_repository.dart';
import 'package:universal_billing/services/offline_license_service.dart';
import '../helpers/license_test_kit.dart';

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
  group('Offline license: Ed25519 signature verification (public key only on the client)', () {
    late MockBusinessRepository repo;
    late LicenseTestKit kit;
    late OfflineLicenseService service;
    var clock = DateTime.utc(2026, 6, 1);

    setUp(() async {
      repo = MockBusinessRepository();
      kit = await LicenseTestKit.create();
      clock = DateTime.utc(2026, 6, 1);
      service = kit.service(repo, now: () => clock);
    });

    test('fresh installation is unactivated', () async {
      expect(await service.isActivated(), isFalse);
    });

    test('machine fingerprint formatted as MCH-XXXX-YYYY-ZZZZ', () async {
      final parts = (await service.getMachineFingerprint()).split('-');
      expect(parts.length, 4);
      expect(parts.skip(1).every((p) => p.length == 4), isTrue);
    });

    test('valid server-signed lifetime license activates and persists', () async {
      final machineId = await service.getMachineFingerprint();
      final token = await kit.issue(machineId);
      expect(await service.activateWithKey(token), isTrue);
      expect(await service.isActivated(), isTrue);
      // survives a restart: a new service instance over the same storage
      expect(await kit.service(repo, now: () => clock).isActivated(), isTrue);
    });

    test('forged license signed with a different key is rejected', () async {
      final attacker = await LicenseTestKit.create(keyId: kit.keyId); // same key id, different key
      final machineId = await service.getMachineFingerprint();
      final forged = await attacker.issue(machineId);
      expect(await service.activateWithKey(forged), isFalse);
      expect(await service.isActivated(), isFalse);
    });

    test('unknown key id is rejected', () async {
      final machineId = await service.getMachineFingerprint();
      expect(await service.activateWithKey(await kit.issue(machineId, kid: 'other')), isFalse);
    });

    test('modified payload invalidates the signature', () async {
      final machineId = await service.getMachineFingerprint();
      final parts = (await kit.issue(machineId)).split('.');
      final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      payload['exp'] = 99999999999;
      payload['feat'] = ['everything'];
      final tamperedBody = base64Url.encode(utf8.encode(jsonEncode(payload))).replaceAll('=', '');
      expect(await service.activateWithKey('${parts[0]}.$tamperedBody.${parts[2]}'), isFalse);
    });

    test('license for another machine is rejected (machine binding)', () async {
      final foreign = await kit.issue('MCH-DIFF-EREN-T001');
      expect(await service.activateWithKey(foreign), isFalse);
      expect(await service.isActivated(), isFalse);
    });

    test('the retired HMAC key format and garbage are rejected', () async {
      expect(await service.activateWithKey('SBILL-FAKE-0000-KEYY-9999'), isFalse);
      expect(await service.activateWithKey(''), isFalse);
      expect(await service.activateWithKey('SBL2.a.b'), isFalse);
    });

    test('fails closed when no public keys are configured', () async {
      final machineId = await service.getMachineFingerprint();
      final token = await kit.issue(machineId);
      final noKeys = OfflineLicenseService(repo, trustedPublicKeys: const {}, now: () => clock);
      expect(await noKeys.activateWithKey(token), isFalse);
    });

    test('tampering with stored data does not grant or keep access', () async {
      final machineId = await service.getMachineFingerprint();
      await service.activateWithKey(await kit.issue(machineId));
      await repo.setSystemMetadata('license_machine_id', 'MCH-HACK-ER00-0000'); // ignored: token is authoritative
      expect(await service.isActivated(), isTrue);
      await repo.setSystemMetadata('license_token', 'SBL2.eyJ4IjoxfQ.AAAA');
      expect(await service.isActivated(), isFalse);
    });

    test('copying the database to another machine fails the machine check', () async {
      final machineId = await service.getMachineFingerprint();
      await service.activateWithKey(await kit.issue(machineId));
      await repo.setSystemMetadata('cached_machine_fingerprint', 'MCH-OTHE-RPC0-0001');
      expect(await service.isActivated(), isFalse);
    });

    test('time-limited license expires; lifetime never does', () async {
      final machineId = await service.getMachineFingerprint();
      final expiry = DateTime.utc(2026, 7, 1).millisecondsSinceEpoch ~/ 1000;
      expect(await service.activateWithKey(await kit.issue(machineId, exp: expiry)), isTrue);
      expect(await service.isActivated(), isTrue);
      clock = DateTime.utc(2026, 7, 2);
      expect(await service.isActivated(), isFalse);

      final lifetimeRepo = MockBusinessRepository();
      final lifetime = kit.service(lifetimeRepo, now: () => clock);
      final mid = await lifetime.getMachineFingerprint();
      await lifetime.activateWithKey(await kit.issue(mid));
      clock = DateTime.utc(2099, 1, 1);
      expect(await lifetime.isActivated(), isTrue);
    });

    test('large backward clock change is held; small adjustments are tolerated', () async {
      final machineId = await service.getMachineFingerprint();
      final expiry = DateTime.utc(2026, 12, 1).millisecondsSinceEpoch ~/ 1000;
      await service.activateWithKey(await kit.issue(machineId, exp: expiry));
      clock = DateTime.utc(2026, 6, 10);
      expect(await service.isActivated(), isTrue); // records last-seen = Jun 10
      clock = DateTime.utc(2026, 6, 9, 20); // 4h back: tolerated
      expect(await service.isActivated(), isTrue);
      clock = DateTime.utc(2026, 5, 1); // ~40 days back: held
      expect(await service.isActivated(), isFalse);
      clock = DateTime.utc(2026, 6, 11); // clock corrected: access returns, data untouched
      expect(await service.isActivated(), isTrue);
    });
  });
}
