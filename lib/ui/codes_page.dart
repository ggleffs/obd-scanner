import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../obd/dtc.dart';
import '../obd/obd_client.dart';
import '../obd/protocol.dart';

class CodesPage extends StatefulWidget {
  const CodesPage({super.key, required this.state});
  final AppState state;

  @override
  State<CodesPage> createState() => _CodesPageState();
}

class _CodesPageState extends State<CodesPage> {
  DtcReport? _report;
  FreezeFrame? _freeze;
  bool _freezeRead = false;
  bool _busy = false;
  String? _message;

  Future<void> _run(Future<void> Function(ObdClient c) job) async {
    final c = widget.state.client;
    if (c == null || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await job(c);
    } catch (e) {
      _message = 'Error: $e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _read() => _run((c) async {
        final r = await c.readDtcs();
        if (mounted) setState(() => _report = r);
      });

  Future<void> _readFreeze() => _run((c) async {
        final f = await c.readFreezeFrame();
        if (mounted) {
          setState(() {
            _freeze = f;
            _freezeRead = true;
          });
        }
      });

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear trouble codes?'),
        content: const Text(
          'This erases stored codes and freeze frame data and turns off the check engine light.\n\n'
          'It also resets the readiness monitors. They need normal driving (often 50–200 km) '
          'to complete again, and an emissions inspection can fail until they do.\n\n'
          'Clearing does not fix anything: if the fault is still there, the code comes back.\n\n'
          'Engine off, ignition on.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Clear codes')),
        ],
      ),
    );
    if (ok != true) return;
    await _run((c) async {
      final cleared = await c.clearDtcs();
      _message = cleared ? 'Codes cleared.' : 'The car did not confirm clearing (engine running?).';
      final r = await c.readDtcs();
      if (mounted) {
        setState(() {
          _report = r;
          _freeze = null;
          _freezeRead = false;
        });
      }
    });
  }

  String _reportText() {
    final r = _report;
    if (r == null) return '';
    final sb = StringBuffer();
    void section(String title, List<Dtc> list) {
      sb.writeln('$title (${list.length})');
      for (final d in list) {
        sb.writeln('  ${d.code}  ${d.description}  [${ecuName(d.ecu)}]');
      }
    }

    if (r.mil != null) sb.writeln('Check engine light: ${r.mil! ? 'ON' : 'OFF'}');
    section('Stored', r.stored);
    section('Pending', r.pending);
    section('Permanent', r.permanent);
    final f = _freeze;
    if (f != null) {
      sb.writeln('Freeze frame${f.dtc == null ? '' : ' (${f.dtc})'}');
      for (final x in f.readings) {
        sb.writeln('  ${x.name}: ${x.value.display}');
      }
    }
    return sb.toString();
  }

  @override
  Widget build(BuildContext context) {
    final r = _report;
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _busy ? null : _read,
                icon: const Icon(Icons.search),
                label: Text(r == null ? 'Read codes' : 'Read again'),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: _busy || r == null ? null : _clear,
              icon: const Icon(Icons.delete_outline),
              label: const Text('Clear'),
            ),
            IconButton(
              tooltip: 'Copy report',
              onPressed: r == null
                  ? null
                  : () {
                      Clipboard.setData(ClipboardData(text: _reportText()));
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Report copied')));
                    },
              icon: const Icon(Icons.copy),
            ),
          ],
        ),
        if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
        if (_message != null)
          Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!, style: theme.textTheme.bodyMedium)),
        if (r != null) ...[
          const SizedBox(height: 12),
          if (r.mil != null)
            Card(
              child: ListTile(
                leading: Icon(Icons.engineering, color: r.mil! ? Colors.orange : Colors.green),
                title: Text('Check engine light ${r.mil! ? 'ON' : 'OFF'}'),
              ),
            ),
          if (r.isEmpty)
            const Card(
              child: ListTile(
                leading: Icon(Icons.check_circle, color: Colors.green),
                title: Text('No trouble codes'),
              ),
            ),
          _section(context, 'Stored', 'Confirmed faults; these turn on the check engine light.', r.stored),
          _section(context, 'Pending', 'Seen once; confirmed if seen again on the next drive.', r.pending),
          _section(context, 'Permanent', 'Cleared only by the car after the fault is fixed.', r.permanent),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _busy ? null : _readFreeze,
            icon: const Icon(Icons.ac_unit),
            label: const Text('Read freeze frame'),
          ),
          if (_freezeRead && _freeze == null)
            const Padding(padding: EdgeInsets.all(12), child: Text('No freeze frame stored.')),
          if (_freeze != null) _freezeCard(context, _freeze!),
        ],
      ],
    );
  }

  Widget _section(BuildContext context, String title, String hint, List<Dtc> list) {
    if (list.isEmpty) return const SizedBox.shrink();
    final multiEcu = list.map((d) => d.ecu).toSet().length > 1;
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              title: Text('$title (${list.length})', style: Theme.of(context).textTheme.titleMedium),
              subtitle: Text(hint),
            ),
            for (final d in list)
              ListTile(
                leading: Text(d.code,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                title: Text(d.description),
                subtitle: multiEcu ? Text(ecuName(d.ecu)) : null,
              ),
          ],
        ),
      ),
    );
  }

  Widget _freezeCard(BuildContext context, FreezeFrame f) {
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            title: Text('Freeze frame', style: Theme.of(context).textTheme.titleMedium),
            subtitle: Text(f.dtc == null
                ? 'Conditions when the fault was stored'
                : 'Conditions when ${f.dtc} was stored'),
          ),
          for (final r in f.readings)
            ListTile(dense: true, title: Text(r.name), trailing: Text(r.value.display)),
        ],
      ),
    );
  }
}
