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

  @override
  Widget build(BuildContext context) {
    final catalog = catalogs.putIfAbsent(agents,
        () => widget.client.capabilities(widget.cwd, agents: agents));
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: .9,
        child: Column(children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Навыки')),
              ButtonSegment(value: true, label: Text('Агенты')),
            ],
            selected: {agents},
            onSelectionChanged: (values) => setState(() => agents = values.single),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              decoration: const InputDecoration(hintText: 'Название или задача', prefixIcon: Icon(Icons.search)),
              onChanged: (value) => setState(() => query = value.trim().toLowerCase()),
            ),
          ),
          Expanded(child: FutureBuilder<List<Capability>>(
            future: catalog,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: TextButton(
                  onPressed: () => setState(() => catalogs.remove(agents)),
                  child: const Text('Каталог недоступен. Повторить'),
                ));
              }
              final items = snapshot.requireData.where((choice) =>
                  '${choice.name} ${choice.descriptionRu} ${choice.description}'
                      .toLowerCase().contains(query)).toList();
              if (items.isEmpty) return const Center(child: Text('Ничего не найдено'));
              return ListView.builder(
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
          )),
          SafeArea(top: false, child: FilledButton(
            onPressed: () => Navigator.pop(context, selected.values.toList()),
            child: Text('К сообщению (${selected.length})'),
          )),
        ]),
      ),
    );
  }
}
