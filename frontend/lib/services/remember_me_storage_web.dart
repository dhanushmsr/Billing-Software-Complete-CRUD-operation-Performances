import 'dart:convert';
import 'package:web/web.dart' as web;

const _kRememberKey = 'ub_remember_me_v1';

Future<Map<String, String>?> loadRememberedCredentials() async {
  try {
    final raw = web.window.localStorage.getItem(_kRememberKey);
    if (raw == null || raw.isEmpty) return null;
    final decoded = jsonDecode(utf8.decode(base64Decode(raw)));
    if (decoded is Map) {
      final email = decoded['email']?.toString() ?? '';
      final password = decoded['password']?.toString() ?? '';
      if (email.isNotEmpty) {
        return {'email': email, 'password': password};
      }
    }
  } catch (_) {}
  return null;
}

Future<void> saveRememberedCredentials(String email, String password) async {
  try {
    final encoded = base64Encode(utf8.encode(jsonEncode({'email': email, 'password': password})));
    web.window.localStorage.setItem(_kRememberKey, encoded);
  } catch (_) {}
}

Future<void> clearRememberedCredentials() async {
  try {
    web.window.localStorage.removeItem(_kRememberKey);
  } catch (_) {}
}
