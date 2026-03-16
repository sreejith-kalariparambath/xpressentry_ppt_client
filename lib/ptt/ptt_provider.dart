import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';

import 'ptt_websocket_service.dart';

/// Provider for the PTT test page.
///
/// Owns [PttWebSocketService] internally and exposes observable state
/// ([connectionStatus], [channelStatus], [pttState]) via [ChangeNotifier] so
/// the UI can rebuild with `context.watch<PttProvider>()`.
///
/// Call [init] once after creation (e.g. inside `create:` of
/// [ChangeNotifierProvider]) to start the connection.
class PttProvider extends ChangeNotifier {
  final String wsUrl;
  final String channelName;
  final String deviceName;

  // ── Services ──────────────────────────────────────────────────────────────
  late final PttWebSocketService _ws;
  StreamSubscription<Map<String, dynamic>>? _msgSub;

  // ── WebRTC ────────────────────────────────────────────────────────────────
  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  bool _waitingForAnswer = false;

  static const _rtcConfig = {"iceServers": <dynamic>[]};

  // ── Reconnect ─────────────────────────────────────────────────────────────
  bool _isReconnecting = false;
  Timer? _reconnectTimer;

  // ── Observable state ──────────────────────────────────────────────────────
  String connectionStatus = "Disconnected";
  String channelStatus = "Disconnected";
  String pttState = "Idle";
  String? currentSpeakerName;

  /// `true` when this device holds the PTT floor.
  bool get isSpeaking => pttState == "Talking";

  /// `true` when another device is speaking on the channel.
  bool get isBusy => pttState == "Busy";

  // ── Constructor ───────────────────────────────────────────────────────────

  PttProvider({required this.wsUrl, required this.channelName, this.deviceName = "Unknown"}) {
    _ws = PttWebSocketService(wsUrl);
    _ws.onDisconnected = _handleDisconnect;
    _msgSub = _ws.messages.listen(_handleSignal);
  }

  // ── Public API ────────────────────────────────────────────────────────────

  Future<void> init() async {
    await Helper.setSpeakerphoneOn(true);
    await Permission.microphone.request();
    await _initWebRTC();
    await _ws.connect();
    if (connectionStatus != "Connected" && !_isReconnecting) {
      _startReconnectTimer();
    }
  }

  void requestPTT() => _ws.send("ptt_start");

  void releasePTT() {
    _ws.send("ptt_stop");
    stopTalking();
    _waitingForAnswer = false;
    pttState = "Idle";
    notifyListeners();
  }

  // ── WebRTC ────────────────────────────────────────────────────────────────

  Future<void> _initWebRTC() async {
    _pc = await createPeerConnection(_rtcConfig);

    _pc!.onIceCandidate = (cand) {
      _ws.send("candidate", {"candidate": cand.toMap()});
    };

    _pc!.onTrack = (event) {
      debugPrint("onTrack: streams=${event.streams.length}");
      if (event.streams.isNotEmpty) {
        for (final t in event.streams[0].getAudioTracks()) {
          t.enabled = true;
        }
      }
    };

    _localStream = await navigator.mediaDevices.getUserMedia({
      "audio": {
        "echoCancellation": true,
        "noiseSuppression": true,
        "autoGainControl": true,
        "channelCount": 1,
        "sampleRate": 48000,
      },
      "video": false,
    });

    for (final track in _localStream!.getTracks()) {
      track.enabled = false;
      _pc!.addTrack(track, _localStream!);
    }
  }

  Future<void> _sendOffer() async {
    if (_pc == null) return;
    final offer = await _pc!.createOffer({
      "offerToReceiveAudio": 1,
      "iceRestart": true,
    });
    await _pc!.setLocalDescription(offer);
    _waitingForAnswer = true;
    _ws.send("offer", {"sdp": offer.sdp});
    debugPrint("Offer sent");
  }

  Future<void> startTalking() async {
    if (_pc == null) return;
    final newStream = await navigator.mediaDevices.getUserMedia({
      "audio": true,
      "video": false,
    });
    final newTrack = newStream.getAudioTracks().first;
    final senders = await _pc!.getSenders();
    final sender = senders.firstWhere((s) => s.track?.kind == "audio");
    await sender.replaceTrack(newTrack);
    _localStream?.dispose();
    _localStream = newStream;
  }

  Future<void> stopTalking() async {
    if (_localStream == null) return;
    for (final track in _localStream!.getTracks()) {
      track.stop();
    }
  }

  // ── Reconnect ─────────────────────────────────────────────────────────────

  void _handleDisconnect() {
    connectionStatus = "Disconnected";
    channelStatus = "Disconnected";
    notifyListeners();
    if (!_isReconnecting) _startReconnectTimer();
  }

  void _startReconnectTimer() {
    _isReconnecting = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer.periodic(const Duration(seconds: 3), (_) async {
      if (!_isReconnecting) {
        _reconnectTimer?.cancel();
        return;
      }
      debugPrint("Trying to reconnect…");
      await _ws.connect();
    });
  }

  // ── Signal handling ───────────────────────────────────────────────────────

  Future<void> _handleSignal(Map<String, dynamic> data) async {
    final type = data["type"] as String?;
    debugPrint("Signal: $type");

    switch (type) {
      case "server_connected":
        connectionStatus = "Connected";
        notifyListeners();
        if (_isReconnecting) {
          _isReconnecting = false;
          _reconnectTimer?.cancel();
          _reconnectTimer = null;
        }
        _ws.send("join_channel", {"channel": channelName, "deviceName": deviceName});
        break;

      case "joined_channel":
        channelStatus = "Connected";
        notifyListeners();
        break;

      case "ptt_granted":
        pttState = "Talking";
        notifyListeners();
        await startTalking();
        await _sendOffer();
        break;

      case "ptt_denied":
        pttState = "Busy";
        notifyListeners();
        break;

      case "channel_status":
        if (pttState != "Talking") {
          final isBusyStatus = data["status"] == "busy";
          pttState = isBusyStatus ? "Busy" : "Idle";
          currentSpeakerName = isBusyStatus ? data["speakerName"] as String? : null;
          notifyListeners();
        }
        break;

      case "offer":
        if (_waitingForAnswer) break;
        debugPrint("Received offer, creating answer…");
        await _pc!.setRemoteDescription(
            RTCSessionDescription(data["sdp"], "offer"));
        final answer = await _pc!.createAnswer();
        await _pc!.setLocalDescription(answer);
        _ws.send("answer", {"sdp": answer.sdp});
        break;

      case "answer":
        if (!_waitingForAnswer) break;
        debugPrint("Received answer");
        await _pc!.setRemoteDescription(
            RTCSessionDescription(data["sdp"], "answer"));
        _waitingForAnswer = false;
        break;

      case "candidate":
        await _pc!.addCandidate(RTCIceCandidate(
          data["candidate"]["candidate"],
          data["candidate"]["sdpMid"],
          data["candidate"]["sdpMLineIndex"],
        ));
        break;
    }
  }

  // ── Dispose ───────────────────────────────────────────────────────────────

  @override
  void dispose() {
    _isReconnecting = false;
    _reconnectTimer?.cancel();
    _msgSub?.cancel();
    _ws.dispose();
    _localStream?.dispose();
    _pc?.close();
    super.dispose();
  }
}
