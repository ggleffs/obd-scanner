import 'dart:async';

import 'package:flutter/foundation.dart';

import 'ble/ble_transport.dart';
import 'obd/elm327.dart';
import 'obd/obd_client.dart';
import 'obd/transport.dart';

enum ConnState { disconnected, connecting, connected }

class MinMax {
  MinMax(double v)
      : min = v,
        max = v;
  double min;
  double max;
  void add(double v) {
    if (v < min) min = v;
    if (v > max) max = v;
  }
}

/// Everything the UI shows, plus the live-data polling loop.
class AppState extends ChangeNotifier {
  ConnState state = ConnState.disconnected;
  String status = '';
  String? error;

  ObdTransport? _transport;
  Elm327? _elm;
  ObdClient? client;
  StreamSubscription<String>? _logSub;

  double? batteryVoltage;

  /// Terminal lines (commands and answers), newest last.
  final List<String> terminal = [];

  /// Latest reading per "ECU:PID".
  final Map<String, PidReading> live = {};
  final Map<String, MinMax> minMax = {};

  final Set<int> starred = {};
  bool onlyStarred = false;
  bool _polling = false;
  bool get polling => _polling;
  int lastCycleMs = 0;

  String get adapterName => _transport?.name ?? '';

  void beginConnecting(String message) {
    state = ConnState.connecting;
    status = message;
    error = null;
    notifyListeners();
  }

  void connectFailed(String message) {
    state = ConnState.disconnected;
    error = message;
    notifyListeners();
  }

  void clearError() {
    error = null;
    notifyListeners();
  }

  Future<void> connect(ObdTransport transport) async {
    await disconnect();
    state = ConnState.connecting;
    error = null;
    status = 'Connected to ${transport.name}';
    notifyListeners();

    _transport = transport;
    final elm = Elm327(transport);
    _elm = elm;
    _logSub = elm.log.listen((line) {
      terminal.add(line);
      if (terminal.length > 600) terminal.removeRange(0, terminal.length - 600);
      notifyListeners();
    });
    if (transport is BleTransport) {
      unawaited(transport.disconnected.future.then((_) {
        if (identical(_transport, transport)) {
          _cleanup();
          error = 'The adapter disconnected.';
          notifyListeners();
        }
      }));
    }

    final c = ObdClient(elm);
    try {
      await c.initialize(onStatus: (s) {
        status = s;
        notifyListeners();
      });
      client = c;
      batteryVoltage = await c.batteryVoltage();
      state = ConnState.connected;
      status = '';
      notifyListeners();
    } catch (e) {
      error = e.toString().replaceFirst('Exception: ', '');
      await disconnect(keepError: true);
    }
  }

  Future<void> disconnect({bool keepError = false}) async {
    final t = _transport;
    _cleanup();
    if (!keepError) error = null;
    notifyListeners();
    if (t != null) {
      try {
        await t.close();
      } catch (_) {}
    }
  }

  void _cleanup() {
    _polling = false;
    _logSub?.cancel();
    _logSub = null;
    _elm?.dispose();
    _elm = null;
    _transport = null;
    client = null;
    live.clear();
    minMax.clear();
    batteryVoltage = null;
    state = ConnState.disconnected;
  }

  // ---- Live data -------------------------------------------------------

  void startPolling() {
    if (_polling || client == null) return;
    _polling = true;
    notifyListeners();
    unawaited(_pollLoop());
  }

  void stopPolling() {
    if (!_polling) return;
    _polling = false;
    notifyListeners();
  }

  void toggleStar(int pid) {
    if (!starred.remove(pid)) starred.add(pid);
    notifyListeners();
  }

  void setOnlyStarred(bool v) {
    onlyStarred = v;
    notifyListeners();
  }

  void resetMinMax() {
    minMax.clear();
    notifyListeners();
  }

  Future<void> _pollLoop() async {
    var cycle = 0;
    while (_polling) {
      final c = client;
      if (c == null) break;
      final sw = Stopwatch()..start();
      var pids = c.allSupportedPids;
      if (onlyStarred && starred.isNotEmpty) {
        pids = pids.where(starred.contains).toList();
      }
      // Battery voltage every 10th cycle.
      if (cycle++ % 10 == 0) batteryVoltage = await c.batteryVoltage();
      for (var i = 0; i < pids.length && _polling; i += 12) {
        final group = pids.sublist(i, i + 12 > pids.length ? pids.length : i + 12);
        try {
          final readings = await c.readPids(group);
          for (final r in readings) {
            final key = '${r.ecu}:${r.pid}';
            live[key] = r;
            final n = r.value.number;
            if (n != null) {
              final mm = minMax[key];
              if (mm == null) {
                minMax[key] = MinMax(n);
              } else {
                mm.add(n);
              }
            }
          }
        } catch (e) {
          if (client == null) return;
        }
        notifyListeners();
      }
      lastCycleMs = sw.elapsedMilliseconds;
      if (pids.isEmpty) await Future.delayed(const Duration(seconds: 1));
    }
  }

  // ---- Terminal --------------------------------------------------------

  Future<void> sendRaw(String cmd) async {
    final elm = _elm;
    if (elm == null) return;
    try {
      await elm.send(cmd.trim().toUpperCase(), timeout: const Duration(seconds: 10));
    } on ElmTimeoutException {
      // Already logged.
    }
  }
}
