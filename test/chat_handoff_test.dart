import 'package:ai_locman_mobile/chat_handoff.dart';
import 'package:ai_locman_mobile/chat_log.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('выжимка не переносит служебную приписку к запросу Git', () {
    final entry = ChatEntry(EntryKind.user, '1', 'Отправь изменения на GitHub\n$gitApprovalHint');
    final summary = buildHandoff([entry]);
    expect(summary, contains('Отправь изменения на GitHub'));
    expect(summary, isNot(contains('Если для запрошенной Git-операции')));
    expect(entry.text, endsWith(gitApprovalHint));
  });

  test('пустая история и служебные записи не дают сводки', () {
    expect(buildHandoff([]), isEmpty);
    expect(buildHandoff([
      ChatEntry(EntryKind.system, '', 'Инструмент'),
      ChatEntry(EntryKind.command, '', 'Команда', output: 'лог'),
      ChatEntry(EntryKind.agent, '', 'Агент'),
      ChatEntry(EntryKind.assistant, '', 'Выбор: навык пример — проверка'),
    ]), isEmpty);
  });

  test('сохраняет цель и последние три запроса с итоговыми ответами', () {
    final summary = buildHandoff([
      ChatEntry(EntryKind.user, '', 'Собери отчёт'),
      for (var index = 1; index <= 4; index++) ...[
        ChatEntry(EntryKind.user, '', 'Запрос $index'),
        ChatEntry(EntryKind.assistant, '', 'Проверяю'),
        ChatEntry(EntryKind.assistant, '', 'Итог $index'),
      ],
    ]);
    expect(summary, startsWith('Исходная цель: Собери отчёт'));
    expect(summary, contains('Запрос 2\n— Запрос 3\n— Запрос 4'));
    expect(summary, contains('Итог 2\n— Итог 3\n— Итог 4'));
    expect(summary, isNot(contains('Проверяю')));
    expect(summary, isNot(contains('1')));
  });

  test('исключает секреты, код, длинные данные и служебные поля', () {
    final summary = buildHandoff([
      ChatEntry(EntryKind.user, '', 'Проверь API_KEY=private1\nпароль: private2'),
      ChatEntry(EntryKind.assistant, '',
          'Bearer private3\nghp_private4\n```private5```\n${'X' * 900}\nГотово',
          output: 'private6', footer: 'private7'),
    ]);
    expect(summary, isNot(contains('private')));
    expect(summary, isNot(contains('XXX')));
    expect(summary, contains('Готово'));
  });

  test('находит остаток работы за пределами короткого результата', () {
    final summary = buildHandoff([
      ChatEntry(EntryKind.assistant, '', '${'текст ' * 500}\nОсталось проверить'),
    ]);
    expect(summary.length, lessThan(1000));
    expect(summary, endsWith('— Осталось проверить'));
  });

  test('переносит конец цели и список из середины предыдущего ответа', () {
    final summary = buildHandoff([
      ChatEntry(EntryKind.user, '', '${'цель ' * 500}без публикации'),
      ChatEntry(EntryKind.assistant, '', '${'текст ' * 500}\n**Осталось:**\n'
          '1. Проверить APK\n2. Проверить Telegram\n${'текст ' * 500}'),
      ChatEntry(EntryKind.user, '', 'Статус?'),
      ChatEntry(EntryKind.assistant, '', 'Продолжаю'),
    ]);
    expect(summary, contains('без публикации'));
    expect(summary, contains('Проверить APK'));
    expect(summary, contains('Проверить Telegram'));
  });

  test('использует последние состояния агентов без их логов и идентификаторов', () {
    final log = ChatLog()..addLocalUser('Сборка', 'request');
    for (final state in ['running', 'failed']) {
      log.apply('item/completed', {
        'item': {
          'type': 'collabAgentToolCall', 'id': state, 'status': 'completed',
          'agentsStates': {'privateId': {'status': state, 'message': 'privateLog'}},
        },
      });
    }
    final summary = buildHandoff(log.entries);
    expect(summary, contains('Агенты: ошибка: 1'));
    expect(summary, isNot(contains('в работе')));
    expect(summary, isNot(contains('private')));
  });

  test('различает ожидание, остановку и ошибку без текста ошибки', () {
    final entries = [ChatEntry(EntryKind.user, '', 'Продолжи')];
    expect(buildHandoff(entries), contains('нет ответа'));
    entries.add(ChatEntry(EntryKind.system, 'stop:1', 'Остановлено'));
    expect(buildHandoff(entries), contains('прерван'));
    entries.add(ChatEntry(EntryKind.error, '', 'сырой лог'));
    expect(buildHandoff(entries), contains('ошибкой'));
    expect(buildHandoff(entries), isNot(contains('сырой лог')));
  });
}
