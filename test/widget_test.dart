import 'dart:async' show Completer;
import 'dart:convert';

import 'package:ai_locman_mobile/codex_client.dart';
import 'package:ai_locman_mobile/connection_keeper.dart';
import 'package:ai_locman_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeClient extends CodexClient {
  FakeClient({super.appVersion});

  int cpuReads = 0;
  bool failLoad = false;
  bool failAgents = false;
  final calls = <String>[];
  Map<String, dynamic>? lastTurn;
  Map<String, dynamic>? lastStart;
  bool loop = false;
  String? resumeFailure;
  int historySize = 0;
  String? resumedModel;
  Map<String, dynamic>? lastFork;
  bool failStart = false;
  bool failTurns = false;
  Completer<void>? turnGate;
  bool customProvider = false;

  @override
  bool get connected => true;

  @override
  Future<void> connect(String url, String token) async {}

  @override
  Future<Map<String, dynamic>> request(
      String method, Map<String, dynamic> params,
      {Duration timeout = const Duration(seconds: 120)}) async {
    calls.add(method);
    if (method == 'skills/list') {
      return {'data': [{'skills': [
        {'enabled': true, 'name': 'api-design', 'path': '/design/SKILL.md',
          'description': 'Design API endpoints'},
        {'enabled': true, 'name': 'custom', 'path': '/custom/SKILL.md',
          'description': 'Описание с сервера'},
        {'enabled': false, 'name': 'disabled', 'path': '/disabled/SKILL.md'},
      ]}]};
    }
    if (method == 'fs/getMetadata') {
      return {'isDirectory': true, 'isSymlink': params['path'] == '/root/link'};
    }
    if (method == 'fs/readDirectory') {
      if (failAgents) throw const CodexRpcException('Нет каталога');
      return {'entries': [
        if (params['path'] == '/root') {'fileName': 'link', 'isDirectory': true},
        {'fileName': 'architect.md', 'isFile': true},
        {'fileName': 'reviewer.toml', 'isFile': true},
        {'fileName': '../bad.md', 'isFile': true},
      ]};
    }
    if (method == 'account/read') {
      return {
        'requiresOpenaiAuth': !customProvider,
        'account': null,
      };
    }
    if (method == 'thread/list') {
      expect(params['modelProviders'], isEmpty);
      expect(params['sortKey'], 'updated_at');
      final first = params['cursor'] == null;
      if (!first) expect(params['cursor'], 'next');
      return {
        'data': [
          {'id': 'one', 'name': 'Первый', 'modelProvider': 'a'},
          if (!first) {'id': 'two', 'name': 'Второй', 'modelProvider': 'b',
            'preview': 'Интеграция'},
        ],
        if (first || loop) 'nextCursor': 'next',
      };
    }
    if (method == 'modelProvider/list') {
      return {'data': [{'id': 'fcc'}, {'id': 'custom'}]};
    }
    if (method == 'thread/read') {
      return {'thread': {'id': params['threadId'], 'turns': [
        {'id': 'turn', 'status': 'completed', 'items': [
          {'type': 'agentMessage', 'id': 'item', 'text': 'История доступна'},
          for (var index = 0; index < historySize; index++)
            {'type': 'userMessage', 'id': 'msg-$index', 'content': [
              {'type': 'text', 'text': 'Сообщение $index'},
            ]},
        ]},
      ]}};
    }
    if (method == 'thread/resume' && resumeFailure != null) {
      throw CodexRpcException(resumeFailure!);
    }
    if (method == 'thread/resume') {
      return {'model': resumedModel ?? params['model']};
    }
    if (method == 'thread/fork') {
      lastFork = params;
      return {'model': params['model'], 'modelProvider': params['modelProvider'], 'thread': {'id': 'copy'}};
    }
    if (method == 'fs/readFile') {
      if (failLoad && params['path'] == '/proc/loadavg') {
        throw const CodexRpcException('Нет данных');
      }
      final sample = switch (params['path']) {
        '/proc/stat' => cpuReads++ == 0 ? 'cpu  10 0 0 90 0 0 0 0 0 0'
            : 'cpu  35 0 0 155 10 0 0 0 5 0',
        '/proc/meminfo' => 'MemTotal: 2048000 kB\nMemAvailable: 512000 kB\nSwapTotal: 204800 kB\nSwapFree: 153600 kB',
        '/proc/uptime' => '90060.00 12.01',
        '/proc/loadavg' => '0.12 0.34 0.56 1/200 42',
        _ => null,
      };
      if (sample != null) return {'dataBase64': base64Encode(utf8.encode(sample))};
      expect(params['path'], endsWith('/run/fcc-models.json'));
      return {'dataBase64': base64Encode(utf8.encode(jsonEncode({
        'vendor/example:free': 'Пример FCC', 'vendor/other': 'Другой',
      })))};
    }
    if (method == 'model/list') {
      return {'data': [{'model': 'vendor/example', 'displayName': 'Пример'}]};
    }
    if (method == 'thread/start') {
      lastStart = params;
      if (failStart) throw const CodexRpcException('Не удалось создать чат');
      return {
        'thread': {'id': 'new'},
        'model': params['model'],
        'modelProvider': params['modelProvider'],
      };
    }
    if (method == 'turn/start') {
      if (turnGate != null) await turnGate!.future;
      if (failTurns) throw const CodexRpcException('сбой');
      lastTurn = params;
      return {
        'turn': {'id': 'turn1'},
      };
    }
    return <String, dynamic>{};
  }

  void notify(String method, Map<String, dynamic> params) =>
      handleMessage(jsonEncode({'method': method, 'params': params}));
}

Future<FakeClient> openChat(WidgetTester tester, {XFile? image, bool resume = false}) async {
  final client = FakeClient();
  final keeper = ConnectionKeeper(client);
  await keeper.connect('ws://x', 't');
  addTearDown(keeper.dispose);
  await tester.pumpWidget(MaterialApp(
    home: ChatPage(
      client: client,
      keeper: keeper,
      threadId: 't1',
      title: 'Чат',
      pickImage: () async => image,
      resume: resume,
    ),
  ));
  return client;
}

const pixel = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

Future<void> attach(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Ещё'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Прикрепить скриншот или фото'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('лимит: выжимка в новый чат без отправки', (tester) async {
    final client = await openChat(tester, resume: true);
    await tester.pumpAndSettle();
    client.notify('error', {'threadId': 't1', 'turnId': 'bad',
      'error': {'message': 'HTTP 400: session_turn_limit_exceeded'}});
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Лимит достигнут'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Новый чат с выжимкой'));
    await tester.pumpAndSettle();
    expect(client.calls, contains('thread/start'));
    expect(client.lastTurn, isNull);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        contains('История доступна'));
  });

  testWidgets('сжатие через RPC без отправки текстовой команды', (tester) async {
    final client = await openChat(tester, resume: true);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('≈1/100'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сжать чат'));
    await tester.pumpAndSettle();
    expect(client.calls, contains('thread/compact/start'));
    expect(client.lastTurn, isNull);
    expect(find.text('Сжимаем чат…'), findsOneWidget);
    client.notify('thread/compacted', {'threadId': 't1', 'turnId': 'c'});
    await tester.pumpAndSettle();
    expect(find.textContaining('≈0/100'), findsOneWidget);
  });

  testWidgets('скриншот отправляется без подписи только по кнопке', (tester) async {
    final client = await openChat(tester, image: XFile.fromData(base64Decode(pixel)));
    await attach(tester);
    expect(find.byTooltip('Удалить изображение'), findsOneWidget);
    expect(client.lastTurn, isNull);
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pump();
    expect(client.lastTurn!['input'], [{'type': 'image', 'url': 'data:image/png;base64,$pixel'}]);
    expect(find.byTooltip('Удалить изображение'), findsNothing);
  });

  testWidgets('после отказа можно удалить снимок и отправить только текст', (tester) async {
    final client = await openChat(tester, image: XFile.fromData(base64Decode(pixel)))
      ..failTurns = true;
    await attach(tester);
    await tester.enterText(find.byType(TextField), 'Ошибка');
    await tester.pump();
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Удалить изображение'));
    await tester.pump();
    client.failTurns = false;
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pump();
    expect(client.lastTurn!['input'], [{'type': 'text', 'text': 'Ошибка'}]);
  });

  testWidgets('три быстрых открытия истории создают один экран', (tester) async {
    final client = FakeClient()..customProvider = true;
    final keeper = ConnectionKeeper(client);
    await keeper.connect('ws://x', 't');
    addTearDown(keeper.dispose);
    await tester.pumpWidget(MaterialApp(home: HomePage(client: client,
        keeper: keeper, cwd: '/root', serverUrl: 'ws://x', onDisconnect: () {})));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Чаты'));
    await tester.pumpAndSettle();
    final open = tester.widget<ListTile>(find.widgetWithText(ListTile, 'Первый')).onTap!;
    open();
    open();
    open();
    await tester.pumpAndSettle();
    expect(find.byType(ChatPage, skipOffstage: false), findsOneWidget);
    expect(client.calls.where((method) => method == 'thread/read'), hasLength(1));
  });

  testWidgets('из проекта открывается только выбранный чат', (tester) async {
    final client = FakeClient()..customProvider = true;
    final keeper = ConnectionKeeper(client);
    await keeper.connect('ws://x', 't');
    addTearDown(keeper.dispose);
    await tester.pumpWidget(MaterialApp(home: HomePage(client: client,
        keeper: keeper, cwd: '/root', serverUrl: 'ws://x', onDisconnect: () {})));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Чаты'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Проекты'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Без папки'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.text('Первый')));
    await tester.pumpAndSettle();
    expect(tester.widget<ChatPage>(find.byType(ChatPage)).threadId, 'one');
    expect(client.calls.where((call) => call == 'thread/read'), hasLength(1));
  });

  testWidgets('модель применяется только при отправке и сохраняется при отказе', (tester) async {
    final client = await openChat(tester)..failTurns = true;
    await tester.tap(find.byTooltip('Ещё'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Модель чата'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Пример'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Выбрать'));
    await tester.pumpAndSettle();
    expect(client.calls, isNot(contains('turn/start')));
    await tester.enterText(find.byType(TextField), 'Проверка');
    await tester.pump();
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pumpAndSettle();
    expect(find.text('vendor/example'), findsOneWidget);
    client.failTurns = false;
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pump();
    expect(client.lastTurn?['model'], 'vendor/example');
    expect(client.lastTurn?.containsKey('modelProvider'), isFalse);
  });

  testWidgets('перенаправление видно после уведомления и только в своём чате', (tester) async {
    final client = await openChat(tester);
    void reroute(String thread) => client.notify('model/rerouted', {
      'threadId': thread, 'fromModel': 'first', 'toModel': 'second',
    });
    reroute('another');
    await tester.pumpAndSettle();
    expect(find.text('⚠ Перенаправление'), findsNothing);
    reroute('t1');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    await tester.tap(find.text('⚠ Перенаправление'));
    await tester.pumpAndSettle();
    expect(find.text('first → second'), findsOneWidget);
    await tester.tap(find.text('Скрыть предупреждение'));
    await tester.pumpAndSettle();
    expect(find.text('⚠ Перенаправление'), findsNothing);
    expect(client.threadModel('t1'), isNull);
    expect(client.lastTurn, isNull);
  });

  testWidgets('повторное открытие выбора агентов не наслаивает окна', (tester) async {
    final client = await openChat(tester);
    await tester.pumpAndSettle();
    final open = tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.groups_outlined)).onPressed!;
    open();
    open();
    open();
    await tester.pumpAndSettle();
    expect(find.text('Агенты'), findsOneWidget);
    expect(client.calls.where((method) => method == 'skills/list'), hasLength(1));
  });

  testWidgets('меню и каталог агентов не рисуются одновременно', (tester) async {
    await openChat(tester);
    await tester.tap(find.byTooltip('Ещё'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Агенты и навыки'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byType(BottomSheet).evaluate().length, lessThanOrEqualTo(1));
    await tester.pumpAndSettle();
    expect(find.text('Агенты'), findsOneWidget);
  });

  testWidgets('агенты: узкий экран, клавиатура, смена вкладок и возврат', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 520);
    addTearDown(tester.view.reset);
    await openChat(tester);
    await tester.tap(find.byTooltip('Выбрать агентов и навыки'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Агенты'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'arch');
    tester.view.viewInsets = const FakeViewPadding(bottom: 370);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(find.text('architect'), findsOneWidget);
    await tester.tap(find.text('architect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('К сообщению (1)'));
    await tester.pumpAndSettle();
    expect(find.byType(InputChip), findsOneWidget);
    expect(find.byType(ErrorWidget), findsNothing);
  });

  testWidgets('ошибка агентов: повторить, закрыть, снова открыть без дубликатов', (tester) async {
    final client = await openChat(tester)..failAgents = true;
    final open = find.byTooltip('Выбрать агентов и навыки');
    await tester.tap(open);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Агенты'));
    await tester.pumpAndSettle();
    expect(find.text('Каталог недоступен. Повторить'), findsOneWidget);
    client.failAgents = false;
    await tester.tap(find.text('Каталог недоступен. Повторить'));
    await tester.pumpAndSettle();
    expect(find.text('architect'), findsOneWidget);
    await tester.tap(find.byTooltip('Закрыть каталог'));
    await tester.pumpAndSettle();
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(client.lastTurn, isNull);
  });

  testWidgets('раскрытие события агента в чате и сводке при обновлении', (tester) async {
    final client = await openChat(tester);
    void event(String status) => client.notify('item/completed', {'threadId': 't1', 'item': {
      'type': 'collabAgentToolCall', 'id': 'spawn', 'tool': 'spawnAgent',
      'status': status, 'receiverThreadIds': ['child_1'],
      'agentsStates': {'child_1': {'status': status, 'message': '**Проверка** завершена'}},
    }});
    event('inProgress');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ExpansionTile));
    await tester.pump(const Duration(milliseconds: 50));
    event('completed');
    await tester.pumpAndSettle();
    expect(find.byType(ExpansionTile), findsOneWidget);
    await tester.tap(find.byTooltip('Сводка'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ExpansionTile).last);
    await tester.pumpAndSettle();
    expect(find.byType(ErrorWidget), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('избранное сохраняется только на своём сервере', (tester) async {
    final client = FakeClient()..customProvider = true;
    final keeper = ConnectionKeeper(client);
    await keeper.connect('ws://x', 't');
    addTearDown(keeper.dispose);
    Future<void> catalog(String server) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(MaterialApp(home: HomePage(client: client,
          keeper: keeper, cwd: '/root', serverUrl: server, onDisconnect: () {})));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Модели'));
      await tester.pumpAndSettle();
    }
    await catalog('ws://x');
    await tester.tap(find.byTooltip('В избранное').first);
    await tester.pumpAndSettle();
    await catalog('ws://x');
    expect(find.byTooltip('Убрать из избранного'), findsOneWidget);
    await catalog('ws://y');
    expect(find.byTooltip('Убрать из избранного'), findsNothing);
  });

  group('Отправка с HomePage', () {
    const prompt = 'Проверь проект';
    final input = find.byWidgetPredicate((widget) =>
        widget is TextField && widget.decoration?.hintText == 'Спросите…');

    Future<void> send(WidgetTester tester, FakeClient client, {bool photo = false}) async {
      final keeper = ConnectionKeeper(client);
      await keeper.connect('ws://x', 't');
      addTearDown(keeper.dispose);
      await tester.pumpWidget(MaterialApp(
        home: HomePage(client: client, keeper: keeper, cwd: '/root',
            pickImage: () async => XFile.fromData(base64Decode(pixel)),
            serverUrl: 'ws://x', onDisconnect: () {}),
      ));
      await tester.pumpAndSettle();
      expect(input, findsOneWidget);
      if (photo) {
        await tester.tap(find.byTooltip('Прикрепить скриншот или фото'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Удалить изображение'), findsOneWidget);
        expect(client.lastTurn, isNull);
      } else {
        await tester.enterText(input, prompt);
      }
      await tester.pump();
      await tester.tap(find.byTooltip('Отправить'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(client.calls.where((call) => call == 'thread/start'), hasLength(1));
    }

    testWidgets('с главной можно отправить один снимок без текста', (tester) async {
      final client = FakeClient()..customProvider = true;
      await send(tester, client, photo: true);
      expect(client.calls.where((call) => call == 'turn/start'), hasLength(1));
      expect(client.lastTurn?['input'], [{'type': 'image', 'url': 'data:image/png;base64,$pixel'}]);
    });

    testWidgets('снимок остаётся на главной, если чат не создан', (tester) async {
      final client = FakeClient()..customProvider = true..failStart = true;
      await send(tester, client, photo: true);
      expect(find.byTooltip('Удалить изображение'), findsOneWidget);
      expect(client.calls, isNot(contains('turn/start')));
    });

    testWidgets('ChatPage автоматически отправляет initialPrompt ровно один раз',
        (tester) async {
      final client = FakeClient()..customProvider = true;
      await send(tester, client);
      final chat = tester.widget<ChatPage>(find.byType(ChatPage));
      expect(chat.initialPrompt, prompt);
      expect(chat.threadId, 'new');
      expect(client.calls, contains('turn/start'));
      tester.element(find.byType(ChatPage)).markNeedsBuild();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(client.calls.where((call) => call == 'turn/start'), hasLength(1));
      expect(client.lastTurn?['threadId'], 'new');
      expect(client.lastTurn?['input'], [
        {'type': 'text', 'text': prompt},
      ]);
    });

    testWidgets('ошибка startThread сохраняет ввод на главной', (tester) async {
      final client = FakeClient()
        ..customProvider = true
        ..failStart = true;
      await send(tester, client);
      expect(find.byType(HomePage), findsOneWidget);
      expect(find.byType(ChatPage), findsNothing);
      expect(client.calls, isNot(contains('turn/start')));
      final editable = find.descendant(
          of: input, matching: find.byType(EditableText));
      expect(tester.widget<EditableText>(editable).controller.text, prompt);
    });
  });

  testWidgets('сводка показывает события текущего чата', (tester) async {
    await openChat(tester);
    await tester.tap(find.byTooltip('Сводка'));
    await tester.pumpAndSettle();
    expect(find.text('Сводка чата'), findsOneWidget);
    expect(find.text('Запросов: 0 · Событий: 0'), findsOneWidget);
  });

  testWidgets('жирная ссылка отображается без разметки, локальный URI не открывается', (tester) async {
    final client = await openChat(tester);
    client.notify('item/completed', {'threadId': 't1', 'item': {
      'type': 'agentMessage', 'id': 'answer',
      'text': '**[📥 Скачать APK](https://github.com/example)**\n\n'
          'Открыть **GitHub Releases**\n\n[Локальный файл](file:///tmp/example)',
    }});
    await tester.pumpAndSettle();
    expect(find.text('📥 Скачать APK', findRichText: true), findsWidgets);
    expect(find.text('Ссылки · 1'), findsOneWidget);
    expect(find.textContaining('**', findRichText: true), findsNothing);
    expect(find.textContaining('https://github.com/example', findRichText: true), findsNothing);
    await tester.tap(find.text('Локальный файл', findRichText: true).last);
    await tester.pump();
    expect(find.text('Не удалось открыть ссылку в браузере'), findsOneWidget);
  });

  testWidgets('превью ответа не показывает синтаксис ссылки', (tester) async {
    final client = await openChat(tester);
    client.notify('item/completed', {'threadId': 't1', 'item': {
      'type': 'agentMessage', 'id': 'long',
      'text': '**[Скачать APK](https://github.com/example)**\n\n${List.filled(60, 'текст').join(' ')}',
    }});
    await tester.pumpAndSettle();
    expect(find.textContaining('Скачать APK'), findsOneWidget);
    expect(find.textContaining('**['), findsNothing);
  });

  test('модель закреплена за чатом, подмена при восстановлении отклоняется', () async {
    final client = FakeClient();
    await client.resumeThread('one', model: 'chosen');
    await client.startTurn('one', 'Текст', 'msg');
    expect(client.lastTurn?['model'], 'chosen');
    expect(client.threadModel('two'), isNull);
    client.resumedModel = 'other';
    await expectLater(client.resumeThread('one'), throwsA(isA<CodexRpcException>()));
    expect(client.threadModel('one'), 'chosen');
  });

  testWidgets('переподключение сохраняет место чтения и следует за концом', (tester) async {
    final client = await openChat(tester, resume: true);
    final keeper = tester.widget<ChatPage>(find.byType(ChatPage)).keeper;
    await tester.pumpAndSettle();
    client.historySize = 35;
    await keeper.connect('ws://x', 't');
    await tester.pumpAndSettle();
    final list = find.byType(ListView);
    final position = tester.widget<ListView>(list).controller!.position;
    expect(position.extentAfter, lessThan(1));
    await tester.drag(list, const Offset(0, 750));
    await tester.pumpAndSettle();
    final offset = position.pixels;
    expect(position.extentAfter, greaterThan(24));
    client.historySize++;
    await keeper.connect('ws://x', 't');
    await tester.pumpAndSettle();
    expect(position.pixels, closeTo(offset, 1));
    await tester.tap(find.byTooltip('К последнему сообщению'));
    await tester.pumpAndSettle();
    client.historySize++;
    await keeper.connect('ws://x', 't');
    await tester.pumpAndSettle();
    expect(position.extentAfter, lessThan(1));
  });

  testWidgets('кнопка возвращает к последнему сообщению и исчезает', (tester) async {
    final client = await openChat(tester);
    final down = find.byTooltip('К последнему сообщению');
    for (var index = 0; index < 35; index++) {
      client.notify('item/completed', {'threadId': 't1', 'item': {
        'type': 'userMessage', 'id': 'msg-$index',
        'content': [{'type': 'text', 'text': 'Сообщение $index'}],
      }});
    }
    await tester.pumpAndSettle();
    expect(down, findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, 750));
    await tester.pumpAndSettle();
    expect(down, findsOneWidget);
    client.notify('item/completed', {'threadId': 't1', 'item': {
      'type': 'agentMessage', 'id': 'latest', 'text': 'Последний ответ',
    }});
    await tester.pumpAndSettle();
    expect(down, findsOneWidget);
    await tester.tap(down);
    await tester.pumpAndSettle();
    expect(find.text('Последний ответ').hitTestable(), findsOneWidget);
    expect(down, findsNothing);
  });

  testWidgets('Сервер: метрики Linux обновляются только на вкладке', (tester) async {
    final client = FakeClient()..customProvider = true;
    final keeper = ConnectionKeeper(client);
    await keeper.connect('ws://x', 't');
    addTearDown(keeper.dispose);
    await tester.pumpWidget(MaterialApp(home: HomePage(client: client,
        keeper: keeper, cwd: '/root', serverUrl: 'ws://x', onDisconnect: () {})));
    await tester.pumpAndSettle();
    expect(client.cpuReads, 0);
    await tester.tap(find.text('Сервер'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('25%'), findsOneWidget);
    expect(find.text('1500 из 2000 МиБ (75%)'), findsOneWidget);
    expect(find.text('0.12 / 0.34 / 0.56'), findsOneWidget);
    expect(find.text('1 д 1 ч 1 мин'), findsOneWidget);
    expect(find.text('50 из 200 МиБ (25%)'), findsOneWidget);
    client.failLoad = true;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('0.12 / 0.34 / 0.56'), findsNothing);
    expect(find.text('50 из 200 МиБ (25%)'), findsOneWidget);
    expect(find.text('1500 из 2000 МиБ (75%)'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(client.cpuReads, 3);
    await tester.tap(find.text('Главная'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    expect(client.cpuReads, 3);
    expect(find.textContaining('Последний замер:'), findsOneWidget);
  });

  testWidgets('GitHub готовит черновик и запрашивает подтверждение у пользователя', (tester) async {
    final client = await openChat(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ещё'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отправить изменения на GitHub'));
    await tester.pumpAndSettle();
    expect(client.lastTurn, isNull);
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pump();
    final turn = client.lastTurn!;
    expect(turn['approvalPolicy'], 'on-request');
    expect(turn['approvalsReviewer'], 'user');
    expect(turn.containsKey('sandboxPolicy'), isFalse);
    expect(turn['input'].first['text'], contains('require_escalated'));
  });

  testWidgets('автоподбор виден до ответа и не имитирует запуск агента', (tester) async {
    final client = await openChat(tester);
    client.notify('turn/started', {'threadId': 't1', 'turn': {'id': 'turn'}});
    void delta(String text) => client.notify('item/agentMessage/delta',
        {'threadId': 't1', 'itemId': 'selection', 'delta': text});
    delta('Выбор: навык dart-flutter-');
    await tester.pump();
    delta('patterns — Проверю экран.\nВыбор: агент reviewer — Проверит правку.');
    await tester.pump();
    expect(find.text('навык · dart-flutter-patterns'), findsOneWidget);
    expect(find.text('Проверю экран.'), findsOneWidget);
    expect(find.text('агент · reviewer'), findsOneWidget);
    expect(find.textContaining('Запуск агента'), findsNothing);
    client.notify('item/completed', {'threadId': 't1', 'item': {
      'type': 'collabAgentToolCall', 'id': 'spawn', 'tool': 'spawnAgent',
      'status': 'completed', 'receiverThreadIds': ['child'],
    }});
    client.notify('item/completed', {'threadId': 't1', 'item': {
      'type': 'agentMessage', 'id': 'result',
      'text': 'Выбор: инструмент Git — Сверю изменения.\n\nПроверка закончена.',
    }});
    client.notify('turn/completed', {'threadId': 't1',
      'turn': {'id': 'turn', 'status': 'completed'}});
    await tester.pumpAndSettle();
    expect(find.text('Что выбрано и зачем'), findsOneWidget);
    expect(find.text('инструмент · Git'), findsOneWidget);
    expect(find.text('Запуск агента · завершено'), findsOneWidget);
    expect(find.text('Проверка закончена.'), findsOneWidget);
  });

  testWidgets('ответ свёрнут во время генерации, короткий итог виден', (tester) async {
    final client = await openChat(tester);
    client.notify('turn/started', {'threadId': 't1', 'turn': {'id': 'turn'}});
    client.notify('item/agentMessage/delta',
        {'threadId': 't1', 'itemId': 'progress', 'delta': 'Проверяю файлы'});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Проверяю файлы'), findsNothing);
    await tester.tap(find.text('Модель отвечает…'));
    await tester.pump();
    expect(find.text('Проверяю файлы'), findsOneWidget);
    await tester.tap(find.text('Свернуть'));
    client.notify('item/agentMessage/delta',
        {'threadId': 't1', 'itemId': 'result', 'delta': 'Готово'});
    client.notify('turn/completed', {'threadId': 't1',
      'turn': {'id': 'turn', 'status': 'completed'}});
    await tester.pumpAndSettle();
    expect(find.text('Ход работы'), findsOneWidget);
    expect(find.text('Проверяю файлы'), findsNothing);
    expect(find.text('Готово'), findsOneWidget);
  });

  testWidgets('длинный ответ раскрывается и сворачивается', (tester) async {
    final client = await openChat(tester);
    client.notify('item/completed', {'threadId': 't1', 'item': {
      'type': 'commandExecution', 'id': 'cmd', 'command': 'status',
      'aggregatedOutput': 'Длинный журнал', 'exitCode': 0,
    }});
    final text = List.filled(6, 'Строка').join('\n');
    client.notify('item/agentMessage/delta',
        {'threadId': 't1', 'itemId': 'answer', 'delta': text});
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text(text)).maxLines, 3);
    await tester.tap(find.text('Читать полностью'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectableText), findsOneWidget);
    expect(find.textContaining('Длинный журнал'), findsNothing);
    expect(find.text('Ход работы'), findsOneWidget);
    await tester.tap(find.text('Свернуть'));
    await tester.pumpAndSettle();
    expect(find.text('Читать полностью'), findsOneWidget);
  });

  testWidgets('выбор агента и навыка не отправляет запрос до подтверждения', (tester) async {
    final client = await openChat(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ещё'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Агенты и навыки'));
    await tester.pumpAndSettle();
    expect(find.text('disabled'), findsNothing);
    expect(find.text('Описание с сервера'), findsOneWidget);
    expect(find.textContaining('Проектирует адреса'), findsOneWidget);
    final search = find.byType(TextField).last;
    await tester.enterText(search, 'ПАРАМЕТРЫ');
    await tester.pumpAndSettle();
    expect(find.text('custom'), findsNothing);
    await tester.tap(find.text('api-design'));
    await tester.enterText(search, '');
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Агенты'));
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNWidgets(2));
    await tester.enterText(search, 'архитектуру');
    await tester.pumpAndSettle();
    expect(find.text('reviewer'), findsNothing);
    expect(find.textContaining('архитектуру системы'), findsOneWidget);
    await tester.tap(find.text('architect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('К сообщению (2)'));
    await tester.pumpAndSettle();
    expect(client.lastTurn, isNull);
    await tester.enterText(find.byType(TextField), 'Проверь проект');
    await tester.pump();
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pump();
    final input = client.lastTurn!['input'] as List;
    expect(input.first['text'], contains('/root/.codex/agents/architect.md'));
    expect(input.last, {'type': 'skill', 'name': 'api-design', 'path': '/design/SKILL.md'});
    expect(find.byType(InputChip), findsNothing);
  });

  for (final failure in ['active writer', 'no longer configured']) {
    testWidgets('чтение и подтверждение копии: $failure', (tester) async {
      final client = FakeClient()..resumeFailure = failure;
      final keeper = ConnectionKeeper(client);
      await keeper.connect('ws://x', 't');
      addTearDown(keeper.dispose);
      await tester.pumpWidget(MaterialApp(home: ChatPage(client: client,
        keeper: keeper, threadId: 'original', title: 'Чат', originalProvider: 'fcc')));
      await tester.pumpAndSettle();
      expect(find.text('История доступна'), findsOneWidget);
      expect(find.textContaining('Только чтение'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      for (final confirm in [false, true]) {
        await tester.tap(find.text('Продолжить в копии'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('custom'));
        await tester.pumpAndSettle();
        expect(client.lastFork, isNull);
        await tester.tap(find.text(confirm ? 'Создать копию' : 'Отмена'));
        await tester.pumpAndSettle();
      }
      expect(client.lastFork?['modelProvider'], 'custom');
      expect(client.lastFork?['threadId'], 'original');
      expect(client.lastTurn, isNull);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('Копия · Чат'), findsOneWidget);
    });
  }

  test('пагинация всех провайдеров без дублей и зацикливания', () async {
    final client = FakeClient();
    final rows = await client.listThreads();
    expect(rows.map((t) => t['id']), ['one', 'two']);
    client.loop = true;
    await expectLater(client.listThreads(), throwsA(isA<CodexRpcException>()));
    await expectLater(client.resumeThread('one', provider: 'a'),
        throwsA(isA<CodexRpcException>()));
  });

  testWidgets('поиск по превью и выбор модели для нового чата', (tester) async {
    final client = FakeClient()..customProvider = true;
    final keeper = ConnectionKeeper(client);
    await keeper.connect('ws://x', 't');
    addTearDown(keeper.dispose);
    await tester.pumpWidget(MaterialApp(
      home: HomePage(client: client, keeper: keeper, cwd: '/root',
          serverUrl: 'ws://x', onDisconnect: () {}),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Чаты'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'интегр');
    await tester.pumpAndSettle();
    expect(find.text('Второй'), findsOneWidget);
    expect(find.text('Первый'), findsNothing);
    await tester.tap(find.text('Модели'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(':free'));
    await tester.pumpAndSettle();
    expect(find.text('Другой'), findsNothing);
    await tester.tap(find.text('Пример FCC'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Выбрать'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Новый чат'));
    await tester.pumpAndSettle();
    expect(client.lastStart?['modelProvider'], 'fcc');
    expect(client.lastStart?['model'], 'vendor/example:free');
    expect(client.calls, isNot(contains('thread/resume')));
  });

  testWidgets('свой провайдер не требует входа в ChatGPT', (tester) async {
    final client = FakeClient();
    final keeper = ConnectionKeeper(client);
    await keeper.connect('ws://x', 't');
    addTearDown(keeper.dispose);
    await tester.pumpWidget(MaterialApp(
      home: HomePage(client: client, keeper: keeper, cwd: '/root',
          serverUrl: 'ws://x', onDisconnect: () {}),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('доступ к модели не настроен'), findsOneWidget);
    client.customProvider = true;
    await tester.tap(find.byTooltip('Проверить доступ'));
    await tester.pumpAndSettle();
    expect(find.textContaining('доступ к модели не настроен'), findsNothing);
  });

  testWidgets('русские действия редактирования при английском языке устройства', (tester) async {
    tester.binding.platformDispatcher.localeTestValue = const Locale('en', 'US');
    addTearDown(tester.binding.platformDispatcher.clearLocaleTestValue);
    await tester.pumpWidget(const AiLocmanApp(appVersion: '2.1.0-test'));
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(TextField).first);
    final labels = MaterialLocalizations.of(context);
    expect(Localizations.localeOf(context).languageCode, 'ru');
    expect(labels.cutButtonLabel.toLowerCase(), 'вырезать');
    expect(labels.copyButtonLabel.toLowerCase(), 'копировать');
    expect(labels.pasteButtonLabel.toLowerCase(), 'вставить');
    expect(labels.selectAllButtonLabel.toLowerCase(), matches(RegExp(r'^(выделить|выбрать) вс[её]$')));
    expect(labels.closeButtonTooltip.toLowerCase(), 'закрыть');
  });

  testWidgets('стартует с экрана подключения', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(const AiLocmanApp(appVersion: '2.1.0-test'));
    await tester.pumpAndSettle();
    expect(find.text('Подключиться'), findsOneWidget);
  });

  testWidgets('сообщение, ответ и чужой чат', (tester) async {
    final client = await openChat(tester);
    await tester.enterText(find.byType(TextField), 'привет');
    await tester.pump();
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pump();
    client.notify('item/started', {
      'threadId': 't1',
      'item': {
        'type': 'userMessage',
        'id': 'u1',
        'clientId': client.lastTurn!['clientUserMessageId'],
        'content': [
          {'type': 'text', 'text': 'привет'},
        ],
      },
    });
    client.notify('item/agentMessage/delta',
        {'threadId': 't1', 'itemId': 'a1', 'delta': 'ответ'});
    client.notify('item/agentMessage/delta',
        {'threadId': 'другой', 'itemId': 'a2', 'delta': 'чужое'});
    client.notify('turn/completed', {
      'threadId': 't1',
      'turn': {'id': 'turn1', 'status': 'completed'},
    });
    await tester.pumpAndSettle();
    expect(find.text('привет'), findsOneWidget);
    expect(find.text('ответ'), findsOneWidget);
    expect(find.byTooltip('Копировать ответ'), findsOneWidget);
    expect(find.text('чужое'), findsNothing);
  });

  testWidgets('своё сообщение: контрастное выделение и копирование только видимого текста', (tester) async {
    await openChat(tester);
    const message = 'Сделай пуш\nпосле проверки';
    await tester.enterText(find.byType(TextField), message);
    await tester.pump();
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final editable = find.descendant(of: find.byType(SelectableText), matching: find.byType(EditableText));
    final field = tester.widget<EditableText>(editable);
    expect(field.selectionColor, const Color(0xFF020819));
    expect(field.style.color, Colors.white);
    expect(TextSelectionTheme.of(tester.element(editable)).selectionHandleColor,
        const Color(0xFFFFB347));
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'] as String;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.tap(find.byTooltip('Копировать своё сообщение'));
    await tester.pump();
    expect(copied, message);
  });

  testWidgets('при сбое отправки текст возвращается в поле', (tester) async {
    final client = await openChat(tester)
      ..failTurns = true;
    await tester.enterText(find.byType(TextField), 'важное');
    await tester.pump();
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pumpAndSettle();
    expect(client.calls, contains('turn/start'));
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'важное');
  });

  testWidgets('поздний отказ не стирает новый черновик и не повторяет отправку', (tester) async {
    final gate = Completer<void>();
    final client = await openChat(tester)
      ..turnGate = gate
      ..failTurns = true;
    final field = find.byType(TextField);
    await tester.enterText(field, 'Первое');
    await tester.pump();
    await tester.tap(find.byTooltip('Отправить'));
    await tester.pump();
    await tester.enterText(field, 'Второе');
    gate.complete();
    await tester.pumpAndSettle();
    String current() => tester.widget<TextField>(field).controller!.text;
    expect(current(), 'Второе');
    final recovery = find.text('Другие черновики · 1');
    await tester.tap(recovery);
    await tester.pump();
    expect(current(), 'Первое');
    await tester.tap(recovery);
    await tester.pump();
    expect(current(), 'Второе');
    expect(client.calls.where((method) => method == 'turn/start'), hasLength(1));
  });

  testWidgets('черновик доступен только в исходной истории', (tester) async {
    final client = FakeClient();
    final keeper = ConnectionKeeper(client);
    await keeper.connect('ws://x', 't');
    addTearDown(keeper.dispose);
    final drafts = ChatDrafts();
    Future<void> showThread(String id) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(MaterialApp(home: ChatPage(
        client: client, keeper: keeper, threadId: id, title: id, drafts: drafts,
      )));
      await tester.pumpAndSettle();
    }
    final field = find.byType(TextField);
    await showThread('one');
    await tester.enterText(field, 'Для первого');
    await showThread('two');
    expect(drafts.hasDraft('one'), isTrue);
    expect(drafts.hasDraft('two'), isFalse);
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    await tester.enterText(field, 'Для второго');
    await showThread('one');
    expect(tester.widget<TextField>(field).controller!.text, 'Для первого');
    expect(client.calls, isNot(contains('turn/start')));
  });

  testWidgets('файлы проекта: фильтр, запрет перехода по ссылке и возврат', (tester) async {
    final client = await openChat(tester);
    await tester.tap(find.byTooltip('Ещё'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Файлы проекта'));
    await tester.pumpAndSettle();
    expect(find.text('../bad.md'), findsNothing);
    expect(find.text('architect.md'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'LINK');
    await tester.pump();
    expect(find.text('architect.md'), findsNothing);
    await tester.tap(find.text('link'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Переход по ссылке'), findsOneWidget);
    expect(client.calls.where((call) => call == 'fs/readDirectory'), hasLength(1));
    await tester.tap(find.byTooltip('Вверх'));
    await tester.pumpAndSettle();
    expect(find.text('architect.md'), findsOneWidget);
    expect(client.calls, isNot(contains('fs/readFile')));
  });

  testWidgets('«Новый чат» в меню создаёт новый поток', (tester) async {
    final client = await openChat(tester);
    await tester.tap(find.byTooltip('Ещё'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Новый чат'));
    await tester.pumpAndSettle();
    expect(client.calls, ['thread/start']);
    expect(find.text('Новый чат'), findsOneWidget);
  });

  testWidgets('на узком экране при крупном шрифте доступен отказ', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    addTearDown(tester.view.reset);
    final client = FakeClient();
    client.handleMessage(jsonEncode({
      'id': 9, 'method': 'item/commandExecution/requestApproval',
      'params': {'threadId': 't', 'command': 'pwd'},
    }));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MediaQuery(
      data: const MediaQueryData(size: Size(320, 480), textScaler: TextScaler.linear(2)),
      child: ApprovalSheet(client: client, request: client.pendingApprovals.single),
    ))));
    await tester.pump(const Duration(seconds: 1));
    final decline = find.text('Запретить');
    await tester.ensureVisible(decline);
    await tester.pumpAndSettle();
    expect(decline.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('панель закрывается, когда запрос решён в другом месте',
      (tester) async {
    final client = FakeClient();
    client.handleMessage(jsonEncode({
      'id': 5,
      'method': 'item/commandExecution/requestApproval',
      'params': {'threadId': 't', 'command': 'rm x'},
    }));
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showModalBottomSheet<Object>(
            context: context,
            builder: (_) => ApprovalSheet(
                client: client, request: client.pendingApprovals.single),
          ),
          child: const Text('открыть'),
        ),
      ),
    ));
    await tester.tap(find.text('открыть'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('rm x'), findsOneWidget);
    client.notify(
        'serverRequest/resolved', {'threadId': 't', 'requestId': 5});
    await tester.pumpAndSettle();
    expect(find.text('rm x'), findsNothing);
    expect(find.text('открыть'), findsOneWidget);
  });
}
