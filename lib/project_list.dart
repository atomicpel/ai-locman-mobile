import 'package:flutter/material.dart';

class ProjectList extends StatefulWidget {
  const ProjectList({
    required this.threads,
    required this.onOpen,
    super.key,
  });

  final List<Map<String, dynamic>> threads;
  final ValueChanged<Map<String, dynamic>> onOpen;

  @override
  State<ProjectList> createState() => _ProjectListState();
}

String _text(Object? value) => value is String ? value.trim() : '';

String _title(Map<String, dynamic> thread) {
  for (final field in ['name', 'title', 'preview', 'id']) {
    final text = _text(thread[field]);
    if (text.isNotEmpty) return text.replaceAll('\n', ' ');
  }
  return 'Чат без названия';
}

String _folder(String path) {
  if (path.isEmpty) return 'Без папки';
  return path.split(RegExp(r'[/\\]')).lastWhere(
        (part) => part.isNotEmpty,
        orElse: () => path,
      );
}

class _ProjectListState extends State<ProjectList> {
  final _expanded = <String>{};
  final _collapsedResults = <String>{};
  String _query = '';

  void _search(String value) {
    setState(() {
      _query = value.trim().toLowerCase();
      _collapsedResults.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final thread in widget.threads) {
      final path = _text(thread['cwd']);
      final folder = path.isEmpty ? 'Без папки' : path;
      if (_query.isNotEmpty &&
          !folder.toLowerCase().contains(_query) &&
          !_title(thread).toLowerCase().contains(_query) &&
          !_text(thread['preview']).toLowerCase().contains(_query)) {
        continue;
      }
      groups.putIfAbsent(path, () => []).add(thread);
    }

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: FractionallySizedBox(
          heightFactor: 0.9,
          child: CustomScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Проекты', style: Theme.of(context).textTheme.titleLarge),
                      const SizedBox(height: 12),
                      TextField(
                        onChanged: _search,
                        textInputAction: TextInputAction.search,
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          hintText: 'Поиск папок и чатов',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (groups.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(widget.threads.isEmpty
                        ? 'История пуста'
                        : 'Ничего не найдено'),
                  ),
                ),
              for (final entry in groups.entries)
                _project(entry.key, entry.value),
            ],
          ),
        ),
      ),
    );
  }

  Widget _project(String path, List<Map<String, dynamic>> chats) {
    final expanded = _query.isEmpty
        ? _expanded.contains(path)
        : !_collapsedResults.contains(path);
    final folder = _folder(path);
    return SliverList.builder(
      key: ValueKey(path),
      itemCount: expanded ? chats.length + 1 : 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return ListTile(
            leading: Icon(expanded ? Icons.folder_open : Icons.folder_outlined),
            title: Text(folder, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: path.isEmpty || folder == path
                ? null
                : Text(path, maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: Icon(expanded ? Icons.expand_less : Icons.expand_more),
            onTap: () {
              FocusScope.of(context).unfocus();
              setState(() {
                final toggled = _query.isEmpty ? _expanded : _collapsedResults;
                if (!toggled.add(path)) toggled.remove(path);
              });
            },
          );
        }
        final thread = chats[index - 1];
        return ListTile(
          contentPadding: const EdgeInsetsDirectional.only(start: 48, end: 16),
          leading: const Icon(Icons.chat_bubble_outline),
          title: Text(_title(thread), maxLines: 2, overflow: TextOverflow.ellipsis),
          onTap: () {
            FocusScope.of(context).unfocus();
            widget.onOpen(thread);
          },
        );
      },
    );
  }
}
