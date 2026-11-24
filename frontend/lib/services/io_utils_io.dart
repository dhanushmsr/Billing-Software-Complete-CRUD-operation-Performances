// Native desktop/mobile implementation using dart:io
import 'dart:io';

Future<void> ensureDirectoryExists(String path) async {
  final dir = Directory(path);
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
}

Future<String> writeBackupFile(String path, String content) async {
  final file = File(path);
  await file.parent.create(recursive: true);
  await file.writeAsString(content, flush: true);
  return file.path;
}

Future<String> readBackupFile(String path) async {
  final file = File(path);
  return await file.readAsString();
}

Future<bool> backupFileExists(String path) async {
  final file = File(path);
  return await file.exists();
}

bool get isDesktopPlatform => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

void triggerDownloadOrOpenUrl(String url, {String? filename}) {
  try {
    if (Platform.isWindows) {
      Process.run('cmd', ['/c', 'start', '', url]);
    } else if (Platform.isMacOS) {
      Process.run('open', [url]);
    } else if (Platform.isLinux) {
      Process.run('xdg-open', [url]);
    }
  } catch (_) {}
}

void triggerBinaryFileDownload(List<int> bytes, String filename) {
  try {
    final file = File(filename);
    file.writeAsBytesSync(bytes, flush: true);
  } catch (_) {}
}
