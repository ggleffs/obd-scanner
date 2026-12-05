import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../app_state.dart';
import '../ble/ble_transport.dart';
import '../obd/emulator.dart';

class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key, required this.state});
  final AppState state;

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  BluetoothAdapterState _adapter = BluetoothAdapterState.unknown;
  List<ScanResult> _results = [];
  bool _scanning = false;
  bool _showAll = false;
  String? _connectError;
  final _subs = <StreamSubscription<dynamic>>[];

  @override
  void initState() {
    super.initState();
    _subs.add(FlutterBluePlus.adapterState.listen((s) {
      setState(() => _adapter = s);
      if (s == BluetoothAdapterState.on && _results.isEmpty && !_scanning) _scan();
    }));
    _subs.add(FlutterBluePlus.scanResults.listen((r) => setState(() => _results = r)));
    _subs.add(FlutterBluePlus.isScanning.listen((s) => setState(() => _scanning = s)));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    FlutterBluePlus.stopScan();
    super.dispose();
  }

  Future<void> _scan() async {
    setState(() => _connectError = null);
    try {
      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 10), androidUsesFineLocation: true);
    } catch (e) {
      setState(() => _connectError = 'Scan failed: $e');
    }
  }

  Future<void> _connect(BluetoothDevice device) async {
    await FlutterBluePlus.stopScan();
    setState(() => _connectError = null);
    widget.state.beginConnecting('Connecting to ${device.platformName}…');
    try {
      final t = await BleTransport.connect(device);
      await widget.state.connect(t);
    } catch (e) {
      widget.state.connectFailed('Could not connect: $e');
    }
  }

  String _name(ScanResult r) =>
      r.advertisementData.advName.isNotEmpty ? r.advertisementData.advName : r.device.platformName;

  @override
  Widget build(BuildContext context) {
    final app = widget.state;
    final connecting = app.state == ConnState.connecting;
    final error = _connectError ?? app.error;

    var list = _results.where((r) => _showAll || _name(r).isNotEmpty).toList();
    list.sort((a, b) {
      final la = BleTransport.looksLikeObd(_name(a)) ? 0 : 1;
      final lb = BleTransport.looksLikeObd(_name(b)) ? 0 : 1;
      return la != lb ? la - lb : b.rssi - a.rssi;
    });

    return Scaffold(
      appBar: AppBar(
        title: const Text('OBD Scanner'),
        actions: [
          IconButton(
            tooltip: _showAll ? 'Hide unnamed devices' : 'Show all devices',
            icon: Icon(_showAll ? Icons.filter_alt_off : Icons.filter_alt),
            onPressed: () => setState(() => _showAll = !_showAll),
          ),
        ],
      ),
      body: connecting
          ? _Connecting(status: app.status)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (error != null)
                  MaterialBanner(
                    content: Text(error),
                    leading: const Icon(Icons.error_outline),
                    actions: [
                      TextButton(
                        onPressed: () {
                          setState(() => _connectError = null);
                          app.clearError();
                        },
                        child: const Text('OK'),
                      ),
                    ],
                  ),
                if (_adapter != BluetoothAdapterState.on)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      _adapter == BluetoothAdapterState.unauthorized
                          ? 'Bluetooth permission is off. Allow it in Settings → OBD Scanner.'
                          : 'Turn Bluetooth on to find your adapter.',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text('Plug the adapter in, turn the ignition on, then pick the adapter below. '
                      'Do not pair it in iOS Bluetooth settings.'),
                ),
                if (_scanning) const LinearProgressIndicator(),
                Expanded(
                  child: list.isEmpty
                      ? Center(child: Text(_scanning ? 'Searching…' : 'No adapters found'))
                      : ListView.separated(
                          itemCount: list.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (context, i) {
                            final r = list[i];
                            final name = _name(r);
                            final likely = BleTransport.looksLikeObd(name);
                            return ListTile(
                              leading: Icon(likely ? Icons.directions_car : Icons.bluetooth),
                              title: Text(name.isEmpty ? '(no name)' : name),
                              subtitle: Text('${r.device.remoteId.str}  ·  ${r.rssi} dBm'),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => _connect(r.device),
                            );
                          },
                        ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _adapter == BluetoothAdapterState.on && !_scanning ? _scan : null,
                            icon: const Icon(Icons.search),
                            label: const Text('Scan'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => app.connect(Elm327Emulator()),
                            icon: const Icon(Icons.science_outlined),
                            label: const Text('Demo mode'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _Connecting extends StatelessWidget {
  const _Connecting({required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 24),
            Text(status, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}
