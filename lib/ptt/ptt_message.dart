enum PttMessageType {
  join,
  requestToSpeak,
  releaseSpeaker,
  granted,
  denied,
  activeSpeaker,
  speakerReleased,
  newProducer,
  unknown
}

class PttMessage {
  final PttMessageType type;
  final String? channel;
  final String? clientId;
  final String? producerId;

  PttMessage({
    required this.type,
    this.channel,
    this.clientId,
    this.producerId,
  });

  factory PttMessage.fromJson(Map<String, dynamic> json) {
    final payload = json['payload'];

    String? channel;
    String? clientId;
    String? producerId;

    if (payload is Map<String, dynamic>) {
      channel = payload['channel'] ??
          payload['channelId'];

      clientId = payload['clientId'] ??
          payload['peerId'];

      producerId = payload['producerId'];
    }

    return PttMessage(
      type: _parseType(json['type']),
      channel: json['channel'] ?? channel,
      clientId: json['clientId'] ?? clientId,
      producerId: producerId,
    );
  }

  static PttMessageType _parseType(String? type) {
    switch (type) {
      case "join":
      case "join_channel":
        return PttMessageType.join;

      case "request_to_speak":
        return PttMessageType.requestToSpeak;

      case "release_speaker":
        return PttMessageType.releaseSpeaker;

      case "speaker_granted":
      case "granted":
        return PttMessageType.granted;

      case "speaker_released":
        return PttMessageType.speakerReleased;

      case "denied":
        return PttMessageType.denied;

      case "active_speaker":
        return PttMessageType.activeSpeaker;

      case "new_producer":
        return PttMessageType.newProducer;

      default:
        return PttMessageType.unknown;
    }
  }

  Map<String, dynamic> toJson() {
    switch (type) {

      case PttMessageType.join:
        return {
          "type": "join_channel",
          "payload": {
            if (channel != null) "channelId": channel,
          },
        };

      case PttMessageType.requestToSpeak:
        return {
          "type": "request_to_speak",
          "payload": {
            if (channel != null) "channelId": channel,
          },
        };

      case PttMessageType.releaseSpeaker:
        return {
          "type": "release_speaker",
          "payload": {
            if (channel != null) "channelId": channel,
          },
        };

      default:
        return {
          "type": type.name,
          "payload": {
            if (channel != null) "channel": channel,
            if (clientId != null) "clientId": clientId,
            if (producerId != null) "producerId": producerId,
          }
        };
    }
  }
}