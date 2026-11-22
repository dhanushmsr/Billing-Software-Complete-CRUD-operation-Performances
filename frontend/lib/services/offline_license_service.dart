import 'dart:convert';
import 'dart:io' show Platform;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import '../domain/repositories/i_business_repository.dart';

class OfflineLicenseService {
  final IBusinessRepository _businessRepo;

  static const String masterVerifierSecret = 'SBILL_OFFLINE_AIRGAP_MASTER_KEY_2026_SECURE';
  static const String tamperSealSalt = 'SBILL_SEAL_SALT_2026_TAMPER_PROTECTION';

  OfflineLicenseService(this._businessRepo);

  /// Generates a deterministic, unique machine fingerprint.
  /// Formats cleanly as MCH-XXXX-YYYY-ZZZZ.
  Future<String> getMachineFingerprint() async {
    try {
      // Check if machine fingerprint was already cached in local storage
      final cached = await _businessRepo.getSystemMetadata('cached_machine_fingerprint');
      if (cached != null && cached.isNotEmpty) {
        return cached;
      }

      if (kIsWeb) {
        final webSeed = 'WEB_STANDALONE_SIMULATION';
        final hash = sha256.convert(utf8.encode(webSeed)).toString().toUpperCase();
        final chunk = hash.substring(0, 12);
        final fingerprint = 'MCH-${chunk.substring(0, 4)}-${chunk.substring(4, 8)}-${chunk.substring(8, 12)}';
        await _businessRepo.setSystemMetadata('cached_machine_fingerprint', fingerprint);
        return fingerprint;
      }

      // Native desktop: Derive stable machine fingerprint from OS environment
      final envKey = Platform.environment['COMPUTERNAME'] ??
          Platform.environment['USERDOMAIN'] ??
          Platform.environment['USERNAME'] ??
          Platform.localHostname;
      final osKey = '${Platform.operatingSystem}-${Platform.operatingSystemVersion}';

      final rawSeed = 'MACHINE_SEED:$envKey:$osKey';
      final hash = sha256.convert(utf8.encode(rawSeed)).toString().toUpperCase();

      final chunk = hash.substring(0, 12);
      final fingerprint = 'MCH-${chunk.substring(0, 4)}-${chunk.substring(4, 8)}-${chunk.substring(8, 12)}';

      await _businessRepo.setSystemMetadata('cached_machine_fingerprint', fingerprint);
      return fingerprint;
    } catch (_) {
      return 'MCH-STANDALONE-DEFAULT';
    }
  }

  /// Verifies activation key against the local machine's fingerprint and locks it in SQLite with an anti-tamper seal.
  Future<bool> activateWithKey(String licenseKey) async {
    final machineId = await getMachineFingerprint();
    final cleanKey = licenseKey.trim().toUpperCase();

    // Verify cryptographic signature
    final isValid = _verifyKeyForMachine(cleanKey, machineId);
    if (!isValid) {
      return false;
    }

    final nowIso = DateTime.now().toIso8601String();
    final tamperSeal = _computeTamperSeal(machineId, cleanKey);

    // Persist activation state in local SQLite database
    await _businessRepo.setSystemMetadata('license_status', 'ACTIVATED');
    await _businessRepo.setSystemMetadata('license_key', cleanKey);
    await _businessRepo.setSystemMetadata('license_machine_id', machineId);
    await _businessRepo.setSystemMetadata('license_activated_at', nowIso);
    await _businessRepo.setSystemMetadata('license_tamper_seal', tamperSeal);

    return true;
  }

  /// Checks whether the offline standalone .exe has been activated and verifies the tamper seal.
  Future<bool> isActivated() async {
    final status = await _businessRepo.getSystemMetadata('license_status');
    if (status != 'ACTIVATED') {
      return false;
    }

    final savedKey = await _businessRepo.getSystemMetadata('license_key');
    final savedMachineId = await _businessRepo.getSystemMetadata('license_machine_id');
    final savedSeal = await _businessRepo.getSystemMetadata('license_tamper_seal');

    if (savedKey == null || savedMachineId == null || savedSeal == null) {
      return false;
    }

    // Machine identity check: prevent copying the SQLite file to another PC
    final currentMachineId = await getMachineFingerprint();
    if (currentMachineId != savedMachineId) {
      return false; // Hardware mismatch!
    }

    // Cryptographic anti-tamper seal verification
    final expectedSeal = _computeTamperSeal(savedMachineId, savedKey);
    return expectedSeal == savedSeal;
  }

  /// Computes the exact matching license key for a given machine fingerprint.
  static String generateKeyForMachine(String machineFingerprint) {
    final normalizedMch = machineFingerprint.replaceAll('MCH-', '').replaceAll('-', '').trim().toUpperCase();
    final hmacSha256 = Hmac(sha256, utf8.encode(masterVerifierSecret));
    final digest = hmacSha256.convert(utf8.encode(normalizedMch)).toString().toUpperCase();

    final chunk = digest.substring(0, 16);
    return 'SBILL-${chunk.substring(0, 4)}-${chunk.substring(4, 8)}-${chunk.substring(8, 12)}-${chunk.substring(12, 16)}';
  }

  /// Verifies license key mathematically without internet.
  bool _verifyKeyForMachine(String licenseKey, String machineFingerprint) {
    return generateKeyForMachine(machineFingerprint) == licenseKey;
  }

  /// Computes cryptographic anti-tamper hash.
  String _computeTamperSeal(String machineId, String licenseKey) {
    final payload = '$machineId:$licenseKey:$tamperSealSalt';
    return sha256.convert(utf8.encode(payload)).toString().toUpperCase();
  }
}
