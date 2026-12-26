import 'dart:async';

import 'package:ai_locman_mobile/chat_log.dart';
import 'package:ai_locman_mobile/chat_search.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> openSearch(WidgetTester tester, List<ChatEntry> entries) async {
  await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
  final context = tester.element(find.byType(Scaffold));
  unawaited(showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => SafeArea(child: ChatSearch(entries)),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('пустой чат и закрытие поиска', (tester) async {
    await openSearch(tester, []);
    expect(find.text('В чате пока нет сообщений'), findsOneWidget);
    await tester.tap(find.byTooltip('Закрыть поиск'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatSearch), findsNothing);
  });

  testWidgets('буквальный поиск без регистра, новые сообщения первыми', (tester) async {
    await openSearch(tester, [
      ChatEntry(EntryKind.user, '1', 'Тест. Тест.'),
      ChatEntry(EntryKind.assistant, '2', 'Тесты'),
      ChatEntry(EntryKind.command, '3', 'Запуск', output: 'ТЕСТ.'),
    ]);
    final field = find.byType(TextField);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.enterText(field, ' тест. ');
    await tester.pumpAndSettle();
    expect(find.text('Найдено сообщений: 2'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Команда')).dy,
        lessThan(tester.getTopLeft(find.text('Вы')).dy));
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.enterText(field, 'нет совпадений');
    await tester.pump();
    expect(find.text('Ничего не найдено'), findsOneWidget);
    await tester.tap(find.byTooltip('Очистить поиск'));
    await tester.pump();
    expect(find.text('Введите слово или фразу'), findsOneWidget);
  });

  testWidgets('просмотр и копирование всего сообщения вместо фрагмента', (tester) async {
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'] as String;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final entry = ChatEntry(EntryKind.agent, '1', 'Описание ' * 30, footer: 'Готово');
    await openSearch(tester, [entry]);
    await tester.enterText(find.byType(TextField), 'готово');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Агент'));
    await tester.pumpAndSettle();
    expect(tester.widget<SelectableText>(find.byType(SelectableText)).data, entry.display);
    await tester.tap(find.text('Копировать'));
    await tester.pumpAndSettle();
    expect(copied, entry.display);
  });
}
