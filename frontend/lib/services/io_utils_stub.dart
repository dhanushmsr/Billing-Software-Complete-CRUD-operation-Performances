// Web and non-io stub for file operations
import 'dart:js_interop';
import 'dart:typed_data';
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

void triggerBinaryFileDownload(List<int> bytes, String filename) {
  try {
    final uint8List = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    final jsArray = uint8List.toJS;
    final blob = web.Blob([jsArray].toJS, web.BlobPropertyBag(type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'));
    final url = web.URL.createObjectURL(blob);
    final anchor = web.document.createElement('a') as web.HTMLAnchorElement;
    anchor.href = url;
    anchor.download = filename;
    web.document.body?.appendChild(anchor);
    anchor.click();
    anchor.remove();
    web.URL.revokeObjectURL(url);
  } catch (_) {}
}
