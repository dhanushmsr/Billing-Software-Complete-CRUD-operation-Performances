import 'dart:convert';
import '../data/repositories/local/sqlite_business_repository.dart';

const _kRememberKey = 'ub_remember_me_v1';

Future<Map<String, String>?> loadRememberedCredentials() async {
  try {
    final raw = await SqliteBusinessRepository().getSystemMetadata(_kRememberKey);
    if (raw == null || raw.isEmpty) return null;
    final decoded = jsonDecode(utf8.decode(base64Decode(raw)));
    if (decoded is Map) {
      final email = decoded['email']?.toString() ?? '';
      if (decoded.containsKey('password')) {
        // Scrub any password written by older builds immediately.
        if (email.isNotEmpty) {
          await saveRememberedCredentials(email);
        } else {
          await clearRememberedCredentials();
        }
      }
      if (email.isNotEmpty) {
        return {'email': email};
      }
    }
  } catch (_) {}
  return null;
}

Future<void> saveRememberedCredentials(String email) async {
  try {
    final encoded = base64Encode(utf8.encode(jsonEncode({'email': email})));
    await SqliteBusinessRepository().setSystemMetadata(_kRememberKey, encoded);
  } catch (_) {}
}

Future<void> clearRememberedCredentials() async {
  try {
    await SqliteBusinessRepository().setSystemMetadata(_kRememberKey, '');
  } catch (_) {}
}
