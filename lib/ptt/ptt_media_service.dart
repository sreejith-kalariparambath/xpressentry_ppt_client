import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mediasfu_mediasoup_client/mediasfu_mediasoup_client.dart';
import 'package:mediasfu_mediasoup_client/src/rtp_parameters.dart'
    show RtpEncodingParameters;
import 'package:permission_handler/permission_handler.dart';

class PttMediaService {
  final String serverUrl;
  final String channelId;

  WebSocket? _ws;

  Device? _device;
  Transport? _sendTransport;
  Transport? _recvTransport;

  MediaStream? _micStream;
  MediaStreamTrack? _micTrack;

  bool _isProducing = false;

  MediaStream? _remoteStream;
  MediaStream? get remoteStream => _remoteStream;

  Function? _sendTransportConnectCallback;
  Function? _produceCallback;

  final Map<String, Completer<Map<String, dynamic>>> _pendingConsumers = {};

  bool _readyForPtt = false;
  bool get readyForPtt => _readyForPtt;

  final _logController = StreamController<String>.broadcast();
  Stream<String> get logs => _logController.stream;

  PttMediaService({required this.serverUrl, required this.channelId});

  void _log(String msg) {
    debugPrint('[PttMedia] $msg');
    if (!_logController.isClosed) {
      _logController.add(msg);
    }
  }

  Future<void> dispose() async {
    try {
      _micTrack?.stop();
      _micStream?.dispose();
    } catch (_) {}

    try {
      await _sendTransport?.close();
    } catch (_) {}

    try {
      await _recvTransport?.close();
    } catch (_) {}

    await _ws?.close();
    await _logController.close();
  }

  /*
  ============================
  WEBSOCKET
  ============================
  */

  Future<void> connectAndJoin() async {
    if (_ws != null) return;

    await Helper.setSpeakerphoneOn(true);

    _log('Connecting to $serverUrl');

    _ws = await WebSocket.connect(serverUrl);

    _ws!.listen(
      _onMessage,
      onDone: () {
        _log('WebSocket closed. Reconnecting...');
        _reset();
        Future.delayed(const Duration(seconds: 2), connectAndJoin);
      },
      onError: (e) {
        _log('WebSocket error $e');
        _reset();
        Future.delayed(const Duration(seconds: 2), connectAndJoin);
      },
    );

    _send('join_channel', {'channelId': channelId});
  }

  void _reset() {
    _ws = null;
    _device = null;
    _sendTransport = null;
    _recvTransport = null;
    _readyForPtt = false;
  }

  void _send(String type, Map<String, dynamic> payload) {
    final msg = jsonEncode({'type': type, 'payload': payload});
    _log('WS -> $msg');
    _ws?.add(msg);
  }

  /*
  ============================
  MESSAGE HANDLER
  ============================
  */

  Future<void> _onMessage(dynamic data) async {
    try {
      _log('WS <- $data');

      final json = jsonDecode(data);
      final type = json['type'];
      final payload = json['payload'];

      switch (type) {
        case 'router_rtp_capabilities':
          _log('Received router RTP capabilities');
          await _handleRouterRtpCapabilities(payload);
          break;

        //case 'create_transport':
        case 'transport_created':
          _log('Received Transport created');
          await _handleTransportCreated(payload);
          break;

        case 'transport_connected':
          _log('Received Transport connected');

          if (_sendTransportConnectCallback != null) {
            _sendTransportConnectCallback!();
            _sendTransportConnectCallback = null;
          }
          break;
        case 'produced':
          final producerId = payload['id'];

          if (_produceCallback != null) {
            _produceCallback!(producerId); // ✅ pass STRING
            _produceCallback = null;
          }

          break;

        case 'new_producer':
          _log("New producer detected");
          await _consumeFrom(payload['producerId']);
          break;

        case 'consuming':
          _handleConsuming(payload);
          break;

        case 'speaker_granted':
          _log('Speaker granted');
          break;

        case 'speaker_released':
          _log('Speaker released');
          break;
      }
    } catch (e) {
      _log('Parse error $e');
    }
  }

  /*
  ============================
  DEVICE
  ============================
  */

  Future<void> _handleRouterRtpCapabilities(dynamic payload) async {
    if (_device != null) return;

    _log('Loading mediasoup device');

    final caps = RtpCapabilities.fromMap(Map<String, dynamic>.from(payload));

    _device = Device();
    await _device!.load(routerRtpCapabilities: caps);

    _log('Device loaded');

    _send('create_transport', {'direction': 'send'});
    _send('create_transport', {'direction': 'recv'});
  }

  /*
  ============================
  TRANSPORT CREATION
  ============================
  */

  Future<void> _handleTransportCreated(dynamic payload) async {
    final direction = payload['direction'];

    if (direction == 'send' && _sendTransport == null) {
      await _createSendTransport(payload);
    }

    if (direction == 'recv' && _recvTransport == null) {
      await _createRecvTransport(payload);
    }
  }

  Future<void> _createSendTransport(Map<String, dynamic> info) async {
    _log("Creating send transport");

    _sendTransport = _device!.createSendTransportFromMap(info);

    final transport = _sendTransport!;

    _sendTransport!.on('connect', (Map data) async {
      _log("SEND TRANSPORT CONNECT EVENT");

      final dtlsParameters = data['dtlsParameters'] as DtlsParameters;
      final callback = data['callback'];
      final errback = data['errback'];

      _sendTransportConnectCallback = callback;

      try {
        _send("connect_transport", {
          "transportId": transport.id,
          "dtlsParameters": dtlsParameters.toMap(),
        });

        // callback();
      } catch (e) {
        errback(e);
      }
    });

    transport.on('connectionstatechange', (state) {
      _log("Send transport state: $state");
    });

    _sendTransport!.on('produce', (Map event) async {
      try {
        _log("SEND TRANSPORT PRODUCE EVENT");

        final callback = event['callback'];
        final errback = event['errback'];
        final kind = event['kind'];
        final rtpParameters = event['rtpParameters'];
        final appData = event['appData'];

        _send("produce", {
          "transportId": _sendTransport!.id,
          "kind": kind,
          "rtpParameters": rtpParameters.toMap(),
          "appData": appData,
        });

        _produceCallback = callback;
      } catch (e) {
        event['errback'](e);
      }
    });

    _log("Send transport ready");
  }

  Future<void> _createRecvTransport(Map<String, dynamic> info) async {
    _log('Creating recv transport');

    _recvTransport = _device!.createRecvTransport(
      id: info['id'],
      iceParameters: IceParameters.fromMap(info['iceParameters']),
      iceCandidates: List<IceCandidate>.from(
        (info['iceCandidates'] as List).map((c) => IceCandidate.fromMap(c)),
      ),
      dtlsParameters: DtlsParameters.fromMap(info['dtlsParameters']),
    );

    // 🔹 Connect handler for recv transport (mirrors send transport API)
    _recvTransport!.on('connect', (Map data) async {
      _log('Recv transport connect event');

      final dtlsParameters = data['dtlsParameters'] as DtlsParameters;
      final callback = data['callback'];
      final errback = data['errback'];

      try {
        _send('connect_transport', {
          'transportId': _recvTransport!.id,
          'dtlsParameters': dtlsParameters.toMap(),
        });

        // For recv we can acknowledge immediately
        callback();
      } catch (e) {
        errback(e);
      }
    });

    // Consumer callback for incoming tracks (expects two args: consumer, accept)
    _recvTransport!
        .consumerCallback = (Consumer consumer, dynamic accept) async {
      if (accept is Function) {
        accept();
      }

      final track = consumer.track;

      if (track != null) {
        track.enabled = true;

        MediaStream stream = consumer.stream;

        _remoteStream = await createLocalMediaStream('remote');
        _remoteStream!.addTrack(track);

        await Helper.setSpeakerphoneOn(true);

        _log("Remote audio track attached");

        _log("Track enabled: ${track.enabled}");
        _log("Track muted: ${track.muted}");
        _log("Track kind: ${track.kind}");

        _log(
          "Remote stream audio tracks: ${_remoteStream!.getAudioTracks().length}",
        );
      }
    };

    // Ensure remote stream exists
    _remoteStream ??= await createLocalMediaStream('remote');

    _readyForPtt = true;
    _log('PTT media ready');
  }

  /*
  ============================
  CONSUMERS
  ============================
  */

  Future<void> _consumeFrom(String producerId) async {
    _log("Requesting consume for $producerId");

    if (_recvTransport == null || _device == null) return;

    if (_pendingConsumers.containsKey(producerId)) return;

    final completer = Completer<Map<String, dynamic>>();
    _pendingConsumers[producerId] = completer;

    // Ask the server for consumer parameters
    _send('consume', {
      'producerId': producerId,
      'rtpCapabilities': _device!.rtpCapabilities.toMap(),
    });

    try {
      // Wait for server to respond with consumer parameters
      final params = await completer.future;

      final rtpParams = RtpParameters.fromMap(
        Map<String, dynamic>.from(params['rtpParameters']),
      );

      // Consume the audio on recvTransport
      _recvTransport!.consume(
        id: params['id'],
        producerId: params['producerId'],
        kind: RTCRtpMediaType.RTCRtpMediaTypeAudio,
        rtpParameters: rtpParams,
        appData: const {},
        peerId: 'remote',
      );

      _log('Remote audio consumer created');
    } finally {
      _pendingConsumers.remove(producerId);
    }
  }

  void _handleConsuming(dynamic payload) {
    final map = Map<String, dynamic>.from(payload);
    final producerId = map['producerId'];

    final completer = _pendingConsumers[producerId];

    if (completer != null && !completer.isCompleted) {
      completer.complete(map);
    }
  }

  /*
  ============================
  MICROPHONE
  ============================
  */

  Future<void> _startMic() async {
    _log("Capturing microphone");

    // _micStream = await navigator.mediaDevices.getUserMedia({
    //   'audio': true,
    //   'video': false,
    // });

    _micStream = await navigator.mediaDevices.getUserMedia({
      'audio': {
        'echoCancellation': false,
        'noiseSuppression': false,
        'autoGainControl': false,
      },
      'video': false,
    });

    // "video": false,
    // "audio": {
    //   "echoCancellation": false,
    //   "noiseSuppression": false,
    //   "autoGainControl": false,
    //   "channelCount": 1,
    //   "sampleRate": 48000,

    _micTrack = _micStream!.getAudioTracks().first;
    _micTrack!.enabled = true;

    await Helper.setSpeakerphoneOn(true);
    await Helper.setMicrophoneMute(false, _micTrack!);

    _log("Mic stream: $_micStream");
    _log("Audio tracks: ${_micStream!.getAudioTracks().length}");
    _log("Track enabled: ${_micTrack!.enabled}");
    _log("Track muted: ${_micTrack!.muted}");
    _log("Track kind: ${_micTrack!.kind}");
    _log("Track id: ${_micTrack!.id}");

    _log("Microphone ready");
  }

  /*
  ============================
  PTT CONTROL
  ============================
  */

  Future<void> startTalking() async {
    if (!_readyForPtt || _sendTransport == null) {
      _log('Not ready for PTT');
      return;
    }

    if (_isProducing) {
      _log('Already producing');
      return;
    }

    if (_micTrack == null || _micStream == null) {
      await _startMic();
    }

    if (_micTrack == null || _micStream == null) {
      _log("Mic not available");
      return;
    }

    _log("Calling transport.produce()");

    _sendTransport!.produce(
      track: _micTrack!,
      stream: _micStream!,
      encodings: const <RtpEncodingParameters>[],
      source: 'mic',
    );

    _isProducing = true;

    _log('Microphone audio sending');
  }


  Future<void> stopTalking() async {
      if (!_isProducing) return;

      try {
        _micTrack?.stop();
      } catch (_) {}

      _micTrack = null;
      _micStream = null;

      _isProducing = false;

      _log('Microphone stopped');
    }

  void handleNewProducer(String? producerId) {
    if (producerId != null) {
      _log("New producer detected: ${producerId}");
      _consumeFrom(producerId!);
    }
  }
}
