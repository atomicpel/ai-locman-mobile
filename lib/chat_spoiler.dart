part of 'main.dart';

/// One compact row per reply. Never hide errors or an interrupted turn.
class _Reply {
  static final _selectionLine = RegExp(
    r'^Выбор: (навык|агент|инструмент) (\S+) — (\S.*)$',
  );
  final selections = <({String kind, String name, String reason})>[];
  final agentEvents = <ChatEntry>[];
  final details = <ChatEntry>[];
  final alerts = <ChatEntry>[];
  ChatEntry? answer;
  bool live = false;

  void _addAssistant(ChatEntry entry) {
    if (!entry.text.startsWith('Выбор: ')) {
      details.add(entry);
      return;
    }
    final lines = entry.text.split('\n');
    var cursor = 0;
    while (cursor < lines.length) {
      final match = _selectionLine.firstMatch(lines[cursor].trimRight());
      if (match == null) break;
      selections.add((kind: match[1]!, name: match[2]!, reason: match[3]!));
      cursor++;
    }
    if (cursor == 0) {
      details.add(entry);
    } else {
      final rest = lines.skip(cursor).join('\n').trimLeft();
      if (rest.isNotEmpty) details.add(ChatEntry(entry.kind, entry.itemId, rest));
    }
  }

  static List<Object> rows(ChatLog log) {
    final rows = <Object>[];
    _Reply? reply;
    for (final entry in log.entries) {
      if (entry.kind == EntryKind.user) {
        rows.add(entry);
        reply = null;
        continue;
      }
      if (reply == null) {
        reply = _Reply();
        rows.add(reply);
      }
      if (entry.kind == EntryKind.error || entry.itemId.startsWith('stop:')) {
        reply.alerts.add(entry);
      } else if (entry.kind == EntryKind.assistant) {
        reply._addAssistant(entry);
      } else if (entry.kind == EntryKind.agent) {
        reply.agentEvents.add(entry);
      } else {
        reply.details.add(entry);
      }
    }
    if (log.turnActive && log.entries.isNotEmpty) {
      if (reply == null) {
        reply = _Reply();
        rows.add(reply);
      }
      reply.live = true;
    }
    for (final row in rows.whereType<_Reply>()) {
      if (!row.live && row.details.isNotEmpty &&
          row.details.last.kind == EntryKind.assistant) {
        row.answer = row.details.removeLast();
      }
    }
    return rows;
  }
}

class _ReplyCard extends StatelessWidget {
  final _Reply reply;
  final Widget Function(ChatEntry) bubble;
  final bool workOpen;
  final bool answerOpen;
  final VoidCallback toggleWork;
  final VoidCallback toggleAnswer;

  const _ReplyCard({super.key, required this.reply, required this.bubble,
    required this.workOpen, required this.answerOpen,
    required this.toggleWork, required this.toggleAnswer});

  @override
  Widget build(BuildContext context) {
    final text = reply.answer?.text.trim() ?? '';
    final long = text.length > 240 || '\n'.allMatches(text).length >= 5;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (reply.selections.isNotEmpty)
        Card(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          color: _panelWarm,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Что выбрано и зачем',
                  style: TextStyle(fontWeight: FontWeight.w600, color: _ink)),
              for (final selection in reply.selections) ...[
                const SizedBox(height: 8),
                Text('${selection.kind} · ${selection.name}',
                    style: const TextStyle(color: _accent, fontWeight: FontWeight.w600)),
                Text(selection.reason, style: const TextStyle(color: _ink)),
              ],
            ]),
          ),
        ),
      for (final event in reply.agentEvents) bubble(event),
      if (reply.live || reply.details.isNotEmpty)
        _panel(context, false, workOpen, toggleWork),
      if (long)
        _panel(context, true, answerOpen, toggleAnswer)
      else if (reply.answer != null)
        bubble(reply.answer!),
      for (final alert in reply.alerts) bubble(alert),
    ]);
  }

  Widget _panel(BuildContext context, bool long, bool expanded, VoidCallback toggle) {
    final text = long ? reply.answer!.text.trim() : '';
    final details = long ? const <ChatEntry>[] : reply.details;
    final commands = details.where((e) => e.kind == EntryKind.command);
    final failed = commands.where((e) => e.footer.isNotEmpty).length;
    final label = reply.live ? 'Модель отвечает…'
        : long ? 'Ответ' : 'Ход работы';
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero : const Duration(milliseconds: 180);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color: _white, borderRadius: BorderRadius.circular(18),
        border: Border.all(color: expanded ? _accent : _line),
      ),
      child: Material(color: Colors.transparent, child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(expanded: expanded, child: InkWell(
            borderRadius: BorderRadius.circular(18), onTap: toggle,
            child: Padding(padding: const EdgeInsets.all(14), child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(reply.live ? Icons.auto_awesome_outlined :
                      long ? Icons.notes_rounded : Icons.account_tree_outlined,
                      color: _accent, size: 20),
                  const SizedBox(width: 10),
                  Expanded(child: Text(label, style: const TextStyle(
                      fontWeight: FontWeight.w600, color: _ink, fontSize: 15))),
                  if (details.isNotEmpty) Text('${details.length}',
                      style: const TextStyle(color: _muted)),
                  const SizedBox(width: 8),
                  AnimatedRotation(turns: expanded ? .5 : 0, duration: duration,
                      child: const Icon(Icons.expand_more, color: _accent)),
                ]),
                if (failed > 0) Text('Команд с ошибкой: $failed',
                    style: const TextStyle(color: _danger)),
                if (long && !expanded) ...[
                  const SizedBox(height: 10),
                  Text(text, maxLines: 3, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _ink, fontSize: 16, height: 1.45)),
                  const SizedBox(height: 8),
                  const Text('Читать полностью', style: TextStyle(color: _accent,
                      fontWeight: FontWeight.w600)),
                ],
              ],
            )),
          )),
          if (expanded) ...[
            const Divider(height: 1),
            for (final entry in details) bubble(entry),
            if (long) bubble(reply.answer!),
            TextButton.icon(onPressed: toggle,
                icon: const Icon(Icons.keyboard_arrow_up), label: const Text('Свернуть')),
          ],
        ],
      )),
    );
  }
}
