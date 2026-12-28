import 'package:ai_locman_mobile/connection_keeper.dart';
import 'package:ai_locman_mobile/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/widget_test.dart' show FakeClient, openChat;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('В настройках видна версия Android-пакета', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final package = await PackageInfo.fromPlatform();
    expect(package.version, isNotEmpty);
    expect(package.buildNumber, isNotEmpty);
    final client = FakeClient(appVersion: package.version)..customProvider = true;
    final keeper = ConnectionKeeper(client);
    await keeper.connect('ws://x', 't');
    addTearDown(keeper.dispose);
    await tester.pumpWidget(MaterialApp(
      home: HomePage(
        buildNumber: package.buildNumber,
        client: client,
        keeper: keeper,
        cwd: '/root',
        serverUrl: 'ws://x',
        onDisconnect: () {},
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ещё'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('О приложении'));
    await tester.pumpAndSettle();
    expect(find.text(package.version), findsOneWidget);
    expect(find.text('Сборка ${package.buildNumber}'), findsOneWidget);
    await tester.tap(find.text('Копировать версию'));
    await tester.pumpAndSettle();
    final copied = await Clipboard.getData(Clipboard.kTextPlain);
    expect(copied?.text, 'AI Лоцман\n${package.version}\nСборка ${package.buildNumber}');
  });

  testWidgets('Лимит → выжимка в черновике без отправки', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final client = await openChat(tester, resume: true);
    await tester.pumpAndSettle();
    expect(find.textContaining('История доступна', findRichText: true), findsWidgets);
    await binding.convertFlutterSurfaceToImage();
    await tester.pumpAndSettle();
    await binding.takeScreenshot('01-chat');

    client.notify('error', {
      'threadId': 't1',
      'turnId': 'bad',
      'error': {'message': 'HTTP 400: session_turn_limit_exceeded'},
    });
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Лимит достигнут'));
    await tester.pumpAndSettle();
    final transfer = find.text('Новый чат с выжимкой');
    expect(transfer.hitTestable(), findsOneWidget);
    await binding.takeScreenshot('02-limit');

    await tester.tap(transfer);
    await tester.pumpAndSettle();
    expect(client.calls, contains('thread/start'));
    expect(client.calls, isNot(contains('turn/start')));
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, contains('История доступна'));
    await binding.takeScreenshot('03-draft');
  });
}
