export 'file_bridge_stub.dart'
  if (dart.library.io) 'file_bridge_native.dart'
  if (dart.library.html) 'file_bridge_web.dart';
