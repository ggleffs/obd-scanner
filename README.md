# OBD Scanner

An iPhone (and Android) app that connects to a Bluetooth 4.0 / BLE ELM327 OBD-II adapter and shows:

- **Live data**: every Mode 01 sensor the car reports (about 100 decoded PIDs), with min/max values, starred favourites and a "starred only" mode for faster refresh. It reads from every ECU that answers (engine, gearbox…).
- **Trouble codes**: stored, pending and permanent codes with descriptions, the check engine light state, the freeze frame, and clearing codes (with a warning).
- **Car info**: VIN, calibration ID, ECU name, protocol, battery voltage and readiness monitors (useful before an emissions inspection).
- **Terminal**: send raw AT/OBD commands, for example `ATRV` or `0110`.
- **Demo mode**: an emulated car, so you can try the app without an adapter.

It works with CAN (11/29 bit), ISO 9141, KWP2000 and J1850 cars. Multi-PID requests speed up refreshes on CAN cars.

## Project layout

```
lib/obd/elm327.dart       ELM327 command queue, prompt handling, timeouts
lib/obd/protocol.dart     Response parsing: CAN ISO-TP reassembly, K-line, errors
lib/obd/pids.dart         Mode 01 PID table and decoders
lib/obd/dtc.dart          Trouble code decoding (+ dtc_descriptions.dart)
lib/obd/obd_client.dart   High-level operations (init, live data, codes, VIN, freeze frame)
lib/obd/emulator.dart     Fake ELM327 + car for demo mode and tests
lib/ble/ble_transport.dart  BLE connection; finds the adapter's UART characteristics
lib/ui/                   Screens
test/                     Parser and full client tests (run against the emulator)
.github/workflows/build.yml  Cloud build: tests, unsigned iOS .ipa, Android .apk
```

The `ios/` and `android/` folders are not in the repo. The build workflow creates them with `flutter create` and adds the Bluetooth permissions.

## Building without a Mac

GitHub builds the iPhone app on its own Mac machines.

1. Create a free GitHub account and a new repository. If the repository is **public**, the Mac build minutes are free and unlimited. Private repositories get a limited number of free minutes each month.
2. Upload all the files from this folder, including the hidden `.github` folder. The easiest way is from a computer with GitHub Desktop or `git push`.
3. Open the **Actions** tab. The *Build* workflow runs on every push and takes about 10–15 minutes.
4. When it finishes, download **OBD-Scanner-iOS** from the run's *Artifacts* section. It contains `OBD-Scanner-unsigned.ipa`.

## Installing on your iPhone

The .ipa is unsigned. Apple only lets an app run on an iPhone once it has been signed with an Apple ID.

**Free option (needs a Windows PC or a Mac):**

1. Install [Sideloadly](https://sideloadly.io) on the PC, plus iTunes and iCloud from Apple's website (not the Microsoft Store versions).
2. Connect the iPhone with a cable, drag the .ipa into Sideloadly, enter your Apple ID and press Start.
3. On the iPhone, open Settings → Privacy & Security → **Developer Mode**, turn it on and restart.
4. Open Settings → General → VPN & Device Management and trust your Apple ID.

With a free Apple ID the app stops opening after 7 days. Sideload it again to renew it; your data is kept.

**Paid option:** an Apple Developer account (99 USD/year) lets you sign the app for a year or distribute it through TestFlight. For that you would add signing to the workflow, or use a service like Codemagic that handles signing for you.

**Android:** the **OBD-Scanner-Android** artifact is an .apk you can install directly.

## Using it

1. Plug the adapter into the OBD socket (under the dashboard) and turn the ignition on. The engine can be running.
2. Do not pair the adapter in iOS Bluetooth settings. BLE adapters connect from inside the app.
3. Open the app, tap the adapter in the list, and wait while it detects the protocol.

If the adapter doesn't appear in the list, tap the filter icon to show all devices. Some adapters advertise without a name.

## Limits

- Only standard OBD-II (emissions) data is covered. Manufacturer modules such as ABS, airbags, comfort or VAG coding use proprietary protocols and aren't included. The same goes for Mode 06 on-board test results.
- Live data from generic OBD refreshes at roughly 5–20 values per second, depending on the adapter and the car.
- flutter_blue_plus is free for personal and non-profit use. A for-profit release would need its commercial license.

## Development

```
flutter pub get
flutter test
flutter run            # with a phone connected (Android, or iPhone on a Mac)
```
