import 'package:flutter/material.dart';

import 'codex_client.dart';

class TurnModelPicker extends StatefulWidget {
  const TurnModelPicker({
    required this.client,
    required this.provider,
    required this.selected,
    super.key,
  });

  final CodexClient client;
  final String? provider;
  final String? selected;

  @override
  State<TurnModelPicker> createState() => _TurnModelPickerState();
}

class _TurnModelPickerState extends State<TurnModelPicker> {
  late Future<Map<String, String>> _models = _load();
  String _query = '';

  Future<Map<String, String>> _load() async {
    final rows = widget.provider == 'fcc'
        ? await widget.client.listFccModels()
        : await widget.client.listModels(provider: widget.provider);
    final models = <String, String>{};
    for (final row in rows) {
      final id = row['model'];
      final name = row['displayName'];
      if (id is String && id.trim().isNotEmpty) {
        models[id] = name is String && name.trim().isNotEmpty ? name : id;
      }
    }
    return models;
  }

  @override
  void didUpdateWidget(TurnModelPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client || oldWidget.provider != widget.provider) {
      _models = _load();
    }
  }

  Future<void> _confirm(String id) async {
    final catalog = _models;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('Выбрать модель?'),
        content: Text('$id\n\nСтоимость запроса может измениться. '
            'Доступность модели зависит от провайдера и вашего тарифа. '
            'После отправки эта модель будет использоваться и для следующих сообщений чата.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Выбрать'),
          ),
        ],
      ),
    );
    if (mounted && accepted == true && catalog == _models) {
      Navigator.pop<String>(context, id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected ?? '';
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
                child: Column(children: [
                  ListTile(
                    title: const Text('Модель для следующего сообщения'),
                    subtitle: Text(selected.isEmpty
                        ? 'По выбору сервера'
                        : 'Сейчас: $selected'),
                    trailing: CloseButton(onPressed: () => Navigator.pop<String>(context)),
                  ),
                  ListTile(
                    leading: const Icon(Icons.restart_alt),
                    title: const Text('Сбросить выбор'),
                    subtitle: const Text('Отменить выбор до отправки. Модель на сервере не изменится.'),
                    onTap: () => Navigator.pop<String>(context, ''),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Найти модель',
                      ),
                      onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
                    ),
                  ),
                ]),
              ),
              FutureBuilder<Map<String, String>>(
                future: _models,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const SliverToBoxAdapter(child: LinearProgressIndicator());
                  }
                  final models = snapshot.data;
                  if (models == null || models.isEmpty) {
                    return SliverToBoxAdapter(
                      child: Column(children: [
                        Text(snapshot.hasError ? 'Не удалось загрузить модели' : 'Нет моделей'),
                        TextButton(
                          onPressed: () => setState(() { _models = _load(); }),
                          child: const Text('Повторить'),
                        ),
                      ]),
                    );
                  }
                  final matches = models.entries.where((entry) =>
                      '${entry.key} ${entry.value}'.toLowerCase().contains(_query)).toList();
                  if (matches.isEmpty) {
                    return const SliverToBoxAdapter(
                      child: Center(child: Text('Нет подходящих моделей')),
                    );
                  }
                  return SliverList.builder(
                    itemCount: matches.length,
                    itemBuilder: (context, index) {
                      final model = matches[index];
                      final current = model.key == selected;
                      return ListTile(
                        selected: current,
                        title: Text(model.value),
                        subtitle: model.key == model.value ? null : Text(model.key),
                        trailing: current ? const Icon(Icons.check) : null,
                        onTap: () => _confirm(model.key),
                      );
                    },
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
