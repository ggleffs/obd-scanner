import 'package:flutter_test/flutter_test.dart';
import 'package:obd_scanner/obd/dtc.dart';
import 'package:obd_scanner/obd/elm327.dart';
import 'package:obd_scanner/obd/obd_client.dart';
import 'package:obd_scanner/obd/pids.dart';
import 'package:obd_scanner/obd/protocol.dart';

void main() {
  group('cleanResponse', () {
    test('removes echo, SEARCHING and blank lines', () {
      final s = Elm327.cleanResponse('0100\r\rSEARCHING...\r7E8 06 41 00 BE 3F A8 13\r\r', '0100');
      expect(s, '7E8 06 41 00 BE 3F A8 13');
    });
    test('keeps data after BUS INIT', () {
      final s = Elm327.cleanResponse('BUS INIT: ...OK\r48 6B 10 41 00 BE 3E B8 11 C9\r', '0100');
      expect(s, '48 6B 10 41 00 BE 3E B8 11 C9');
    });
  });

  group('parseObdResponse', () {
    test('CAN 11-bit single frame, two ECUs', () {
      final r = parseObdResponse('7E8 06 41 00 BE 3F A8 13\n7E9 06 41 00 98 18 80 01', ProtocolFamily.can11);
      expect(r.payloads['7E8'], [0x41, 0x00, 0xBE, 0x3F, 0xA8, 0x13]);
      expect(r.payloads['7E9'], [0x41, 0x00, 0x98, 0x18, 0x80, 0x01]);
    });

    test('CAN 11-bit without spaces and with padding', () {
      final r = parseObdResponse('7E803410D32AAAAAA', ProtocolFamily.can11);
      expect(r.payloads['7E8'], [0x41, 0x0D, 0x32]);
    });

    test('CAN multi-frame VIN', () {
      const text = '7E8 10 14 49 02 01 57 41 55\n'
          '7E8 21 5A 5A 5A 38 45 31 32\n'
          '7E8 22 41 31 32 33 34 35 36';
      final r = parseObdResponse(text, ProtocolFamily.can11);
      final p = r.payloads['7E8']!;
      expect(p.length, 0x14);
      expect(String.fromCharCodes(p.sublist(3)), 'WAUZZZ8E12A123456');
    });

    test('CAN 29-bit', () {
      final r = parseObdResponse('18 DA F1 10 03 41 0D 2A', ProtocolFamily.can29);
      expect(r.payloads['10'], [0x41, 0x0D, 0x2A]);
    });

    test('headerless multi-frame fallback', () {
      const text = '014\n0: 49 02 01 57 41 55\n1: 5A 5A 5A 38 45 31 32\n2: 41 31 32 33 34 35 36';
      final r = parseObdResponse(text, ProtocolFamily.can11);
      expect(String.fromCharCodes(r.payloads['ECU']!.sublist(3)), 'WAUZZZ8E12A123456');
    });

    test('legacy K-line strips header and checksum, merges DTC lines', () {
      const text = '48 6B 10 43 01 02 03 00 01 71 00\n48 6B 10 43 03 04 00 00 00 00 00';
      final r = parseObdResponse(text, ProtocolFamily.legacy);
      final p = r.payloads['10']!;
      expect(parseDtcPayload(p, isCan: false), ['P0102', 'P0300', 'P0171', 'P0304']);
    });

    test('errors', () {
      expect(parseObdResponse('NO DATA', ProtocolFamily.can11).error, 'NO DATA');
      expect(parseObdResponse('UNABLE TO CONNECT', ProtocolFamily.unknown).isEmpty, true);
      expect(parseObdResponse('', ProtocolFamily.can11).isEmpty, true);
    });

    test('negative response is not positive', () {
      final r = parseObdResponse('7E8 03 7F 01 12', ProtocolFamily.can11);
      expect(r.positive(0x01), isEmpty);
    });
  });

  group('DTCs', () {
    test('decode letters and digits', () {
      expect(decodeDtc(0x01, 0x02), 'P0102');
      expect(decodeDtc(0x03, 0x00), 'P0300');
      expect(decodeDtc(0x11, 0x23), 'P1123');
      expect(decodeDtc(0x41, 0x23), 'C0123');
      expect(decodeDtc(0x81, 0x23), 'B0123');
      expect(decodeDtc(0xC1, 0x00), 'U0100');
      expect(decodeDtc(0x0A, 0xBC), 'P0ABC');
    });

    test('CAN payload with count byte', () {
      expect(parseDtcPayload([0x43, 0x02, 0x01, 0x02, 0x03, 0x00], isCan: true), ['P0102', 'P0300']);
      expect(parseDtcPayload([0x43, 0x00], isCan: true), isEmpty);
    });

    test('descriptions', () {
      expect(describeDtc('P0102'), contains('low input'));
      expect(describeDtc('P0304'), 'Cylinder 4 misfire detected');
      expect(describeDtc('P1234'), contains('Manufacturer'));
      expect(describeDtc('P0599'), 'Vehicle speed, idle control or auxiliary inputs');
    });
  });

  group('PID decoding', () {
    test('common values', () {
      expect(decodePid(0x0C, [0x0C, 0x80]).number, 800);
      expect(decodePid(0x05, [0x7B]).number, 83);
      expect(decodePid(0x10, [0x01, 0x36]).number, closeTo(3.10, 0.001));
      expect(decodePid(0x06, [0x80]).number, closeTo(0, 0.001));
      expect(decodePid(0x42, [0x36, 0xB0]).number, closeTo(14.0, 0.001));
      expect(decodePid(0x01, [0x83, 0x07, 0x65, 0x04]).display, 'MIL ON, 3 DTCs');
      expect(decodePid(0x14, [0x5A, 0xFF]).display, '0.450 V');
      expect(decodePid(0xA6, [0x00, 0x2B, 0xD8, 0x70]).number, closeTo(287345.6, 0.01));
    });

    test('short or unknown data never throws', () {
      expect(decodePid(0x0C, [0x0C]).display, '0C');
      expect(decodePid(0xB7, [0x01, 0x02]).display, '01 02');
    });
  });

  group('readiness', () {
    test('spark engine with incomplete evap', () {
      final r = ObdClient.parseReadiness([0x83, 0x07, 0x65, 0x04])!;
      expect(r.mil, true);
      expect(r.dtcCount, 3);
      expect(r.diesel, false);
      final names = {for (final m in r.monitors) m.name: m.complete};
      expect(names['Catalyst'], true);
      expect(names['Evaporative system'], false);
      expect(names['Oxygen sensor'], true);
      expect(names['Misfire'], true);
    });
  });
}
