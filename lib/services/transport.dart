// Transport layer abstraction
// Handles connection to the device

import 'dart:async';

/// Transport connection state
enum TransportState {
  disconnected, // interrupted: it may come back by itself (connected)
  connecting,
  connected,
  failed,
}

/// Abstract transport interface
abstract class Transport {
  /// Stream of incoming data messages
  Stream<String> get dataStream;

  /// Stream of connection state changes
  Stream<TransportState> get stateStream;

  /// Video renderer (if supported by transport)
  /// Returns null if transport doesn't support video
  dynamic get videoRenderer;

  /// Whether the video is drawn: off, the connection and its data go on without
  void showVideo(bool show);

  /// Connect to a host. [token]: the device's pairing code, when its live view needs it
  Future<void> connect(String host, {String camera = 'road', String? token});

  /// Send a message to the device, on the connection that's open. False when there's none
  bool send(String message);

  /// Close current connection
  Future<void> close();

  /// Clean up resources
  Future<void> dispose();
}
