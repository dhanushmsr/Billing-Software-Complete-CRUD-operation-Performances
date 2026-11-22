// Conditional export: uses io_utils_io on desktop/mobile and io_utils_stub on web
export 'io_utils_stub.dart'
    if (dart.library.io) 'io_utils_io.dart';
