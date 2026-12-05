import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';

/// Raw ELM327 console: type AT commands or OBD requests like "0105".
class TerminalPage extends StatefulWidget {
  const TerminalPage({super.key, required this.state});
  final AppState state;

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage> {
  final _input = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final cmd = _input.text.trim();
    if (cmd.isEmpty) return;
    _input.clear();
    widget.state.stopPolling();
    await widget.state.sendRaw(cmd);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    final lines = widget.state.terminal;
    final mono = Theme.of(context).textTheme.bodySmall?.copyWith(fontFamily: 'Menlo', fontFamilyFallback: const [
      'Courier',
      'monospace',
    ]);
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.all(8),
            itemCount: lines.length,
            itemBuilder: (context, i) {
              final l = lines[i];
              final isCmd = l.startsWith('> ');
              return Text(
                l,
                style: mono?.copyWith(color: isCmd ? Theme.of(context).colorScheme.primary : null),
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    textCapitalization: TextCapitalization.characters,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      hintText: 'e.g. ATRV or 010C',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onSubmitted: (_) => _send(),
                  ),
                ),
                IconButton(onPressed: _send, icon: const Icon(Icons.send)),
                IconButton(
                  tooltip: 'Copy log',
                  onPressed: () => Clipboard.setData(ClipboardData(text: lines.join('\n'))),
                  icon: const Icon(Icons.copy),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
