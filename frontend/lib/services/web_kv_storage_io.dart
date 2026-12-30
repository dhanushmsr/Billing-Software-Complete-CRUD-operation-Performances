final Map<String, String> _memKv = {};

String? readWebKv(String key) => _memKv[key];

void writeWebKv(String key, String value) {
  if (value.isEmpty) {
    _memKv.remove(key);
  } else {
    _memKv[key] = value;
  }
}

String? getUrlHashSection() => null;

void setUrlHashSection(String section) {}

String? readSessionKv(String key) => null;

void writeSessionKv(String key, String value) {}

void removeSessionKv(String key) {}
