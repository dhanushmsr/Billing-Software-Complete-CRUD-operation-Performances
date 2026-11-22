// Conditional export: uses platform_info_io on desktop/mobile and platform_info_stub on web
export 'platform_info_stub.dart'
    if (dart.library.io) 'platform_info_io.dart';
