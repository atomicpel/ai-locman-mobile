import 'package:ai_locman_mobile/chat_log.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> userItem(String id, String? clientId, String text) => {
      'type': 'userMessage',
      'id': id,
      'clientId': clientId,
      'content': [
        {'type': 'text', 'text': text},
      ],
    };

void main() {
  test('контекст по последнему запросу, отдельно от лимита ответов', () {
    final log = ChatLog();
    void update(int used, int? window) {
      log.apply('thread/tokenUsage/updated', {
        'tokenUsage': {
          'last': {'totalTokens': used}, 'total': {'totalTokens': 900000},
          'modelContextWindow': window,
        },
      });
    }
    update(799, 1000);
    expect(log.nearLimit, isFalse);
    update(800, 1000);
    expect(log.usageLabel, contains('80%'));
    expect(log.nearLimit, isTrue);
    expect(log.urgent, isFalse);
    update(950, 1000);
    expect(log.urgent, isTrue);
    expect(log.replyCount, 0);
    log.apply('thread/compacted', {'turnId': 'turn'});
    expect(log.contextPercent, isNull);
    for (final window in [0, null]) {
      update(1000, window);
      expect(log.nearLimit, isFalse);
    }
    update(1100, 1000);
    expect(log.contextPercent, 100);
    log.load({});
    expect(log.contextPercent, isNull);
  });

  test('один ответ учитывается один раз, сжатие только после подтверждения', () {
    final log = ChatLog();
    for (var index = 1; index <= 95; index++) {
      log.apply('item/agentMessage/delta', {'itemId': '$index', 'delta': 'Да'});
      log.apply('item/completed', {'item': {
        'type': 'agentMessage', 'id': '$index', 'text': 'Да',
      }});
      expect(log.replyCount, index);
      expect(log.nearLimit, index >= 80);
      expect(log.urgent, index >= 95);
    }
    final compact = {'turnId': 't', 'item': {'type': 'contextCompaction', 'id': 'c'}};
    log.apply('item/started', compact);
    expect(log.replyCount, 95);
    log.apply('item/completed', compact);
    expect(log.replyCount, 0);
    log.apply('item/agentMessage/delta', {'itemId': 'new', 'delta': 'Да'});
    log.apply('thread/compacted', {'turnId': 't'});
    expect(log.replyCount, 1);
  });

  test('вложенная ошибка лимита и восстановление после сжатия из истории', () {
    final log = ChatLog();
    final failed = {'id': 'bad', 'status': 'failed', 'error': {
      'message': 'HTTP 400: {"code":"session_turn_limit_exceeded"}',
    }};
    log.load({'turns': [failed]});
    expect(log.limitReached, isTrue);
    expect(log.entries.single.text, limitMessage);
    log.load({'turns': [failed, {'id': 'ok', 'status': 'completed', 'items': [
      {'type': 'contextCompaction', 'id': 'c'},
      {'type': 'agentMessage', 'id': 'new', 'text': 'Новый ответ'},
    ]}]});
    expect(log.nearLimit, isFalse);
    expect(log.replyCount, 1);
  });

  test('лимит дочернего агента не блокирует основной чат', () {
    final log = ChatLog();
    log.apply('item/completed', {'item': {
      'type': 'collabAgentToolCall', 'id': 'close', 'tool': 'closeAgent',
      'status': 'failed', 'agentsStates': {'child': {
        'status': 'errored', 'message': 'session_turn_limit_exceeded',
      }},
    }});
    expect(log.limitReached, isFalse);
    expect(log.entries.single.output, contains('Агент достиг лимита'));
  });

  test('снимок без подписи не теряется в истории и не выводит данные', () {
    final log = ChatLog();
    log.apply('item/started', {'item': {
      ...userItem('img', null, ''),
      'content': [{'type': 'image', 'url': 'data:image/png;base64,AAAA'}],
    }});
    expect(log.entries.single.text, '[Изображение]');
  });

  test('события агентов обновляют одну карточку и сохраняют результат', () {
    final log = ChatLog();
    final item = <String, dynamic>{
      'type': 'collabAgentToolCall', 'id': 'operation', 'tool': 'wait',
      'status': 'inProgress', 'receiverThreadIds': ['child'],
    };
    log.apply('item/started', {'item': item});
    expect(log.entries.single.text, contains('в работе'));
    log.apply('item/completed', {'item': {
      ...item, 'status': 'completed',
      'agentsStates': {'child': {'status': 'completed', 'message': 'Готово'}},
    }});
    expect(log.entries.single.kind, EntryKind.agent);
    expect(log.entries.single.text, contains('завершено'));
    expect(log.entries.single.output, contains('Готово'));
  });

  test('отказ клиента не путается с ошибкой ключа или лимитом', () {
    expect(describeTurnError({'message': 'API Error: 403 Upstream provider returned HTTP 403'}),
        contains('запретил доступ'));
    expect(describeTurnError({'message': '403 Forbidden: client_not_allowed'}),
        contains('не разрешает этот клиент'));
    expect(describeTurnError({'message': '429 Too Many Requests'}),
        contains('лимит'));
  });

  test('ошибка без turn/completed освобождает отправку', () {
    final log = ChatLog()..addLocalUser('запрос', 'c');
    log.apply('error', {'turnId': 't', 'willRetry': true});
    expect(log.turnActive, isTrue);
    log.apply('error', {'turnId': 't', 'willRetry': false});
    expect(log.notice, isNull);
    expect(log.turnActive, isFalse);
  });

  test('поздняя ошибка не отменяет подтверждённый запрос', () {
    final log = ChatLog()..addLocalUser('x', 'c');
    log.apply('item/started', {'item': userItem('u', 'c', 'x')});
    log.turnAccepted('new');
    expect(log.failLocalUser('c'), isFalse);
    log.apply('turn/completed', {
      'turn': {'id': 'old', 'status': 'completed'},
    });
    expect(log.turnActive, isTrue);
    expect(log.turnId, 'new');
    expect(log.entries.single.text, 'x');
  });

  test('своё сообщение не дублируется', () {
    final log = ChatLog()..addLocalUser('привет', 'c1');
    for (final m in ['item/started', 'item/completed']) {
      log.apply(m, {'item': userItem('i1', 'c1', 'привет')});
    }
    expect(log.entries.map((e) => e.text), ['привет']);
  });

  test('команда строкой, вывод и код выхода', () {
    final log = ChatLog();
    final item = <String, dynamic>{
      'type': 'commandExecution',
      'id': 'c',
      'command': 'ls /x',
      'status': 'inProgress',
    };
    log.apply('item/started', {'item': item});
    log.apply('item/commandExecution/outputDelta',
        {'itemId': 'c', 'delta': 'нет файла'});
    log.apply('item/completed', {
      'item': {...item, 'status': 'failed', 'exitCode': 2},
    });
    expect(log.entries.single.display, '\$ ls /x\nнет файла\nКод выхода: 2');
  });

  test('запрещённые изменения не показаны как применённые', () {
    final log = ChatLog();
    log.apply('item/completed', {
      'item': {
        'type': 'fileChange',
        'id': 'f',
        'status': 'declined',
        'changes': [
          {'path': 'a.txt'},
        ],
      },
    });
    expect(log.entries.single.text, 'Изменения файлов запрещены:\n• a.txt');
  });

  test('ошибка хода видна один раз', () {
    final log = ChatLog()..addLocalUser('x', 'c');
    final error = {'message': 'unexpected status 401 Unauthorized: ...'};
    log.apply('error', {'turnId': 't', 'willRetry': true, 'error': error});
    expect(log.notice, isNotNull);
    log.apply('error', {'turnId': 't', 'willRetry': false, 'error': error});
    log.apply('turn/completed', {
      'turn': {'id': 't', 'status': 'failed', 'error': error},
    });
    final errors = log.entries.where((e) => e.kind == EntryKind.error);
    expect(errors.single.text, contains('API-ключ'));
    expect(log.turnActive, isFalse);
    expect(log.notice, isNull);
  });

  test('перезагрузка восстанавливает активный ход и не теряет текст', () {
    final log = ChatLog();
    log.apply('item/agentMessage/delta', {'itemId': 'a', 'delta': 'Привет, мир'});
    log.load({
      'turns': [
        {
          'id': 't1',
          'status': 'inProgress',
          'items': [
            userItem('u', null, 'hi'),
            {'type': 'agentMessage', 'id': 'a', 'text': 'Привет'},
          ],
        },
      ],
    });
    expect(log.entries.map((e) => e.text), ['hi', 'Привет, мир']);
    expect(log.turnActive, isTrue);
    expect(log.turnId, 't1');
  });

  test('неудачная отправка убирает сообщение', () {
    final log = ChatLog()..addLocalUser('x', 'c');
    log.failLocalUser('c');
    expect(log.entries, isEmpty);
    expect(log.turnActive, isFalse);
  });
}
