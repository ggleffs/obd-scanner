import 'dart:async';
import 'dart:convert';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../obd/transport.dart';

/// Talks to a BLE (Bluetooth 4.0) ELM327 adapter through a UART-like pair of
/// GATT characteristics.
class BleTransport implements ObdTransport {
  BleTransport._(this.device, this._rx, this._tx, this._withoutResponse);

  final BluetoothDevice device;
  final BluetoothCharacteristic _rx; // notify: adapter -> phone
  final BluetoothCharacteristic _tx; // write: phone -> adapter
  final bool _withoutResponse;

  final _incoming = StreamController<String>.broadcast();
  StreamSubscription<List<int>>? _rxSub;
  StreamSubscription<BluetoothConnectionState>? _stateSub;

  /// Fires once if the adapter drops the connection.
  final Completer<void> disconnected = Completer<void>();

  @override
  String get name => device.platformName.isNotEmpty ? device.platformName : device.remoteId.str;

  @override
  Stream<String> get incoming => _incoming.stream;

  /// Known service/characteristic layouts used by ELM327 BLE clones.
  /// (service, notify characteristic, write characteristic)
  static final _knownLayouts = <(String, String, String)>[
    ('fff0', 'fff1', 'fff2'), // most cheap "OBDII" / "Viecar" / "IOS-Vlink" adapters
    ('ffe0', 'ffe1', 'ffe1'), // HM-10 style single characteristic
    ('18f0', '2af0', '2af1'), // Vgate iCar Pro BLE, vLinker
    ('e7810a71-73ae-499d-8c15-faa9aef0c3f2', 'bef8d6c9-9c21-4c9e-b632-bd58c1009f9f',
        'bef8d6c9-9c21-4c9e-b632-bd58c1009f9f'), // vLinker MC+/FS, OBDLink CX
  ];

  static const _ignoredServices = {'1800', '1801', '180a', '180f'};

  /// Name fragments that usually belong to OBD adapters (for sorting the scan list).
  static const likelyNames = [
    'OBD', 'ELM', 'VLINK', 'V-LINK', 'VLINKER', 'VGATE', 'ICAR', 'VIECAR', 'KONNWEI', 'CARISTA', //
    'OBDLINK', 'BLE', 'IOS', 'CAR', 'SCAN', 'BT',
  ];

  static bool looksLikeObd(String name) {
    final n = name.toUpperCase();
    return likelyNames.take(10).any(n.contains);
  }

  /// Connects to [device] and finds its serial characteristics.
  static Future<BleTransport> connect(BluetoothDevice device) async {
    await device.connect(license: License.nonprofit, timeout: const Duration(seconds: 15));
    try {
      final services = await device.discoverServices();
      final pair = _pickCharacteristics(services);
      if (pair == null) {
        throw Exception('This device has no serial (UART) characteristics. Is it an OBD adapter?');
      }
      final (rx, tx) = pair;
      // Prefer acknowledged writes; some clones drop unacknowledged ones.
      final withoutResponse = !tx.properties.write && tx.properties.writeWithoutResponse;
      final t = BleTransport._(device, rx, tx, withoutResponse);
      await t._start();
      return t;
    } catch (_) {
      await device.disconnect();
      rethrow;
    }
  }

  static (BluetoothCharacteristic, BluetoothCharacteristic)? _pickCharacteristics(
      List<BluetoothService> services) {
    BluetoothCharacteristic? find(BluetoothService s, String uuid) {
      for (final c in s.characteristics) {
        if (c.uuid.str.toLowerCase() == uuid) return c;
      }
      return null;
    }

    for (final (svc, rxId, txId) in _knownLayouts) {
      for (final s in services) {
        if (s.uuid.str.toLowerCase() != svc) continue;
        final rx = find(s, rxId);
        final tx = find(s, txId);
        if (rx != null && tx != null) return (rx, tx);
      }
    }

    // Unknown adapter: any custom service with one notify and one write characteristic.
    for (final s in services) {
      if (_ignoredServices.contains(s.uuid.str.toLowerCase())) continue;
      BluetoothCharacteristic? rx;
      BluetoothCharacteristic? tx;
      for (final c in s.characteristics) {
        final p = c.properties;
        if (rx == null && (p.notify || p.indicate)) rx = c;
        if (tx == null && (p.write || p.writeWithoutResponse)) tx = c;
      }
      if (rx != null && tx != null) return (rx, tx);
    }
    return null;
  }

  Future<void> _start() async {
    _rxSub = _rx.onValueReceived.listen((bytes) {
      if (!_incoming.isClosed) _incoming.add(latin1.decode(bytes, allowInvalid: true));
    });
    device.cancelWhenDisconnected(_rxSub!);
    await _rx.setNotifyValue(true);
    _stateSub = device.connectionState.listen((s) {
      if (s == BluetoothConnectionState.disconnected && !disconnected.isCompleted) {
        disconnected.complete();
      }
    });
  }

  @override
  Future<void> write(String data) async {
    final bytes = latin1.encode(data);
    // Stay under the smallest BLE payload (20 bytes) unless MTU is known bigger.
    final max = (device.mtuNow - 3).clamp(20, 244).toInt();
    for (var i = 0; i < bytes.length; i += max) {
      final end = i + max < bytes.length ? i + max : bytes.length;
      await _tx.write(bytes.sublist(i, end), withoutResponse: _withoutResponse);
    }
  }

  @override
  Future<void> close() async {
    await _rxSub?.cancel();
    await _stateSub?.cancel();
    await _incoming.close();
    try {
      await device.disconnect();
    } catch (_) {}
  }
}
