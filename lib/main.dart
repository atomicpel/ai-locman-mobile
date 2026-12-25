import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'chat_log.dart';
import 'codex_client.dart';
import 'connection_keeper.dart';
import 'server_metrics.dart';

part 'approval_sheet.dart';
part 'chat_spoiler.dart';
part 'chat_markdown.dart';
part 'home_page.dart';
part 'capability_picker.dart';

const _defaultUrl = 'wss://chat.example.com';
const _defaultCwd = '/root';

const _background = Color(0xFFF5F8FA);
const _white = Color(0xFFFFFFFF);
const _warm = Color(0xFFDBECEC);
const _panelWarm = Color(0xFFEAF1F5);
const _ink = Color(0xFF102B3A);
const _muted = Color(0xFF506572);
const _line = Color(0xFFD7E3E8);
const _accent = Color(0xFF006C68);
const _danger = Color(0xFFC0392B);

/// Цвета и размеры интерфейса
const _chatBackground = Color(0x0D0D0D);
const _chatAreaBackground = Color(0x1A1A1A);
const _drawerBackground = Color(0x1F1F1F);
const _buttonBackground = Color(0x2A2A2A);
const _primaryText = Color(0xECECEC);
const _secondaryText = Color(0x9A9A9A);
const _accentColor = Color(0x006C68);
const _inputHeight = 58.0;
const _fabSize = 24.0;
const _avatarRadius = 22.0;
const _headerHeight = 80.0;
const _bottomNavOvalHeight = 46.0;
const _bottomNavOvalWidth = 66.0;
const _messageMargin = 8.0;
const _listTileSpacing = 4.0;
const _chipSpacing = 8.0;
const _sourceIconSize = 20.0;

/// Коэффициент межстрочного интервала (1.5 как в ТЗ)
const _lineHeight = 1.5;

/// Иконки шагов сводки
const _stepReadIcon = 'book';
const _stepSearchIcon = 'globe';
const _stepThoughtIcon = 'gray_dot';

/// Текст подсказки поля ввода
const _inputPlaceholder = 'Спросите…';
const _voiceModeLabel = 'Голосовой режим';
const +chatAttachLabel = '+';

/// Текты кнопок действий с ответом
const _copyLabel = 'Копировать';
const _shareLabel = 'Поделиться';
const _readAloudLabel = 'Озвучить';
const _likeLabel = 'Нравится';
const _dislikeLabel = 'Не нравится';
const _repeatLabel = 'Повторить';

/// Текст о возможных ошибках
const _aiErrorText = 'ИИ может ошибаться';

/// Метки нижних вкладок (иконки без текста)
const _tabChatsIcon = 'chat';
const _tabProjectsIcon = 'folder';
const _tabCodeIcon = 'code';
const _tabArtifactsIcon = 'artifacts';
/// Границы скругления
const _borderRadius16 = BorderRadius.circular(16.0);
const _borderRadius20 = BorderRadius.circular(20.0);
const _borderRadius32 = BorderRadius.circular(32.0);
const _borderRadius50 = BorderRadius.circular(50.0);

/// Текстовые стили
const _textStyle17 = TextStyle(
  fontSize: 17,
  color: Color(0xECECEC),
  height: 1.5,
);
const _textStyleSecondary =
    TextStyle(fontSize: 12, color: Color(0x9A9A9A));
const _textStyleSmall = TextStyle(fontSize: 10, color: Color(0x9A9A9A));
const _textStyleLabel = TextStyle(fontSize: 20, color: Color(0xFF006C68));

/// Стили для шагов сводки
const _stepIconSize = 20.0;
const _stepTextFontSize = 14.0;
const _stepTextFontSizeSmall = 12.0;
const _stepLineThickness = 1.0;

/// Анимации
const _animationDuration = Duration(milliseconds: 200);
const _fadeInDuration = Duration(milliseconds: 150);

const _gitApprovalHint =
    'Если для запрошенной Git-операции нужны запись или сеть, запроси '
    'подтверждение конкретной команды через exec_command с '
    'sandbox_permissions=require_escalated. При отказе остановись.';
/// Шаг сводки работы ИИ
enum StepType { read, search, thought }

class ChatStep {
  final String id;
  final StepType type;
  final String title;
  final String status;
  ChatStep(this.id, this.type, this.title, this.status);
  Map<String, dynamic> toJson() => {
    "id": id,
    "type": type.toString().split(".").last,
    "title": title,
    "status": status,
  };
  factory ChatStep.fromJson(Map<String, dynamic> json) => ChatStep(
    json["id"],
    StepType.values.firstWhere(
      (e) => e.toString().split(".").last == json["type"],
      orElse: () => StepType.search,
    ),
    json["title"],
    json["status"],
  );
}

/// Детали шага (поиск, чтение и т.д.)
class StepDetails {
  final String query;
  final List<String>? results;
  StepDetails(this.query, this.results);
  Map<String, dynamic> toJson() => {"query": query, "results": results};
  factory StepDetails.fromJson(Map<String, dynamic> json) => StepDetails(
    json["query"],
    json["results"],
  );
}

class SearchResult {
  final String title;
  final String url;
  SearchResult(this.title, this.url);
  Map<String, dynamic> toJson() => {"title": title, "url": url};
  factory SearchResult.fromJson(Map<String, dynamic> json) => SearchResult(
    json["title"],
    json["url"],
  );
}

/// Сообщение в чате
enum MessageRole { user, assistant, system }

class ChatMessage {
  final MessageRole role;
  final String text;
  final String? timestamp;
  final List<String>? sources;
  final bool isLoading;
  final List<ChatStep>? steps;

  ChatMessage({
    required this.role,
    required this.text,
    this.timestamp,
    this.sources,
    this.isLoading = false,
    this.steps,
  });

  Map<String, dynamic> toJson() => {
    "role": role.toString().split(".").last,
    "text": text,
    "timestamp": timestamp,
    "sources": sources,
    "isLoading": isLoading,
    "steps": steps?.map((s) => s.toJson()).toList(),
  }

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    final roleStr = json["role"];
    final Role = MessageRole.values.firstWhere(
      (e) => e.toString().split(".").last == roleStr,
      orElse: () => MessageRole.user,
    );
    return ChatMessage(
      role: Role,
      text: json["text"],
      timestamp: json["timestamp"] as String?,
      sources: json["sources"] as List<String>?,
      isLoading: json["isLoading"] as bool? ?? false,
      steps: json["steps"] != null
          ? (json["steps"] as List).map((s) => ChatStep.fromJson(s)).toList()
          : null,
    );
}
/// Шаг сводки работы ИИ
enum StepType { read, search, thought }

class ChatStep {
  final String id;
  final StepType type;
  final String title;
  final String status;
  ChatStep(this.id, this.type, this.title, this.status);
  Map<String, dynamic> toJson() => {
    "id": id,
    "type": type.toString().split(".").last,
    "title": title,
    "status": status,
  };
  factory ChatStep.fromJson(Map<String, dynamic> json) => ChatStep(
    json["id"],
    StepType.values.firstWhere(
      (e) => e.toString().split(".").last == json["type"],
      orElse: () => StepType.search,
    ),
    json["title"],
    json["status"],
  );
}

/// Детали шага (поиск, чтение и т.д.)
class StepDetails {
  final String query;
  final List<String>? results;
  StepDetails(this.query, this.results);
  Map<String, dynamic> toJson() => {"query": query, "results": results};
  factory StepDetails.fromJson(Map<String, dynamic> json) => StepDetails(
    json["query"],
    json["results"],
  );
}
const _headingFont = 'sans-serif';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AiLocmanApp());
}

class AiLocmanApp extends StatelessWidget {
  const AiLocmanApp({super.key});

  @override
  Widget build(BuildContext context) {
    final base = ThemeData(useMaterial3: true, colorSchemeSeed: _accent);
    return MaterialApp(
      title: 'AI Лоцман',
      debugShowCheckedModeBanner: false,
      theme: base.copyWith(
        scaffoldBackgroundColor: _background,
        canvasColor: _background,
        appBarTheme: const AppBarTheme(
          backgroundColor: _background,
          foregroundColor: _ink,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: true,
        ),
        colorScheme: base.colorScheme.copyWith(
          primary: _accent,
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

class LocmanMark extends StatelessWidget {
  final double size;
  const LocmanMark({super.key, required this.size});

  @override
  Widget build(BuildContext context) =>
      Icon(Icons.explore, color: _accent, size: size);
}

String greetingByTime() {
  final hour = DateTime.now().hour;
  if (hour < 5) return 'Доброй ночи, Павел';
  if (hour < 12) return 'Доброе утро, Павел';
  if (hour < 18) return 'Добрый день, Павел';
  return 'Добрый вечер, Павел';
}

/// Пилюля с названием модели/сессии по центру шапки.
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
          const LocmanMark(size: 16),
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
              child: CircularProgressIndicator(strokeWidth: 2, color: _accent),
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
        borderSide: const BorderSide(color: _accent, width: 1.5),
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
            const Center(child: LocmanMark(size: 52)),
            const SizedBox(height: 16),
            const Text(
              'AI Лоцман',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: _headingFont,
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

class ChatPage extends StatefulWidget {
  final CodexClient client;
  final ConnectionKeeper keeper;
  final String threadId;
  final String? newChatModel;
  final String? newChatProvider;
  final String? originalProvider;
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
    this.newChatModel,
    this.newChatProvider,
    this.originalProvider,
    required this.title,
    this.cwd = _defaultCwd,
    this.resume = true,
  });

  @override
  State createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _input = TextEditingController();
  final _choices = <Capability>[];
  late String _skillCwd = widget.cwd;
  final _scroll = ScrollController();
  final _showDown = ValueNotifier(false);
  var _log = ChatLog();
  final _expandedReplies = <(int, bool)>{};
  late String _threadId = widget.threadId;
  late String? _provider = widget.originalProvider;
  late String _title = widget.title;

  /// В потоке уже есть (или могли появиться) сообщения. Пустой новый поток
  /// сервер на диск не пишет, поэтому thread/resume для него невозможен.
  late bool _persisted = widget.resume;
  late int _generation = widget.keeper.generation;
  bool _ready = false;
  bool _forking = false;
  bool _historyLoaded = false;
  int _openId = 0;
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
    _showDown.dispose();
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
    final request = ++_openId;
    final threadId = _threadId;
    bool current() => mounted && request == _openId && threadId == _threadId;
    setState(() {
      _ready = false;
      _error = null;
    });
    try {
      if (!_persisted) {
        final id = await widget.client.startThread(widget.cwd,
            model: widget.newChatModel, provider: widget.newChatProvider);
        if (!current()) return;
        setState(() {
          _threadId = id;
          _ready = true;
        });
        return;
      }
      // Reading history must not depend on obtaining an exclusive writer.
      final thread = await widget.client.readThread(threadId);
      if (!current()) return;
      final recorded = thread['modelProvider'];
      setState(() {
        _log.load(thread);
        _skillCwd = thread['cwd'] is String ? thread['cwd'] as String : widget.cwd;
        _historyLoaded = true;
        if (recorded is String && recorded.isNotEmpty) _provider ??= recorded;
      });
      _scrollDown();
      if (recorded is String && recorded != _provider) {
        throw const CodexRpcException('Провайдер истории изменился');
      }
      await widget.client.resumeThread(threadId, provider: _provider);
      if (current()) setState(() => _ready = true);
    } catch (e) {
      if (!current()) return;
      final message = e.toString();
      setState(() {
        _error = message.contains('active writer')
            ? 'Чат занят в другом сеансе. Закройте его там или продолжите в копии.'
            : message.contains('no longer configured')
                ? 'Провайдер ${_provider ?? ''} не настроен на сервере.'
                : message;
      });
    }
  }

  Future<void> _fork() async {
    if (_forking || !widget.keeper.online) return;
    final source = _threadId;
    final generation = _generation;
    bool current() => mounted && generation == _generation && source == _threadId;
    setState(() => _forking = true);
    try {
      final ids = await widget.client.listProviders();
      if (!current()) return;
      if (ids.isEmpty) throw const CodexRpcException('Нет доступных провайдеров');
      final provider = await showModalBottomSheet<String>(
        context: context,
        builder: (ctx) => SafeArea(child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('Провайдер для копии')),
          for (final id in ids) ListTile(
            title: Text(id),
            subtitle: id == _provider ? const Text('Исходный провайдер') : null,
            onTap: () => Navigator.pop(ctx, id),
          ),
        ])),
      );
      if (provider == null || !current()) return;
      final model = provider == widget.newChatProvider ? widget.newChatModel : null;
      final confirmed = await showDialog<bool>(context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Продолжить в копии?'),
          scrollable: true,
          content: Text('Исходный чат останется без изменений. История копии '
              'может быть передана провайдеру $provider. Модель: '
              '${model ?? 'определяется сервером'}. Возможна оплата запросов.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Отмена')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Создать копию')),
          ],
        ),
      );
      if (confirmed != true || !current() || !widget.keeper.online) return;
      final id = await widget.client.forkThread(source, provider, model: model);
      if (!current()) return;
      setState(() {
        _openId++;
        _threadId = id;
        _title = 'Копия · $_title';
        _provider = provider;
        _persisted = true;
        _historyLoaded = false;
        _ready = false;
        _error = null;
        _expandedReplies.clear();
        _log = ChatLog();
        _showDown.value = false;
      });
      try {
        final thread = await widget.client.readThread(id);
        if (!mounted || _threadId != id || generation != _generation) return;
        setState(() {
          _log.load(thread);
          _historyLoaded = true;
          _ready = true;
        });
        _scrollDown();
      } catch (e) {
        if (mounted && _threadId == id && generation == _generation) {
          setState(() => _error = 'Копия создана, но не загружена: $e');
        }
      }
    } catch (e) {
      if (current()) _snack('Не удалось создать копию: $e');
    } finally {
      if (mounted) setState(() => _forking = false);
    }
  }

  Future<void> _newChat() async {
    try {
      final id = await widget.client.startThread(widget.cwd,
            model: widget.newChatModel, provider: widget.newChatProvider);
      if (!mounted) return;
      setState(() {
        _openId++;
        _historyLoaded = false;
        _provider = widget.newChatProvider;
        _expandedReplies.clear();
        _log = ChatLog();
        _threadId = id;
        _choices.clear();
        _skillCwd = widget.cwd;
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
      if (!_scroll.hasClients || _scroll.position.extentAfter < 24) {
        _scrollDown();
      }
    }
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) unawaited(_goToLatest());
    });
  }

  Future<void> _goToLatest() async {
    final position = _scroll.position;
    if (MediaQuery.disableAnimationsOf(context)) {
      position.jumpTo(position.maxScrollExtent);
    } else {
      await position.animateTo(position.maxScrollExtent,
          duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    }
    for (var attempt = 0; attempt < 4; attempt++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_scroll.hasClients || _scroll.position != position ||
          position.isScrollingNotifier.value || position.extentAfter < 1) return;
      position.jumpTo(position.maxScrollExtent);
    }
  }

  void _updateDown(ScrollMetrics metrics, int depth) {
    if (depth == 0 && metrics.axis == Axis.vertical) {
      _showDown.value = metrics.extentAfter >= 24;
    }
  }

  Future<void> _sendText(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || _log.turnActive) return;
    if (!_ready || _forking || !widget.keeper.online) {
      _snack('Нет связи с чатом, сообщение не отправлено');
      return;
    }
    final log = _log;
    final clientId =
        'm-${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(1 << 32)}';
    final choices = _choices.toList();
    final message = [
      for (final choice in choices) choice.instruction,
      text,
      if (RegExp(r'push|пуш|github|гитхаб', caseSensitive: false).hasMatch(text))
        _gitApprovalHint,
    ].join('\n');
    if (_input.text.trim() == text) _input.clear();
    setState(() {
      _choices.clear();
      log.addLocalUser(message, clientId);
      _persisted = true;
    });
    _scrollDown();
    try {
      final turnId = await widget.client.startTurn(_threadId, message, clientId, choices: choices);
      if (mounted) setState(() => log.turnAccepted(turnId));
    } catch (e) {
      if (!mounted || !identical(log, _log)) return;
      if (!log.failLocalUser(clientId)) return;
      setState(() {});
      if (_input.text.isEmpty && _choices.isEmpty) {
        _input.text = text;
        _choices.addAll(choices);
      }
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

  Future<void> _pickCapabilities() async {
    final thread = _threadId;
    final selected = await showModalBottomSheet<List<Capability>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _CapabilityPicker(widget.client, _skillCwd, _choices),
    );
    if (!mounted || thread != _threadId || selected == null) return;
    setState(() => _choices..clear()..addAll(selected));
  }

  void _plusMenu() {
    showModalBottomSheet<void>(
      isScrollControlled: true,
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
              leading: const Icon(Icons.groups_outlined, color: _ink),
              title: const Text('Агенты и навыки'),
              onTap: () {
                Navigator.of(ctx).pop();
                unawaited(_pickCapabilities());
              },
            ),
            ListTile(
              leading: const Icon(Icons.cloud_upload_outlined, color: _ink),
              title: const Text('Push в GitHub'),
              subtitle: const Text('Подготовить сообщение'),
              onTap: () {
                Navigator.of(ctx).pop();
                final draft = _input.text.trimRight();
                _input.text = [
                  if (draft.isNotEmpty) draft,
                  'Проверь репозиторий, remote и ветку. Если цель неясна, уточни. '
                      'Отправь готовые коммиты текущей ветки в GitHub через git push '
                      'без force. Не добавляй файлы автоматически.',
                ].join('\n');
              },
            ),
            ListTile(
              leading: const Icon(Icons.folder_open_outlined, color: _ink),
              title: Text('Рабочая папка: $_skillCwd'),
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

  Widget _conversation() {
    return Stack(fit: StackFit.expand, children: [
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (event) {
          _updateDown(event.metrics, event.depth);
          return false;
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: (event) {
            _updateDown(event.metrics, event.depth);
            return false;
          },
          child: _messageList(),
        ),
      ),
      Positioned(right: 16, bottom: 12, child: ValueListenableBuilder<bool>(
        valueListenable: _showDown,
        builder: (context, visible, child) => visible
            ? FloatingActionButton.small(
                heroTag: null, tooltip: 'К последнему сообщению',
                backgroundColor: _accent, foregroundColor: _white,
                shape: const CircleBorder(), onPressed: _goToLatest,
                child: const Icon(Icons.arrow_downward_rounded),
              )
            : const SizedBox.shrink(),
      )),
    ]);
  }

  Widget _messageList() {
    final rows = _Reply.rows(_log);
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.symmetric(vertical: 12),
      itemCount: rows.length,
      itemBuilder: (context, i) {
        final row = rows[i];
        if (row is ChatEntry) return _bubble(row);
        void toggle((int, bool) key) => setState(() {
          if (!_expandedReplies.add(key)) _expandedReplies.remove(key);
        });
        return _ReplyCard(
          key: ValueKey('$_threadId:$i'), reply: row as _Reply, bubble: _bubble,
          workOpen: _expandedReplies.contains((i, false)),
          answerOpen: _expandedReplies.contains((i, true)),
          toggleWork: () => toggle((i, false)),
          toggleAnswer: () => toggle((i, true)),
        );
      },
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
            child: SelectableText(e.text.endsWith('\n$_gitApprovalHint')
                ? e.text.substring(0, e.text.length - _gitApprovalHint.length - 1) : e.text,
                style: const TextStyle(color: _ink, fontSize: 16)),
          ),
        );
      case EntryKind.agent:
        return ExpansionTile(
          key: PageStorageKey('$_threadId:${e.itemId}'),
          leading: const Icon(Icons.groups_outlined),
          title: Text(e.text),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: [_ChatMarkdown(e.output.isEmpty ? 'Подробностей пока нет' : e.output)],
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
          child: _ChatMarkdown(e.text),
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
            const LocmanMark(size: 44),
            const SizedBox(height: 16),
            const Text(
              'Чем могу помочь?',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: _headingFont,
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
                color: _hasText ? _accent : _line,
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
      appBar: AppBar(title: TitlePill(_title), actions: [
        if (_historyLoaded && widget.keeper.online)
          IconButton(icon: const Icon(Icons.copy_all_outlined),
              tooltip: 'Продолжить в копии',
              onPressed: _forking || (!_ready && _error == null) ? null : _fork),
      ]),
      body: Column(
        children: [
          ConnectionBanner(widget.keeper),
          if (_error != null && widget.keeper.online)
            Material(
              color: _danger,
              child: ListTile(
                title: Text('${_historyLoaded ? 'Только чтение' : 'Ошибка открытия чата'}: $_error',
                    maxLines: 4, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: _white)),
                trailing: TextButton(
                  onPressed: _forking ? null : () => unawaited(_open()),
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
          if ((_ready && _log.turnActive) || (!_ready && _error == null))
            const LinearProgressIndicator(
                color: _accent, backgroundColor: _line),
          Expanded(
            child: _log.entries.isEmpty
                ? (_ready ? _emptyState() : const SizedBox.shrink())
                : _conversation(),
          ),
          if (_ready && !_forking && _choices.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final choice in _choices)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: InputChip(
                      avatar: Icon(choice.agent ? Icons.person_outline : Icons.extension_outlined),
                      label: Text(choice.name),
                      onDeleted: () => setState(() => _choices.remove(choice)),
                    ),
                  ),
              ]),
            ),
          if (_ready && !_forking) _composer(),
          if (_error != null && _historyLoaded && widget.keeper.online)
            SafeArea(top: false, child: FilledButton.icon(
              onPressed: _forking ? null : _fork,
              icon: const Icon(Icons.copy_all_outlined),
              label: const Text('Продолжить в копии'),
            )),
        ],
      ),
    );
  }
}
