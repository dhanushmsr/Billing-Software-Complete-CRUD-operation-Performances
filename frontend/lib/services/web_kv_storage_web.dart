import 'package:web/web.dart' as web;

String? readWebKv(String key) {
  try {
    return web.window.localStorage.getItem(key);
  } catch (_) {
    return null;
  }
}

void writeWebKv(String key, String value) {
  try {
    if (value.isEmpty) {
      web.window.localStorage.removeItem(key);
    } else {
      web.window.localStorage.setItem(key, value);
    }
  } catch (_) {}
}

String? getUrlHashSection() {
  try {
    final h = web.window.location.hash;
    if (h.startsWith('#/')) {
      final sec = h.substring(2).trim();
      return sec.isEmpty ? null : sec;
    }
  } catch (_) {}
  return null;
}

void setUrlHashSection(String section) {
  try {
    final target = section.isEmpty ? '' : '#/$section';
    if (web.window.location.hash != target) {
      web.window.history.replaceState(null, '', target.isEmpty ? '/' : target);
    }
  } catch (_) {}
}

String? readSessionKv(String key) {
  try {
    return web.window.sessionStorage.getItem(key);
  } catch (_) {
    return null;
  }
}

void writeSessionKv(String key, String value) {
  try {
    if (value.isEmpty) {
      web.window.sessionStorage.removeItem(key);
    } else {
      web.window.sessionStorage.setItem(key, value);
    }
  } catch (_) {}
}

void removeSessionKv(String key) {
  try {
    web.window.sessionStorage.removeItem(key);
  } catch (_) {}
}
