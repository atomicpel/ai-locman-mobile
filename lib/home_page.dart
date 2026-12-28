part of 'main.dart';

class HomePage extends StatefulWidget {
  final CodexClient client;
  final ConnectionKeeper keeper;
  final String cwd;
  final String serverUrl;
  final String buildNumber;
  final VoidCallback onDisconnect;
  final Future<XFile?> Function() pickImage;
  const HomePage({
    super.key,
    required this.client,
    required this.keeper,
    required this.cwd,
    required this.serverUrl,
    this.buildNumber = '',
    required this.onDisconnect,
    this.pickImage = _gallery,
  });

  @override
  State createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _drafts = ChatDrafts();
  _Attachment? _image;
  bool _picking = false;
  String? _lastMetrics;
  int _tab = 0;
  int _metricsRefresh = 0;
  String? _model;
  String _modelQuery = '';
  Future<List<Map<String, dynamic>>>? _catalog;
  final _favorites = <String>{};
  bool _favoritesReady = false;
  late final String _favoritesKey = _serverKey();

  String _serverKey() {
    final uri = Uri.parse(widget.serverUrl);
    return 'favorites.v1:${uri.scheme}://${uri.host}:${uri.port}';
  }

  String _favoriteId(String id) => '${Uri.encodeComponent(_catalogProvider ?? '')}:$id';

  Future<void> _loadFavorites() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      _favorites.addAll(prefs.getStringList(_favoritesKey) ?? const <String>[]);
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Не удалось прочитать избранное')));
      return;
    }
    setState(() => _favoritesReady = true);
  }

  Future<void> _toggleFavorite(String key) async {
    final updated = _favorites.toSet();
    if (!updated.add(key)) updated.remove(key);
    setState(() => _favoritesReady = false);
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = await prefs.setStringList(_favoritesKey, updated.toList());
      if (!saved) throw const FormatException();
      _favorites..clear()..addAll(updated);
    } on Exception {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось сохранить избранное')));
    } finally {
      if (mounted) setState(() => _favoritesReady = true);
    }
  }
  bool _onlyFavorites = false;
  bool _onlyFree = false;
  List<String> _providers = [];
  String? _catalogProvider;
  String? _chosenProvider;

  Future<void> _refreshProviders(int id) async {
    try {
      final ids = await widget.client.listProviders();
      if (!mounted || id != _refreshId) return;
      setState(() {
        _providers = ids;
        if (_catalogProvider == null && ids.contains('fcc') && _catalog == null) {
          _catalogProvider = 'fcc';
          _catalog = _tab == 2 ? _loadCatalog() : null;
        }
      });
    } on Exception {
      // Older servers still support the default catalog and thread history.
    }
  }

  Future<List<Map<String, dynamic>>> _loadCatalog() =>
      _catalogProvider == 'fcc' ? widget.client.listFccModels()
          : widget.client.listModels(provider: _catalogProvider);

  List<Map<String, dynamic>> _threads = <Map<String, dynamic>>[];
  bool _loading = true;
  String? _error;
  String _query = '';
  bool _needsProviderSetup = false;
  int _refreshId = 0;
  bool _creating = false;
  bool _chatOpen = false;
  final _draft = TextEditingController();

  Future<void> _checkAccount(int id) async {
    try {
      final missing = await widget.client.needsProviderSetup();
      if (mounted && id == _refreshId) setState(() => _needsProviderSetup = missing);
    } on CodexRpcException {
      // Старые серверы могут не поддерживать account/read.
    } on Exception {
      // Потерю связи показывает ConnectionBanner.
    }
  }
  late int _generation = widget.keeper.generation;

  @override
  void initState() {
    super.initState();
    widget.keeper.addListener(_onLink);
    unawaited(_loadFavorites());
    unawaited(_refresh());
  }

  void _onLink() {
    setState(() {});
    if (widget.keeper.generation == _generation) return;
    _lastMetrics = null;
    _catalog = _tab == 2 ? _loadCatalog() : null;
    _generation = widget.keeper.generation;
    unawaited(_refresh());
  }

  @override
  void dispose() {
    widget.keeper.removeListener(_onLink);
    _draft.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!mounted || !widget.keeper.online) return;
    final id = ++_refreshId;
    unawaited(_checkAccount(id));
    unawaited(_refreshProviders(id));
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.client.listThreads(limit: 30);
      if (!mounted || id != _refreshId) return;
      setState(() {
        _threads = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || id != _refreshId) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _pickImage() async {
    if (_picking || _creating || _chatOpen) return;
    FocusScope.of(context).unfocus();
    setState(() => _picking = true);
    try {
      final image = await _readImage(widget.pickImage);
      if (mounted && image != null) _image = image;
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_imageError(error))));
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _openChat(String threadId, String title, {
    bool resume = true,
    String? provider,
    String? prompt,
  }) async {
    if (!widget.keeper.online || _chatOpen || (resume && _creating) ||
        ModalRoute.of(context)?.isCurrent != true) return;
    FocusScope.of(context).unfocus();
    if (!resume && prompt != null && _image != null) {
      _drafts._current[threadId] = (text: prompt, choices: const <Capability>[], image: _image, model: null);
    }
    final route = MaterialPageRoute<void>(
        builder: (_) => ChatPage(
          client: widget.client,
          keeper: widget.keeper,
          threadId: threadId,
          title: title,
          cwd: widget.cwd,
          resume: resume,
          initialPrompt: resume ? null : prompt,
          pickImage: widget.pickImage,
          newChatModel: _model,
          newChatProvider: _chosenProvider,
          originalProvider: resume ? provider : _chosenProvider,
          drafts: _drafts,
        ),
    );
    _chatOpen = true;
    try {
      final result = Navigator.of(context).push(route);
      if (!resume && prompt != null && _draft.text.trim() == prompt) {
        setState(() => _image = null);
        _draft.clear();
      }
      await result;
      await route.completed;
    } finally {
      _chatOpen = false;
    }
    unawaited(_refresh());
  }

  Future<void> _newChat({String? prompt}) async {
    if (_creating || _chatOpen || !widget.keeper.online) return;
    setState(() => _creating = true);
    try {
      final id = await widget.client.startThread(widget.cwd, model: _model, provider: _chosenProvider);
      if (!mounted) return;
      await _openChat(id, 'Новый чат', resume: false, prompt: prompt);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Ошибка: $e')));
      }
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  void _selectTab(int index) {
    setState(() {
      _tab = index;
      if (index == 2 && widget.keeper.online) {
        _catalog ??= _loadCatalog();
      }
    });
  }

  Future<void> _projects() async {
    if (_chatOpen || _creating || ModalRoute.of(context)?.isCurrent != true) return;
    FocusScope.of(context).unfocus();
    final generation = _generation;
    ModalRoute<dynamic>? sheet;
    final thread = await showModalBottomSheet<Map<String, dynamic>>(
      context: context, isScrollControlled: true, useSafeArea: true,
      builder: (context) {
        sheet = ModalRoute.of(context);
        return ProjectList(threads: _threads, onOpen: (item) {
          if (sheet?.isCurrent == true) Navigator.pop(context, item);
        });
      },
    );
    await sheet?.completed;
    if (!mounted || generation != _generation || thread == null || thread['id'] is! String) return;
    await _openChat(thread['id'] as String, threadTitle(thread), provider: thread['modelProvider'] as String?);
  }

  Widget _history({bool recent = false}) {
    if (_loading) return const LinearProgressIndicator();
    if (_error != null) {
      return ListTile(
        title: const Text('Не удалось загрузить чаты'),
        subtitle: Text(_error!),
        trailing: IconButton(icon: const Icon(Icons.refresh),
            tooltip: 'Повторить', onPressed: _refresh),
      );
    }
    final q = _query.trim().toLowerCase();
    final rows = recent ? _threads.take(5).toList() : _threads.where((t) =>
        [threadTitle(t), t['preview'], t['cwd'], t['modelProvider'], t['model']]
          .whereType<String>().any((v) => v.toLowerCase().contains(q))).toList();
    if (rows.isEmpty) {
      return Text(_threads.isEmpty ? 'Чатов пока нет' : 'Ничего не найдено');
    }
    return ListView.builder(
      shrinkWrap: recent,
      physics: recent ? const NeverScrollableScrollPhysics() : null,
      itemCount: rows.length,
      itemBuilder: (_, index) {
        final t = rows[index];
        final details = [if (_drafts.hasDraft(t['id'] as String)) 'Черновик',
          t['modelProvider'], t['model'], t['cwd']]
            .whereType<String>().where((v) => v.isNotEmpty).join(' · ');
        return ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.chat_bubble_outline, color: _accent),
          title: Text(threadTitle(t), maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: details.isEmpty ? null : Text(details, maxLines: 2,
              overflow: TextOverflow.ellipsis),
          onTap: widget.keeper.online ? () => _openChat(t['id'] as String,
              threadTitle(t), provider: t['modelProvider'] as String?) : null,
        );
      },
    );
  }

  Widget _home() {
    final canStart = widget.keeper.online && !_creating && !_picking;
    final typography = Theme.of(context).textTheme;
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(bottom: 20),
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [_ink, _accent],
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(greetingByTime(), style: typography.headlineSmall?.copyWith(
                color: _white, fontWeight: FontWeight.w600,
              )),
              const SizedBox(height: 12),
              Material(
                color: _white,
                borderRadius: BorderRadius.circular(18),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(children: [
                    TextField(
                      controller: _draft,
                      readOnly: _creating,
                      minLines: 2,
                      maxLines: 6,
                      keyboardType: TextInputType.multiline,
                      decoration: const InputDecoration(
                        hintText: 'Спросите…',
                        border: InputBorder.none,
                        contentPadding: EdgeInsets.all(10),
                      ),
                    ),
                    if (_image case final image?)
                      Row(children: [
                        ImagePreview(image.bytes),
                        IconButton(tooltip: 'Удалить изображение', icon: const Icon(Icons.close),
                            onPressed: _creating || _picking ? null : () => setState(() => _image = null)),
                      ]),
                    Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                      IconButton(
                        tooltip: _image == null ? 'Прикрепить скриншот или фото' : 'Заменить изображение',
                        icon: const Icon(Icons.photo_outlined),
                        onPressed: _creating || _picking ? null : _pickImage,
                      ),
                      Flexible(
                        child: TextButton.icon(
                          onPressed: canStart ? () => _newChat() : null,
                          icon: const Icon(Icons.add),
                          label: const Text('Новый чат'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _draft,
                        builder: (context, value, child) {
                          final prompt = value.text.trim();
                          return IconButton.filled(
                            tooltip: 'Отправить',
                            onPressed: canStart && (prompt.isNotEmpty || _image != null)
                                ? () => _newChat(prompt: prompt) : null,
                            icon: _creating
                                ? const SizedBox.square(dimension: 20,
                                    child: CircularProgressIndicator(strokeWidth: 2))
                                : const Icon(Icons.arrow_upward),
                          );
                        },
                      ),
                    ]),
                  ]),
                ),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 14),
        Material(
          color: _white,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            ListTile(
              leading: const CircleAvatar(backgroundColor: _warm,
                  child: Icon(Icons.memory, color: _accent)),
              title: const Text('Модель для новых чатов'),
              subtitle: Text(_model == null ? 'По умолчанию на сервере'
                  : '${_chosenProvider ?? 'Сервер'} · $_model',
                  maxLines: 2, overflow: TextOverflow.ellipsis),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _selectTab(2),
            ),
            const Divider(height: 1, indent: 72),
            ListTile(
              leading: const CircleAvatar(backgroundColor: _panelWarm,
                  child: Icon(Icons.dns_outlined, color: _ink)),
              title: const Text('Мой сервер'),
              subtitle: Text(_lastMetrics == null || !widget.keeper.online ? widget.cwd
                  : 'Последний замер: $_lastMetrics', maxLines: 2, overflow: TextOverflow.ellipsis),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _selectTab(3),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: Text('Недавние чаты', style: typography.titleMedium)),
          TextButton(onPressed: () => _selectTab(1), child: const Text('Все')),
        ]),
        _history(recent: true),
      ],
    );
  }

  Widget _search(String hint, String value, ValueChanged<String> onChanged) =>
      TextFormField(
        key: ValueKey(hint), initialValue: value, onChanged: onChanged,
        decoration: InputDecoration(hintText: hint,
          prefixIcon: const Icon(Icons.search), filled: true, fillColor: _white,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
        ),
      );

  Future<void> _choose(String? model) async {
    final provider = _catalogProvider;
    if (model != null || _model != null) {
      final confirmed = await showDialog<bool>(context: context,
        builder: (context) => AlertDialog(
          title: const Text('Модель для новых чатов'),
          scrollable: true,
          content: Text(model == null ? 'Отменить выбор $_model и использовать модель сервера для новых чатов?' :
              '${provider ?? 'Сервер'} · $model\n\nСтоимость и доступность не проверены. '
              'Запросы могут быть платными. История старых чатов не переносится.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false),
                child: const Text('Отмена')),
            FilledButton(onPressed: () => Navigator.pop(context, true),
                child: const Text('Выбрать')),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    setState(() {
      _chosenProvider = model == null ? null : provider;
      _model = model;
      _tab = 0;
    });
  }

  void _switchCatalog(String? provider) {
    if (_catalogProvider == provider) return;
    setState(() {
      _catalogProvider = provider;
      _catalog = widget.keeper.online ? _loadCatalog() : null;
    });
  }

  Widget _models() => Column(children: [
    _search('Найти модель', _modelQuery, (v) => setState(() => _modelQuery = v)),
    SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
      for (final id in <String?>[..._providers, null]) ...[
        ChoiceChip(label: Text(id == 'fcc' ? 'FCC · снимок' : id ?? 'Сервер'),
          selected: _catalogProvider == id,
          onSelected: (_) => _switchCatalog(id)),
        const SizedBox(width: 6),
      ],
      FilterChip(label: const Text(':free'), selected: _onlyFree,
        onSelected: (v) => setState(() => _onlyFree = v)),
      const SizedBox(width: 6),
      FilterChip(selected: _onlyFavorites, label: const Text('Избранные'),
        onSelected: (v) => setState(() => _onlyFavorites = v)),
    ])),
    ListTile(
      title: const Text('По умолчанию на сервере'),
      subtitle: const Text('Выбор только для новых чатов до отключения'),
      selected: _model == null, onTap: () => _choose(null),
    ),
    Expanded(child: FutureBuilder<List<Map<String, dynamic>>>(
      future: _catalog,
      builder: (_, snapshot) {
        if (_catalog == null) return const Text('Нет связи с сервером');
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Text(_catalogProvider == 'fcc' ? 'Снимок FCC недоступен. Выберите другой каталог или обновите снимок на сервере.'
              : 'Каталог недоступен. Обновите список.');
        }
        final query = _modelQuery.trim().toLowerCase();
        final models = snapshot.requireData.where((m) =>
            (!_onlyFree || (m['model'] as String).endsWith(':free')) &&
            (!_onlyFavorites || _favorites.contains(_favoriteId(m['model'] as String))) &&
            '${m['displayName'] ?? ''} ${m['model']}'.toLowerCase().contains(query)).toList();
        if (models.isEmpty) return const Text('Нет подходящих моделей');
        return ListView.builder(
          itemCount: models.length,
          itemBuilder: (_, i) {
            final id = models[i]['model'] as String;
            final label = models[i]['displayName'] as String? ?? id;
            final key = _favoriteId(id);
            final favorite = _favorites.contains(key);
            final selected = id == _model && _catalogProvider == _chosenProvider;
            return ListTile(
              selected: selected,
              leading: Icon(selected ? Icons.check_circle : Icons.circle_outlined),
              title: Text(label), subtitle: label == id ? null : Text(id),
              onTap: () => _choose(id),
              trailing: IconButton(
                tooltip: favorite ? 'Убрать из избранного' : 'В избранное',
                icon: Icon(favorite ? Icons.star : Icons.star_border),
                onPressed: _favoritesReady ? () => _toggleFavorite(key) : null,
              ),
            );
          },
        );
      },
    )),
  ]);

  void _about() {
    final version = widget.client.appVersion == 'unknown'
        ? 'Версия не определена'
        : widget.client.appVersion;
    final build = widget.buildNumber.isEmpty ? '' : 'Сборка ${widget.buildNumber}';
    final details = ['AI Лоцман', version, if (build.isNotEmpty) build].join('\n');
    showAboutDialog(
      context: context,
      applicationName: 'AI Лоцман',
      applicationVersion: version,
      children: [
        if (build.isNotEmpty) Text(build),
        TextButton.icon(
          icon: const Icon(Icons.copy_outlined),
          label: const Text('Копировать версию'),
          onPressed: () async {
            var result = 'Версия скопирована';
            try {
              await Clipboard.setData(ClipboardData(text: details));
            } on Exception {
              result = 'Не удалось скопировать версию';
            }
            if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result)));
          },
        ),
      ],
    );
  }

  Widget _section() {
    switch (_tab) {
      case 1:
        return Column(children: [
          Row(children: [
            Expanded(child: _search('Название, превью, проект', _query, (v) => setState(() => _query = v))),
            IconButton(tooltip: 'Проекты', icon: const Icon(Icons.folder_open_outlined),
                onPressed: widget.keeper.online && !_loading ? _projects : null),
          ]),
          const SizedBox(height: 12),
          Expanded(child: _history()),
        ]);
      case 2:
        return _models();
      case 3:
        return ListView(children: [
          if (widget.keeper.online)
            ServerMetrics(widget.client, key: ValueKey((_generation, _metricsRefresh)),
                onSummary: (summary) => _lastMetrics = summary),
          ListTile(leading: const Icon(Icons.dns_outlined),
            title: const Text('Подключение'), subtitle: Text(widget.serverUrl)),
          ListTile(leading: const Icon(Icons.folder_outlined),
            title: const Text('Папка новых чатов'), subtitle: Text(widget.cwd)),
          ListTile(leading: const Icon(Icons.forum_outlined),
            title: const Text('Чаты в истории'),
            subtitle: Text(_loading || _error != null ? '—' : '${_threads.length}')),
        ]);
      case 4:
        return ListView(children: [
          ListTile(leading: const Icon(Icons.info_outline),
            title: const Text('О приложении'),
            onTap: _about),
          ListTile(leading: const Icon(Icons.logout),
            title: const Text('Отключиться'), onTap: widget.onDisconnect),
        ]);
      default:
        return _home();
    }
  }

  @override
  Widget build(BuildContext context) {
    final online = widget.keeper.online;
    return Scaffold(
      appBar: AppBar(
        centerTitle: false,
        leading: _tab == 0 ? const LocmanMark(size: 32) : null,
        titleSpacing: _tab == 0 ? 0 : null,
        title: Text(const ['AI Лоцман', 'История', 'Каталог', 'Сервер', 'Настройки'][_tab],
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700)),
        actions: [
          if (_tab == 1) IconButton(tooltip: 'Новый чат', icon: const Icon(Icons.add),
            onPressed: online && !_creating ? _newChat : null),
          TextButton.icon(
            onPressed: () => _selectTab(3),
            style: TextButton.styleFrom(foregroundColor: online ? _accent : _danger),
            icon: const Icon(Icons.circle, size: 9),
            label: Text(online ? 'Онлайн' : 'Нет связи'),
          ),
          IconButton(tooltip: 'Обновить', icon: const Icon(Icons.refresh),
            onPressed: !online ? null : () {
              if (_tab == 2) {
                setState(() { _catalog = _loadCatalog(); });
              } else {
                if (_tab == 3) _metricsRefresh++;
                unawaited(_refresh());
              }
            }),
        ],
      ),
      body: SafeArea(child: Column(children: [
        ConnectionBanner(widget.keeper),
        if (_needsProviderSetup && online && _tab == 0)
          ListTile(
            title: const Text('Сервер подключён, но доступ к модели не настроен'),
            trailing: IconButton(tooltip: 'Проверить доступ',
              onPressed: _refresh, icon: const Icon(Icons.refresh)),
          ),
        Expanded(child: Padding(padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
            child: _section())),
      ])),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab, onDestinationSelected: _selectTab,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Главная'),
          NavigationDestination(icon: Icon(Icons.forum_outlined), label: 'Чаты'),
          NavigationDestination(icon: Icon(Icons.memory), label: 'Модели'),
          NavigationDestination(icon: Icon(Icons.dns_outlined), label: 'Сервер'),
          NavigationDestination(icon: Icon(Icons.more_horiz), label: 'Ещё'),
        ],
      ),
    );
  }
}
