// Web and non-io stub for file operations
Future<void> ensureDirectoryExists(String path) async {}

Future<String> writeBackupFile(String path, String content) async {
  return path;
}

Future<String> readBackupFile(String path) async {
  return '{}';
}

Future<bool> backupFileExists(String path) async {
  return false;
}

bool get isDesktopPlatform => false;
