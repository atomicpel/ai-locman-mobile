import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'codex_client.dart';

class ProjectFiles extends StatefulWidget {
  final CodexClient client;
  final String root;
  const ProjectFiles({required this.client, required this.root, super.key});

  @override
  State<ProjectFiles> createState() => _ProjectFilesState();
}

typedef _Entry = ({String name, bool directory});

class _ProjectFilesState extends State<ProjectFiles> {
  final _folders = <String>[];
  final _search = TextEditingController();
  late Future<List<_Entry>> _listing = _load();
  String get _path => [widget.root.replaceFirst(RegExp(r'/+$'), ''), ..._folders].join('/');

  bool _valid(String name) => name.isNotEmpty && name != '.' && name != '..' &&
      !name.contains(RegExp(r'[/\\\x00-\x1f]'));

  Future<List<_Entry>> _load() async {
    final path = _path;
    if (!path.startsWith('/') || !path.substring(1).split('/').every(_valid)) {
      throw const FormatException('Нужна рабочая папка проекта');
    }
    final metadata = await widget.client.request('fs/getMetadata', {'path': path},
        timeout: const Duration(seconds: 10));
    if (!mounted || path != _path) return [];
    if (metadata['isSymlink'] != false || metadata['isDirectory'] != true) {
      throw const FormatException('Переход по ссылке или в неизвестную папку недоступен');
    }
    final result = await widget.client.request('fs/readDirectory', {'path': path},
        timeout: const Duration(seconds: 10));
    final entries = result['entries'];
    if (entries is! List) throw const FormatException('Сервер не вернул список файлов');
    final files = <_Entry>[];
    for (final item in entries.whereType<Map>()) {
      final name = item['fileName'];
      if (name is! String || !_valid(name)) continue;
      files.add((name: name, directory: item['isDirectory'] == true));
    }
    return files..sort((left, right) => left.directory == right.directory
        ? left.name.compareTo(right.name) : left.directory ? -1 : 1);
  }

  void _refresh({String? child, bool up = false}) {
    FocusScope.of(context).unfocus();
    setState(() {
      if (child != null) _folders.add(child);
      if (up && _folders.isNotEmpty) _folders.removeLast();
      _search.clear();
      _listing = _load();
    });
  }

  Future<void> _copy(String name) async {
    var message = 'Путь скопирован';
    try {
      await Clipboard.setData(ClipboardData(text: '$_path/$name'));
    } on Exception {
      message = 'Не удалось скопировать путь';
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SafeArea(top: false, child: FractionallySizedBox(heightFactor: .9,
      child: CustomScrollView(key: ValueKey(_path), slivers: [
        SliverToBoxAdapter(child: ListTile(
          leading: _folders.isEmpty ? null : IconButton(tooltip: 'Вверх',
              icon: const Icon(Icons.arrow_upward), onPressed: () => _refresh(up: true)),
          title: const Text('Файлы проекта'), subtitle: Text(_path, maxLines: 2,
              overflow: TextOverflow.ellipsis), trailing: const CloseButton(),
        )),
        SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.all(12), child: TextField(
          controller: _search, onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Найти в папке'),
        ))),
        FutureBuilder<List<_Entry>>(future: _listing, builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const SliverToBoxAdapter(child: LinearProgressIndicator());
          }
          if (snapshot.hasError) {
            final error = snapshot.error;
            return SliverToBoxAdapter(child: ListTile(
              title: Text(error is FormatException ? error.message : 'Папка недоступна'),
              subtitle: TextButton(onPressed: () => _refresh(), child: const Text('Повторить')),
            ));
          }
          final query = _search.text.trim().toLowerCase();
          final files = snapshot.requireData.where((file) => file.name.toLowerCase().contains(query)).toList();
          if (files.isEmpty) return SliverToBoxAdapter(child: Center(
              child: Text(query.isEmpty ? 'Папка пуста' : 'Ничего не найдено')));
          return SliverList.builder(itemCount: files.length, itemBuilder: (_, index) {
            final file = files[index];
            return ListTile(
              leading: Icon(file.directory ? Icons.folder_outlined : Icons.description_outlined),
              title: Text(file.name),
              onTap: file.directory ? () => _refresh(child: file.name) : null,
              trailing: IconButton(tooltip: 'Копировать путь', icon: const Icon(Icons.copy),
                  onPressed: () => _copy(file.name)),
            );
          });
        }),
      ]),
    )),
  );
}
