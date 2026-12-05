import 'dart:async';
import 'dart:math' as math;

import 'transport.dart';

/// A pretend ELM327 + car, for demo mode and tests. Answers like a real
/// ELM327 v1.5 would, including echo, headers, ISO-TP multi-frame and
/// legacy (K-line) message formats.
class Elm327Emulator implements ObdTransport {
  Elm327Emulator({
    this.protocol = '6',
    this.chunkSize = 20,
    this.chunkDelay = const Duration(milliseconds: 2),
    this.supportsMultiPid = true,
    List<String>? storedDtcs,
    List<String>? pendingDtcs,
  })  : storedDtcs = storedDtcs ?? ['P0102', 'P0300', 'P0171'],
        pendingDtcs = pendingDtcs ?? ['P0304'];

  /// ELM protocol number: '6'/'8' CAN 11 bit, '7'/'9' CAN 29 bit, '3' ISO 9141.
  final String protocol;
  final int chunkSize;
  final Duration chunkDelay;
  final bool supportsMultiPid;
  List<String> storedDtcs;
  List<String> pendingDtcs;

  final _out = StreamController<String>.broadcast();
  final _start = DateTime.now();
  String _inbuf = '';
  bool _echo = true;
  bool _headers = false;
  bool _spaces = true;
  bool _linefeeds = true;
  bool _connected = false;

  static const vin = 'WAUZZZ8E12A123456';

  @override
  String get name => 'Demo car (emulator)';

  @override
  Stream<String> get incoming => _out.stream;

  @override
  Future<void> close() async {
    await _out.close();
  }

  @override
  Future<void> write(String data) async {
    _inbuf += data;
    while (_inbuf.contains('\r')) {
      final i = _inbuf.indexOf('\r');
      final cmd = _inbuf.substring(0, i).trim();
      _inbuf = _inbuf.substring(i + 1);
      final lines = cmd.isEmpty ? <String>[] : _handle(cmd);
      final eol = _linefeeds ? '\r\n' : '\r';
      final sb = StringBuffer();
      if (_echo && cmd.isNotEmpty) sb.write('$cmd\r');
      for (final l in lines) {
        sb.write('$l$eol');
      }
      sb.write('$eol>');
      await _emit(sb.toString());
    }
  }

  Future<void> _emit(String s) async {
    for (var i = 0; i < s.length; i += chunkSize) {
      if (_out.isClosed) return;
      await Future.delayed(chunkDelay);
      _out.add(s.substring(i, math.min(i + chunkSize, s.length)));
    }
  }

  List<String> _handle(String raw) {
    final cmd = raw.toUpperCase().replaceAll(' ', '');
    if (cmd.startsWith('AT')) return _at(cmd.substring(2));

    if (!RegExp(r'^[0-9A-F]+$').hasMatch(cmd) || cmd.length.isOdd) return ['?'];
    final bytes = <int>[
      for (var i = 0; i < cmd.length; i += 2) int.parse(cmd.substring(i, i + 2), radix: 16),
    ];
    final lines = <String>[];
    if (!_connected) {
      lines.add('SEARCHING...');
      _connected = true;
    }
    final payloads = _obd(bytes);
    if (payloads.isEmpty) return [...lines, 'NO DATA'];
    for (final e in payloads.entries) {
      lines.addAll(_format(e.key, e.value));
    }
    return lines;
  }

  List<String> _at(String c) {
    if (c == 'Z' || c == 'WS') {
      _echo = true;
      _headers = false;
      _spaces = true;
      _linefeeds = true;
      _connected = false;
      return ['', 'ELM327 v1.5'];
    }
    if (c == 'I') return ['ELM327 v1.5'];
    if (c == 'RV') return ['12.4V'];
    if (c == 'DPN') return [_connected ? 'A$protocol' : 'A0'];
    if (c == 'DP') return ['AUTO, ${_protocolName()}'];
    if (c.length == 2 && 'ESHL'.contains(c[0]) && (c[1] == '0' || c[1] == '1')) {
      final on = c[1] == '1';
      switch (c[0]) {
        case 'E':
          _echo = on;
        case 'S':
          _spaces = on;
        case 'H':
          _headers = on;
        case 'L':
          _linefeeds = on;
      }
      return ['OK'];
    }
    if (RegExp(r'^(SP|TP|AT|ST|CAF|D|M|R|PC)').hasMatch(c)) return ['OK'];
    return ['?'];
  }

  String _protocolName() {
    switch (protocol) {
      case '3':
        return 'ISO 9141-2';
      case '7':
      case '9':
        return 'ISO 15765-4 (CAN 29/500)';
      default:
        return 'ISO 15765-4 (CAN 11/500)';
    }
  }

  bool get _isCan => protocol != '1' && protocol != '2' && protocol != '3' && protocol != '4' && protocol != '5';

  // ---- Car model -------------------------------------------------------

  double get _t => DateTime.now().difference(_start).inMilliseconds / 1000;

  static const _enginePids = <int>{
    0x01, 0x03, 0x04, 0x05, 0x06, 0x07, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x11, //
    0x13, 0x14, 0x15, 0x1C, 0x1F, 0x21, 0x2F, 0x30, 0x31, 0x33, 0x3C, //
    0x42, 0x43, 0x44, 0x45, 0x46, 0x47, 0x49, 0x4A, 0x4C, 0x4D, 0x4E, 0x51, 0xA6,
  };
  static const _transPids = <int>{0x0D};
  static const _freezePids = <int>{0x02, 0x04, 0x05, 0x06, 0x07, 0x0C, 0x0D, 0x0F, 0x11};

  List<int>? _engineValue(int pid) {
    final t = _t;
    final rpm = 820 + 60 * math.sin(t * 1.3);
    switch (pid) {
      case 0x01:
        final mil = storedDtcs.isNotEmpty ? 0x80 : 0;
        // Spark engine, misfire/fuel/components available; catalyst, evap,
        // O2 and heater available, evap incomplete.
        return [mil | storedDtcs.length, 0x07, 0x65, storedDtcs.isEmpty ? 0x65 : 0x04];
      case 0x03:
        return [0x02, 0x00];
      case 0x04:
        return [(20 + 3 * math.sin(t)).round() * 255 ~/ 100];
      case 0x05:
        return [math.min(90, 40 + t ~/ 2).toInt() + 40];
      case 0x06:
        return [(128 + 10 * math.sin(t * 3)).round()];
      case 0x07:
        return [128 + 30];
      case 0x0B:
        return [33];
      case 0x0C:
        final v = (rpm * 4).round();
        return [v >> 8, v & 0xFF];
      case 0x0D:
        return [0];
      case 0x0E:
        return [(12 + 64) * 2];
      case 0x0F:
        return [-5 + 40];
      case 0x10:
        final v = (3.1 * 100 + 20 * math.sin(t)).round();
        return [v >> 8, v & 0xFF];
      case 0x11:
        return [36];
      case 0x13:
        return [0x03];
      case 0x14:
        final v = (0.45 + 0.4 * math.sin(t * 4)) * 200;
        return [math.max(0, math.min(255, v.round())), 0xFF];
      case 0x15:
        return [140, 0xFF];
      case 0x1C:
        return [6];
      case 0x1F:
        final s = t.round();
        return [s >> 8, s & 0xFF];
      case 0x21:
        return [0, 42];
      case 0x2F:
        return [96];
      case 0x30:
        return [3];
      case 0x31:
        return [0x01, 0x2C];
      case 0x33:
        return [101];
      case 0x3C:
        final v = ((420 + 40) * 10);
        return [v >> 8, v & 0xFF];
      case 0x42:
        return [0x36, 0xB0];
      case 0x43:
        return [0, 52];
      case 0x44:
        return [0x80, 0x00];
      case 0x45:
        return [5];
      case 0x46:
        return [-12 + 40];
      case 0x47:
        return [40];
      case 0x49:
      case 0x4A:
        return [38];
      case 0x4C:
        return [8];
      case 0x4D:
        return [0, 15];
      case 0x4E:
        return [0x02, 0x58];
      case 0x51:
        return [1];
      case 0xA6:
        const km10 = 2873456;
        return [(km10 >> 24) & 0xFF, (km10 >> 16) & 0xFF, (km10 >> 8) & 0xFF, km10 & 0xFF];
    }
    return null;
  }

  static List<int> _bitmap(Set<int> pids, int base) {
    final out = [0, 0, 0, 0];
    for (var i = 0; i < 32; i++) {
      final pid = base + i + 1;
      final isNextBitmap = pid == base + 0x20 && pids.any((p) => p > pid);
      if (pids.contains(pid) || isNextBitmap) out[i ~/ 8] |= 0x80 >> (i % 8);
    }
    return out;
  }

  static bool _answersBitmap(Set<int> pids, int base) => base == 0 || pids.any((p) => p > base);

  static List<int> _encodeDtc(String code) {
    final letter = 'PCBU'.indexOf(code[0]);
    final d1 = int.parse(code[1]);
    final d2 = int.parse(code[2], radix: 16);
    final b = int.parse(code.substring(3), radix: 16);
    return [(letter << 6) | (d1 << 4) | d2, b];
  }

  List<int> _dtcPayload(int sid, List<String> codes) =>
      [sid, codes.length, for (final c in codes) ..._encodeDtc(c)];

  List<int> _asciiPayload(int pid, String text, int len) {
    final bytes = text.codeUnits.toList();
    while (bytes.length < len) {
      bytes.add(0);
    }
    return [0x49, pid, 0x01, ...bytes];
  }

  /// Answers as CAN-style payloads per ECU ("7E8", "7E9").
  Map<String, List<int>> _obd(List<int> req) {
    final mode = req[0];
    final out = <String, List<int>>{};
    switch (mode) {
      case 0x01:
        if (req.length < 2) return out;
        final pids = req.sublist(1);
        if (pids.length > 1 && !(supportsMultiPid && _isCan)) return out;
        for (final ecu in ['7E8', '7E9']) {
          final supported = ecu == '7E8' ? _enginePids : _transPids;
          final body = <int>[0x41];
          for (final pid in pids) {
            List<int>? v;
            if (pid % 0x20 == 0) {
              if (_answersBitmap(supported, pid)) v = _bitmap(supported, pid);
            } else if (supported.contains(pid)) {
              v = _engineValue(pid);
            }
            if (v != null) body.addAll([pid, ...v]);
          }
          if (body.length > 1) out[ecu] = body;
        }
      case 0x02:
        if (req.length < 2) return out;
        final pid = req[1];
        if (storedDtcs.isEmpty) return out;
        List<int>? v;
        if (pid % 0x20 == 0) {
          if (_answersBitmap(_freezePids, pid)) v = _bitmap(_freezePids, pid);
        } else if (pid == 0x02) {
          v = _encodeDtc(storedDtcs.first);
        } else if (_freezePids.contains(pid)) {
          v = pid == 0x0C ? [0x0C, 0x80] : _engineValue(pid);
        }
        if (v != null) out['7E8'] = [0x42, pid, 0x00, ...v];
      case 0x03:
        out['7E8'] = _dtcPayload(0x43, storedDtcs);
      case 0x07:
        out['7E8'] = _dtcPayload(0x47, pendingDtcs);
      case 0x0A:
        out['7E8'] = _dtcPayload(0x4A, const []);
      case 0x04:
        storedDtcs = [];
        pendingDtcs = [];
        out['7E8'] = [0x44];
      case 0x09:
        if (req.length < 2) return out;
        switch (req[1]) {
          case 0x00:
            out['7E8'] = [0x49, 0x00, ..._bitmap({0x02, 0x04, 0x0A}, 0)];
          case 0x02:
            out['7E8'] = _asciiPayload(0x02, vin, 17);
          case 0x04:
            out['7E8'] = _asciiPayload(0x04, '8E0906018C', 16);
          case 0x0A:
            out['7E8'] = _asciiPayload(0x0A, 'ECM-EngineControl', 20);
        }
    }
    return out;
  }

  // ---- Output formatting -----------------------------------------------

  String _hexBytes(List<int> b) =>
      b.map((x) => x.toRadixString(16).padLeft(2, '0').toUpperCase()).join(_spaces ? ' ' : '');

  List<String> _format(String ecu, List<int> payload) {
    if (_isCan) return _formatCan(ecu, payload);
    return _formatLegacy(ecu, payload);
  }

  List<String> _formatCan(String ecu, List<int> p) {
    final can29 = protocol == '7' || protocol == '9';
    final header = can29
        ? (_spaces ? '18 DA F1 ${ecu == '7E8' ? '10' : '18'}' : '18DAF1${ecu == '7E8' ? '10' : '18'}')
        : ecu;
    String line(List<int> frame) => _headers ? '$header${_spaces ? ' ' : ''}${_hexBytes(frame)}' : _hexBytes(frame);

    if (p.length <= 7) {
      return [_headers ? line([p.length, ...p]) : _hexBytes(p)];
    }
    final lines = <String>[];
    if (_headers) {
      lines.add(line([0x10 | (p.length >> 8), p.length & 0xFF, ...p.sublist(0, 6)]));
      var seq = 1;
      for (var i = 6; i < p.length; i += 7) {
        lines.add(line([0x20 | (seq & 0x0F), ...p.sublist(i, math.min(i + 7, p.length))]));
        seq++;
      }
    } else {
      lines.add(p.length.toRadixString(16).padLeft(3, '0').toUpperCase());
      lines.add('0: ${_hexBytes(p.sublist(0, 6))}');
      var seq = 1;
      for (var i = 6; i < p.length; i += 7) {
        lines.add('${(seq & 0x0F).toRadixString(16).toUpperCase()}: ${_hexBytes(p.sublist(i, math.min(i + 7, p.length)))}');
        seq++;
      }
    }
    return lines;
  }

  List<String> _formatLegacy(String ecu, List<int> p) {
    final addr = ecu == '7E8' ? 0x10 : 0x18;
    final messages = <List<int>>[];
    final sid = p[0];
    if (sid == 0x43 || sid == 0x47 || sid == 0x4A) {
      final dtcBytes = p.sublist(2);
      if (dtcBytes.isEmpty) {
        messages.add([sid, 0, 0, 0, 0, 0, 0]);
      }
      for (var i = 0; i < dtcBytes.length; i += 6) {
        final chunk = dtcBytes.sublist(i, math.min(i + 6, dtcBytes.length));
        while (chunk.length < 6) {
          chunk.add(0);
        }
        messages.add([sid, ...chunk]);
      }
    } else if (sid == 0x49 && p.length > 3) {
      final data = p.sublist(3);
      while (data.length % 4 != 0) {
        data.insert(0, 0);
      }
      for (var i = 0; i < data.length; i += 4) {
        messages.add([0x49, p[1], i ~/ 4 + 1, ...data.sublist(i, i + 4)]);
      }
    } else {
      messages.add(p);
    }
    final lines = <String>[];
    for (final m in messages) {
      if (!_headers) {
        lines.add(_hexBytes(m));
        continue;
      }
      final frame = [0x48, 0x6B, addr, ...m];
      final sum = frame.fold<int>(0, (a, b) => a + b) & 0xFF;
      lines.add(_hexBytes([...frame, sum]));
    }
    return lines;
  }
}
