/// SAE J1979 / ISO 15031-5 Mode 01 (live data) PID definitions.
library;

class PidValue {
  const PidValue(this.display, [this.number]);

  /// Text shown to the user, e.g. "812 rpm" or "0.45 V, +2.3 %".
  final String display;

  /// Main numeric value, for min/max tracking. Null when not numeric.
  final double? number;
}

typedef PidDecoder = PidValue Function(List<int> d);

class PidDef {
  const PidDef(this.pid, this.name, this.length, this.decode, {this.unit});

  final int pid;
  final String name;

  /// Number of data bytes, or null if not known with certainty. Only PIDs
  /// with a known length are batched into multi-PID requests.
  final int? length;
  final PidDecoder decode;
  final String? unit;
}

String _fmt(double v, int decimals) {
  final s = v.toStringAsFixed(decimals);
  return s == '-0' || s.startsWith('-0.') && double.parse(s) == 0 ? s.substring(1) : s;
}

PidValue _num(double v, String unit, [int decimals = 0]) =>
    PidValue('${_fmt(v, decimals)}${unit.isEmpty ? '' : ' $unit'}', v);

int _u16(List<int> d, [int i = 0]) => d[i] * 256 + d[i + 1];

PidDef _n(int pid, String name, int len, double Function(List<int>) f, String unit, [int dec = 0]) =>
    PidDef(pid, name, len, (d) => _num(f(d), unit, dec), unit: unit);

double _pct(int a) => a * 100 / 255;
double _trim(int a) => a * 100 / 128 - 100;

PidValue _bitmap(List<int> d) {
  final hex = d.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ').toUpperCase();
  return PidValue(hex);
}

PidValue _raw(List<int> d) => PidValue(d.isEmpty
    ? '-'
    : d.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ').toUpperCase());

PidValue _monitorStatus(List<int> d) {
  final mil = d[0] & 0x80 != 0;
  final count = d[0] & 0x7F;
  return PidValue('MIL ${mil ? 'ON' : 'OFF'}, $count DTC${count == 1 ? '' : 's'}', count.toDouble());
}

String _fuelSystem(int a) {
  switch (a) {
    case 0:
      return 'not in use';
    case 1:
      return 'open loop (cold)';
    case 2:
      return 'closed loop';
    case 4:
      return 'open loop (load/decel)';
    case 8:
      return 'open loop (system fault)';
    case 16:
      return 'closed loop (feedback fault)';
    default:
      return 'unknown ($a)';
  }
}

PidValue _o2Narrow(List<int> d) {
  final v = d[0] / 200;
  final trim = d[1] == 0xFF ? null : _trim(d[1]);
  return PidValue('${_fmt(v, 3)} V${trim == null ? '' : ', trim ${_fmt(trim, 1)} %'}', v);
}

PidValue _o2WideVoltage(List<int> d) {
  final lambda = 2 * _u16(d) / 65536;
  final v = 8 * _u16(d, 2) / 65536;
  return PidValue('λ ${_fmt(lambda, 3)}, ${_fmt(v, 3)} V', lambda);
}

PidValue _o2WideCurrent(List<int> d) {
  final lambda = 2 * _u16(d) / 65536;
  final ma = _u16(d, 2) / 256 - 128;
  return PidValue('λ ${_fmt(lambda, 3)}, ${_fmt(ma, 2)} mA', lambda);
}

PidValue _o2Present2(List<int> d) {
  final a = d[0];
  final parts = <String>[];
  for (var bank = 0; bank < 2; bank++) {
    for (var s = 0; s < 4; s++) {
      if (a & (1 << (bank * 4 + s)) != 0) parts.add('B${bank + 1}S${s + 1}');
    }
  }
  return PidValue(parts.isEmpty ? 'none' : parts.join(' '));
}

PidValue _o2Present4(List<int> d) {
  final a = d[0];
  final parts = <String>[];
  for (var bank = 0; bank < 4; bank++) {
    for (var s = 0; s < 2; s++) {
      if (a & (1 << (bank * 2 + s)) != 0) parts.add('B${bank + 1}S${s + 1}');
    }
  }
  return PidValue(parts.isEmpty ? 'none' : parts.join(' '));
}

const _obdStandards = {
  1: 'OBD-II (CARB)',
  2: 'OBD (EPA)',
  3: 'OBD and OBD-II',
  4: 'OBD-I',
  5: 'Not OBD compliant',
  6: 'EOBD (Europe)',
  7: 'EOBD and OBD-II',
  8: 'EOBD and OBD',
  9: 'EOBD, OBD and OBD-II',
  10: 'JOBD (Japan)',
  11: 'JOBD and OBD-II',
  12: 'JOBD and EOBD',
  13: 'JOBD, EOBD and OBD-II',
  17: 'EMD',
  18: 'EMD+',
  19: 'HD OBD-C',
  20: 'HD OBD',
  21: 'WWH OBD',
  23: 'HD EOBD-I',
  24: 'HD EOBD-I N',
  25: 'HD EOBD-II',
  26: 'HD EOBD-II N',
  28: 'OBDBr-1',
  29: 'OBDBr-2',
  30: 'KOBD (Korea)',
  31: 'IOBD I (India)',
  32: 'IOBD II (India)',
  33: 'HD EOBD-VI',
};

const _fuelTypes = {
  0: 'Not available',
  1: 'Gasoline',
  2: 'Methanol',
  3: 'Ethanol',
  4: 'Diesel',
  5: 'LPG',
  6: 'CNG',
  7: 'Propane',
  8: 'Electric',
  9: 'Bifuel gasoline',
  10: 'Bifuel methanol',
  11: 'Bifuel ethanol',
  12: 'Bifuel LPG',
  13: 'Bifuel CNG',
  14: 'Bifuel propane',
  15: 'Bifuel electric',
  16: 'Bifuel electric/combustion',
  17: 'Hybrid gasoline',
  18: 'Hybrid ethanol',
  19: 'Hybrid diesel',
  20: 'Hybrid electric',
  21: 'Hybrid electric/combustion',
  22: 'Hybrid regenerative',
  23: 'Bifuel diesel',
};

const _secondaryAir = {
  1: 'Upstream',
  2: 'Downstream of catalyst',
  4: 'Outside atmosphere / off',
  8: 'Pump commanded on for diagnostics',
};

PidValue _temps(List<int> d, String label) {
  // Byte A = which sensors are supported, then one byte per sensor.
  final parts = <String>[];
  double? first;
  for (var i = 1; i < d.length; i++) {
    if (d[0] & (1 << (i - 1)) == 0) continue;
    final t = (d[i] - 40).toDouble();
    first ??= t;
    parts.add('$label$i: ${_fmt(t, 0)} °C');
  }
  return PidValue(parts.isEmpty ? _raw(d).display : parts.join(', '), first);
}

PidValue _maf2(List<int> d) {
  final parts = <String>[];
  double? first;
  if (d[0] & 1 != 0 && d.length >= 3) {
    final v = _u16(d, 1) / 32;
    first = v;
    parts.add('A: ${_fmt(v, 2)} g/s');
  }
  if (d[0] & 2 != 0 && d.length >= 5) {
    final v = _u16(d, 3) / 32;
    first ??= v;
    parts.add('B: ${_fmt(v, 2)} g/s');
  }
  return PidValue(parts.isEmpty ? _raw(d).display : parts.join(', '), first);
}

PidValue _egt(List<int> d) {
  final parts = <String>[];
  double? first;
  for (var s = 0; s < 4; s++) {
    final i = 1 + s * 2;
    if (d[0] & (1 << s) == 0 || d.length < i + 2) continue;
    final t = _u16(d, i) / 10 - 40;
    first ??= t;
    parts.add('S${s + 1}: ${_fmt(t, 0)} °C');
  }
  return PidValue(parts.isEmpty ? _raw(d).display : parts.join(', '), first);
}

PidValue _torquePoints(List<int> d) {
  const labels = ['idle', 'pt1', 'pt2', 'pt3', 'pt4'];
  final parts = <String>[];
  for (var i = 0; i < d.length && i < labels.length; i++) {
    parts.add('${labels[i]} ${d[i] - 125} %');
  }
  return PidValue(parts.join(', '));
}

PidValue _runTime(List<int> d) {
  if (d.length < 5) return _raw(d);
  final secs = (d[1] << 24) | (d[2] << 16) | (d[3] << 8) | d[4];
  return PidValue('${_duration(secs)} total', secs.toDouble());
}

String _duration(int secs) {
  final h = secs ~/ 3600;
  final m = (secs % 3600) ~/ 60;
  final s = secs % 60;
  return h > 0 ? '${h}h ${m}m' : (m > 0 ? '${m}m ${s}s' : '${s}s');
}

PidValue _odometer(List<int> d) {
  final v = ((d[0] << 24) | (d[1] << 16) | (d[2] << 8) | d[3]) / 10;
  return _num(v, 'km', 1);
}

PidValue _maxValues(List<int> d) =>
    PidValue('λ max ${d[0]}, O2 ${d[1]} V, ${d[2]} mA, MAP ${d[3] * 10} kPa');

PidValue _secondaryTrim(List<int> d, String b1, String b2) =>
    PidValue('$b1 ${_fmt(_trim(d[0]), 1)} %, $b2 ${_fmt(_trim(d[1]), 1)} %', _trim(d[0]));

/// Decoders for every Mode 01 PID this app understands.
final Map<int, PidDef> pidDefs = {
  for (final p in <PidDef>[
    PidDef(0x01, 'Monitor status since DTCs cleared', 4, _monitorStatus),
    PidDef(0x02, 'DTC that caused freeze frame', 2, (d) => PidValue(_dtcText(d))),
    PidDef(0x03, 'Fuel system status', 2, (d) {
      final b = d[1] == 0 ? '' : ', bank 2: ${_fuelSystem(d[1])}';
      return PidValue('${_fuelSystem(d[0])}$b');
    }),
    _n(0x04, 'Calculated engine load', 1, (d) => _pct(d[0]), '%', 1),
    _n(0x05, 'Coolant temperature', 1, (d) => d[0] - 40.0, '°C'),
    _n(0x06, 'Short term fuel trim, bank 1', 1, (d) => _trim(d[0]), '%', 1),
    _n(0x07, 'Long term fuel trim, bank 1', 1, (d) => _trim(d[0]), '%', 1),
    _n(0x08, 'Short term fuel trim, bank 2', 1, (d) => _trim(d[0]), '%', 1),
    _n(0x09, 'Long term fuel trim, bank 2', 1, (d) => _trim(d[0]), '%', 1),
    _n(0x0A, 'Fuel pressure (gauge)', 1, (d) => d[0] * 3.0, 'kPa'),
    _n(0x0B, 'Intake manifold pressure', 1, (d) => d[0].toDouble(), 'kPa'),
    _n(0x0C, 'Engine speed', 2, (d) => _u16(d) / 4, 'rpm'),
    _n(0x0D, 'Vehicle speed', 1, (d) => d[0].toDouble(), 'km/h'),
    _n(0x0E, 'Timing advance', 1, (d) => d[0] / 2 - 64, '° BTDC', 1),
    _n(0x0F, 'Intake air temperature', 1, (d) => d[0] - 40.0, '°C'),
    _n(0x10, 'Mass air flow (MAF)', 2, (d) => _u16(d) / 100, 'g/s', 2),
    _n(0x11, 'Throttle position', 1, (d) => _pct(d[0]), '%', 1),
    PidDef(0x12, 'Commanded secondary air', 1, (d) => PidValue(_secondaryAir[d[0]] ?? 'unknown (${d[0]})')),
    PidDef(0x13, 'O2 sensors present', 1, _o2Present2),
    for (var i = 0; i < 8; i++)
      PidDef(0x14 + i, 'O2 sensor ${i + 1} (narrow band)', 2, _o2Narrow),
    PidDef(0x1C, 'OBD standard', 1, (d) => PidValue(_obdStandards[d[0]] ?? 'code ${d[0]}')),
    PidDef(0x1D, 'O2 sensors present (4 banks)', 1, _o2Present4),
    PidDef(0x1E, 'Auxiliary input status', 1, (d) => PidValue(d[0] & 1 != 0 ? 'PTO active' : 'PTO inactive')),
    PidDef(0x1F, 'Run time since engine start', 2, (d) => PidValue(_duration(_u16(d)), _u16(d).toDouble())),
    _n(0x21, 'Distance with MIL on', 2, (d) => _u16(d).toDouble(), 'km'),
    _n(0x22, 'Fuel rail pressure (rel. to vacuum)', 2, (d) => _u16(d) * 0.079, 'kPa', 1),
    _n(0x23, 'Fuel rail pressure (gauge)', 2, (d) => _u16(d) * 10.0, 'kPa'),
    for (var i = 0; i < 8; i++)
      PidDef(0x24 + i, 'O2 sensor ${i + 1} (wide band, voltage)', 4, _o2WideVoltage),
    _n(0x2C, 'Commanded EGR', 1, (d) => _pct(d[0]), '%', 1),
    _n(0x2D, 'EGR error', 1, (d) => _trim(d[0]), '%', 1),
    _n(0x2E, 'Commanded evaporative purge', 1, (d) => _pct(d[0]), '%', 1),
    _n(0x2F, 'Fuel tank level', 1, (d) => _pct(d[0]), '%', 1),
    _n(0x30, 'Warm-ups since codes cleared', 1, (d) => d[0].toDouble(), ''),
    _n(0x31, 'Distance since codes cleared', 2, (d) => _u16(d).toDouble(), 'km'),
    _n(0x32, 'Evap system vapor pressure', 2, (d) => _u16(d).toSigned(16) / 4, 'Pa', 1),
    _n(0x33, 'Barometric pressure', 1, (d) => d[0].toDouble(), 'kPa'),
    for (var i = 0; i < 8; i++)
      PidDef(0x34 + i, 'O2 sensor ${i + 1} (wide band, current)', 4, _o2WideCurrent),
    _n(0x3C, 'Catalyst temperature B1S1', 2, (d) => _u16(d) / 10 - 40, '°C', 1),
    _n(0x3D, 'Catalyst temperature B2S1', 2, (d) => _u16(d) / 10 - 40, '°C', 1),
    _n(0x3E, 'Catalyst temperature B1S2', 2, (d) => _u16(d) / 10 - 40, '°C', 1),
    _n(0x3F, 'Catalyst temperature B2S2', 2, (d) => _u16(d) / 10 - 40, '°C', 1),
    PidDef(0x41, 'Monitor status this drive cycle', 4, _bitmap),
    _n(0x42, 'Control module voltage', 2, (d) => _u16(d) / 1000, 'V', 2),
    _n(0x43, 'Absolute load', 2, (d) => _u16(d) * 100 / 255, '%', 1),
    _n(0x44, 'Commanded air-fuel equivalence (λ)', 2, (d) => _u16(d) * 2 / 65536, '', 3),
    _n(0x45, 'Relative throttle position', 1, (d) => _pct(d[0]), '%', 1),
    _n(0x46, 'Ambient air temperature', 1, (d) => d[0] - 40.0, '°C'),
    _n(0x47, 'Absolute throttle position B', 1, (d) => _pct(d[0]), '%', 1),
    _n(0x48, 'Absolute throttle position C', 1, (d) => _pct(d[0]), '%', 1),
    _n(0x49, 'Accelerator pedal position D', 1, (d) => _pct(d[0]), '%', 1),
    _n(0x4A, 'Accelerator pedal position E', 1, (d) => _pct(d[0]), '%', 1),
    _n(0x4B, 'Accelerator pedal position F', 1, (d) => _pct(d[0]), '%', 1),
    _n(0x4C, 'Commanded throttle actuator', 1, (d) => _pct(d[0]), '%', 1),
    _n(0x4D, 'Time run with MIL on', 2, (d) => _u16(d).toDouble(), 'min'),
    _n(0x4E, 'Time since codes cleared', 2, (d) => _u16(d).toDouble(), 'min'),
    PidDef(0x4F, 'Maximum values (λ, O2 V, O2 mA, MAP)', 4, _maxValues),
    _n(0x50, 'Maximum MAF', 4, (d) => d[0] * 10.0, 'g/s'),
    PidDef(0x51, 'Fuel type', 1, (d) => PidValue(_fuelTypes[d[0]] ?? 'code ${d[0]}')),
    _n(0x52, 'Ethanol fuel', 1, (d) => _pct(d[0]), '%', 1),
    _n(0x53, 'Absolute evap vapor pressure', 2, (d) => _u16(d) / 200, 'kPa', 2),
    _n(0x54, 'Evap system vapor pressure', 2, (d) => _u16(d) - 32767.0, 'Pa'),
    PidDef(0x55, 'Short term secondary O2 trim', 2, (d) => _secondaryTrim(d, 'B1', 'B3')),
    PidDef(0x56, 'Long term secondary O2 trim', 2, (d) => _secondaryTrim(d, 'B1', 'B3')),
    PidDef(0x57, 'Short term secondary O2 trim', 2, (d) => _secondaryTrim(d, 'B2', 'B4')),
    PidDef(0x58, 'Long term secondary O2 trim', 2, (d) => _secondaryTrim(d, 'B2', 'B4')),
    _n(0x59, 'Fuel rail absolute pressure', 2, (d) => _u16(d) * 10.0, 'kPa'),
    _n(0x5A, 'Relative accelerator pedal position', 1, (d) => _pct(d[0]), '%', 1),
    _n(0x5B, 'Hybrid battery remaining life', 1, (d) => _pct(d[0]), '%', 1),
    _n(0x5C, 'Engine oil temperature', 1, (d) => d[0] - 40.0, '°C'),
    _n(0x5D, 'Fuel injection timing', 2, (d) => _u16(d) / 128 - 210, '°', 2),
    _n(0x5E, 'Engine fuel rate', 2, (d) => _u16(d) / 20, 'L/h', 2),
    PidDef(0x5F, 'Emission requirements', 1, _raw),
    _n(0x61, "Driver's demand torque", 1, (d) => d[0] - 125.0, '%'),
    _n(0x62, 'Actual engine torque', 1, (d) => d[0] - 125.0, '%'),
    _n(0x63, 'Engine reference torque', 2, (d) => _u16(d).toDouble(), 'Nm'),
    PidDef(0x64, 'Engine torque data', 5, _torquePoints),
    PidDef(0x65, 'Auxiliary inputs/outputs', 2, _raw),
    PidDef(0x66, 'Mass air flow sensor', 5, _maf2),
    PidDef(0x67, 'Coolant temperature sensors', 3, (d) => _temps(d, 'S')),
    PidDef(0x68, 'Intake air temperature sensors', null, (d) => _temps(d, 'S')),
    PidDef(0x6B, 'EGR temperature', null, _raw),
    PidDef(0x6C, 'Commanded throttle actuator control', null, _raw),
    PidDef(0x6D, 'Fuel pressure control system', null, _raw),
    PidDef(0x6E, 'Injection pressure control system', null, _raw),
    PidDef(0x6F, 'Turbocharger compressor inlet pressure', null, _raw),
    PidDef(0x70, 'Boost pressure control', null, _raw),
    PidDef(0x71, 'Variable geometry turbo control', null, _raw),
    PidDef(0x72, 'Wastegate control', null, _raw),
    PidDef(0x73, 'Exhaust pressure', null, _raw),
    PidDef(0x74, 'Turbocharger RPM', null, _raw),
    PidDef(0x75, 'Turbocharger temperature A', null, _raw),
    PidDef(0x76, 'Turbocharger temperature B', null, _raw),
    PidDef(0x77, 'Charge air cooler temperature', null, _raw),
    PidDef(0x78, 'Exhaust gas temperature, bank 1', 9, _egt),
    PidDef(0x79, 'Exhaust gas temperature, bank 2', 9, _egt),
    PidDef(0x7A, 'Diesel particulate filter, bank 1', null, _raw),
    PidDef(0x7B, 'Diesel particulate filter, bank 2', null, _raw),
    PidDef(0x7C, 'Diesel particulate filter temperature', null, _raw),
    PidDef(0x7D, 'NOx NTE control area status', null, _raw),
    PidDef(0x7E, 'PM NTE control area status', null, _raw),
    PidDef(0x7F, 'Engine run time', null, _runTime),
    PidDef(0x83, 'NOx sensor', null, _raw),
    PidDef(0x84, 'Manifold surface temperature', null, _raw),
    PidDef(0x85, 'NOx reagent system', null, _raw),
    PidDef(0x86, 'Particulate matter sensor', null, _raw),
    PidDef(0x87, 'Intake manifold absolute pressure', null, _raw),
    PidDef(0x88, 'SCR induce system', null, _raw),
    PidDef(0x8D, 'Throttle position G', null, _raw),
    PidDef(0x8E, 'Engine friction torque', 1, (d) => _num(d[0] - 125.0, '%')),
    PidDef(0x9D, 'Engine fuel rate', null, _raw),
    PidDef(0x9E, 'Engine exhaust flow rate', null, _raw),
    PidDef(0x9F, 'Fuel system percentage use', null, _raw),
    PidDef(0xA2, 'Cylinder fuel rate', null, _raw),
    PidDef(0xA4, 'Transmission actual gear', null, _raw),
    PidDef(0xA5, 'Diesel exhaust fluid dosing', null, _raw),
    PidDef(0xA6, 'Odometer', 4, _odometer),
  ])
    p.pid: p,
};

/// Bitmap PIDs (00, 20, 40, ...) that only list which PIDs exist.
bool isSupportBitmapPid(int pid) => pid % 0x20 == 0;

/// Definition for [pid], or a generic raw-bytes one.
PidDef pidDef(int pid) =>
    pidDefs[pid] ??
    PidDef(pid, 'PID 0x${pid.toRadixString(16).padLeft(2, '0').toUpperCase()}', null, _raw);

/// Decodes safely: never throws, falls back to raw bytes when data is short.
PidValue decodePid(int pid, List<int> data) {
  final def = pidDef(pid);
  final need = def.length;
  if (need != null && data.length < need) return _raw(data);
  if (data.isEmpty) return _raw(data);
  try {
    return def.decode(data);
  } catch (_) {
    return _raw(data);
  }
}

String _dtcText(List<int> d) {
  if (d[0] == 0 && d[1] == 0) return 'none';
  const letters = ['P', 'C', 'B', 'U'];
  final code = '${letters[d[0] >> 6]}${(d[0] >> 4) & 3}'
      '${(d[0] & 0xF).toRadixString(16)}${d[1].toRadixString(16).padLeft(2, '0')}';
  return code.toUpperCase();
}
