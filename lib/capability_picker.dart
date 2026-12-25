part of 'main.dart';

class _CapabilityPicker extends StatefulWidget {
  final CodexClient client;
  final String cwd;
  final List<Capability> initial;

  const _CapabilityPicker(this.client, this.cwd, this.initial);

  @override
  State<_CapabilityPicker> createState() => _CapabilityPickerState();
}

class _CapabilityPickerState extends State<_CapabilityPicker> {
  late final selected = {for (final choice in widget.initial) choice.path: choice};
  final catalogs = <bool, Future<List<Capability>>>{};
  bool agents = false;
  String query = '';
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Widget _status(Widget child) => SliverToBoxAdapter(
    child: Padding(padding: const EdgeInsets.all(16), child: Center(child: child)),
  );

  @override
  Widget build(BuildContext context) {
    final catalog = catalogs.putIfAbsent(agents,
        () => widget.client.capabilities(widget.cwd, agents: agents));
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(top: false, child: FractionallySizedBox(
        heightFactor: .94,
        child: Column(children: [
          Expanded(child: CustomScrollView(
            controller: _scroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
          SliverToBoxAdapter(child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
            child: SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, label: Text('Навыки')),
              ButtonSegment(value: true, label: Text('Агенты')),
            ],
            selected: {agents},
            onSelectionChanged: (values) {
              _scroll.jumpTo(0);
              setState(() => agents = values.single);
            },
          ))),
          SliverToBoxAdapter(child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              decoration: const InputDecoration(hintText: 'Название или задача', prefixIcon: Icon(Icons.search)),
              onChanged: (value) => setState(() => query = value.trim().toLowerCase()),
            ),
          )),
          FutureBuilder<List<Capability>>(
            key: ValueKey(agents),
            future: catalog,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return _status(const CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return _status(TextButton(
                  onPressed: () => setState(() {
                    catalogs.remove(agents);
                  }),
                  child: const Text('Каталог недоступен. Повторить'),
                ));
              }
              final items = snapshot.requireData.where((choice) =>
                  '${choice.name} ${choice.descriptionRu} ${choice.description}'
                      .toLowerCase().contains(query)).toList();
              if (items.isEmpty) {
                return _status(Text(query.isNotEmpty ? 'Ничего не найдено'
                    : agents ? 'Нет доступных агентов' : 'Нет доступных навыков'));
              }
              return SliverList.builder(
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final choice = items[index];
                  return CheckboxListTile(
                    title: Text(choice.name),
                    subtitle: Text(choice.descriptionRu),
                    value: selected.containsKey(choice.path),
                    onChanged: (checked) => setState(() {
                      if (checked == true) {
                        selected[choice.path] = choice;
                      } else {
                        selected.remove(choice.path);
                      }
                    }),
                  );
                },
              );
            },
          ),
            ],
          )),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton(tooltip: 'Закрыть каталог', icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context)),
            Flexible(child: FilledButton(
              onPressed: () => Navigator.pop(context, selected.values.toList()),
              child: Text('К сообщению (${selected.length})'),
            )),
          ]),
        ]),
      )),
    );
  }
}
