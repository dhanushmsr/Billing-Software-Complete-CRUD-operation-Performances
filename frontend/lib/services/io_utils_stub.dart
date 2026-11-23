// Web and non-io stub for file operations
import 'package:web/web.dart' as web;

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

void triggerDownloadOrOpenUrl(String url, {String? filename}) {
  try {
    final anchor = web.document.createElement('a') as web.HTMLAnchorElement;
    anchor.href = url;
    if (filename != null && filename.isNotEmpty) {
      anchor.download = filename;
    }
    anchor.target = '_blank';
    web.document.body?.appendChild(anchor);
    anchor.click();
    anchor.remove();
  } catch (_) {}
}
