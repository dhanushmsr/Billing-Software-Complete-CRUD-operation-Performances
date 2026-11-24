import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import '../domain/repositories/i_business_repository.dart';
import 'platform_info.dart';

/// Offline license verification using Ed25519 digital signatures.
///
/// The client holds **public keys only**. The matching private key never leaves the server, so a
/// copy of this application cannot be used to forge a license. (The previous design embedded a
/// shared HMAC secret in the app, which anyone could extract; that secret is retired.)
///
/// Token format: `SBL2.<base64url(payload JSON)>.<base64url(signature)>`; the signature covers the
/// exact payload bytes. Trusted public keys are supplied at build time via
/// `--dart-define=LICENSE_PUBLIC_KEYS='{"lic-key-1":"<base64url public key>"}'`.
/// Several keys may be listed to support rotation. With no keys configured, activation fails closed.
class OfflineLicenseService {
  final IBusinessRepository _businessRepo;
  final Map<String, String> _trustedPublicKeys;
  final DateTime Function() _now;

  /// Largest backward jump in the system clock tolerated before the license is held until the
  /// clock is corrected. Business data is never touched; the app just asks for a valid clock.
  static const Duration clockRollbackTolerance = Duration(hours: 24);

  static const String tokenPrefix = 'SBL2';
  static const String _keysFromBuild = String.fromEnvironment('LICENSE_PUBLIC_KEYS');

  OfflineLicenseService(
    this._businessRepo, {
    Map<String, String>? trustedPublicKeys,
    DateTime Function()? now,
  })  : _trustedPublicKeys = trustedPublicKeys ?? _parseBuildKeys(),
        _now = now ?? DateTime.now;

  static Map<String, String> _parseBuildKeys() {
    if (_keysFromBuild.isEmpty) return const {};
    try {
      final decoded = jsonDecode(_keysFromBuild);
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
      }
    } catch (_) {}
    return const {};
  }

  /// Generates a stable machine fingerprint, formatted MCH-XXXX-YYYY-ZZZZ.
  /// This is an identifier for licensing, not proof of hardware identity.
  Future<String> getMachineFingerprint() async {
    try {
      final cached = await _businessRepo.getSystemMetadata('cached_machine_fingerprint');
      if (cached != null && cached.isNotEmpty) {
        return cached;
      }

      final rawSeed = kIsWeb ? 'WEB_STANDALONE_SIMULATION' : getNativeMachineSeed();
      final hash = sha256.convert(utf8.encode(rawSeed)).toString().toUpperCase();
      final chunk = hash.substring(0, 12);
      final fingerprint = 'MCH-${chunk.substring(0, 4)}-${chunk.substring(4, 8)}-${chunk.substring(8, 12)}';

      await _businessRepo.setSystemMetadata('cached_machine_fingerprint', fingerprint);
      return fingerprint;
    } catch (_) {
      return 'MCH-STANDALONE-DEFAULT';
    }
  }

  static String normalizeMachineId(String id) =>
      id.replaceAll('MCH-', '').replaceAll('-', '').trim().toUpperCase();

  /// Verifies the token's signature and returns its payload, or null if it is not a valid,
  /// trusted token. Does not check machine binding or expiry.
  Future<Map<String, dynamic>?> verifySignature(String token) async {
    try {
      final parts = token.trim().split('.');
      if (parts.length != 3 || parts[0] != tokenPrefix) return null;
      final body = base64Url.decode(base64Url.normalize(parts[1]));
      final sig = base64Url.decode(base64Url.normalize(parts[2]));
      final payload = jsonDecode(utf8.decode(body));
      if (payload is! Map<String, dynamic>) return null;

      final keyB64 = _trustedPublicKeys[payload['kid']?.toString() ?? ''];
      if (keyB64 == null) return null;
      final publicKey = SimplePublicKey(
        base64Url.decode(base64Url.normalize(keyB64)),
        type: KeyPairType.ed25519,
      );
      final ok = await Ed25519().verify(body, signature: Signature(sig, publicKey: publicKey));
      return ok ? payload : null;
    } catch (_) {
      return null;
    }
  }

  /// Validates a token for this machine and, if valid, stores it.
  Future<bool> activateWithKey(String licenseToken) async {
    final token = licenseToken.trim();
    final payload = await verifySignature(token);
    if (payload == null) return false;

    final machineId = await getMachineFingerprint();
    if (!_matchesMachine(payload, machineId)) return false;
    if (_isExpired(payload)) return false;

    final now = _now();
    await _businessRepo.setSystemMetadata('license_token', token);
    await _businessRepo.setSystemMetadata('license_status', 'ACTIVATED');
    await _businessRepo.setSystemMetadata('license_activated_at', now.toIso8601String());
    await _businessRepo.setSystemMetadata('license_last_seen_ms', now.millisecondsSinceEpoch.toString());
    return true;
  }

  /// Re-verifies the stored token's signature, machine binding, expiry and clock sanity.
  /// Never deletes or alters business data: an invalid result only withholds access.
  Future<bool> isActivated() async {
    final token = await _businessRepo.getSystemMetadata('license_token');
    if (token == null || token.isEmpty) return false;

    final payload = await verifySignature(token);
    if (payload == null) return false;

    final machineId = await getMachineFingerprint();
    if (!_matchesMachine(payload, machineId)) return false;

    final now = _now();
    final lastSeen = int.tryParse(await _businessRepo.getSystemMetadata('license_last_seen_ms') ?? '');
    if (lastSeen != null &&
        now.millisecondsSinceEpoch < lastSeen - clockRollbackTolerance.inMilliseconds) {
      return false; // clock moved far backwards: hold until it is corrected
    }
    if (_isExpired(payload)) return false;

    if (lastSeen == null || now.millisecondsSinceEpoch > lastSeen) {
      await _businessRepo.setSystemMetadata('license_last_seen_ms', now.millisecondsSinceEpoch.toString());
    }
    return true;
  }

  bool _matchesMachine(Map<String, dynamic> payload, String machineId) =>
      payload['mch']?.toString() == normalizeMachineId(machineId);

  /// Lifetime licenses carry no `exp` and never expire.
  bool _isExpired(Map<String, dynamic> payload) {
    final exp = payload['exp'];
    if (exp == null) return false;
    if (exp is! int) return true; // malformed signed claim: refuse
    return _now().millisecondsSinceEpoch >= exp * 1000;
  }
}
