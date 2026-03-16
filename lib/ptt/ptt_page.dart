import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'ptt_provider.dart';

/// PTT test screen — layout mirrors [PttPage].
///
/// [PttPage] owns the [PttProvider] lifetime via [ChangeNotifierProvider].
/// [_PttBody] is a pure [StatelessWidget] that rebuilds automatically via
/// `context.watch<PttProvider>()` — no [setState] calls required.
class PttPage extends StatelessWidget {
  const PttPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<PttProvider>(
      create: (_) => PttProvider(
        wsUrl: 'ws://192.168.1.9:8081',
        channelName: 'XPressEntry Channel',
        deviceName: 'Handheld',
      )..init(),
      child: const _PttBody(),
    );
  }
}

class _PttBody extends StatelessWidget {
  const _PttBody();

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PttProvider>();

    final isConnected = provider.connectionStatus == "Connected";
    final isSpeaking = provider.isSpeaking;
    final isBusy = provider.isBusy;
    final canSpeak = isConnected && !isBusy && !isSpeaking;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('Push To Talk'),
      ),

      body: Column(
        children: [
          const SizedBox(height: 50),

          // ── Status section ────────────────────────────────────────────────
          Column(
            children: [
              Text(
                "${provider.channelName} • ${isConnected ? 'Connected' : 'Disconnected'}",
                style: TextStyle(
                  fontSize: 14,
                  color: isConnected ? Colors.green : Colors.red,
                ),
              ),

              const SizedBox(height: 8),

              const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'Handheld',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 6),

              Text(
                isSpeaking
                    ? 'Speaking...'
                    : isBusy
                        ? '${provider.currentSpeakerName ?? "Someone"} is speaking'
                        : 'Idle',
                style: TextStyle(
                  fontSize: 16,
                  color: isSpeaking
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
                  const Text('Status: ', style: TextStyle(fontSize: 14)),
                  Icon(
                    Icons.circle,
                    size: 10,
                    color: isSpeaking
                        ? Colors.green
                        : isBusy
                            ? Colors.yellow
                            : Colors.grey,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    isSpeaking
                        ? 'Speaking'
                        : isBusy
                            ? 'Busy'
                            : 'Free',
                    style: const TextStyle(fontSize: 14),
                  ),
                ],
              ),
            ],
          ),

          const Spacer(),

          // ── PTT button ────────────────────────────────────────────────────
          GestureDetector(
            onLongPressStart: canSpeak
                ? (_) => context.read<PttProvider>().requestPTT()
                : null,
            onLongPressEnd: (_) => context.read<PttProvider>().releasePTT(),
            child: Container(
              height: 180,
              width: 180,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: canSpeak
                    ? LinearGradient(
                        colors: isSpeaking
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
            'Hold to Talk',
            style: TextStyle(fontSize: 16, color: Colors.black),
          ),

          const Spacer(),
        ],
      ),
    );
  }
}
