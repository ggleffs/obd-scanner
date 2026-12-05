import 'dtc_descriptions.dart';

/// Turns the two raw DTC bytes into a code like "P0301".
String decodeDtc(int a, int b) {
  const letters = ['P', 'C', 'B', 'U'];
  final code = '${letters[a >> 6]}${(a >> 4) & 3}'
      '${(a & 0x0F).toRadixString(16)}${b.toRadixString(16).padLeft(2, '0')}';
  return code.toUpperCase();
}

/// Extracts DTC codes from a Mode 03 / 07 / 0A answer payload
/// (starting with 0x43 / 0x47 / 0x4A).
List<String> parseDtcPayload(List<int> payload, {required bool isCan}) {
  if (payload.length < 2) return [];
  var bytes = payload.sublist(1);
  if (isCan) {
    // CAN answers start with a DTC count byte. Use it when it fits.
    final count = bytes[0];
    if (bytes.length - 1 >= count * 2 && (bytes.length - 1).isEven) {
      bytes = bytes.sublist(1, 1 + count * 2);
    } else if (bytes.length.isOdd) {
      bytes = bytes.sublist(1);
    }
  }
  final codes = <String>[];
  for (var i = 0; i + 1 < bytes.length; i += 2) {
    if (bytes[i] == 0 && bytes[i + 1] == 0) continue;
    final code = decodeDtc(bytes[i], bytes[i + 1]);
    if (!codes.contains(code)) codes.add(code);
  }
  return codes;
}

class Dtc {
  Dtc(this.code, this.ecu);
  final String code;
  final String ecu;
  String get description => describeDtc(code);
}

/// Best available description for a code.
String describeDtc(String code) {
  final known = dtcDescriptions[code];
  if (known != null) return known;

  final misfire = RegExp(r'^P03(0[1-9]|1[0-2])$').firstMatch(code);
  if (misfire != null) return 'Cylinder ${int.parse(misfire.group(1)!)} misfire detected';

  if (code.length != 5) return 'Unknown code';
  final system = code[0];
  final digit = code[1];
  if (digit == '1' || digit == '3' && system != 'P') {
    return 'Manufacturer-specific code (look up for your make)';
  }
  if (system == 'P') {
    switch (code[2]) {
      case '0':
      case '1':
      case '2':
        return 'Fuel and air metering';
      case '3':
        return 'Ignition system or misfire';
      case '4':
        return 'Auxiliary emission controls';
      case '5':
        return 'Vehicle speed, idle control or auxiliary inputs';
      case '6':
        return 'Computer and output circuits';
      case '7':
      case '8':
      case '9':
        return 'Transmission';
      case 'A':
      case 'B':
      case 'C':
        return 'Hybrid propulsion';
    }
  }
  switch (system) {
    case 'C':
      return 'Chassis (brakes, ABS, steering, suspension)';
    case 'B':
      return 'Body (airbags, climate, lighting, comfort)';
    case 'U':
      return 'Network / module communication';
  }
  return 'Unknown code';
}
