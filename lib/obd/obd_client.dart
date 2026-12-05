import 'dart:async';

import 'dtc.dart';
import 'elm327.dart';
import 'pids.dart';
import 'protocol.dart';

class ObdException implements Exception {
  ObdException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// One live value from one ECU.
class PidReading {
  PidReading(this.pid, this.ecu, this.data) : value = decodePid(pid, data);
  final int pid;
  final String ecu;
  final List<int> data;
  final PidValue value;
  String get name => pidDef(pid).name;
}

class DtcReport {
  DtcReport({required this.stored, required this.pending, required this.permanent, this.mil});
  final List<Dtc> stored;
  final List<Dtc> pending;
  final List<Dtc> permanent;

  /// Check engine light state from PID 01, if read.
  final bool? mil;

  bool get isEmpty => stored.isEmpty && pending.isEmpty && permanent.isEmpty;
}

class ReadinessMonitor {
  ReadinessMonitor(this.name, {required this.complete});
  final String name;
  final bool complete;
}

class Readiness {
  Readiness({required this.mil, required this.dtcCount, required this.diesel, required this.monitors});
  final bool mil;
  final int dtcCount;
  final bool diesel;
  final List<ReadinessMonitor> monitors;
  int get incomplete => monitors.where((m) => !m.complete).length;
}

class FreezeFrame {
  FreezeFrame(this.dtc, this.readings);
  final String? dtc;
  final List<PidReading> readings;
}

/// High-level OBD-II operations on top of an [Elm327].
class ObdClient {
  ObdClient(this.elm);

  final Elm327 elm;

  ProtocolFamily family = ProtocolFamily.unknown;
  String protocolName = '';
  String adapterVersion = '';

  /// Mode 01 PIDs each ECU says it supports (bitmap PIDs excluded).
  Map<String, Set<int>> supportedPids = {};

  /// PIDs that broke a multi-PID request and must be asked one by one.
  final Set<int> _noBatch = {};
  bool _batchingWorks = true;

  bool get isCan => isCanFamily(family);

  Future<String> _at(String cmd, {Duration timeout = const Duration(seconds: 3)}) async {
    try {
      return await elm.send(cmd, timeout: timeout);
    } on ElmTimeoutException {
      return '';
    }
  }

  /// Resets the adapter and connects to the car. Ignition must be on.
  Future<void> initialize({void Function(String status)? onStatus}) async {
    onStatus?.call('Resetting adapter…');
    final reset = await _at('ATZ', timeout: const Duration(seconds: 5));
    if (reset.isEmpty) {
      await _at('ATWS', timeout: const Duration(seconds: 5));
    }
    await Future.delayed(const Duration(milliseconds: 300));
    for (final cmd in ['ATE0', 'ATL0', 'ATS1', 'ATH1', 'ATAT1', 'ATSP0']) {
      await _at(cmd);
    }
    adapterVersion = (await _at('ATI')).split('\n').last;

    onStatus?.call('Connecting to the car (searching protocol)…');
    String first;
    try {
      first = await elm.send('0100', timeout: const Duration(seconds: 20));
    } on ElmTimeoutException {
      throw ObdException('The car did not answer. Is the ignition on?');
    }
    if (first.contains('UNABLE TO CONNECT') || first.contains('NO DATA') && !first.contains('41')) {
      throw ObdException('The adapter could not talk to the car ($first). Turn the ignition on and try again.');
    }

    final dpn = await _at('ATDPN');
    family = familyForProtocolNumber(dpn);
    final protoNum = dpn.isEmpty ? '' : dpn[dpn.length - 1];
    protocolName = protocolNames[protoNum] ?? (await _at('ATDP'));

    onStatus?.call('Reading supported sensors…');
    await _loadSupportedPids(firstAnswer: first);
  }

  /// Sends a raw OBD request (hex, no spaces) and parses the answer.
  Future<ObdResponse> request(String hex, {Duration timeout = const Duration(seconds: 6)}) async {
    final text = await elm.send(hex, timeout: timeout);
    return parseObdResponse(text, family);
  }

  Future<void> _loadSupportedPids({String? firstAnswer}) async {
    final result = <String, Set<int>>{};
    var base = 0x00;
    while (base <= 0xE0) {
      final cmd = '01${_hex(base)}';
      ObdResponse resp;
      if (base == 0 && firstAnswer != null) {
        resp = parseObdResponse(firstAnswer, family);
      } else {
        try {
          resp = await request(cmd);
        } on ElmTimeoutException {
          break;
        }
      }
      var more = false;
      for (final e in resp.positive(0x01).entries) {
        final p = e.value;
        if (p.length < 6 || p[1] != base) continue;
        final set = result.putIfAbsent(e.key, () => <int>{});
        for (var i = 0; i < 32; i++) {
          final byte = p[2 + i ~/ 8];
          if (byte & (0x80 >> (i % 8)) != 0) set.add(base + i + 1);
        }
        if (set.contains(base + 0x20)) more = true;
      }
      if (!more) break;
      base += 0x20;
    }
    supportedPids = {
      for (final e in result.entries) e.key: e.value.where((p) => !isSupportBitmapPid(p)).toSet(),
    };
  }

  /// All supported Mode 01 PIDs across ECUs, sorted.
  List<int> get allSupportedPids {
    final all = <int>{};
    for (final s in supportedPids.values) {
      all.addAll(s);
    }
    return all.toList()..sort();
  }

  /// Reads [pids] from every ECU that answers. Batches up to 6 PIDs per
  /// request on CAN, falling back to single requests if the car refuses.
  Future<List<PidReading>> readPids(List<int> pids) async {
    final out = <PidReading>[];
    final batchable = <int>[];
    final single = <int>[];
    for (final p in pids) {
      final len = pidDef(p).length;
      if (isCan && _batchingWorks && len != null && !_noBatch.contains(p)) {
        batchable.add(p);
      } else {
        single.add(p);
      }
    }

    for (var i = 0; i < batchable.length; i += 6) {
      final chunk = batchable.sublist(i, i + 6 > batchable.length ? batchable.length : i + 6);
      if (chunk.length == 1) {
        single.add(chunk.first);
        continue;
      }
      final got = await _readBatch(chunk);
      if (got == null) {
        single.addAll(chunk);
      } else {
        out.addAll(got);
      }
    }

    for (final p in single) {
      out.addAll(await _readSingle(p));
    }
    return out;
  }

  Future<List<PidReading>?> _readBatch(List<int> chunk) async {
    ObdResponse resp;
    try {
      resp = await request('01${chunk.map(_hex).join()}');
    } on ElmTimeoutException {
      return null;
    }
    final positive = resp.positive(0x01);
    if (positive.isEmpty) {
      // Some ECUs reject multi-PID requests entirely.
      if (resp.payloads.isNotEmpty || resp.error == 'NO DATA') _batchingWorks = false;
      return null;
    }
    final out = <PidReading>[];
    for (final e in positive.entries) {
      final p = e.value;
      var idx = 1;
      while (idx < p.length) {
        final pid = p[idx];
        final len = pidDef(pid).length;
        if (len == null || !chunk.contains(pid) || idx + 1 + len > p.length) break;
        out.add(PidReading(pid, e.key, p.sublist(idx + 1, idx + 1 + len)));
        idx += 1 + len;
      }
    }
    if (out.isEmpty) {
      _noBatch.addAll(chunk);
      return null;
    }
    return out;
  }

  Future<List<PidReading>> _readSingle(int pid) async {
    ObdResponse resp;
    try {
      resp = await request('01${_hex(pid)}');
    } on ElmTimeoutException {
      return [];
    }
    return [
      for (final e in resp.positive(0x01).entries)
        if (e.value.length > 2 && e.value[1] == pid) PidReading(pid, e.key, e.value.sublist(2)),
    ];
  }

  Future<List<Dtc>> _readDtcMode(int mode) async {
    ObdResponse resp;
    try {
      resp = await request('0${mode.toRadixString(16).toUpperCase()}', timeout: const Duration(seconds: 8));
    } on ElmTimeoutException {
      return [];
    }
    final out = <Dtc>[];
    for (final e in resp.positive(mode).entries) {
      for (final code in parseDtcPayload(e.value, isCan: isCan)) {
        out.add(Dtc(code, e.key));
      }
    }
    return out;
  }

  /// Stored (03), pending (07) and permanent (0A) trouble codes.
  Future<DtcReport> readDtcs() async {
    final stored = await _readDtcMode(0x03);
    final pending = await _readDtcMode(0x07);
    final permanent = await _readDtcMode(0x0A);
    final ready = await readReadiness();
    return DtcReport(stored: stored, pending: pending, permanent: permanent, mil: ready?.mil);
  }

  /// Clears codes and freeze frames (Mode 04). Also resets readiness monitors.
  Future<bool> clearDtcs() async {
    try {
      final resp = await request('04', timeout: const Duration(seconds: 10));
      return resp.positive(0x04).isNotEmpty;
    } on ElmTimeoutException {
      return false;
    }
  }

  /// Readiness monitors from PID 01 (first ECU that answers, engine preferred).
  Future<Readiness?> readReadiness() async {
    final list = await _readSingle(0x01);
    if (list.isEmpty) return null;
    list.sort((a, b) => a.ecu.compareTo(b.ecu));
    return parseReadiness(list.first.data);
  }

  static Readiness? parseReadiness(List<int> d) {
    if (d.length < 4) return null;
    final mil = d[0] & 0x80 != 0;
    final count = d[0] & 0x7F;
    final diesel = d[1] & 0x08 != 0;
    final monitors = <ReadinessMonitor>[];

    const common = ['Misfire', 'Fuel system', 'Components'];
    for (var i = 0; i < 3; i++) {
      if (d[1] & (1 << i) != 0) {
        monitors.add(ReadinessMonitor(common[i], complete: d[1] & (1 << (i + 4)) == 0));
      }
    }
    const spark = [
      'Catalyst',
      'Heated catalyst',
      'Evaporative system',
      'Secondary air system',
      'A/C refrigerant',
      'Oxygen sensor',
      'Oxygen sensor heater',
      'EGR / VVT system',
    ];
    const compression = [
      'NMHC catalyst',
      'NOx / SCR aftertreatment',
      '',
      'Boost pressure',
      '',
      'Exhaust gas sensor',
      'Particulate filter',
      'EGR / VVT system',
    ];
    final names = diesel ? compression : spark;
    for (var i = 0; i < 8; i++) {
      if (names[i].isEmpty) continue;
      if (d[2] & (1 << i) != 0) {
        monitors.add(ReadinessMonitor(names[i], complete: d[3] & (1 << i) == 0));
      }
    }
    return Readiness(mil: mil, dtcCount: count, diesel: diesel, monitors: monitors);
  }

  /// Mode 09 text items: VIN, calibration IDs, ECU name.
  Future<Map<String, String>> readVehicleInfo() async {
    final info = <String, String>{};
    final vin = await _mode09Text(0x02);
    if (vin != null) {
      final m = RegExp(r'[A-HJ-NPR-Z0-9]{17}').firstMatch(vin);
      info['VIN'] = m?.group(0) ?? vin;
    }
    final cal = await _mode09Text(0x04);
    if (cal != null) info['Calibration ID'] = cal;
    final name = await _mode09Text(0x0A);
    if (name != null) info['ECU name'] = name;
    return info;
  }

  Future<String?> _mode09Text(int pid) async {
    ObdResponse resp;
    try {
      resp = await request('09${_hex(pid)}', timeout: const Duration(seconds: 6));
    } on ElmTimeoutException {
      return null;
    }
    final entries = resp.positive(0x09).entries.where((e) => e.value.length > 2 && e.value[1] == pid).toList();
    if (entries.isEmpty) return null;
    entries.sort((a, b) => a.key.compareTo(b.key));
    final bytes = entries.first.value.sublist(2);
    final text = String.fromCharCodes(bytes.where((b) => b >= 0x20 && b < 0x7F)).trim();
    return text.isEmpty ? null : text;
  }

  /// Freeze frame 0: the snapshot stored when the first DTC was set.
  Future<FreezeFrame?> readFreezeFrame() async {
    final supported = <int>{};
    var base = 0x00;
    while (base <= 0xE0) {
      ObdResponse resp;
      try {
        resp = await request('02${_hex(base)}00');
      } on ElmTimeoutException {
        break;
      }
      var more = false;
      for (final p in resp.positive(0x02).values) {
        if (p.length < 7 || p[1] != base) continue;
        for (var i = 0; i < 32; i++) {
          if (p[3 + i ~/ 8] & (0x80 >> (i % 8)) != 0) supported.add(base + i + 1);
        }
        if (supported.contains(base + 0x20)) more = true;
      }
      if (!more) break;
      base += 0x20;
    }
    if (supported.isEmpty) return null;

    String? dtc;
    final readings = <PidReading>[];
    final pids = supported.where((p) => !isSupportBitmapPid(p)).toList()..sort();
    for (final pid in pids) {
      ObdResponse resp;
      try {
        resp = await request('02${_hex(pid)}00');
      } on ElmTimeoutException {
        continue;
      }
      for (final e in resp.positive(0x02).entries) {
        final p = e.value;
        if (p.length < 4 || p[1] != pid) continue;
        final data = p.sublist(3);
        if (pid == 0x02) {
          if (data.length >= 2 && (data[0] != 0 || data[1] != 0)) dtc = decodeDtc(data[0], data[1]);
        } else {
          readings.add(PidReading(pid, e.key, data));
        }
      }
    }
    if (dtc == null && readings.isEmpty) return null;
    return FreezeFrame(dtc, readings);
  }

  /// Battery voltage measured by the adapter at the OBD socket.
  Future<double?> batteryVoltage() async {
    final s = await _at('ATRV');
    final m = RegExp(r'(\d+(\.\d+)?)').firstMatch(s);
    return m == null ? null : double.tryParse(m.group(1)!);
  }

  static String _hex(int v) => v.toRadixString(16).padLeft(2, '0').toUpperCase();
}
