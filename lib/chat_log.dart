/// Состояние одного чата: история, стриминг, статус хода.
/// Чистый Dart без Flutter, чтобы логику можно было проверять тестами.
enum EntryKind { user, assistant, command, system, error, agent }

const gitApprovalHint = 'Если для запрошенной Git-операции нужны запись или сеть, запроси '
    'подтверждение конкретной команды через exec_command с '
    'sandbox_permissions=require_escalated. При отказе остановись.';

String userMessageLabel(String text, bool hasImage) =>
    hasImage ? ['[Изображение]', if (text.isNotEmpty) text].join('\n') : text;

String _agentStatus(dynamic status) => switch (status) {
      'pendingInit' => 'подготовка',
      'running' || 'inProgress' => 'в работе',
      'completed' => 'завершено',
      'failed' || 'errored' => 'ошибка',
      'interrupted' => 'прервано',
      'shutdown' => 'остановлен',
      'notFound' => 'не найден',
      _ => 'статус неизвестен',
    };

class ChatEntry {
  final EntryKind kind;
  String itemId;
  String text;
  String output;
  String footer;
  Map<String, String> agentStates;

  /// Задан у сообщения, отправленного с этого телефона и ещё не
  /// подтверждённого сервером.
  String? clientId;

  ChatEntry(
    this.kind,
    this.itemId,
    this.text, {
    this.output = '',
    this.footer = '',
    this.agentStates = const {},
    this.clientId,
  });

  static const _maxOutput = 4000;

  String get display {
    if (kind == EntryKind.user && text.endsWith('\n$gitApprovalHint')) {
      return text.substring(0, text.length - gitApprovalHint.length - 1);
    }
    final out = output.trim();
    return <String>[
      if (text.isNotEmpty) text,
      if (out.isNotEmpty)
        out.length > _maxOutput
            ? '…${out.substring(out.length - _maxOutput)}'
            : out,
      if (footer.isNotEmpty) footer,
    ].join('\n');
  }
}

const replyLimit = 100;
const limitMessage = 'Провайдер сообщил о лимите ответов. Сожмите чат или перенесите выжимку в новый.';

bool isReplyLimit(Object? error) {
  final raw = error.toString().toLowerCase();
  return raw.contains('session_turn_limit_exceeded') ||
      raw.contains('this conversation has reached 100 model turns');
}

String describeTurnError(dynamic error) {
  if (isReplyLimit(error)) return limitMessage;
  final message = error is Map ? error['message']?.toString() ?? '' : '';
  final lower = message.toLowerCase();
  if (lower.contains('client_not_allowed')) {
    return 'Провайдер не разрешает этот клиент. Запросите у провайдера доступ для этого клиента.';
  }
  if (lower.contains('401 unauthorized') || lower.contains('invalid_api_key') ||
      lower.contains('missing environment variable')) {
    return 'Проверьте API-ключ провайдера на сервере. '
        'Это не токен подключения телефона.';
  }
  if (RegExp(r'\b(?:http\s+403|403 forbidden|api error:\s*403)\b').hasMatch(lower)) {
    return 'Провайдер запретил доступ. Проверьте права ключа и доступ к модели.';
  }
  if (lower.contains('429 too many requests')) {
    return 'Достигнут лимит провайдера. Проверьте квоту или повторите позже.';
  }
  return message.isEmpty ? 'Codex не смог выполнить запрос' : message;
}

class ChatLog {
  final _replies = <String>{};
  final _compactions = <String>{};
  bool limitReached = false;
  bool compacting = false;
  int get replyCount => _replies.length;
  int? _usedTokens;
  int? _window;
  int? get contextPercent => _window == null ? null :
      (_usedTokens! * 100 ~/ _window!).clamp(0, 100).toInt();
  String get usageLabel => [
    if (contextPercent != null) 'Контекст ≈$contextPercent%',
    '≈$replyCount/$replyLimit ответов',
  ].join(' · ');
  String get tokenDetails => _window == null ? 'Размер контекста пока неизвестен.' :
      'Последний запрос с ответом: $_usedTokens из $_window токенов.';
  bool get nearLimit => limitReached || replyCount >= 80 || (contextPercent ?? 0) >= 80;
  bool get urgent => limitReached || replyCount >= 95 || (contextPercent ?? 0) >= 95;

  void _updateUsage(dynamic usage) {
    final last = usage is Map ? usage['last'] : null;
    final used = last is Map ? last['totalTokens'] : null;
    final window = usage is Map ? usage['modelContextWindow'] : null;
    _usedTokens = used is int && used >= 0 ? used : null;
    _window = _usedTokens != null && window is int && window > 0 ? window : null;
  }

  void _compacted(String key) {
    if (!_compactions.add(key)) return;
    _updateUsage(null);
    _replies.clear();
    limitReached = false;
    compacting = false;
  }

  final List<ChatEntry> entries = <ChatEntry>[];
  final Map<String, ChatEntry> _byItem = <String, ChatEntry>{};
  bool turnActive = false;
  String? turnId;

  /// Временное состояние, например повторное подключение к модели.
  String? notice;

  void addLocalUser(String text, String clientId) {
    entries.add(ChatEntry(EntryKind.user, '', text, clientId: clientId));
    turnActive = true;
    turnId = null;
    notice = null;
  }

  /// Отправка не удалась: убираем сообщение, текст вернётся в поле ввода.
  bool failLocalUser(String clientId) {
    // Подтверждение через item/started могло прийти раньше ошибки RPC.
    if (!entries.any((e) => e.clientId == clientId)) return false;
    entries.removeWhere((e) => e.clientId == clientId);
    if (turnId == null) turnActive = false;
    return true;
  }

  void reportSendFailure(String clientId, String reason) {
    if (isReplyLimit(reason)) {
      limitReached = true;
      reason = limitMessage;
    }
    _put(ChatEntry(EntryKind.error, 'send:$clientId', 'Не отправлено: $reason'));
  }

  void turnAccepted(String? id) {
    if (turnActive) turnId ??= id;
  }

  /// Полная перезагрузка из ответа thread/read.
  void load(Map<String, dynamic> thread) {
    _updateUsage(null);
    _replies.clear();
    _compactions.clear();
    limitReached = false;
    compacting = false;
    final old = Map<String, ChatEntry>.of(_byItem);
    final unsent = entries.where((e) => e.clientId != null).toList();
    final confirmed = <String>{};
    entries.clear();
    _byItem.clear();
    turnActive = false;
    turnId = null;
    notice = null;

    final turns = thread['turns'];
    for (final turn in turns is List ? turns : const <dynamic>[]) {
      if (turn is! Map) continue;
      final items = turn['items'];
      for (final raw in items is List ? items : const <dynamic>[]) {
        if (raw is! Map) continue;
        if (raw['clientId'] is String) confirmed.add(raw['clientId'] as String);
        if (raw['type'] == 'contextCompaction') {
          _compacted('item:${raw['id']}');
          _compactions.add('turn:${turn['id']}');
        }
        _addItem(Map<String, dynamic>.from(raw));
      }
      _finishTurn(turn);
      turnActive = turn['status'] == 'inProgress';
      turnId = turnActive ? turn['id']?.toString() : null;
    }
    // Стриминг мог уйти дальше снимка: не укорачиваем уже полученный текст.
    for (final e in _byItem.entries) {
      final before = old[e.key];
      if (before != null &&
          before.text.length > e.value.text.length &&
          before.text.startsWith(e.value.text)) {
        e.value.text = before.text;
      }
    }
    entries.addAll(unsent.where((e) => !confirmed.contains(e.clientId)));
  }

  /// Применяет уведомление. Возвращает true, если экран надо перерисовать.
  bool apply(String method, Map<String, dynamic> params) {
    final itemId = params['itemId']?.toString() ?? '';
    final delta = params['delta'];
    switch (method) {
      case 'thread/tokenUsage/updated':
        _updateUsage(params['tokenUsage']);
        return true;
      case 'thread/compacted':
        _compacted('turn:${params['turnId']}');
        return true;
      case 'item/agentMessage/delta':
        if (delta is! String) return false;
        if (itemId.isNotEmpty && delta.isNotEmpty) _replies.add(itemId);
        notice = null;
        _entryFor(EntryKind.assistant, itemId).text += delta;
        return true;
      case 'item/plan/delta':
        if (delta is! String) return false;
        _entryFor(EntryKind.system, itemId).text += delta;
        return true;
      case 'item/commandExecution/outputDelta':
        if (delta is! String) return false;
        _entryFor(EntryKind.command, itemId).output += delta;
        return true;
      case 'item/started':
      case 'item/completed':
        final item = params['item'];
        if (item is! Map) return false;
        if (method == 'item/completed' && item['type'] == 'contextCompaction') {
          _compacted('item:${item['id']}');
          _compactions.add('turn:${params['turnId']}');
        }
        _addItem(Map<String, dynamic>.from(item));
        return true;
      case 'turn/started':
        final turn = params['turn'];
        turnActive = true;
        turnId = turn is Map ? turn['id']?.toString() : null;
        return true;
      case 'turn/completed':
        final turn = params['turn'];
        if (turn is Map) {
          _finishTurn(turn);
          if (turnId != null && turn['id'] != turnId) return true;
        }
        compacting = false;
        turnActive = false;
        turnId = null;
        notice = null;
        return true;
      case 'error':
        if (params['willRetry'] == true && !isReplyLimit(params['error'])) {
          notice = 'Codex восстанавливает связь с моделью…';
        } else {
          if (turnId == null || turnId == params['turnId']) {
            compacting = false;
            turnActive = false;
            turnId = null;
            notice = null;
          }
          _addError(params['turnId'], params['error']);
        }
        return true;
      default:
        return false;
    }
  }

  void _finishTurn(Map<dynamic, dynamic> turn) {
    if (turn['status'] == 'failed') {
      _addError(turn['id'], turn['error']);
    } else if (turn['status'] == 'interrupted') {
      _put(ChatEntry(EntryKind.system, 'stop:${turn['id']}', 'Остановлено'));
    }
  }

  void _addError(dynamic turn, dynamic error) {
    if (isReplyLimit(error)) limitReached = true;
    _put(ChatEntry(EntryKind.error, 'error:$turn', describeTurnError(error)));
  }

  void _addItem(Map<String, dynamic> item) {
    final id = item['id']?.toString() ?? '';
    final status = item['status'];
    switch (item['type']) {
      case 'userMessage':
        final content = item['content'];
        final hasImage = content is List && content.any((part) =>
            part is Map && (part['type'] == 'image' || part['type'] == 'localImage'));
        final body = <String>[
          if (content is List)
            for (final c in content)
              if (c is Map && c['text'] is String) c['text'] as String,
        ].join();
        final text = userMessageLabel(body, hasImage);
        if (text.isEmpty) return;
        final clientId = item['clientId'];
        for (final e in entries) {
          if (clientId != null && e.clientId == clientId) {
            // Это наше же сообщение: привязываем, а не показываем второй раз.
            e.clientId = null;
            e.itemId = id;
            _byItem[id] = e;
            return;
          }
        }
        _put(ChatEntry(EntryKind.user, id, text));
      case 'agentMessage':
        final text = item['text'];
        if (text is String && text.isNotEmpty) {
          if (id.isNotEmpty) _replies.add(id);
          _put(ChatEntry(EntryKind.assistant, id, text));
        }
      case 'plan':
        final text = item['text'];
        if (text is String && text.isNotEmpty) {
          _put(ChatEntry(EntryKind.system, id, text));
        }
      case 'commandExecution':
        final cmd = item['command'];
        final out = item['aggregatedOutput'];
        final exit = item['exitCode'];
        _put(ChatEntry(
          EntryKind.command,
          id,
          '\$ ${cmd is List ? cmd.join(' ') : cmd ?? ''}',
          output: out is String ? out : '',
          footer: status == 'declined'
              ? 'Команда запрещена'
              : exit is int && exit != 0
                  ? 'Код выхода: $exit'
                  : status == 'failed'
                      ? 'Команда не выполнена'
                      : '',
        ));
      case 'fileChange':
        final changes = item['changes'];
        _put(ChatEntry(
          EntryKind.system,
          id,
          <String>[
            switch (status) {
              'completed' => 'Файлы изменены:',
              'declined' => 'Изменения файлов запрещены:',
              'failed' => 'Не удалось изменить файлы:',
              _ => 'Codex готовит изменения файлов:',
            },
            if (changes is List)
              for (final c in changes)
                if (c is Map) '• ${c['path']}',
          ].join('\n'),
        ));
      case 'collabAgentToolCall':
        final action = switch (item['tool']) {
          'spawnAgent' => 'Запуск агента',
          'sendInput' || 'sendMessage' => 'Сообщение агенту',
          'resumeAgent' => 'Возобновление работы агента',
          'wait' => 'Ожидание агентов',
          'closeAgent' => 'Закрытие агента',
          'followupTask' => 'Дополнительная задача',
          'interruptAgent' => 'Остановка агента',
          'listAgents' => 'Список агентов',
          _ => 'Действие агента',
        };
        final states = item['agentsStates'];
        final receivers = item['receiverThreadIds'];
        final details = <String>[
          if (item['model'] != null) 'Модель: ${item['model']}',
          if (item['prompt'] != null) '${item['prompt']}',
        ];
        for (final receiver in <dynamic>{
          if (receivers is List) ...receivers,
          if (states is Map) ...states.keys,
        }) {
          final state = states is Map ? states[receiver] : null;
          details.add(state is Map
              ? '$receiver · ${_agentStatus(state['status'])}'
              : '$receiver');
          if (state is Map && state['message'] is String) {
            final message = state['message'] as String;
            details.add(isReplyLimit(message)
                ? 'Агент достиг лимита ответов в своём сеансе.'
                : message);
          }
        }
        _put(ChatEntry(EntryKind.agent, id, '$action · ${_agentStatus(status)}',
            agentStates: {
              if (states is Map)
                for (final receiver in states.keys)
                  if (states[receiver] is Map)
                    '$receiver': _agentStatus(states[receiver]['status']),
            },
            output: details.join('\n\n')));
      case 'mcpToolCall':
        _put(ChatEntry(
          EntryKind.system,
          id,
          'Инструмент ${item['server']}/${item['tool']}'
          '${status == 'failed' ? ': ошибка' : ''}',
        ));
    }
  }

  void _put(ChatEntry e) {
    final existing = _byItem[e.itemId];
    if (existing == null) {
      entries.add(e);
      if (e.itemId.isNotEmpty) _byItem[e.itemId] = e;
      return;
    }
    existing.text = e.text;
    existing.footer = e.footer;
    existing.agentStates = {...existing.agentStates, ...e.agentStates};
    if (e.output.isNotEmpty) existing.output = e.output;
  }

  ChatEntry _entryFor(EntryKind kind, String itemId) {
    final existing = _byItem[itemId];
    if (existing != null) return existing;
    final e = ChatEntry(kind, itemId, '');
    entries.add(e);
    if (itemId.isNotEmpty) _byItem[itemId] = e;
    return e;
  }
}
