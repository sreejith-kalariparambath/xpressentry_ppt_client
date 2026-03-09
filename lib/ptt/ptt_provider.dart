import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:xpressentry_ppt_client/ptt/ptt_message.dart';
import 'package:xpressentry_ppt_client/ptt/ptt_websocket_service.dart';
import 'package:xpressentry_ppt_client/ptt/ptt_media_service.dart';

class PttProvider extends ChangeNotifier {
  late PttWebSocketService _service;

  ConnectionStatus connectionStatus = ConnectionStatus.connecting;
  String activeSpeaker = "";
  bool isSpeaking = false;
  bool isPressing = false;
  String channelName;
  String? myClientId;

  //final AudioPlayer _startPlayer = AudioPlayer();
  //final AudioPlayer _stopPlayer = AudioPlayer();

 // bool _isAudioInitialized = false;

  late final PttMediaService _mediaService;

  PttProvider(this.channelName) {
	_service = PttWebSocketService("ws://192.168.1.9:8081"); //TODO : Make this configurable or use existing websocket connection
    debugPrint("PttProvider created for channel: $channelName");
    _mediaService = PttMediaService(
  	  serverUrl: "ws://192.168.1.9:8081", // same server as signaling
      channelId: channelName,
    );
    _init();
   // _initAudio();

  }

  // Expose remote audio stream for UI to render/play.
  MediaStream? get remoteStream => _mediaService.remoteStream;

  void _init() {
    debugPrint("PttProvider _init: connecting WebSocket for channel: $channelName");
    _service.connect();

    _service.status.listen((status) {
      connectionStatus = status;

      debugPrint("PttProvider status changed: $status for channel: $channelName");

      if (status == ConnectionStatus.connected) {
        debugPrint("PttProvider connected, joining channel: $channelName");
        joinChannel();
        // Also connect media path (mediasoup)
        _mediaService.connectAndJoin();
      }

      notifyListeners();
    });

    _service.messages.listen(_handleMessage);
  }

  void _handleMessage(PttMessage message) {
    debugPrint(
        "PTT _handleMessage: type=${message.type}, clientId=${message.clientId}, channel=$channelName");
    
    // If the server reports a (possibly updated) channel, reflect it
    if (message.channel != null && message.channel!.isNotEmpty &&
        message.channel != channelName) {
      debugPrint(
          "PTT channel name updated from $channelName to ${message.channel}");
      channelName = message.channel!;
    }

    switch (message.type) {
      case PttMessageType.granted:
        // When we requested to speak and get granted, capture our own clientId
        if (message.clientId != null && isPressing &&
            (myClientId == null || myClientId!.isEmpty)) {
          myClientId = message.clientId;
          debugPrint("PTT myClientId set to $myClientId");
        }

        isSpeaking = true;
        break;

      case PttMessageType.denied:
        isSpeaking = false;
        break;

      case PttMessageType.activeSpeaker:
        activeSpeaker = message.clientId ?? "";
        break;

      case PttMessageType.speakerReleased:
        isSpeaking = false;
        activeSpeaker = "";
        // Stop sending audio when speaker is released
        _mediaService.stopTalking();
        break;

      case PttMessageType.newProducer:
      _mediaService.handleNewProducer(message.producerId);
      break;

      case PttMessageType.unknown:
      debugPrint("Unknown PTT message type");
      break;


      default:
        break;
    }

    debugPrint(
        "PTT state after message: isSpeaking=$isSpeaking, isPressing=$isPressing, activeSpeaker=$activeSpeaker");

    notifyListeners();
  }

  void joinChannel() {
    debugPrint("PTT joinChannel: sending join for channel: $channelName");
    _service.send(PttMessage(
      type: PttMessageType.join,
      channel: channelName,
    ));
  }

  Future<void> requestToSpeak() async {
    debugPrint("PTT requestToSpeak called for channel: $channelName");

    if (isSpeaking) {
      debugPrint("PTT requestToSpeak ignored: already speaking on channel: $channelName");
      return;
    }

    isSpeaking = true;
    debugPrint("PTT requestToSpeak: isSpeaking set to true for channel: $channelName");
    notifyListeners();

    //_playStartBeep();

    isPressing = true;
    debugPrint("PTT requestToSpeak: isPressing set to true, sending requestToSpeak message for channel: $channelName");
    _service.send(PttMessage(
      type: PttMessageType.requestToSpeak,
      channel: channelName,
    ));

    // Also start media immediately once we request to speak.
    debugPrint("PTT requestToSpeak: starting media");
    _mediaService.startTalking();
  }

  Future<void> releaseSpeaker() async {
    debugPrint("PTT releaseSpeaker called for channel: $channelName");

    if (!isSpeaking) {
      debugPrint("PTT releaseSpeaker ignored: not currently speaking on channel: $channelName");
      return;
    }

    isSpeaking = false;
    debugPrint("PTT releaseSpeaker: isSpeaking set to false for channel: $channelName");
    notifyListeners();

    //_playStopBeep();

    isPressing = false;
    debugPrint("PTT releaseSpeaker: isPressing set to false, sending releaseSpeaker message for channel: $channelName");
    _service.send(PttMessage(
      type: PttMessageType.releaseSpeaker,
      channel: channelName,
    ));
  }

  @override
  void dispose() {
    debugPrint("PttProvider dispose called for channel: $channelName");
    _service.dispose();
    //_startPlayer.dispose();
   // _stopPlayer.dispose();
    super.dispose();
  }

  // Future<void> _initAudio() async {
  //   try {
  //     debugPrint("PTT _initAudio: initializing audio players");
  //     await _startPlayer.setReleaseMode(ReleaseMode.stop);
  //     await _stopPlayer.setReleaseMode(ReleaseMode.stop);

  //     // Preload sources (important for low latency)
  //      await _startPlayer.setSource(
  //        AssetSource('sounds/beep.ogg'),
  //      );

  //      await _stopPlayer.setSource(
  //        AssetSource('sounds/beep.ogg'),
  //      );

  //     _isAudioInitialized = true;
  //     debugPrint("PTT _initAudio: audio initialized successfully");
  //   } catch (e) {
  //     debugPrint("PTT Audio init error: $e");
  //   }
  // }

  // Future<void> _playStartBeep() async {
  //   if (!_isAudioInitialized) {
  //     debugPrint("PTT _playStartBeep skipped: audio not initialized");
  //     return;
  //   }

  //   try {
  //     debugPrint("PTT _playStartBeep: playing start beep");
  //     await _startPlayer.stop(); // ensure clean state
  //     await _startPlayer.resume(); // instant play
  //   } catch (e) {
  //     debugPrint("Start beep error: $e");
  //   }
  // }

  // Future<void> _playStopBeep() async {
  //   if (!_isAudioInitialized) {
  //     debugPrint("PTT _playStopBeep skipped: audio not initialized");
  //     return;
  //   }

  //   try {
  //     debugPrint("PTT _playStopBeep: playing stop beep");
  //     await _stopPlayer.stop();
  //     await _stopPlayer.resume();
  //   } catch (e) {
  //     debugPrint("Stop beep error: $e");
  //   }
  // }
}
