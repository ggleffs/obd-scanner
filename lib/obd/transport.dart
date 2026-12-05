/// A byte pipe to an ELM327-compatible adapter (BLE, emulator, ...).
abstract class ObdTransport {
  /// Human-readable name of the adapter.
  String get name;

  /// Raw text arriving from the adapter, in whatever chunks it arrives.
  Stream<String> get incoming;

  /// Sends raw text to the adapter.
  Future<void> write(String data);

  /// Closes the connection.
  Future<void> close();
}
