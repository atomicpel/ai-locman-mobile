import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:image_picker/image_picker.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'chat_handoff.dart';
import 'chat_log.dart';
import 'chat_search.dart';
import 'codex_client.dart';
import 'connection_keeper.dart';
import 'image_preview.dart';
import 'project_files.dart';
import 'project_list.dart';
import 'server_metrics.dart';
import 'turn_model_picker.dart';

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

const _headingFont = 'sans-serif';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  var appVersion = 'unknown';
  var buildNumber = '';
  try {
    final package = await PackageInfo.fromPlatform();
    if (package.version.isNotEmpty) appVersion = package.version;
    buildNumber = package.buildNumber;
  } on Exception catch (error) {
    debugPrint('Не удалось прочитать версию приложения: $error');
  }
  runApp(AiLocmanApp(appVersion: appVersion, buildNumber: buildNumber));
}

class AiLocmanApp extends StatelessWidget {
  final String appVersion;
  final String buildNumber;
  const AiLocmanApp({super.key, required this.appVersion, this.buildNumber = ''});

  @override
  Widget build(BuildContext context) {
    final base = ThemeData(useMaterial3: true, colorSchemeSeed: _accent);
    return MaterialApp(
      title: 'AI Лоцман',
      locale: const Locale('ru'),
      supportedLocales: const [Locale('ru')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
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
      home: RootPage(appVersion: appVersion, buildNumber: buildNumber),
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
  final String appVersion;
  final String buildNumber;
  const RootPage({super.key, required this.appVersion, required this.buildNumber});

  @override
  State createState() => _RootPageState();
}

class _RootPageState extends State<RootPage> with WidgetsBindingObserver {
  late final _client = CodexClient(appVersion: widget.appVersion);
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
          automatic: answer?.automatic ?? false,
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
        buildNumber: widget.buildNumber,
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

typedef _Attachment = ({Uint8List bytes, String mime});
typedef _Draft = ({String text, List<Capability> choices, _Attachment? image, String? model});

Future<XFile?> _gallery() => ImagePicker().pickImage(
    source: ImageSource.gallery, maxWidth: 2048, maxHeight: 4096,
    imageQuality: 92, requestFullMetadata: false);

Future<_Attachment?> _readImage(Future<XFile?> Function() pickImage) async {
  final file = await pickImage();
  if (file == null) return null;
  const limit = 4 * 1024 * 1024;
  if (await file.length() > limit) {
    throw const FormatException('Изображение больше 4 МБ. Обрежьте снимок и повторите.');
  }
  final bytes = await file.readAsBytes();
  final mime = switch (bytes) {
    [137, 80, 78, 71, 13, 10, 26, 10, ...] => 'image/png',
    [255, 216, 255, ...] => 'image/jpeg',
    [82, 73, 70, 70, _, _, _, _, 87, 69, 66, 80, ...] => 'image/webp',
    _ => throw const FormatException('Выберите снимок PNG, JPEG или WebP'),
  };
  return (bytes: bytes, mime: mime);
}

String _imageError(Exception error) => error is FormatException
    ? error.message : 'Не удалось открыть изображение. Попробуйте ещё раз.';

class ChatDrafts {
  final _current = <String, _Draft>{};
  final _pending = <String, List<_Draft>>{};

  bool hasDraft(String thread) => _current.containsKey(thread) || _pending.containsKey(thread);

  void _keep(String thread, _Draft draft) {
    (_pending[thread] ??= []).add(draft);
  }
}

class ChatPage extends StatefulWidget {
  final CodexClient client;
  final ConnectionKeeper keeper;
  final String threadId;
  final String? newChatModel;
  final String? newChatProvider;
  final String? originalProvider;
  final String? initialPrompt;
  final ChatDrafts? drafts;
  final Future<XFile?> Function() pickImage;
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
    this.initialPrompt,
    this.drafts,
    this.pickImage = _gallery,
    required this.title,
    this.cwd = _defaultCwd,
    this.resume = true,
  });

  @override
  State createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _input = TextEditingController();
  late final _drafts = widget.drafts ?? ChatDrafts();
  final _choices = <Capability>[];
  _Attachment? _image;
  bool _picking = false;
  bool get _canSend => _hasText || _image != null;
  String? _pendingModel;
  String? _lastReroute;
  late String? _lastModel = widget.client.threadModel(widget.threadId) ??
      (widget.resume ? null : widget.newChatModel);
  bool get _draftEmpty => _input.text.isEmpty && _choices.isEmpty && _image == null && _pendingModel == null;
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
  late int _generation;
  bool _ready = false;
  bool _forking = false;
  String _handoff = '';
  Timer? _compactTimeout;

  void _refreshHandoff() {
    _handoff = _log.nearLimit ? buildHandoff(_log.entries) : '';
  }
  bool _historyLoaded = false;
  int _openId = 0;
  bool _hasText = false;
  String? _error;
  StreamSubscription<Map<String, dynamic>>? _notifSub;

  _Draft get _draft => (text: _input.text, choices: _choices.toList(), image: _image, model: _pendingModel);

  void _saveDraft() {
    if (_draftEmpty) {
      _drafts._current.remove(_threadId);
    } else {
      _drafts._current[_threadId] = _draft;
    }
  }

  void _restoreDraft(_Draft? draft) {
    _pendingModel = draft?.model;
    _image = draft?.image;
    _choices.clear();
    if (draft != null) _choices.addAll(draft.choices);
    final text = draft?.text ?? '';
    _input.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
    _hasText = text.trim().isNotEmpty;
  }

  void _switchThread(String next) {
    _compactTimeout?.cancel();
    _lastReroute = null;
    _handoff = '';
    _saveDraft();
    _lastModel = widget.client.threadModel(next);
    _threadId = next;
    _restoreDraft(_drafts._current.remove(next));
  }

  void _recoverDraft() {
    final pending = _drafts._pending[_threadId];
    if (pending == null || pending.isEmpty) return;
    setState(() {
      final recovered = pending.removeAt(0);
    if (!_draftEmpty) pending.add(_draft);
      if (pending.isEmpty) _drafts._pending.remove(_threadId);
      _restoreDraft(recovered);
    });
  }

  @override
  void initState() {
    super.initState();
    _restoreDraft(_drafts._current.remove(_threadId));
    _input.addListener(() {
      final has = _input.text.trim().isNotEmpty;
      if (has != _hasText && mounted) setState(() => _hasText = has);
    });
    _notifSub = widget.client.notifications.listen(_onNotification);
    _generation = widget.keeper.generation;
    widget.keeper.addListener(_onLink);
    if (_persisted) {
      unawaited(_open());
    } else {
      _ready = true;
      final prompt = widget.initialPrompt;
      if (prompt != null && (prompt.trim().isNotEmpty || _image != null)) {
        _input.text = prompt;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _input.text == prompt) unawaited(_send());
        });
      }
    }
  }

  @override
  void dispose() {
    widget.keeper.removeListener(_onLink);
    unawaited(_notifSub?.cancel());
    _saveDraft();
    _compactTimeout?.cancel();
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
            model: _lastModel, provider: _provider);
        if (!current()) return;
        setState(() {
          final pending = _drafts._pending.remove(_threadId);
          if (pending != null) _drafts._pending[id] = pending;
          _threadId = id;
          _lastModel = widget.client.threadModel(id) ?? _lastModel;
          _ready = true;
        });
        return;
      }
      // Reading history must not depend on obtaining an exclusive writer.
      final thread = await widget.client.readThread(threadId);
      if (!current()) return;
      final recorded = thread['modelProvider'];
      final followLatest = !_scroll.hasClients || _scroll.position.extentAfter < 24;
      setState(() {
        final saved = thread['model'];
        if (saved is String && saved.trim().isNotEmpty) _lastModel ??= saved;
        _log.load(thread);
        _refreshHandoff();
        _skillCwd = thread['cwd'] is String ? thread['cwd'] as String : widget.cwd;
        _historyLoaded = true;
        if (recorded is String && recorded.isNotEmpty) _provider ??= recorded;
      });
      if (followLatest) _scrollDown();
      if (recorded is String && recorded != _provider) {
        throw const CodexRpcException('Провайдер истории изменился');
      }
      await widget.client.resumeThread(threadId, provider: _provider, model: _lastModel);
      if (current()) setState(() {
        _lastModel = widget.client.threadModel(threadId) ?? _lastModel;
        _ready = true;
      });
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
    if (_forking || _log.compacting || !widget.keeper.online) return;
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
      final model = provider == _provider ? _lastModel :
          provider == widget.newChatProvider ? widget.newChatModel : null;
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
        _switchThread(id);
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
          _refreshHandoff();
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

  Future<void> _newChat({String? handoff}) async {
    if (_forking || _log.turnActive || _log.compacting || !widget.keeper.online) return;
    if (!_persisted && (_canSend || _choices.isNotEmpty)) {
      _snack('Сначала отправьте или очистите черновик и выбранные навыки');
      return;
    }
    setState(() => _forking = true);
    final generation = _generation;
    try {
      final provider = _lastModel == null ? widget.newChatProvider : _provider;
      final id = await widget.client.startThread(widget.cwd,
          model: _lastModel ?? widget.newChatModel, provider: provider);
      if (!mounted || generation != _generation) return;
      setState(() {
        _openId++;
        _historyLoaded = false;
        _provider = provider;
        _expandedReplies.clear();
        _log = ChatLog();
        _switchThread(id);
        if (handoff != null) {
          _input.value = TextEditingValue(text: handoff,
              selection: TextSelection.collapsed(offset: handoff.length));
        }
        _skillCwd = widget.cwd;
        _title = 'Новый чат';
        _persisted = false;
        _ready = true;
        _error = null;
      });
    } catch (e) {
      _snack('Ошибка: $e');
    } finally {
      if (mounted) setState(() => _forking = false);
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
    if (msg['method'] == 'model/rerouted') {
      final from = params['fromModel'] ?? 'неизвестная модель';
      final to = params['toModel'] ?? 'неизвестная модель';
      setState(() => _lastReroute = '$from → $to');
      _snack('Сервер перенаправил запрос: $_lastReroute.');
      return;
    }
    final wasNear = _log.nearLimit;
    if (_log.apply(
        msg['method'].toString(), Map<String, dynamic>.from(params))) {
      if (!_log.compacting) _compactTimeout?.cancel();
      if (wasNear != _log.nearLimit || msg['method'] == 'turn/completed' ||
          msg['method'] == 'error' || (wasNear && msg['method'] == 'item/completed' &&
          params['item'] is Map && const ['agentMessage', 'collabAgentToolCall'].contains(params['item']['type']))) {
        _refreshHandoff();
      }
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

  Future<void> _pickImage() async {
    if (_picking) return;
    _picking = true;
    final thread = _threadId;
    bool current() => mounted && thread == _threadId;
    try {
      final image = await _readImage(widget.pickImage);
      if (current() && image != null) setState(() => _image = image);
    } on Exception catch (error) {
      if (current()) _snack(_imageError(error));
    } finally {
      _picking = false;
    }
  }

  Future<void> _sendText(String raw, {_Attachment? image}) async {
    if (_log.compacting) return;
    final text = raw.trim();
    if ((text.isEmpty && image == null) || _log.turnActive) return;
    if (!_ready || _forking || !widget.keeper.online) {
      _snack('Нет связи с чатом, сообщение не отправлено');
      return;
    }
    final log = _log;
    final thread = _threadId;
    final drafts = _drafts;
    final clientId =
        'm-${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(1 << 32)}';
    final choices = _choices.toList();
    final model = _pendingModel;
    final message = [
      for (final choice in choices) choice.instruction,
      text,
      if (RegExp(r'push|пуш|github|гитхаб', caseSensitive: false).hasMatch(text))
        gitApprovalHint,
    ].join('\n');
    if (_input.text.trim() == text) _input.clear();
    setState(() {
      _choices.clear();
      _pendingModel = null;
      if (image != null) _image = null;
      log.addLocalUser(userMessageLabel(message, image != null), clientId);
      _persisted = true;
    });
    _scrollDown();
    try {
      final turnId = await widget.client.startTurn(thread, message, clientId,
          choices: choices, model: model ?? _lastModel, imageUrl: image == null ? null
              : 'data:${image.mime};base64,${base64Encode(image.bytes)}');
      if (mounted && identical(log, _log)) {
        setState(() {
          log.turnAccepted(turnId);
          if (model != null) _lastModel = model;
        });
      }
    } catch (e) {
      if (!log.failLocalUser(clientId)) return;
      final failed = (text: text, choices: choices, image: image, model: model);
      if (!mounted || !identical(log, _log) || thread != _threadId) {
        drafts._keep(thread, failed);
        return;
      }
      setState(() {
        log.reportSendFailure(clientId, image == null || isReplyLimit(e) ? '$e' : 'не удалось отправить изображение');
        _refreshHandoff();
        if (_draftEmpty) {
          _restoreDraft(failed);
        } else {
          drafts._keep(thread, failed);
        }
      });
      _scrollDown();
    }
  }

  Future<void> _send() => _sendText(_input.text, image: _image);

  Future<void> _stop() async {
    final turnId = _log.turnId;
    if (turnId == null) return;
    try {
      await widget.client.interruptTurn(_threadId, turnId);
    } catch (e) {
      _snack('Не удалось остановить: $e');
    }
  }

  bool _sheetOpen = false;

  Future<Result?> _chatSheet<Result>(WidgetBuilder content, {bool handle = false}) async {
    if (_sheetOpen || ModalRoute.of(context)?.isCurrent != true) return null;
    _sheetOpen = true;
    ModalRoute<dynamic>? sheetRoute;
    try {
      FocusScope.of(context).unfocus();
      final result = await showModalBottomSheet<Result>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: handle,
        backgroundColor: _white,
        builder: (sheet) {
          sheetRoute = ModalRoute.of(sheet);
          return content(sheet);
        },
      );
      await sheetRoute?.completed;
      return result;
    } finally {
      _sheetOpen = false;
    }
  }

  Future<void> _pickCapabilities() async {
    final thread = _threadId;
    final selected = await _chatSheet<List<Capability>>(
      (_) => _CapabilityPicker(widget.client, _skillCwd, _choices.toList()),
    );
    if (!mounted || thread != _threadId || selected == null) return;
    setState(() => _choices..clear()..addAll(selected));
  }

  Future<void> _compact() async {
    final log = _log;
    if (!_ready || _forking || log.turnActive || log.compacting || !widget.keeper.online) return;
    setState(() => log.compacting = true);
    _compactTimeout?.cancel();
    _compactTimeout = Timer(const Duration(minutes: 2), () {
      if (!mounted || log != _log || !log.compacting) return;
      setState(() => log.compacting = false);
      _snack('Сжатие не подтверждено. Проверьте историю чата.');
    });
    try {
      await widget.client.request('thread/compact/start', {'threadId': _threadId});
    } catch (error) {
      if (!mounted || log != _log || !log.compacting) return;
      setState(() {
        log.compacting = false;
        if (isReplyLimit(error)) log.limitReached = true;
        _refreshHandoff();
      });
      _snack('Не удалось сжать чат. Перенесите выжимку в новый.');
    }
  }

  Future<void> _showLimit() async {
    final log = _log;
    final summary = log.turnActive || _handoff.isEmpty ? buildHandoff(log.entries) : _handoff;
    final idle = !_forking && !log.turnActive && !log.compacting && widget.keeper.online;
    final action = await _chatSheet<String>((sheet) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(log.limitReached ? 'Лимит ответов достигнут' : log.usageLabel,
            style: Theme.of(sheet).textTheme.titleLarge),
        Text(log.tokenDetails),
        const Text('Ответы считаются отдельно после сжатия. Провайдер может считать иначе. '
            'Сжатие оставит вас в этом чате. В новом чате выжимка откроется как черновик.'),
        if (log.turnActive) const Text('Для продолжения дождитесь окончания ответа или остановите его.'),
        Wrap(spacing: 8, children: [
          FilledButton(onPressed: idle && _ready && _persisted
              ? () => Navigator.pop(sheet, 'compact') : null, child: const Text('Сжать чат')),
          OutlinedButton(onPressed: idle && summary.isNotEmpty
              ? () => Navigator.pop(sheet, 'transfer') : null, child: const Text('Новый чат с выжимкой')),
        ]),
        const Divider(),
        const Text('Выжимка · проверьте текст перед отправкой'),
        TextButton.icon(onPressed: summary.isEmpty ? null : () => Navigator.pop(sheet, 'copy'),
            icon: const Icon(Icons.copy), label: const Text('Копировать выжимку')),
        SelectableText(summary.isEmpty ? 'Пока нет сообщений' : summary),
      ]),
    ), handle: true);
    if (!mounted || log != _log) return;
    if (action == 'compact') await _compact();
    if (action == 'transfer') await _newChat(handoff: summary);
    if (action == 'copy') {
      try {
        await Clipboard.setData(ClipboardData(text: summary));
        _snack('Выжимка скопирована');
      } on Exception {
        _snack('Не удалось скопировать выжимку');
      }
    }
  }

  Widget _limitIndicator() {
    final color = _log.urgent ? _danger : _log.nearLimit ? const Color(0xff875000) : _accent;
    final label = switch (_log) {
      ChatLog(compacting: true) => 'Сжимаем чат…',
      ChatLog(limitReached: true) => 'Лимит достигнут · Сжать или начать новый чат',
      ChatLog(urgent: true) => '${_log.usageLabel} · Сжать сейчас или перенести',
      ChatLog(nearLimit: true) => '${_log.usageLabel} · Рекомендуется сжать',
      _ => _log.usageLabel,
    };
    return Material(
      color: color.withAlpha(20),
      child: InkWell(
        onTap: _showLimit,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(children: [
            Icon(_log.urgent ? Icons.warning_amber : Icons.data_usage,
                size: 20, color: color),
            const SizedBox(width: 6),
            Expanded(child: Text(label, style: TextStyle(
                color: color, fontWeight: FontWeight.w600, fontSize: 13))),
            Icon(_log.compacting ? Icons.autorenew : Icons.chevron_right,
                size: 18, color: color),
          ]),
        ),
      ),
    );
  }

  Future<void> _summary() async {
    final steps = _log.entries.where((entry) => switch (entry.kind) {
      EntryKind.command || EntryKind.agent || EntryKind.error || EntryKind.system => true,
      _ => false,
    }).toList();
    await _chatSheet<void>(
      (sheet) => FractionallySizedBox(
        heightFactor: .72,
        child: Column(children: [
          ListTile(
            title: const Text('Сводка чата', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w600)),
            subtitle: Text('Запросов: ${_log.entries.where((entry) => entry.kind == EntryKind.user).length} · Событий: ${steps.length}'),
          ),
          Expanded(child: steps.isEmpty
              ? const Center(child: Text('Пока нет действий и ошибок'))
              : ListView.builder(
                  itemCount: steps.length,
                  itemBuilder: (context, index) => _bubble(steps[index]),
                )),
        ]),
      ),
      handle: true,
    );
  }

  Future<void> _modelDetails() async {
    final thread = _threadId;
    final reroute = _lastReroute;
    final action = await _chatSheet<String>((sheet) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Модель чата', style: Theme.of(sheet).textTheme.titleLarge),
          const SizedBox(height: 12),
          SelectableText('Выбрано: ${_lastModel ?? 'по выбору сервера'}'),
          if (_provider case final provider?) SelectableText('Провайдер: $provider'),
          if (_pendingModel case final pending?)
            SelectableText('После отправки: $pending'),
          if (reroute != null) ...[
            const Divider(),
            const Text('Последнее перенаправление сервером', style: TextStyle(color: _danger)),
            SelectableText(reroute),
            const Text('Выбор в приложении не изменился.'),
            TextButton(onPressed: () => Navigator.pop(sheet, 'dismiss'),
                child: const Text('Скрыть предупреждение')),
          ],
          if (_ready && !_forking && widget.keeper.online)
            OutlinedButton(onPressed: () => Navigator.pop(sheet, 'pick'),
                child: const Text('Выбрать модель')),
        ]),
      ),
    ), handle: true);
    if (!mounted || thread != _threadId) return;
    if (action == 'dismiss' && identical(reroute, _lastReroute)) {
      setState(() => _lastReroute = null);
    }
    if (action == 'pick' && _ready && !_forking && widget.keeper.online) {
      await _pickModel();
    }
  }

  Future<void> _pickModel() async {
    final thread = _threadId;
    final generation = _generation;
    final choice = await _chatSheet<String>((_) => TurnModelPicker(
      client: widget.client, provider: _provider, selected: _pendingModel ?? _lastModel,
    ));
    if (!mounted || choice == null || thread != _threadId || generation != _generation) return;
    setState(() => _pendingModel = choice.isEmpty ? null : choice);
  }

  Future<void> _showFiles() async {
    await _chatSheet<void>((_) => ProjectFiles(client: widget.client, root: _skillCwd));
  }

  Future<void> _plusMenu() async {
    final thread = _threadId;
    final action = await _chatSheet<VoidCallback>(
      (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_outlined, color: _ink),
              title: Text(_image == null ? 'Прикрепить скриншот или фото' : 'Заменить изображение'),
              onTap: () => Navigator.of(ctx).pop<VoidCallback>(_pickImage),
            ),
            ListTile(
              leading: const Icon(Icons.groups_outlined, color: _ink),
              title: const Text('Агенты и навыки'),
              onTap: () => Navigator.of(ctx).pop<VoidCallback>(_pickCapabilities),
            ),
            ListTile(
              leading: const Icon(Icons.memory, color: _ink),
              title: const Text('Модель чата'),
              subtitle: Text(_pendingModel ?? _lastModel ?? _provider ?? 'По выбору сервера',
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () => Navigator.of(ctx).pop<VoidCallback>(_pickModel),
            ),
            ListTile(
              leading: const Icon(Icons.cloud_upload_outlined, color: _ink),
              title: const Text('Отправить изменения на GitHub'),
              subtitle: const Text('Подготовить сообщение'),
              onTap: () => Navigator.of(ctx).pop<VoidCallback>(() {
                final draft = _input.text.trimRight();
                _input.text = [
                  if (draft.isNotEmpty) draft,
                  'Проверь репозиторий, remote и ветку. Если цель неясна, уточни. '
                      'Отправь готовые коммиты текущей ветки в GitHub через git push '
                      'без force. Не добавляй файлы автоматически.',
                ].join('\n');
              }),
            ),
            ListTile(
              leading: const Icon(Icons.search, color: _ink),
              title: const Text('Поиск по сообщениям'),
              onTap: () => Navigator.of(ctx).pop<VoidCallback>(() {
                _chatSheet<void>((_) => ChatSearch(_log.entries.toList()));
              }),
            ),
            ListTile(
              leading: const Icon(Icons.folder_open_outlined, color: _ink),
              title: const Text('Файлы проекта'),
              subtitle: Text(_skillCwd, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () => Navigator.of(ctx).pop<VoidCallback>(_showFiles),
            ),
            ListTile(
              leading: const Icon(Icons.add_circle_outline, color: _ink),
              title: const Text('Новый чат'),
              onTap: _log.turnActive ? null : () => Navigator.of(ctx).pop<VoidCallback>(_newChat),
            ),
          ],
        ),
      ),
    );
    if (mounted && thread == _threadId) action?.call();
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

  Future<void> _copyMessage(String text, {required bool own}) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      _snack(own ? 'Сообщение скопировано' : 'Ответ скопирован');
    } on Exception {
      _snack(own ? 'Не удалось скопировать сообщение' : 'Не удалось скопировать ответ');
    }
  }

  Widget _bubble(ChatEntry e) {
    switch (e.kind) {
      case EntryKind.user:
        final visibleText = e.display;
        const highlight = Color(0xFF020819);
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              tooltip: 'Копировать своё сообщение',
              icon: const Icon(Icons.copy_outlined, size: 20, color: _accent),
              onPressed: () => _copyMessage(visibleText, own: true),
            ),
            Flexible(
              child: Container(
                margin: const EdgeInsets.fromLTRB(0, 6, 16, 6),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: const BoxDecoration(
                  color: _accent,
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(22), topRight: Radius.circular(22),
                    bottomLeft: Radius.circular(22), bottomRight: Radius.circular(5),
                  ),
                ),
                child: TextSelectionTheme(
                  data: TextSelectionTheme.of(context).copyWith(
                    selectionColor: highlight,
                    selectionHandleColor: const Color(0xFFFFB347),
                  ),
                  child: DefaultSelectionStyle.merge(
                    selectionColor: highlight,
                    child: SelectableText(visibleText,
                        style: const TextStyle(color: _white, fontSize: 17, height: 1.35)),
                  ),
                ),
              ),
            ),
          ],
        );
      case EntryKind.agent:
        return ExpansionTile(
          key: PageStorageKey('$_threadId:${e.itemId}'),
          leading: const Icon(Icons.groups_outlined),
          title: Text(e.text),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              e.output.trim().isEmpty ? 'Подробностей пока нет' : e.output,
              key: const PageStorageKey<String>('agent-output'),
            ),
          ],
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ChatMarkdown(e.text),
              Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
              _AnswerLinks(e.text),
              IconButton(
                tooltip: 'Копировать ответ',
                icon: const Icon(Icons.copy_outlined, size: 20, color: _muted),
                onPressed: () => _copyMessage(e.text, own: false),
              ),
              ]),
            ],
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
      child: SingleChildScrollView(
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
                chip('Покажи структуру проекта'),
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
          color: _panelWarm,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: _canSend ? _accent : _line),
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
              icon: const Icon(Icons.add_circle_outline, color: _accent),
              onPressed: _plusMenu,
              tooltip: 'Ещё',
            ),
            Expanded(
              child: TextField(
                controller: _input,
                style: const TextStyle(fontSize: 17, color: _ink),
                minLines: 1,
                maxLines: 5,
                decoration: const InputDecoration(
                  hintText: 'Спросите…',
                  hintStyle: TextStyle(color: _muted),
                  border: InputBorder.none,
                  filled: false,
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                ),
                onSubmitted: (_) => _send(),
              ),
            ),
            if (!_canSend && !_log.turnActive && MediaQuery.sizeOf(context).width >= 350)
              IconButton(
                tooltip: 'Выбрать агентов и навыки',
                icon: const Icon(Icons.groups_outlined, color: _accent),
                onPressed: _pickCapabilities,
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
                onTap: _canSend ? _send : null,
                icon: Icons.arrow_upward,
                color: _canSend ? _accent : _line,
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
      backgroundColor: _panelWarm,
      appBar: AppBar(backgroundColor: _panelWarm, titleSpacing: 4,
        title: InkWell(
          onTap: _modelDetails,
          child: Tooltip(
            message: 'Сведения о модели',
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Flexible(child: Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
              Flexible(child: Text(_lastReroute != null ? '⚠ Перенаправление' : _lastModel ?? 'По выбору сервера',
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: _lastReroute != null ? _danger : _muted))),
            ]),
          ),
        ),
        actions: [
        Container(
          margin: const EdgeInsets.only(right: 8),
          decoration: BoxDecoration(color: _white, borderRadius: BorderRadius.circular(28)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(tooltip: 'Создать чат', icon: const Icon(Icons.edit_square),
                onPressed: _ready && !_forking && !_log.turnActive && !_log.compacting && widget.keeper.online ? _newChat : null),
            IconButton(tooltip: 'Сводка', icon: const Icon(Icons.receipt_long_outlined), onPressed: _summary),
        if (_historyLoaded && widget.keeper.online)
          IconButton(icon: const Icon(Icons.copy_all_outlined),
              tooltip: 'Продолжить в копии',
              onPressed: _forking || _log.compacting || (!_ready && _error == null) ? null : _fork),
          ]),
        ),
      ]),
      body: Material(
        color: _white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        clipBehavior: Clip.antiAlias,
        child: Column(
        children: [
          ConnectionBanner(widget.keeper),
          StreamBuilder<void>(
            stream: widget.client.approvalsChanged,
            builder: (context, snapshot) => widget.client.automaticFor(_threadId)
                ? TextButton.icon(onPressed: widget.client.stopAutomatic,
                    icon: const Icon(Icons.bolt),
                    label: const Text('Авторазрешения включены · Отключить'))
                : const SizedBox.shrink(),
          ),
          if ((_ready || _historyLoaded) &&
              MediaQuery.sizeOf(context).height - MediaQuery.viewInsetsOf(context).bottom >= 300)
            _limitIndicator(),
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
          if (_ready && !_forking && _drafts._pending.containsKey(_threadId))
            TextButton.icon(
              icon: const Icon(Icons.restore),
              label: Text('Другие черновики · ${_drafts._pending[_threadId]!.length}'),
              onPressed: _recoverDraft,
            ),
          if (_ready && !_forking && (_choices.isNotEmpty || _image != null || _pendingModel != null))
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                if (_image case final image?) ...[
                  ImagePreview(image.bytes),
                  IconButton(tooltip: 'Удалить изображение', icon: const Icon(Icons.close),
                      onPressed: () => setState(() => _image = null)),
                ],
                if (_pendingModel case final model?)
                  InputChip(avatar: const Icon(Icons.memory), label: Text(model),
                      onPressed: _pickModel, onDeleted: () => setState(() => _pendingModel = null)),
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
          if (_ready && !_forking && !_log.compacting) _composer(),
          if (_error != null && _historyLoaded && widget.keeper.online)
            SafeArea(top: false, child: FilledButton.icon(
              onPressed: _forking ? null : _fork,
              icon: const Icon(Icons.copy_all_outlined),
              label: const Text('Продолжить в копии'),
            )),
        ],
        ),
      ),
    );
  }
}
