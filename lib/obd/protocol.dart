/// How the adapter prints frames once headers are on (ATH1).
enum ProtocolFamily { can11, can29, legacy, unknown }

bool isCanFamily(ProtocolFamily f) => f == ProtocolFamily.can11 || f == ProtocolFamily.can29;

/// Maps the ELM327 protocol number (from ATDPN) to a family.
ProtocolFamily familyForProtocolNumber(String atdpn) {
  final s = atdpn.trim().toUpperCase();
  if (s.isEmpty) return ProtocolFamily.unknown;
  switch (s[s.length - 1]) {
    case '1':
    case '2':
    case '3':
    case '4':
    case '5':
      return ProtocolFamily.legacy;
    case '6':
    case '8':
    case 'B':
    case 'C':
      return ProtocolFamily.can11;
    case '7':
    case '9':
    case 'A':
      return ProtocolFamily.can29;
    default:
      return ProtocolFamily.unknown;
  }
}

const protocolNames = {
  '1': 'SAE J1850 PWM',
  '2': 'SAE J1850 VPW',
  '3': 'ISO 9141-2',
  '4': 'ISO 14230-4 KWP (5 baud init)',
  '5': 'ISO 14230-4 KWP (fast init)',
  '6': 'ISO 15765-4 CAN (11 bit, 500 kbaud)',
  '7': 'ISO 15765-4 CAN (29 bit, 500 kbaud)',
  '8': 'ISO 15765-4 CAN (11 bit, 250 kbaud)',
  '9': 'ISO 15765-4 CAN (29 bit, 250 kbaud)',
  'A': 'SAE J1939 CAN',
  'B': 'User1 CAN',
  'C': 'User2 CAN',
};

/// Adapter messages that mean "no usable data".
const _errorMarkers = [
  'NO DATA',
  'UNABLE TO CONNECT',
  'CAN ERROR',
  'BUS ERROR',
  'BUS BUSY',
  'BUS INIT ERROR',
  'FB ERROR',
  'DATA ERROR',
  'BUFFER FULL',
  'RX ERROR',
  'STOPPED',
  'ERROR',
  'ACT ALERT',
  'LV RESET',
  '?',
];

/// Answers from one request, reassembled per ECU.
class ObdResponse {
  ObdResponse(this.payloads, {this.error});

  /// ECU id (CAN header like "7E8", or address like "10") -> message bytes,
  /// starting with the service byte (e.g. 0x41).
  final Map<String, List<int>> payloads;

  /// Adapter error text when nothing usable came back.
  final String? error;

  bool get isEmpty => payloads.isEmpty;

  /// Only the payloads that are a positive answer to [service].
  Map<String, List<int>> positive(int service) => {
        for (final e in payloads.entries)
          if (e.value.isNotEmpty && e.value[0] == service + 0x40) e.key: e.value,
      };
}

final _hexOnly = RegExp(r'^[0-9A-F]+$');
final _headerlessLength = RegExp(r'^[0-9A-F]{3}$');
final _headerlessIndex = RegExp(r'^([0-9A-F]):\s*(.*)$');

List<int> _hexToBytes(String hex) {
  final out = <int>[];
  for (var i = 0; i + 1 < hex.length; i += 2) {
    out.add(int.parse(hex.substring(i, i + 2), radix: 16));
  }
  return out;
}

/// Parses cleaned adapter text (see Elm327.cleanResponse) into per-ECU payloads.
///
/// Expects headers on (ATH1). Falls back to headerless parsing when the
/// family is unknown or the adapter ignored ATH1.
ObdResponse parseObdResponse(String text, ProtocolFamily family, {int? service}) {
  final lines = text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
  if (lines.isEmpty) return ObdResponse({}, error: 'NO DATA');

  // CAN ISO-TP reassembly state, per ECU.
  final canBuffers = <String, List<int>>{};
  final canExpected = <String, int>{};
  // Legacy: list of message lines per ECU.
  final legacyLines = <String, List<List<int>>>{};
  // Headerless multi-frame ("0: 49 02 ...").
  final headerless = <int>[];
  int? headerlessLength;

  String? firstError;

  for (final rawLine in lines) {
    final line = rawLine.toUpperCase();
    final marker = _errorMarkers.where((m) => line.contains(m)).firstOrNull;
    final compact = line.replaceAll(' ', '');

    if (_headerlessLength.hasMatch(line)) {
      headerlessLength = int.parse(compact, radix: 16);
      continue;
    }
    final idxMatch = _headerlessIndex.firstMatch(line);
    if (idxMatch != null) {
      final data = idxMatch.group(2)!.replaceAll(' ', '');
      if (_hexOnly.hasMatch(data)) headerless.addAll(_hexToBytes(data));
      continue;
    }
    if (!_hexOnly.hasMatch(compact)) {
      firstError ??= marker ?? line;
      continue;
    }

    switch (family) {
      case ProtocolFamily.can11:
      case ProtocolFamily.can29:
        final headerLen = family == ProtocolFamily.can11 ? 3 : 8;
        if (compact.length < headerLen + 2) continue;
        final header = compact.substring(0, headerLen);
        final ecu = family == ProtocolFamily.can11 ? header : header.substring(6, 8);
        final bytes = _hexToBytes(compact.substring(headerLen));
        if (bytes.isEmpty) continue;
        final pci = bytes[0];
        switch (pci >> 4) {
          case 0: // single frame
            final len = pci & 0x0F;
            final end = 1 + len < bytes.length ? 1 + len : bytes.length;
            final data = bytes.sublist(1, end);
            canBuffers[ecu] = data;
            canExpected.remove(ecu);
          case 1: // first frame
            if (bytes.length < 2) continue;
            canExpected[ecu] = ((pci & 0x0F) << 8) | bytes[1];
            canBuffers[ecu] = bytes.sublist(2);
          case 2: // consecutive frame
            canBuffers.putIfAbsent(ecu, () => []).addAll(bytes.sublist(1));
          default:
            // Flow control or unknown: ignore.
            break;
        }
      case ProtocolFamily.legacy:
        if (compact.length < 8) continue;
        final ecu = compact.substring(4, 6);
        final bytes = _hexToBytes(compact.substring(6));
        if (bytes.length < 2) continue;
        legacyLines.putIfAbsent(ecu, () => []).add(bytes.sublist(0, bytes.length - 1)); // drop checksum
      case ProtocolFamily.unknown:
        legacyLines.putIfAbsent('ECU', () => []).add(_hexToBytes(compact));
    }
  }

  final payloads = <String, List<int>>{};

  for (final e in canBuffers.entries) {
    final expected = canExpected[e.key];
    final data = e.value;
    payloads[e.key] = expected != null && data.length > expected ? data.sublist(0, expected) : data;
  }

  for (final e in legacyLines.entries) {
    final msgs = e.value;
    if (msgs.length == 1) {
      payloads[e.key] = msgs.first;
      continue;
    }
    // Several messages from one ECU: concatenate, dropping repeated headers.
    final merged = <int>[...msgs.first];
    final sid = msgs.first.first;
    for (final m in msgs.skip(1)) {
      if (m.isEmpty) continue;
      if (sid == 0x49 && m.length > 3) {
        merged.addAll(m.sublist(3)); // 49 PID index
      } else if (m.first == sid) {
        merged.addAll(m.sublist(1));
      } else {
        merged.addAll(m);
      }
    }
    payloads[e.key] = merged;
  }

  if (headerless.isNotEmpty) {
    final len = headerlessLength;
    payloads['ECU'] = len != null && headerless.length > len ? headerless.sublist(0, len) : headerless;
  }

  if (payloads.isEmpty) return ObdResponse({}, error: firstError ?? 'NO DATA');
  return ObdResponse(payloads, error: firstError);
}

/// Friendly name for an ECU id.
String ecuName(String ecu) {
  switch (ecu) {
    case '7E8':
    case '10':
      return 'Engine';
    case '7E9':
    case '18':
      return 'Transmission';
    case '7EA':
      return 'ECU 7EA';
    case 'ECU':
      return 'ECU';
    default:
      return 'ECU $ecu';
  }
}
