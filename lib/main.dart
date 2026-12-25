import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_log.dart';
import 'codex_client.dart';
import 'connection_keeper.dart';

part 'approval_sheet.dart';

// Дизайн — в стиле мобильного Claude (1.26.x):
// тёплый кремовый фон, коралловый акцент, серифные заголовки,
// боковая панель сессий, округлый композер снизу.
const _defaultUrl = 'wss://chat.example.com';
const _defaultCwd = '/root';

const _cream = Color(0xFFFAF8F2);
const _white = Color(0xFFFFFFFF);
const _warm = Color(0xFFF1EBDD);
const _panelWarm = Color(0xFFF3EFE6);
const _ink = Color(0xFF23201A);
const _muted = Color(0xFF8A8578);
const _line = Color(0xFFE7E1D3);
const _coral = Color(0xFFD97757);
const _danger = Color(0xFFC0392B);

const _serif = 'Georgia';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AiLocmanApp());
}

class AiLocmanApp extends StatelessWidget {
  const AiLocmanApp({super.key});

  @override
  Widget build(BuildContext context) {
    final base = ThemeData.light(useMaterial3: true);
    return MaterialApp(
      title: 'AI Лоцман',
      debugShowCheckedModeBanner: false,
      theme: base.copyWith(
        scaffoldBackgroundColor: _cream,
        canvasColor: _cream,
        appBarTheme: const AppBarTheme(
          backgroundColor: _cream,
          foregroundColor: _ink,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: true,
        ),
        colorScheme: base.colorScheme.copyWith(
          primary: _coral,
          onPrimary: _white,
          surface: _white,
          onSurface: _ink,
          error: _danger,
        ),
        textTheme: base.textTheme.apply(
          bodyColor: _ink,
          displayColor: _ink,
        ),
        dividerColor: _line,
      ),
      home: const RootPage(),
    );
  }
}

/// Звезда в стиле Claude: коралловый всполох из округлых лепестков.
class ClaudeStar extends StatelessWidget {
  final double size;
  const ClaudeStar({super.key, this.size = 40});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _ClaudeStarPainter()),
    );
  }
}

class _ClaudeStarPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final paint = Paint()..color = _coral;
    final petalWidth = size.width * 0.16;
    final petalLength = size.width * 0.50;
    final innerRadius = size.width * 0.07;
    for (var i = 0; i < 8; i++) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(i * math.pi / 4 + math.pi / 8);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(-petalWidth / 2, -petalLength, petalWidth,
            petalLength - innerRadius),
        Radius.circular(petalWidth / 2),
      );
      canvas.drawRRect(rect, paint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Приветствие по времени суток, как на домашнем экране Claude.
String greetingByTime() {
  final hour = DateTime.now().hour;
  if (hour < 5) return 'Доброй ночи, Павел';
  if (hour < 12) return 'Доброе утро, Павел';
  if (hour < 18) return 'Добрый день, Павел';
  return 'Добрый вечер, Павел';
}

/// Пилюля с названием модели/сессии по центру шапки (как в Claude).
class TitlePill extends StatelessWidget {
  final String label;
  const TitlePill(this.label, {super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: _white,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: _line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ClaudeStar(size: 16),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, color: _ink),
            ),
          ),
        ],
      ),
    );
  }
}

/// Полоса под шапкой, пока нет связи с сервером.
class ConnectionBanner extends StatelessWidget {
  final ConnectionKeeper keeper;
  const ConnectionBanner(this.keeper, {super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: keeper,
      builder: (context, _) {
        if (keeper.status != LinkStatus.reconnecting) {
          return const SizedBox.shrink();
        }
        return Material(
          color: _warm,
          child: ListTile(
            dense: true,
            leading: const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: _coral),
            ),
            title: const Text('Нет связи с сервером, переподключаюсь…'),
            subtitle: keeper.lastError == null
                ? null
                : Text(keeper.lastError!,
                    maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: TextButton(
              onPressed: keeper.retryNow,
              child: const Text('Сейчас'),
            ),
          ),
        );
      },
    );
  }
}

/// Корень: экран подключения или домашний экран чатов. Клиент один.
class RootPage extends StatefulWidget {
  const RootPage({super.key});

  @override
  State createState() => _RootPageState();
}

class _RootPageState extends State<RootPage> with WidgetsBindingObserver {
  final _client = CodexClient();
  late final _keeper = ConnectionKeeper(_client);
  late final StreamSubscription<void> _approvalSub;
  bool _showingApproval = false;
  bool _busy = false;

  final _urlCtrl = TextEditingController(text: _defaultUrl);
  final _tokenCtrl = TextEditingController();
  final _cwdCtrl = TextEditingController(text: _defaultCwd);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadPrefs());
    _keeper.addListener(_onLink);
    _approvalSub = _client.approvalsChanged
        .listen((_) => unawaited(_showApprovals()));
  }

  void _onLink() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _keeper.retryNow();
  }

  /// Запросы показываются поверх любого экрана, по одному.
  Future<void> _showApprovals() async {
    if (_showingApproval) return;
    _showingApproval = true;
    try {
      while (mounted && _client.pendingApprovals.isNotEmpty) {
        final req = _client.pendingApprovals.first;
        final answer = await showModalBottomSheet<_ApprovalAnswer>(
          context: context,
          isScrollControlled: true,
          isDismissible: false,
          enableDrag: false,
          useSafeArea: true,
          backgroundColor: _white,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          builder: (_) => ApprovalSheet(client: _client, request: req),
        );
        _client.answerApproval(
          req,
          answer?.decision ?? ApprovalDecision.decline,
          answers: answer?.answers ?? const <String, String>{},
        );
      }
    } finally {
      _showingApproval = false;
    }
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _urlCtrl.text = prefs.getString('url') ?? _defaultUrl;
      _tokenCtrl.text = prefs.getString('token') ?? '';
      _cwdCtrl.text = prefs.getString('cwd') ?? _defaultCwd;
    });
  }

  Future<void> _savePrefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('url', _urlCtrl.text.trim());
    await prefs.setString('token', _tokenCtrl.text.trim());
    await prefs.setString('cwd', _cwdCtrl.text.trim());
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _connect() async {
    setState(() => _busy = true);
    try {
      await _savePrefs();
      await _keeper.connect(_urlCtrl.text.trim(), _tokenCtrl.text.trim());
      if (!mounted) return;
      setState(() => _busy = false);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _snack('Не удалось подключиться: $e');
    }
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    _cwdCtrl.dispose();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_approvalSub.cancel());
    _keeper.removeListener(_onLink);
    _keeper.dispose();
    unawaited(_client.close());
    super.dispose();
  }

  InputDecoration _field(String label) {
    return InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: _muted),
      filled: true,
      fillColor: _white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _coral, width: 1.5),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_keeper.status != LinkStatus.offline) {
      return HomePage(
        client: _client,
        keeper: _keeper,
        cwd: _cwdCtrl.text.trim().isEmpty ? _defaultCwd : _cwdCtrl.text.trim(),
        serverUrl: _urlCtrl.text.trim(),
        onDisconnect: () => unawaited(_keeper.disconnect()),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
          children: [
            const Center(child: ClaudeStar(size: 52)),
            const SizedBox(height: 16),
            const Text(
              'AI Лоцман',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: _serif,
                fontSize: 32,
                color: _ink,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Чат с Codex с вашего сервера',
              textAlign: TextAlign.center,
              style: TextStyle(color: _muted, fontSize: 15),
            ),
            const SizedBox(height: 36),
            TextField(
              controller: _urlCtrl,
              keyboardType: TextInputType.url,
              decoration: _field('URL сервера'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _tokenCtrl,
              obscureText: true,
              decoration: _field('Токен доступа'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _cwdCtrl,
              decoration: _field('Рабочая папка на сервере'),
            ),
            const SizedBox(height: 24),
            SizedBox(
              height: 52,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: _ink,
                  foregroundColor: _white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                onPressed: _busy ? null : _connect,
                child: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: _white),
                      )
                    : const Text('Подключиться',
                        style: TextStyle(fontSize: 16)),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Токен хранится только на этом телефоне',
              textAlign: TextAlign.center,
              style: TextStyle(color: _muted, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}

String threadTitle(Map<String, dynamic> t) {
  final name = t['name'];
  if (name is String && name.trim().isNotEmpty) return name;
  final preview = t['preview'];
  if (preview is String && preview.trim().isNotEmpty) {
    final oneLine = preview.replaceAll('\n', ' ').trim();
    if (oneLine.length > 60) return '${oneLine.substring(0, 60)}…';
    return oneLine;
  }
  return 'Сессия ${t['id'] ?? ''}';
}

/// Домашний экран в стиле Claude: приветствие + боковая панель сессий.
class HomePage extends StatefulWidget {
  final CodexClient client;
  final ConnectionKeeper keeper;
  final String cwd;
  final String serverUrl;
  final VoidCallback onDisconnect;
  const HomePage({
    super.key,
    required this.client,
    required this.keeper,
    required this.cwd,
    required this.serverUrl,
    required this.onDisconnect,
  });

  @override
  State createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  List<Map<String, dynamic>> _threads = <Map<String, dynamic>>[];
  bool _loading = true;
  String? _error;
  String _query = '';
  bool _needsProviderSetup = false;
  int _refreshId = 0;
  bool _creating = false;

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
    unawaited(_refresh());
  }

  void _onLink() {
    if (widget.keeper.generation == _generation) return;
    _generation = widget.keeper.generation;
    unawaited(_refresh());
  }

  @override
  void dispose() {
    widget.keeper.removeListener(_onLink);
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!mounted || !widget.keeper.online) return;
    final id = ++_refreshId;
    unawaited(_checkAccount(id));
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

  Future<void> _openChat(String threadId, String title, {bool resume = true}) async {
    _scaffoldKey.currentState?.closeDrawer();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatPage(
          client: widget.client,
          keeper: widget.keeper,
          threadId: threadId,
          title: title,
          cwd: widget.cwd,
          resume: resume,
        ),
      ),
    );
    unawaited(_refresh());
  }

  Future<void> _newChat() async {
    if (_creating || !widget.keeper.online) return;
    _creating = true;
    try {
      final id = await widget.client.startThread(widget.cwd);
      if (!mounted) return;
      await _openChat(id, 'Новый чат', resume: false);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Ошибка: $e')));
      }
    } finally {
      _creating = false;
    }
  }

  List<Map<String, dynamic>> get _filtered {
    if (_query.trim().isEmpty) return _threads;
    final q = _query.trim().toLowerCase();
    return _threads
        .where((t) => threadTitle(t).toLowerCase().contains(q))
        .toList();
  }

  Widget _drawer() {
    return Drawer(
      backgroundColor: _white,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 8),
              child: Row(
                children: [
                  ClaudeStar(size: 22),
                  SizedBox(width: 10),
                  Text(
                    'AI Лоцман',
                    style: TextStyle(
                      fontFamily: _serif,
                      fontSize: 22,
                      color: _ink,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(7),
                  decoration: const BoxDecoration(
                    color: _coral,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.edit_outlined,
                      size: 16, color: _white),
                ),
                title: const Text('Новый чат',
                    style: TextStyle(color: _ink, fontSize: 16)),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                onTap: _newChat,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: TextField(
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  hintText: 'Поиск чатов',
                  hintStyle: const TextStyle(color: _muted),
                  prefixIcon:
                      const Icon(Icons.search, color: _muted, size: 20),
                  filled: true,
                  fillColor: _panelWarm,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 14, 20, 6),
              child: Text(
                'НЕДАВНИЕ',
                style: TextStyle(
                    color: _muted, fontSize: 12, letterSpacing: 1.2),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(
                          color: _coral, strokeWidth: 2))
                  : _error != null
                      ? Padding(
                          padding: const EdgeInsets.all(20),
                          child: Text('Ошибка: $_error',
                              style: const TextStyle(color: _danger)),
                        )
                      : _filtered.isEmpty
                          ? const Padding(
                              padding: EdgeInsets.all(20),
                              child: Text('Чатов пока нет',
                                  style: TextStyle(color: _muted)),
                            )
                          : ListView.builder(
                              itemCount: _filtered.length,
                              itemBuilder: (context, i) {
                                final t = _filtered[i];
                                final cwd = t['cwd'];
                                return ListTile(
                                  title: Text(
                                    threadTitle(t),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: _ink),
                                  ),
                                  subtitle: Text(
                                    cwd is String ? cwd : '',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: _muted),
                                  ),
                                  onTap: () => _openChat(
                                      t['id'].toString(), threadTitle(t)),
                                );
                              },
                            ),
            ),
            const Divider(color: _line, height: 1),
            ListTile(
              leading: const Icon(Icons.refresh, color: _muted),
              title: const Text('Обновить список',
                  style: TextStyle(color: _ink)),
              onTap: _refresh,
            ),
            ListTile(
              leading: const Icon(Icons.logout, color: _muted),
              title: Text(widget.serverUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _muted, fontSize: 13)),
              onTap: widget.onDisconnect,
            ),
          ],
        ),
      ),
    );
  }

  Widget _suggestion(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: _white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: _coral),
            const SizedBox(width: 8),
            Text(label, style: const TextStyle(color: _ink)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      drawer: _drawer(),
      appBar: AppBar(
        title: const TitlePill('Codex'),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined, color: _ink),
            onPressed: _newChat,
            tooltip: 'Новый чат',
          ),
        ],
      ),
      body: Column(children: [
        ConnectionBanner(widget.keeper),
        Expanded(child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 64, 24, 24),
        children: [
          if (_needsProviderSetup && widget.keeper.online)
            Card(
              child: ListTile(
                title: const Text('Сервер подключён, но доступ к модели не настроен'),
                subtitle: const SelectableText(
                    'Проверьте провайдера и API-ключ на сервере. Токен приложения менять не нужно.'),
                onTap: _refresh,
                trailing: IconButton(
                  tooltip: 'Проверить доступ',
                  icon: const Icon(Icons.refresh),
                  onPressed: _refresh,
                ),
              ),
            ),
          const Center(child: ClaudeStar(size: 48)),
          const SizedBox(height: 20),
          Text(
            greetingByTime(),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: _serif,
              fontSize: 32,
              color: _ink,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Чем могу помочь?',
            textAlign: TextAlign.center,
            style: TextStyle(color: _muted, fontSize: 16),
          ),
          const SizedBox(height: 32),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              _suggestion(Icons.edit_outlined, 'Новый чат', _newChat),
              _suggestion(Icons.folder_open_outlined, widget.cwd, () {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text('Рабочая папка: ${widget.cwd}')));
              }),
              _suggestion(Icons.history, 'Недавние чаты', () {
                _scaffoldKey.currentState?.openDrawer();
              }),
            ],
          ),
        ],
      )),
      ]),
    );
  }
}

class ChatPage extends StatefulWidget {
  final CodexClient client;
  final ConnectionKeeper keeper;
  final String threadId;
  final String title;
  final String cwd;
  /// true — поток уже существовал, надо thread/resume перед открытием.
  /// false — поток только что создан thread/start, resume не нужен (сервер
  /// возвращает -32600 «no rollout found for thread id»).
  final bool resume;
  const ChatPage({
    super.key,
    required this.client,
    required this.keeper,
    required this.threadId,
    required this.title,
    this.cwd = _defaultCwd,
    this.resume = true,
  });

  @override
  State createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  var _log = ChatLog();
  late String _threadId = widget.threadId;
  late String _title = widget.title;

  /// В потоке уже есть (или могли появиться) сообщения. Пустой новый поток
  /// сервер на диск не пишет, поэтому thread/resume для него невозможен.
  late bool _persisted = widget.resume;
  late int _generation = widget.keeper.generation;
  bool _ready = false;
  bool _hasText = false;
  String? _error;
  StreamSubscription<Map<String, dynamic>>? _notifSub;

  @override
  void initState() {
    super.initState();
    _input.addListener(() {
      final has = _input.text.trim().isNotEmpty;
      if (has != _hasText && mounted) setState(() => _hasText = has);
    });
    _notifSub = widget.client.notifications.listen(_onNotification);
    widget.keeper.addListener(_onLink);
    if (_persisted) {
      unawaited(_open());
    } else {
      _ready = true;
    }
  }

  @override
  void dispose() {
    widget.keeper.removeListener(_onLink);
    unawaited(_notifSub?.cancel());
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onLink() {
    if (!mounted) return;
    setState(() {});
    if (widget.keeper.generation == _generation) return;
    _generation = widget.keeper.generation;
    unawaited(_open());
  }

  /// Загружает чат: при открытии и заново после каждого переподключения.
  Future<void> _open() async {
    final generation = _generation;
    setState(() {
      _ready = false;
      _error = null;
    });
    try {
      if (!_persisted) {
        final id = await widget.client.startThread(widget.cwd);
        if (!mounted || generation != _generation) return;
        setState(() {
          _threadId = id;
          _ready = true;
        });
        return;
      }
      final threadId = _threadId;
      await widget.client.resumeThread(threadId);
      if (!mounted || generation != _generation || threadId != _threadId) return;
      final thread = await widget.client.readThread(threadId);
      if (!mounted || generation != _generation || threadId != _threadId) {
        return;
      }
      setState(() {
        _log.load(thread);
        _ready = true;
      });
      _scrollDown();
    } catch (e) {
      if (mounted && generation == _generation) {
        setState(() => _error = e.toString());
      }
    }
  }

  Future<void> _newChat() async {
    try {
      final id = await widget.client.startThread(widget.cwd);
      if (!mounted) return;
      setState(() {
        _log = ChatLog();
        _threadId = id;
        _title = 'Новый чат';
        _persisted = false;
        _ready = true;
        _error = null;
      });
    } catch (e) {
      _snack('Ошибка: $e');
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(text)));
  }

  void _onNotification(Map<String, dynamic> msg) {
    final params = msg['params'];
    if (!mounted || params is! Map) return;
    if (params['threadId']?.toString() != _threadId) return;
    if (_log.apply(
        msg['method'].toString(), Map<String, dynamic>.from(params))) {
      setState(() {});
      _scrollDown();
    }
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _sendText(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || _log.turnActive) return;
    if (!_ready || !widget.keeper.online) {
      _snack('Нет связи с чатом, сообщение не отправлено');
      return;
    }
    final log = _log;
    final clientId =
        'm-${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(1 << 32)}';
    if (_input.text.trim() == text) _input.clear();
    setState(() {
      log.addLocalUser(text, clientId);
      _persisted = true;
    });
    _scrollDown();
    try {
      final turnId = await widget.client.startTurn(_threadId, text, clientId);
      if (mounted) setState(() => log.turnAccepted(turnId));
    } catch (e) {
      if (!mounted || !identical(log, _log)) return;
      if (!log.failLocalUser(clientId)) return;
      setState(() {});
      if (_input.text.isEmpty) _input.text = text;
      _snack('Ошибка: $e');
    }
  }

  Future<void> _send() => _sendText(_input.text);

  Future<void> _stop() async {
    final turnId = _log.turnId;
    if (turnId == null) return;
    try {
      await widget.client.interruptTurn(_threadId, turnId);
    } catch (e) {
      _snack('Не удалось остановить: $e');
    }
  }

  void _plusMenu() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: _white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.folder_open_outlined, color: _ink),
              title: Text('Рабочая папка: ${widget.cwd}'),
              onTap: () => Navigator.of(ctx).pop(),
            ),
            ListTile(
              leading: const Icon(Icons.add_circle_outline, color: _ink),
              title: const Text('Новый чат'),
              onTap: () {
                Navigator.of(ctx).pop();
                unawaited(_newChat());
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _bubble(ChatEntry e) {
    switch (e.kind) {
      case EntryKind.user:
        return Align(
          alignment: Alignment.centerRight,
          child: Container(
            margin: const EdgeInsets.fromLTRB(48, 6, 16, 6),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: _warm,
              borderRadius: BorderRadius.circular(20),
            ),
            child: SelectableText(e.text,
                style: const TextStyle(color: _ink, fontSize: 16)),
          ),
        );
      case EntryKind.command:
        return Container(
          margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
          padding: const EdgeInsets.all(12),
          width: double.infinity,
          decoration: BoxDecoration(
            color: _panelWarm,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _line),
          ),
          child: SelectableText(
            e.display,
            style: const TextStyle(
                fontFamily: 'monospace', fontSize: 12.5, color: _ink),
          ),
        );
      case EntryKind.system:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 20),
          child: SelectableText(
            e.text,
            style: const TextStyle(color: _muted, fontSize: 14),
          ),
        );
      case EntryKind.error:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 20),
          child: SelectableText(
            e.text,
            style: const TextStyle(color: _danger, fontSize: 14),
          ),
        );
      case EntryKind.assistant:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 20),
          child: SelectableText(
            e.text,
            style: const TextStyle(color: _ink, fontSize: 16, height: 1.45),
          ),
        );
    }
  }

  Widget _emptyState() {
    Widget chip(String label) {
      return InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () => _sendText(label),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: _white,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: _line),
          ),
          child: Text(label, style: const TextStyle(color: _ink)),
        ),
      );
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ClaudeStar(size: 44),
            const SizedBox(height: 16),
            const Text(
              'Чем могу помочь?',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: _serif,
                fontSize: 30,
                color: _ink,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Рабочая папка: ${widget.cwd}',
              style: const TextStyle(color: _muted),
            ),
            const SizedBox(height: 24),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                chip('Что в папке old?'),
                chip('Статус git'),
                chip('Изучи проект и предложи план'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Кнопка действия в компоузере: таргет минимум 48×48 (Android),
  /// ripple/pressed feedback через InkWell, подписка через Tooltip.
  Widget _actionButton({
    required VoidCallback? onTap,
    required IconData icon,
    required Color color,
    required String tooltip,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Container(
          width: 48,
          height: 48,
          margin: const EdgeInsets.only(right: 4, bottom: 2),
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 18, color: _white),
        ),
      ),
    );
  }

  Widget _composer() {
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 6, 12, 12),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: _white,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: _line),
          boxShadow: const [
            BoxShadow(
              color: Color(0x14000000),
              blurRadius: 12,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              icon: const Icon(Icons.add, color: _muted),
              onPressed: _plusMenu,
              tooltip: 'Ещё',
            ),
            Expanded(
              child: TextField(
                controller: _input,
                minLines: 1,
                maxLines: 5,
                decoration: const InputDecoration(
                  hintText: 'Сообщение Codex',
                  hintStyle: TextStyle(color: _muted),
                  border: InputBorder.none,
                  filled: false,
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                ),
                onSubmitted: (_) => _send(),
              ),
            ),
            if (_log.turnActive)
              _actionButton(
                onTap: _stop,
                icon: Icons.stop,
                color: _ink,
                tooltip: 'Остановить генерацию',
              )
            else
              _actionButton(
                onTap: _hasText ? _send : null,
                icon: Icons.arrow_upward,
                color: _hasText ? _coral : _line,
                tooltip: 'Отправить',
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: TitlePill(_title)),
      body: Column(
        children: [
          ConnectionBanner(widget.keeper),
          if (_error != null && widget.keeper.online)
            Material(
              color: _danger,
              child: ListTile(
                title: Text('Ошибка открытия чата: $_error',
                    style: const TextStyle(color: _white)),
                trailing: TextButton(
                  onPressed: () => unawaited(_open()),
                  child: const Text('Повторить',
                      style: TextStyle(color: _white)),
                ),
              ),
            ),
          if (_log.notice != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child:
                  Text(_log.notice!, style: const TextStyle(color: _muted)),
            ),
          if (_log.turnActive || (!_ready && _error == null))
            const LinearProgressIndicator(
                color: _coral, backgroundColor: _line),
          Expanded(
            child: _log.entries.isEmpty
                ? (_ready ? _emptyState() : const SizedBox.shrink())
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.only(top: 12, bottom: 12),
                    itemCount: _log.entries.length,
                    itemBuilder: (context, i) => _bubble(_log.entries[i]),
                  ),
          ),
          _composer(),
        ],
      ),
    );
  }
}
