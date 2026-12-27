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
  testWidgets('фильтр сохраняет запрос и показывает историю автора без запроса', (tester) async {
    await openSearch(tester, [
      ChatEntry(EntryKind.user, '1', 'Старая задача'),
      ChatEntry(EntryKind.assistant, '2', 'Новый ответ'),
      ChatEntry(EntryKind.user, '3', 'Новый вопрос'),
    ]);
    final field = find.byType(TextField);
    await tester.enterText(field, 'новый');
    await tester.pumpAndSettle();
    expect(find.text('Найдено сообщений: 2'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Мои'));
    await tester.pumpAndSettle();
    expect(find.text('Найдено сообщений: 1'), findsOneWidget);
    expect(find.text('Вы'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Лоцман'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, 'новый');
    expect(find.text('Вы'), findsNothing);
    expect(find.widgetWithText(ListTile, 'Лоцман'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Мои'));
    await tester.tap(find.byTooltip('Очистить поиск'));
    await tester.pumpAndSettle();
    expect(find.text('Найдено сообщений: 2'), findsOneWidget);
    expect(find.text('Вы'), findsNWidgets(2));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Все'));
    await tester.pumpAndSettle();
    expect(find.text('Введите слово или фразу'), findsOneWidget);
  });

  testWidgets('на узком экране с клавиатурой доступны фильтры и закрытие', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    await openSearch(tester, [
      ChatEntry(EntryKind.error, '1', 'Сбой связи'),
      ChatEntry(EntryKind.agent, '2', 'Сбой агента'),
    ]);
    await tester.enterText(find.byType(TextField), 'сбой');
    await tester.pumpAndSettle();
    final agents = find.widgetWithText(ChoiceChip, 'Агенты');
    await tester.ensureVisible(agents);
    await tester.pumpAndSettle();
    expect(agents.hitTestable(), findsOneWidget);
    await tester.tap(agents);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Найдено сообщений: 1'), findsOneWidget);
    expect(find.text('Агент').hitTestable(), findsOneWidget);
    expect(find.byTooltip('Закрыть поиск').hitTestable(), findsOneWidget);
  });

  testWidgets('поиск не показывает служебное дополнение к запросу', (tester) async {
    final entry = ChatEntry(EntryKind.user, '1', 'Сделай пуш\n$gitApprovalHint');
    await openSearch(tester, [entry]);
    await tester.enterText(find.byType(TextField), 'sandbox_permissions');
    await tester.pumpAndSettle();
    expect(find.text('Ничего не найдено'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'пуш');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Вы'));
    await tester.pumpAndSettle();
    expect(tester.widget<SelectableText>(find.byType(SelectableText)).data, 'Сделай пуш');
    expect(entry.text, endsWith(gitApprovalHint));
  });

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

  testWidgets('отказ буфера обмена не закрывает поиск', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') throw PlatformException(code: 'denied');
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await openSearch(tester, [ChatEntry(EntryKind.user, '1', 'Текст')]);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Мои'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Копировать сообщение'));
    await tester.pumpAndSettle();
    expect(find.text('Не удалось скопировать сообщение'), findsOneWidget);
    expect(find.byType(ChatSearch), findsOneWidget);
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
