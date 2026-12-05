import 'package:flutter/material.dart';

import '../app_state.dart';
import 'codes_page.dart';
import 'info_page.dart';
import 'live_page.dart';
import 'terminal_page.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.state});
  final AppState state;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    widget.state.startPolling();
  }

  void _select(int i) {
    setState(() => _tab = i);
    if (i == 0) {
      widget.state.startPolling();
    } else {
      widget.state.stopPolling();
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.state;
    final v = app.batteryVoltage;
    return Scaffold(
      appBar: AppBar(
        title: Text(app.adapterName, overflow: TextOverflow.ellipsis),
        actions: [
          if (v != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(children: [
                const Icon(Icons.battery_charging_full, size: 18),
                const SizedBox(width: 4),
                Text('${v.toStringAsFixed(1)} V'),
              ]),
            ),
          IconButton(
            tooltip: 'Disconnect',
            icon: const Icon(Icons.link_off),
            onPressed: () => app.disconnect(),
          ),
        ],
      ),
      body: IndexedStack(
        index: _tab,
        children: [
          LivePage(state: app),
          CodesPage(state: app),
          InfoPage(state: app),
          TerminalPage(state: app),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: _select,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.speed), label: 'Live'),
          NavigationDestination(icon: Icon(Icons.warning_amber), label: 'Codes'),
          NavigationDestination(icon: Icon(Icons.info_outline), label: 'Car info'),
          NavigationDestination(icon: Icon(Icons.terminal), label: 'Terminal'),
        ],
      ),
    );
  }
}
