import 'dart:async';

import 'transport.dart';

class ElmTimeoutException implements Exception {
  ElmTimeoutException(this.command);
  final String command;
  @override
  String toString() => 'Adapter did not answer "$command" in time';
}

/// Low-level ELM327 driver: sends one command at a time and returns the text
/// the adapter printed before its '>' prompt.
class Elm327 {
  Elm327(this.transport) {
    _sub = transport.incoming.listen(_onData);
  }

  final ObdTransport transport;
  late final StreamSubscription<String> _sub;

  final StringBuffer _buf = StringBuffer();
  Completer<String>? _pending;
  Future<void> _queue = Future.value();

  final _logController = StreamController<String>.broadcast();

  /// Every command sent and every cleaned answer, for the terminal view.
  Stream<String> get log => _logController.stream;

  void _onData(String chunk) {
    // Strip NULs and other control chars some clones emit, keep CR/LF.
    final filtered = chunk.replaceAll(RegExp(r'[\x00-\x09\x0B\x0C\x0E-\x1F\x7F-\xFF]'), '');
    _buf.write(filtered);
    final s = _buf.toString();
    final idx = s.indexOf('>');
    if (idx < 0) return;
    _buf.clear();
    _buf.write(s.substring(idx + 1));
    final p = _pending;
    _pending = null;
    if (p != null && !p.isCompleted) p.complete(s.substring(0, idx));
  }

  /// Queues [cmd] and returns the adapter's cleaned answer (lines joined by \n).
  Future<String> send(String cmd, {Duration timeout = const Duration(seconds: 5)}) {
    final result = _queue.then((_) => _send(cmd, timeout));
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<String> _send(String cmd, Duration timeout) async {
    _buf.clear();
    final c = Completer<String>();
    _pending = c;
    _logController.add('> $cmd');
    await transport.write('$cmd\r');
    try {
      final raw = await c.future.timeout(timeout);
      final cleaned = cleanResponse(raw, cmd);
      _logController.add(cleaned.isEmpty ? '(empty)' : cleaned);
      return cleaned;
    } on TimeoutException {
      _logController.add('(timeout)');
      await _recoverAfterTimeout();
      throw ElmTimeoutException(cmd);
    }
  }

  /// Interrupts a busy adapter and swallows its late prompt so it cannot be
  /// mistaken for the answer to the next command.
  Future<void> _recoverAfterTimeout() async {
    final drain = Completer<String>();
    _pending = drain;
    try {
      await transport.write('\r');
      await drain.future.timeout(const Duration(milliseconds: 1500));
    } catch (_) {
      // Ignore: adapter may be gone.
    } finally {
      if (identical(_pending, drain)) _pending = null;
      _buf.clear();
    }
  }

  Future<void> dispose() async {
    await _sub.cancel();
    await _logController.close();
  }

  /// Removes echo, blank lines and progress noise from an adapter answer.
  static String cleanResponse(String raw, String cmd) {
    final normCmd = cmd.replaceAll(' ', '').toUpperCase();
    final lines = <String>[];
    for (var line in raw.split(RegExp(r'[\r\n]+'))) {
      line = line.trim();
      if (line.isEmpty) continue;
      final upper = line.toUpperCase();
      if (upper.replaceAll(' ', '') == normCmd) continue; // echo
      if (upper.startsWith('SEARCHING')) continue;
      if (upper.startsWith('BUS INIT')) {
        // "BUS INIT: ...OK" may be followed by data on the same line.
        final rest = upper.replaceFirst(RegExp(r'^BUS INIT:?\s*\.*\s*(OK|ERROR)?'), '').trim();
        if (upper.contains('ERROR')) lines.add('BUS INIT ERROR');
        if (rest.isNotEmpty) lines.add(rest);
        continue;
      }
      lines.add(line);
    }
    return lines.join('\n');
  }
}
