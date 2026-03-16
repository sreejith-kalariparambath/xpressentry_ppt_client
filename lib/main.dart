import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:xpressentry_ppt_client/ptt/ptt_provider.dart';
import 'package:xpressentry_ppt_client/ptt/ptt_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // Ensure system UI (status bar + navigation bar) is visible.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => PttProvider(wsUrl: 'ws://192.168.1.9:8081', channelName: 'XPressEntry Channel')),
      ],
      child: const MyApp(),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  // This widget is the root of your application.
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Flutter Demo',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: PttPage(),
    );
  }
}
