import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'codex_client.dart';

const _defaultUrl = 'wss://chat.example.com';
const _defaultCwd = '/root';

const _bg = Color(0xFF0D1117);
const _panel = Color(0xFF161B22);
const _accent = Color(0xFF2F81F7);
const _danger = Color(0xFFF85149);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AiLocmanApp());
}

class AiLocmanApp extends StatelessWidget {
  const AiLocmanApp({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = ThemeData.dark(useMaterial3: true);
    return MaterialApp(
      title: 'AI Лоцман',
      debugShowCheckedModeBanner: false,
      theme: theme.copyWith(
        scaffoldBackgroundColor: _bg,
        appBarTheme: const AppBarTheme(
          backgroundColor: _panel,
          foregroundColor: Colors.white,
        ),
        colorScheme: theme.colorScheme.copyWith(
          primary: _accent,
          surface: _panel,
        ),
      ),
      home: const RootPage(),
    );
  }
}

/// Корень: экран подключения или список сессий. Клиент один на приложение.
class RootPage extends StatefulWidget {
  const RootPage({super.key});

  @override
  State<RootPage> createState() => _RootPageState();
}

class _RootPageState extends State<RootPage> {
  final _client = CodexClient();
  bool _connected = false;
  bool _busy = false;

  final _urlCtrl = TextEditingController(text: _defaultUrl);
  final _tokenCtrl = TextEditingController();
  final _cwdCtrl = TextEditingController(text: _defaultCwd);

  @override
  void initState() {
    super.initState();
    _loadPrefs();
    _client.onDone.listen((_) {
      if (mounted && _connected) {
        setState(() => _connected = false);
        _snack('Соединение с сервером закрыто');
      }
    });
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
      await _client.connect(_urlCtrl.text.trim(), _tokenCtrl.text.trim());
      if (!mounted) return;
      setState(() {
        _connected = true;
        _busy = false;
      });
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
    unawaited(_client.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_connected) {
      return ThreadsPage(
        client: _client,
        cwd: _cwdCtrl.text.trim().isEmpty ? _defaultCwd : _cwdCtrl.text.trim(),
        onDisconnect: () async {
          await _client.close();
          if (mounted) setState(() => _connected = false);
        },
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('AI Лоцман')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Icon(Icons.smart_toy_outlined, size: 56, color: _accent),
          const SizedBox(height: 12),
          const Text(
            'Чат с Codex с телефона',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          const Text(
            'Подключение к вашему серверу (codex app-server)',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white60),
          ),
          const SizedBox(height: 24),
          TextField(
            controller: _urlCtrl,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'URL сервера',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _tokenCtrl,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Токен доступа',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _cwdCtrl,
            decoration: const InputDecoration(
              labelText: 'Рабочая папка на сервере',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _busy ? null : _connect,
            child: _busy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Подключиться'),
          ),
        ],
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

class ThreadsPage extends StatefulWidget {
  final CodexClient client;
  final String cwd;
  final VoidCallback onDisconnect;
  const ThreadsPage({
    super.key,
    required this.client,
    required this.cwd,
    required this.onDisconnect,
  });

  @override
  State createState() => _ThreadsPageState();
}

class _ThreadsPageState extends State<ThreadsPage> {
  List<Map<String, dynamic>> _threads = <Map<String, dynamic>>[];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.client.listThreads(limit: 30);
      if (!mounted) return;
      setState(() {
        _threads = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _newChat() async {
    try {
      final id = await widget.client.startThread(widget.cwd);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ChatPage(
            client: widget.client,
            threadId: id,
            title: 'Новый чат',
          ),
        ),
      );
      unawaited(_refresh());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Ошибка: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI Лоцман'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _refresh,
            tooltip: 'Обновить',
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            onPressed: widget.onDisconnect,
            tooltip: 'Отключиться',
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _newChat,
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text('Ошибка: $_error',
                        textAlign: TextAlign.center),
                  ),
                )
              : _threads.isEmpty
                  ? const Center(
                      child: Text('Сессий пока нет.\nНажмите + для нового чата.',
                          textAlign: TextAlign.center),
                    )
                  : ListView.builder(
                      itemCount: _threads.length,
                      itemBuilder: (context, i) {
                        final t = _threads[i];
                        final cwd = t['cwd'];
                        return ListTile(
                          leading: const Icon(Icons.chat_bubble_outline),
                          title: Text(
                            threadTitle(t),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            cwd is String ? cwd : '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () async {
                            await Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => ChatPage(
                                  client: widget.client,
                                  threadId: t['id'].toString(),
                                  title: threadTitle(t),
                                ),
                              ),
                            );
                            unawaited(_refresh());
                          },
                        );
                      },
                    ),
    );
  }
}

class _Entry {
  final String kind; // user | assistant | command | system
  final String itemId;
  String text;
  _Entry(this.kind, this.itemId, this.text);
}

class ChatPage extends StatefulWidget {
  final CodexClient client;
  final String threadId;
  final String title;
  const ChatPage({
    super.key,
    required this.client,
    required this.threadId,
    required this.title,
  });

  @override
  State createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _entries = <_Entry>[];
  final _byItem = <String, _Entry>{};
  StreamSubscription<Map<String, dynamic>>? _sub;
  StreamSubscription<ApprovalRequest>? _approvalSub;
  bool _turnActive = false;
  String? _turnId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _sub = widget.client.notifications.listen(_onNotification);
    _approvalSub = widget.client.approvals.listen(_onApproval);
    unawaited(_open());
  }

  Future<void> _open() async {
    try {
      await widget.client.resumeThread(widget.threadId);
      final thread = await widget.client.readThread(widget.threadId);
      if (!mounted) return;
      setState(() {
        _entries.clear();
        _byItem.clear();
        final turns = thread['turns'];
        if (turns is List) {
          for (final turn in turns) {
            if (turn is Map) _addTurnHistory(Map<String, dynamic>.from(turn));
          }
        }
      });
      _scrollDown();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  void _addTurnHistory(Map<String, dynamic> turn) {
    final items = turn['items'];
    if (items is! List) return;
    for (final raw in items) {
      if (raw is! Map) continue;
      _addItem(Map<String, dynamic>.from(raw), fromHistory: true);
    }
  }

  void _addItem(Map<String, dynamic> item, {bool fromHistory = false}) {
    final type = item['type'];
    final id = item['id']?.toString() ?? '';
    if (type == 'userMessage') {
      final content = item['content'];
      final buf = StringBuffer();
      if (content is List) {
        for (final c in content) {
          if (c is Map && c['text'] is String) buf.write(c['text']);
        }
      }
      final text = buf.toString();
      if (text.isNotEmpty) _put(_Entry('user', id, text));
    } else if (type == 'agentMessage') {
      final text = item['text'];
      if (text is String && text.isNotEmpty) {
        _put(_Entry('assistant', id, text));
      }
    } else if (type == 'commandExecution') {
      final parts = <String>[];
      final cmd = item['command'];
      if (cmd is List) parts.add('\$ ${cmd.join(' ')}');
      final out = item['aggregatedOutput'];
      if (out is String && out.trim().isNotEmpty) parts.add(out.trim());
      if (parts.isNotEmpty) _put(_Entry('command', id, parts.join('\n')));
    } else if (type == 'fileChange' && fromHistory) {
      _put(_Entry('system', id, 'Изменения файлов применены'));
    }
  }

  _Entry _put(_Entry e) {
    final existing = _byItem[e.itemId];
    if (existing != null && e.itemId.isNotEmpty) {
      existing.text = e.text;
      return existing;
    }
    _entries.add(e);
    if (e.itemId.isNotEmpty) _byItem[e.itemId] = e;
    return e;
  }

  _Entry _entryFor(String kind, String itemId) {
    final existing = _byItem[itemId];
    if (existing != null) return existing;
    final e = _Entry(kind, itemId, '');
    _entries.add(e);
    if (itemId.isNotEmpty) _byItem[itemId] = e;
    return e;
  }

  void _onNotification(Map<String, dynamic> msg) {
    final method = msg['method']?.toString() ?? '';
    final params = msg['params'] is Map
        ? Map<String, dynamic>.from(msg['params'] as Map)
        : <String, dynamic>{};
    final threadId = params['threadId'];
    if (threadId != null && threadId.toString() != widget.threadId) return;
    if (!mounted) return;
    setState(() {
      if (method == 'item/agentMessage/delta') {
        final itemId = params['itemId']?.toString() ?? '';
        final delta = params['delta'];
        if (delta is String) {
          _entryFor('assistant', itemId).text += delta;
        }
      } else if (method == 'item/plan/delta') {
        final itemId = params['itemId']?.toString() ?? '';
        final delta = params['delta'];
        if (delta is String) _entryFor('system', itemId).text += delta;
      } else if (method == 'item/started' || method == 'item/completed') {
        final item = params['item'];
        if (item is Map) {
          _addItem(Map<String, dynamic>.from(item),
              fromHistory: method == 'item/completed');
        }
      } else if (method == 'turn/started') {
        final turn = params['turn'];
        _turnId = turn is Map ? turn['id']?.toString() : null;
        _turnActive = true;
      } else if (method == 'turn/completed') {
        _turnActive = false;
        _turnId = null;
      }
    });
    _scrollDown();
  }

  Future<void> _onApproval(ApprovalRequest req) async {
    if (!mounted) return;
    final isPermissions = req.method.contains('permissions/requestApproval');
    final decision = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(isPermissions
            ? 'Запрос разрешений'
            : 'Подтвердить действие?'),
        content: SelectableText(req.describe()),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('decline'),
            child: const Text('Запретить', style: TextStyle(color: _danger)),
          ),
          if (!isPermissions)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('acceptForSession'),
              child: const Text('Для сессии'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('accept'),
            child: const Text('Разрешить'),
          ),
        ],
      ),
    );
    if (isPermissions) {
      // Ответ permissions-запроса: пустой профиль = ничего не разрешено.
      widget.client.reply(req.id, <String, dynamic>{
        'permissions': <String, dynamic>{},
        'scope': 'turn',
      });
    } else {
      widget.client.answerApproval(req, decision ?? 'decline');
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

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _turnActive) return;
    _input.clear();
    setState(() {
      _entries.add(_Entry('user', '', text));
      _turnActive = true;
    });
    _scrollDown();
    try {
      await widget.client.startTurn(widget.threadId, text);
    } catch (e) {
      if (!mounted) return;
      setState(() => _turnActive = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Ошибка: $e')));
    }
  }

  Future<void> _stop() async {
    final turnId = _turnId;
    if (turnId == null) return;
    try {
      await widget.client.interruptTurn(widget.threadId, turnId);
    } catch (_) {
      // turn/completed всё равно придёт или соединение закроется
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    unawaited(_sub?.cancel() ?? Future<void>.value());
    unawaited(_approvalSub?.cancel() ?? Future<void>.value());
    super.dispose();
  }

  Widget _bubble(_Entry e) {
    switch (e.kind) {
      case 'user':
        return Align(
          alignment: Alignment.centerRight,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _accent,
              borderRadius: BorderRadius.circular(14),
            ),
            child: SelectableText(e.text,
                style: const TextStyle(color: Colors.white)),
          ),
        );
      case 'command':
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 12),
          padding: const EdgeInsets.all(10),
          width: double.infinity,
          decoration: BoxDecoration(
            color: Colors.black45,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white12),
          ),
          child: SelectableText(
            e.text,
            style: const TextStyle(
                fontFamily: 'monospace', fontSize: 12, color: Colors.greenAccent),
          ),
        );
      case 'system':
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 16),
          child: SelectableText(
            e.text,
            style: const TextStyle(color: Colors.white54, fontSize: 13),
          ),
        );
      default:
        return Align(
          alignment: Alignment.centerLeft,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _panel,
              borderRadius: BorderRadius.circular(14),
            ),
            child: SelectableText(e.text),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title, overflow: TextOverflow.ellipsis)),
      body: Column(
        children: [
          if (_error != null)
            Container(
              width: double.infinity,
              color: _danger,
              padding: const EdgeInsets.all(10),
              child: Text('Ошибка открытия сессии: $_error'),
            ),
          Expanded(
            child: _entries.isEmpty
                ? const Center(
                    child: Text('Напишите сообщение Codex',
                        style: TextStyle(color: Colors.white54)),
                  )
                : ListView.builder(
                    controller: _scroll,
                    itemCount: _entries.length,
                    itemBuilder: (context, i) => _bubble(_entries[i]),
                  ),
          ),
          if (_turnActive)
            const Padding(
              padding: EdgeInsets.only(bottom: 4),
              child: LinearProgressIndicator(),
            ),
          SafeArea(
            top: false,
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: TextField(
                      controller: _input,
                      minLines: 1,
                      maxLines: 5,
                      decoration: const InputDecoration(
                        hintText: 'Сообщение…',
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                ),
                if (_turnActive)
                  IconButton(
                    icon: const Icon(Icons.stop_circle, color: _danger),
                    onPressed: _stop,
                    tooltip: 'Остановить',
                  )
                else
                  IconButton(
                    icon: const Icon(Icons.send, color: _accent),
                    onPressed: _send,
                    tooltip: 'Отправить',
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
