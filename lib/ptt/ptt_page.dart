import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:provider/provider.dart';
import 'package:xpressentry_ppt_client/ptt/ptt_provider.dart';
import 'package:xpressentry_ppt_client/ptt/ptt_websocket_service.dart';

class PttPage extends StatefulWidget {
  const PttPage({super.key});

  @override
  _PttPageState createState() => _PttPageState();
}

class _PttPageState extends State<PttPage> {
  _PttPageState() : super();

  final RTCVideoRenderer _remoteRenderer = RTCVideoRenderer();

  @override
  void initState() {
    super.initState();

    _initRenderer();
  }

  Future<void> _initRenderer() async {
    await _remoteRenderer.initialize();
    debugPrint("Audio renderer initialized");
    await Helper.setSpeakerphoneOn(true);
  }

  @override
  void dispose() {
    _remoteRenderer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PttProvider>();

    // Attach remote media stream (if any) to a hidden renderer so audio plays.
    final remoteStream = provider.remoteStream;
    if (remoteStream != null && _remoteRenderer.srcObject != remoteStream) {
      _remoteRenderer.srcObject = remoteStream;
    }

    final bool isConnected =
        provider.connectionStatus == ConnectionStatus.connected;

    final bool isBusy =
        provider.activeSpeaker.isNotEmpty && !provider.isSpeaking;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('Push To Talk'),
      ),

      body: _buildBody(provider, isConnected, isBusy),
    );
  }

  Widget? _buildBody(PttProvider provider, bool isConnected, bool isBusy) {
    final bool canSpeak = isConnected && !isBusy && !provider.isSpeaking;

    return Column(
      children: [
        // Hidden view to keep remote audio track attached and playing.
        // Offstage(
        //   offstage: true,
        //   child: SizedBox(
        //     height: 1,
        //     width: 1,
        //     child: RTCVideoView(_remoteRenderer),
        //   ),
        // ),
        SizedBox(height: 0, width: 0, child: RTCVideoView(_remoteRenderer)),

        const SizedBox(height: 50),

        /// Top Status Section
        Column(
          children: [
            Text(
              "${provider.channelName} • ${isConnected ? "Connected" : "Disconnected"}",
              style: TextStyle(
                fontSize: 14,
                color: isConnected ? Colors.green : Colors.red,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Text(
                  "Handheld-",
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
                ),
                Text(
                  provider.myClientId ?? "----",
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              provider.isSpeaking
                  ? "Speaking..."
                  : isBusy
                  ? "Channel Busy"
                  : "Idle",
              style: TextStyle(
                fontSize: 16,
                color: provider.isSpeaking
                    ? Colors.blue
                    : isBusy
                    ? Colors.orange
                    : Colors.grey,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Text("Status: ", style: TextStyle(fontSize: 14)),
                Icon(
                  Icons.circle,
                  size: 10,
                  color: provider.isSpeaking
                      ? Colors.green
                      : isBusy
                      ? Colors.yellow
                      : Colors.grey,
                ),
                const SizedBox(width: 4),
                Text(
                  provider.isSpeaking
                      ? "Speaking"
                      : isBusy
                      ? "Busy"
                      : "Free",
                  style: const TextStyle(fontSize: 14),
                ),
              ],
            ),
          ],
        ),

        const Spacer(),

        /// PTT Button
        GestureDetector(
          onLongPressStart: canSpeak ? (_) => provider.requestToSpeak() : null,
          onLongPressEnd: (_) => provider.releaseSpeaker(),
          child: Container(
            height: 180,
            width: 180,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: canSpeak
                  ? LinearGradient(
                      colors: provider.isSpeaking
                          ? [Colors.blue.shade700, Colors.blue.shade400]
                          : [Colors.blue.shade500, Colors.blue.shade300],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    )
                  : const LinearGradient(
                      colors: [Colors.grey, Colors.grey],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
              boxShadow: [
                BoxShadow(
                  color: canSpeak
                      ? Colors.blue.withOpacity(0.4)
                      : Colors.black12,
                  blurRadius: 20,
                  spreadRadius: 5,
                ),
              ],
            ),
            child: const Center(
              child: Icon(Icons.mic, size: 60, color: Colors.white),
            ),
          ),
        ),

        const SizedBox(height: 20),

        const Text(
          "Hold to Talk",
          style: TextStyle(fontSize: 16, color: Colors.black),
        ),

        const Spacer(),
      ],
    );
  }
}
