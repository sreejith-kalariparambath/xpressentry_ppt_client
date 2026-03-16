import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

/// Low-level WebSocket transport for the PTT test page.
///
/// Responsibilities:
///   - Open and maintain a WebSocket connection.
///   - Decode incoming JSON frames and push them to [messages].
///   - Provide a [send] helper to write typed JSON frames.
///   - Notify the caller via [onDisconnected] when the socket closes or
///     errors so the owner can drive reconnection logic.
///
/// This class deliberately has NO reconnection logic; the owner ([PttMessageService])
/// controls reconnection in the same way the original monolithic page did.
class PttWebSocketService {
  final String url;

  WebSocketChannel? _channel;
  bool _disposed = false;

  final _messageController =
      StreamController<Map<String, dynamic>>.broadcast();

  /// Decoded JSON payloads received from the server.
  Stream<Map<String, dynamic>> get messages => _messageController.stream;

  /// Called whenever the underlying socket closes or errors out.
  /// The owner should use this to update UI state and start a reconnect cycle.
  Function()? onDisconnected;

  PttWebSocketService(this.url);

  /// Attempt to open a WebSocket connection to [url].
  /// Any immediate exception (e.g. bad URI) is treated the same as a
  /// connection failure and will invoke [onDisconnected].
  Future<void> connect() async {
    if (_disposed) return;
    try {
      _channel = WebSocketChannel.connect(Uri.parse(url));
      _channel!.stream.listen(
        _onRawMessage,
        onDone: _onSocketClosed,
        onError: (_) => _onSocketClosed(),
      );
    } catch (_) {
      _onSocketClosed();
    }
  }

  void _onRawMessage(dynamic raw) {
    if (_disposed) return;
    try {
      final data =
          Map<String, dynamic>.from(jsonDecode(raw as String) as Map);
      _messageController.add(data);
    } catch (_) {}
  }

  void _onSocketClosed() {
    if (_disposed) return;
    onDisconnected?.call();
  }

  /// Send a JSON frame of the form `{"type": type, ...extra}`.
  void send(String type, [Map<String, dynamic>? extra]) {
    if (_channel == null) return;
    final msg = <String, dynamic>{'type': type};
    if (extra != null) msg.addAll(extra);
    _channel!.sink.add(jsonEncode(msg));
  }

  void dispose() {
    _disposed = true;
    _channel?.sink.close();
    _messageController.close();
  }
}
