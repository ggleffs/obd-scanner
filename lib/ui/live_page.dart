import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../obd/obd_client.dart';
import '../obd/protocol.dart';

class LivePage extends StatelessWidget {
  const LivePage({super.key, required this.state});
  final AppState state;

  String _fmt(double v) => v.abs() >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    final readings = state.live.values.toList()
      ..sort((a, b) {
        final sa = state.starred.contains(a.pid) ? 0 : 1;
        final sb = state.starred.contains(b.pid) ? 0 : 1;
        if (sa != sb) return sa - sb;
        final p = a.pid.compareTo(b.pid);
        return p != 0 ? p : a.ecu.compareTo(b.ecu);
      });
    final visible = state.onlyStarred && state.starred.isNotEmpty
        ? readings.where((r) => state.starred.contains(r.pid)).toList()
        : readings;
    final multiEcu = (state.client?.supportedPids.length ?? 0) > 1;
    final total = state.client?.allSupportedPids.length ?? 0;

    return Column(
      children: [
        Material(
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                IconButton(
                  tooltip: state.polling ? 'Pause' : 'Resume',
                  icon: Icon(state.polling ? Icons.pause : Icons.play_arrow),
                  onPressed: state.polling ? state.stopPolling : state.startPolling,
                ),
                Expanded(
                  child: Text(
                    '$total sensors · ${state.lastCycleMs == 0 ? '…' : '${(state.lastCycleMs / 1000).toStringAsFixed(1)} s/refresh'}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                const Text('Starred only'),
                Switch(value: state.onlyStarred, onChanged: state.setOnlyStarred),
                IconButton(
                  tooltip: 'Reset min/max',
                  icon: const Icon(Icons.restart_alt),
                  onPressed: state.resetMinMax,
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: visible.isEmpty
              ? Center(
                  child: Text(total == 0
                      ? 'The car reported no live sensors.'
                      : (state.onlyStarred ? 'Star some sensors first.' : 'Reading sensors…')),
                )
              : ListView.separated(
                  itemCount: visible.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, i) => _tile(context, visible[i], multiEcu),
                ),
        ),
      ],
    );
  }

  Widget _tile(BuildContext context, PidReading r, bool multiEcu) {
    final key = '${r.ecu}:${r.pid}';
    final mm = state.minMax[key];
    final starred = state.starred.contains(r.pid);
    final pidHex = r.pid.toRadixString(16).padLeft(2, '0').toUpperCase();
    final sub = [
      'PID $pidHex',
      if (multiEcu) ecuName(r.ecu),
      if (mm != null && mm.min != mm.max) 'min ${_fmt(mm.min)} · max ${_fmt(mm.max)}',
    ].join('  ·  ');
    return ListTile(
      dense: true,
      leading: IconButton(
        icon: Icon(starred ? Icons.star : Icons.star_border, color: starred ? Colors.amber : null),
        onPressed: () => state.toggleStar(r.pid),
      ),
      title: Text(r.name),
      subtitle: Text(sub),
      trailing: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.42),
        child: Text(
          r.value.display,
          textAlign: TextAlign.right,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      ),
    );
  }
}
