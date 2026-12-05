import 'package:flutter/material.dart';

import '../app_state.dart';
import '../obd/obd_client.dart';
import '../obd/protocol.dart';

class InfoPage extends StatefulWidget {
  const InfoPage({super.key, required this.state});
  final AppState state;

  @override
  State<InfoPage> createState() => _InfoPageState();
}

class _InfoPageState extends State<InfoPage> {
  Map<String, String>? _vehicle;
  Readiness? _readiness;
  bool _busy = false;
  bool _loaded = false;

  Future<void> _load() async {
    final c = widget.state.client;
    if (c == null || _busy) return;
    setState(() => _busy = true);
    try {
      final v = await c.readVehicleInfo();
      final r = await c.readReadiness();
      if (mounted) {
        setState(() {
          _vehicle = v;
          _readiness = r;
          _loaded = true;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.state.client;
    final theme = Theme.of(context);
    final rd = _readiness;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        FilledButton.icon(
          onPressed: _busy ? null : _load,
          icon: const Icon(Icons.download),
          label: Text(_loaded ? 'Read again' : 'Read car info & readiness'),
        ),
        if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
        Card(
          margin: const EdgeInsets.only(top: 12),
          child: Column(children: [
            ListTile(title: Text('Connection', style: theme.textTheme.titleMedium)),
            _row('Protocol', c?.protocolName ?? '-'),
            _row('Adapter', c?.adapterVersion ?? '-'),
            if (widget.state.batteryVoltage != null)
              _row('Battery', '${widget.state.batteryVoltage!.toStringAsFixed(1)} V'),
            for (final e in (c?.supportedPids ?? const <String, Set<int>>{}).entries)
              _row('${ecuName(e.key)} (${e.key})', '${e.value.length} live sensors'),
          ]),
        ),
        if (_vehicle != null)
          Card(
            margin: const EdgeInsets.only(top: 12),
            child: Column(children: [
              ListTile(title: Text('Vehicle', style: theme.textTheme.titleMedium)),
              if (_vehicle!.isEmpty) _row('Info', 'Not reported by this car'),
              for (final e in _vehicle!.entries) _row(e.key, e.value, selectable: true),
            ]),
          ),
        if (_loaded && rd == null)
          const Padding(padding: EdgeInsets.all(12), child: Text('Readiness status not available.')),
        if (rd != null)
          Card(
            margin: const EdgeInsets.only(top: 12),
            child: Column(children: [
              ListTile(
                title: Text('Readiness monitors', style: theme.textTheme.titleMedium),
                subtitle: Text(
                  '${rd.diesel ? 'Diesel' : 'Petrol'} engine · '
                  '${rd.incomplete == 0 ? 'all complete' : '${rd.incomplete} not complete'} · '
                  'MIL ${rd.mil ? 'ON' : 'OFF'}, ${rd.dtcCount} code(s)',
                ),
              ),
              for (final m in rd.monitors)
                ListTile(
                  dense: true,
                  leading: Icon(
                    m.complete ? Icons.check_circle : Icons.schedule,
                    color: m.complete ? Colors.green : Colors.orange,
                  ),
                  title: Text(m.name),
                  trailing: Text(m.complete ? 'Complete' : 'Not complete'),
                ),
            ]),
          ),
      ],
    );
  }

  Widget _row(String label, String value, {bool selectable = false}) => ListTile(
        dense: true,
        title: Text(label),
        trailing: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 220),
          child: selectable
              ? SelectableText(value, textAlign: TextAlign.right)
              : Text(value, textAlign: TextAlign.right),
        ),
      );
}
