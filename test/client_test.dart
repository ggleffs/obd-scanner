import 'package:flutter_test/flutter_test.dart';
import 'package:obd_scanner/obd/elm327.dart';
import 'package:obd_scanner/obd/emulator.dart';
import 'package:obd_scanner/obd/obd_client.dart';
import 'package:obd_scanner/obd/protocol.dart';

Future<(ObdClient, Elm327Emulator)> _connect(String protocol, {bool multiPid = true}) async {
  final emu = Elm327Emulator(protocol: protocol, supportsMultiPid: multiPid, chunkDelay: Duration.zero);
  final client = ObdClient(Elm327(emu));
  await client.initialize();
  return (client, emu);
}

void main() {
  for (final (protocol, family) in [
    ('6', ProtocolFamily.can11),
    ('7', ProtocolFamily.can29),
    ('3', ProtocolFamily.legacy),
  ]) {
    group('emulated car on protocol $protocol', () {
      test('initializes and finds supported PIDs', () async {
        final (c, _) = await _connect(protocol);
        expect(c.family, family);
        expect(c.adapterVersion, 'ELM327 v1.5');
        expect(c.allSupportedPids, containsAll([0x01, 0x05, 0x0C, 0x10, 0x42, 0xA6]));
        expect(c.allSupportedPids, isNot(contains(0x20)));
        expect(c.supportedPids.length, 2); // engine + transmission
      });

      test('reads live values from every supported PID', () async {
        final (c, _) = await _connect(protocol);
        final readings = await c.readPids(c.allSupportedPids);
        final engineKey = family == ProtocolFamily.can11 ? '7E8' : '10';
        final engine = {for (final r in readings.where((r) => r.ecu == engineKey)) r.pid: r};
        expect(engine.keys.toSet(), containsAll([0x05, 0x0C, 0x10, 0xA6]));
        expect(engine[0x0C]!.value.number, inInclusiveRange(700, 900));
        expect(engine[0xA6]!.value.number, closeTo(287345.6, 0.01));
        expect(engine[0x42]!.value.number, closeTo(14.0, 0.01));
        // Speed also comes from the transmission.
        expect(readings.where((r) => r.pid == 0x0D).length, 2);
      });

      test('reads, describes and clears trouble codes', () async {
        final (c, _) = await _connect(protocol);
        final report = await c.readDtcs();
        expect(report.stored.map((d) => d.code), ['P0102', 'P0300', 'P0171']);
        expect(report.pending.map((d) => d.code), ['P0304']);
        expect(report.permanent, isEmpty);
        expect(report.mil, true);
        expect(report.stored.first.description, contains('MAF'));

        final ff = await c.readFreezeFrame();
        expect(ff, isNotNull);
        expect(ff!.dtc, 'P0102');
        expect(ff.readings.firstWhere((r) => r.pid == 0x0C).value.number, 800);

        expect(await c.clearDtcs(), true);
        final after = await c.readDtcs();
        expect(after.isEmpty, true);
        expect(after.mil, false);
      });

      test('reads VIN and ECU info', () async {
        final (c, _) = await _connect(protocol);
        final info = await c.readVehicleInfo();
        expect(info['VIN'], Elm327Emulator.vin);
        expect(info['ECU name'], 'ECM-EngineControl');
        expect(info['Calibration ID'], '8E0906018C');
      });

      test('readiness and battery', () async {
        final (c, _) = await _connect(protocol);
        final r = await c.readReadiness();
        expect(r!.incomplete, 1);
        expect(await c.batteryVoltage(), 12.4);
      });
    });
  }

  test('falls back to single PID requests when the car refuses multi-PID', () async {
    final (c, _) = await _connect('6', multiPid: false);
    final readings = await c.readPids([0x05, 0x0C, 0x0D, 0x10, 0x11, 0x42]);
    expect(readings.where((r) => r.ecu == '7E8').map((r) => r.pid).toSet(), {0x05, 0x0C, 0x0D, 0x10, 0x11, 0x42});
  });
}
