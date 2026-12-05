import 'package:flutter/material.dart';

import 'app_state.dart';
import 'ui/connect_page.dart';
import 'ui/home_shell.dart';

void main() {
  runApp(ObdApp(state: AppState()));
}

class ObdApp extends StatelessWidget {
  const ObdApp({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'OBD Scanner',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal, brightness: Brightness.dark),
        useMaterial3: true,
      ),
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
      ),
      home: ListenableBuilder(
        listenable: state,
        builder: (context, _) =>
            state.state == ConnState.connected ? HomeShell(state: state) : ConnectPage(state: state),
      ),
    );
  }
}
