/// Conditional export: full native UDP + embedded WebSocket LAN transport on Android/IO,
/// safe preview stub on web.
library;

export 'lan_transport_stub.dart'
    if (dart.library.io) 'lan_transport_io.dart';
