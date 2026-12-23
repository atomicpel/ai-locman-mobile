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
    expect(errors.single.text, contains('codex login'));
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
