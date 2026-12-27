import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/widget_test.dart' show openChat;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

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
