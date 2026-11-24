import 'dart:convert';
import 'package:cryptography/cryptography.dart';
import 'package:universal_billing/domain/repositories/i_business_repository.dart';
import 'package:universal_billing/services/offline_license_service.dart';

/// Test-only Ed25519 issuer. Mirrors the backend token format. The key pair is generated at
/// test time and exists only in memory; no signing secret is stored anywhere in the repository.
class LicenseTestKit {
  final SimpleKeyPair keyPair;
  final String publicKeyB64;
  final String keyId;

  LicenseTestKit._(this.keyPair, this.publicKeyB64, this.keyId);

  static Future<LicenseTestKit> create({String keyId = 'test-key'}) async {
    final pair = await Ed25519().newKeyPair();
    final pub = await pair.extractPublicKey();
    return LicenseTestKit._(pair, base64Url.encode(pub.bytes).replaceAll('=', ''), keyId);
  }

  Map<String, String> get trusted => {keyId: publicKeyB64};

  OfflineLicenseService service(IBusinessRepository repo, {DateTime Function()? now}) =>
      OfflineLicenseService(repo, trustedPublicKeys: trusted, now: now);

  Future<String> issue(String machineId, {int? exp, String? kid, Map<String, dynamic>? extra}) async {
    final payload = <String, dynamic>{
      'v': 1,
      'kid': kid ?? keyId,
      'lid': 'lic-test',
      'typ': exp == null ? 'LIFETIME' : '1YEAR',
      'mch': OfflineLicenseService.normalizeMachineId(machineId),
      'iat': 1700000000,
      'exp': exp,
      'feat': ['billing.core'],
      'maxd': 1,
      ...?extra,
    };
    final body = utf8.encode(jsonEncode(payload));
    final sig = await Ed25519().sign(body, keyPair: keyPair);
    String b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');
    return 'SBL2.${b64(body)}.${b64(sig.bytes)}';
  }
}
