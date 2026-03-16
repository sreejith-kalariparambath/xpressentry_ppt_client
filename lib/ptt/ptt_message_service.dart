import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';

import 'ptt_websocket_service.dart';

/// Handles the PTT signaling protocol and WebRTC session on top of
/// [PttWebSocketService].
///
/// Responsibilities:
///   - Wire up WebRTC (peer connection, ICE, offer/answer exchange).
///   - Process every typed server message (server_connected, ptt_granted, …).
///   - Drive reconnection with the same periodic-timer strategy as the
///     original monolithic page.
///   - Expose [connectionStatus], [channelStatus], and [pttState] so the
///     UI can rebuild on change via [ChangeNotifier].
///
/// The owner creates both [PttWebSocketService] and [PttMessageService],
/// calls [init], and disposes both when done.
class PttMessageService extends ChangeNotifier {
  final PttWebSocketService wsService;
  final String currentChannel;

  // ── WebRTC ──────────────────────────────────────────────────────────────
  RTCPeerConnection? _pc;
  MediaStream? _localStream;
  bool _waitingForAnswer = false;

  static const _webRtcConfig = {"iceServers": <dynamic>[]};

  // ── Reconnect ────────────────────────────────────────────────────────────
  bool _isReconnecting = false;
  Timer? _reconnectTimer;

  // ── Observable state ─────────────────────────────────────────────────────
  String connectionStatus = "Disconnected";
  String channelStatus = "Disconnected";
  String pttState = "Idle";

  // ── Internals ─────────────────────────────────────────────────────────────
  late final StreamSubscription<Map<String, dynamic>> _messageSub;

  PttMessageService({
    required this.wsService,
    required this.currentChannel,
  }) {
    wsService.onDisconnected = _handleDisconnect;
    _messageSub = wsService.messages.listen(_handleSignal);
  }

  // ── init ──────────────────────────────────────────────────────────────────

  Future<void> init() async {
    await Helper.setSpeakerphoneOn(true);
    await Permission.microphone.request();
    await _initWebRTC();
    await wsService.connect();

    // Mirror the original page behaviour: start a reconnect loop right after
    // the initial connect attempt; it is cancelled once the server confirms.
    if (connectionStatus != "Connected" && !_isReconnecting) {
      _startReconnectTimer();
    }
  }

  // ── WebRTC set-up ─────────────────────────────────────────────────────────

  Future<void> _initWebRTC() async {
    _pc = await createPeerConnection(_webRtcConfig);

    _pc!.onIceCandidate = (candidate) {
      wsService.send("candidate", {"candidate": candidate.toMap()});
    };

    _pc!.onTrack = (event) {
      debugPrint(
        "onTrack: streams=${event.streams.length}, kind=${event.track?.kind}",
      );
      if (event.streams.isNotEmpty) {
        for (final track in event.streams[0].getAudioTracks()) {
          track.enabled = true;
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
    wsService.send("offer", {"sdp": offer.sdp});
    debugPrint("WebRTC offer sent");
  }

  // ── Audio track management ────────────────────────────────────────────────

  /// Re-captures the microphone and hot-swaps the sender track so audio
  /// actually flows after a PTT grant (mirrors the original startTalking).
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

  // ── PTT controls (called by UI) ───────────────────────────────────────────

  void requestPTT() {
    wsService.send("ptt_start");
  }

  void releasePTT() {
    wsService.send("ptt_stop");
    stopTalking();
    _waitingForAnswer = false;
    pttState = "Idle";
    notifyListeners();
  }

  void _joinChannel() {
    wsService.send("join_channel", {"channel": currentChannel});
  }

  // ── Reconnect logic ───────────────────────────────────────────────────────

  void _handleDisconnect() {
    connectionStatus = "Disconnected";
    channelStatus = "Disconnected";
    notifyListeners();

    if (!_isReconnecting) {
      _startReconnectTimer();
    }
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
      await wsService.connect();
    });
  }

  // ── Signal handling ───────────────────────────────────────────────────────

  Future<void> _handleSignal(Map<String, dynamic> data) async {
    final type = data["type"] as String?;
    debugPrint("Signal received: $type");

    switch (type) {
      case "server_connected":
        connectionStatus = "Connected";
        notifyListeners();

        if (_isReconnecting) {
          _isReconnecting = false;
          _reconnectTimer?.cancel();
          _reconnectTimer = null;
        }

        _joinChannel();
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
        if (data["status"] == "busy") {
          if (pttState != "Talking") {
            pttState = "Busy";
            notifyListeners();
          }
        } else {
          if (pttState != "Talking") {
            pttState = "Idle";
            notifyListeners();
          }
        }
        break;

      case "offer":
        if (_waitingForAnswer) {
          debugPrint("Ignoring offer — we are the offerer");
          break;
        }
        debugPrint("Received WebRTC offer, creating answer…");
        final offerDesc = RTCSessionDescription(data["sdp"], "offer");
        await _pc!.setRemoteDescription(offerDesc);
        final answer = await _pc!.createAnswer();
        await _pc!.setLocalDescription(answer);
        wsService.send("answer", {"sdp": answer.sdp});
        debugPrint("WebRTC answer sent");
        break;

      case "answer":
        if (!_waitingForAnswer) {
          debugPrint("Ignoring answer — we didn't send an offer");
          break;
        }
        debugPrint("Received WebRTC answer");
        final answerDesc = RTCSessionDescription(data["sdp"], "answer");
        await _pc!.setRemoteDescription(answerDesc);
        _waitingForAnswer = false;
        debugPrint("Remote description set from answer");
        break;

      case "candidate":
        debugPrint("Received ICE candidate");
        final cand = RTCIceCandidate(
          data["candidate"]["candidate"],
          data["candidate"]["sdpMid"],
          data["candidate"]["sdpMLineIndex"],
        );
        await _pc!.addCandidate(cand);
        debugPrint("ICE candidate added");
        break;
    }
  }

  // ── Dispose ───────────────────────────────────────────────────────────────

  @override
  void dispose() {
    _isReconnecting = false;
    _reconnectTimer?.cancel();
    _messageSub.cancel();
    // wsService is owned by the caller — do not dispose it here.
    _localStream?.dispose();
    _pc?.close();
    super.dispose();
  }
}
