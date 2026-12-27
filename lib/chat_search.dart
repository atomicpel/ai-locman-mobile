import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'chat_log.dart';

class ChatSearch extends StatefulWidget {
  final List<ChatEntry> entries;

  const ChatSearch(this.entries, {super.key});

  @override
  State<ChatSearch> createState() => _ChatSearchState();
}

class _ChatSearchState extends State<ChatSearch> {
  static const _filters = <EntryKind?, String>{
    null: 'Все',
    EntryKind.user: 'Мои',
    EntryKind.assistant: 'Лоцман',
    EntryKind.error: 'Ошибки',
    EntryKind.command: 'Команды',
    EntryKind.agent: 'Агенты',
    EntryKind.system: 'Система',
  };

  final _controller = TextEditingController();
  final _focus = FocusNode();
  String _query = '';
  EntryKind? _filter;

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.trim();
    final pattern = RegExp(RegExp.escape(query), caseSensitive: false);
    final results = <({EntryKind kind, String text, Match match})>[];
    if (query.isNotEmpty || _filter != null) {
      for (final entry in widget.entries.reversed) {
        if (_filter != null && entry.kind != _filter) continue;
        final text = entry.display;
        if (text.trim().isEmpty) continue;
        final match = pattern.firstMatch(text);
        if (match != null) {
          results.add((kind: entry.kind, text: text, match: match));
        }
      }
    }

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .85,
        child: ScaffoldMessenger(
          child: Scaffold(
            resizeToAvoidBottomInset: false,
            backgroundColor: Colors.transparent,
            body: _searchBody(query, results),
          ),
        ),
      ),
    );
  }

  Widget _searchBody(String query, List<({EntryKind kind, String text, Match match})> results) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 4, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  autofocus: true,
                  controller: _controller,
                  focusNode: _focus,
                  textInputAction: TextInputAction.search,
                  onChanged: (value) => setState(() => _query = value),
                  onSubmitted: (_) => _focus.unfocus(),
                  decoration: InputDecoration(
                    labelText: 'Поиск в чате',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Очистить поиск',
                            icon: const Icon(Icons.clear),
                            onPressed: () {
                              _controller.clear();
                              setState(() => _query = '');
                              _focus.requestFocus();
                            },
                          ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Закрыть поиск',
                icon: const Icon(Icons.keyboard_arrow_down),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
        if (widget.entries.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              for (final filter in _filters.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(
                    label: Text(filter.value),
                    selected: _filter == filter.key,
                    showCheckmark: false,
                    onSelected: (selected) {
                      _focus.unfocus();
                      setState(() => _filter = selected ? filter.key : null);
                    },
                  ),
                ),
            ]),
          ),
        Expanded(
          child: ListView.builder(
            key: ValueKey((query, _filter)),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            itemCount: results.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    widget.entries.isEmpty ? 'В чате пока нет сообщений'
                        : query.isEmpty && _filter == null ? 'Введите слово или фразу'
                        : results.isEmpty ? 'Ничего не найдено'
                        : 'Найдено сообщений: ${results.length}',
                    textAlign: TextAlign.center,
                  ),
                );
              }
              final result = results[index - 1];
              return Column(children: [
                if (index > 1) const Divider(height: 1),
                _SearchResult(
                  text: result.text,
                  match: result.match,
                  label: switch (result.kind) {
                    EntryKind.user => 'Вы',
                    EntryKind.assistant => 'Лоцман',
                    EntryKind.command => 'Команда',
                    EntryKind.system => 'Система',
                    EntryKind.error => 'Ошибка',
                    EntryKind.agent => 'Агент',
                  },
                ),
              ]);
            },
          ),
        ),
      ],
    );
  }
}

class _SearchResult extends StatelessWidget {
  final String text;
  final Match match;
  final String label;

  const _SearchResult({required this.text, required this.match, required this.label});

  Future<void> _copy(BuildContext context) async {
    String feedback;
    try {
      await Clipboard.setData(ClipboardData(text: text));
      feedback = 'Сообщение скопировано';
    } on PlatformException {
      feedback = 'Не удалось скопировать сообщение';
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(feedback)));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final start = (match.start - 28).clamp(0, match.start);
    final end = (match.end + 120).clamp(match.end, text.length);
    return ListTile(
      title: Text(label),
      subtitle: Text.rich(
        TextSpan(children: [
          if (start > 0) const TextSpan(text: '…'),
          TextSpan(text: text.substring(start, match.start).replaceAll(RegExp(r'\s+'), ' ')),
          TextSpan(
            text: match.group(0),
            style: TextStyle(backgroundColor: colors.primary, color: colors.onPrimary),
          ),
          TextSpan(text: text.substring(match.end, end)),
          if (end < text.length) const TextSpan(text: '…'),
        ]),
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: IconButton(
        tooltip: 'Копировать сообщение',
        icon: const Icon(Icons.copy_outlined),
        onPressed: () => _copy(context),
      ),
      onTap: () async {
        FocusScope.of(context).unfocus();
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(label),
            scrollable: true,
            content: SelectableText(text),
            actions: [
              TextButton(
                onPressed: () async {
                  Navigator.pop(dialogContext);
                  await _copy(context);
                },
                child: const Text('Копировать'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Закрыть'),
              ),
            ],
          ),
        );
      },
    );
  }
}
