import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:xpressentry_ppt_client/ptt/ptt_message.dart';

enum ConnectionStatus { connecting, connected, disconnected }

class PttWebSocketService {
  final String url;
  WebSocketChannel? _channel;

  final _messageController = StreamController<PttMessage>.broadcast();
  final _statusController = StreamController<ConnectionStatus>.broadcast();

  Stream<PttMessage> get messages => _messageController.stream;
  Stream<ConnectionStatus> get status => _statusController.stream;

  Timer? _reconnectTimer;
  bool _manualClose = false;

  PttWebSocketService(this.url);

  void connect() {
    _statusController.add(ConnectionStatus.connecting);

    try {
      _channel = WebSocketChannel.connect(Uri.parse(url));

      _statusController.add(ConnectionStatus.connected);

      _channel!.stream.listen(
        _onMessage,
        onDone: _handleDisconnect,
        onError: (_) => _handleDisconnect(),
      );
    } catch (_) {
      _scheduleReconnect();
    }
  }

  void _onMessage(dynamic message) {
    try {
      debugPrint("PTT WS raw message: $message");
      final json = jsonDecode(message);
      final pttMessage = PttMessage.fromJson(json);
      debugPrint(
          "PTT WS parsed message: type=${pttMessage.type}, channel=${pttMessage.channel}, clientId=${pttMessage.clientId}");
      _messageController.add(pttMessage);
    } catch (e) {
      debugPrint("PTT WS parse error: $e for message: $message");
    }
  }
  

  void send(PttMessage message) {
    if (_channel != null) {
      _channel!.sink.add(jsonEncode(message.toJson()));
    }
  }

  void _handleDisconnect() {
    _statusController.add(ConnectionStatus.disconnected);
    if (!_manualClose) {
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(seconds: 3), connect);
  }

  void dispose() {
    _manualClose = true;
    _reconnectTimer?.cancel();
    _channel?.sink.close();
    _messageController.close();
    _statusController.close();
  }
}