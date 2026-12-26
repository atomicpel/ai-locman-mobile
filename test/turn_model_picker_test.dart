import 'package:ai_locman_mobile/codex_client.dart';
import 'package:ai_locman_mobile/turn_model_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Client extends Fake implements CodexClient {
  final providers = <String?>[];
  int fccCalls = 0;

  @override
  Future<List<Map<String, dynamic>>> listModels({String? provider}) async {
    providers.add(provider);
    return [
      {'model': 'alpha', 'displayName': 'Первая'},
      {'model': 'beta', 'displayName': 'Вторая'},
    ];
  }

  @override
  Future<List<Map<String, dynamic>>> listFccModels() async {
    if (++fccCalls == 1) throw StateError('offline');
    return [{'model': 'fcc-model'}];
  }
}

Future<void> _open(WidgetTester tester, _Client client, List<String?> results,
    {String? provider}) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            results.add(await showModalBottomSheet<String>(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              builder: (_) => TurnModelPicker(
                client: client,
                provider: provider,
                selected: 'alpha',
              ),
            ));
          },
          child: const Text('Открыть'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('Открыть'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Поиск и подтверждение возвращают ID, а не название', (tester) async {
    final client = _Client();
    final results = <String?>[];
    await _open(tester, client, results, provider: 'custom');
    expect(find.widgetWithIcon(ListTile, Icons.check), findsOneWidget);
    expect(find.text('Сейчас: alpha'), findsOneWidget);
    await tester.enterText(find.byType(TextField), ' ВТОР ');
    await tester.pump();
    expect(find.text('Первая'), findsNothing);
    expect(find.text('Вторая'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'BETA');
    await tester.pump();
    await tester.tap(find.text('Вторая'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Стоимость'), findsOneWidget);
    expect(find.textContaining('Доступность'), findsOneWidget);
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(results, isEmpty);
    await tester.tap(find.text('Вторая'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Выбрать'));
    await tester.pumpAndSettle();
    expect(results, ['beta']);
    expect(client.providers, ['custom']);
  });

  testWidgets('Повтор после ошибки FCC использует только каталог FCC', (tester) async {
    final client = _Client();
    await _open(tester, client, [], provider: 'fcc');
    await tester.tap(find.text('Повторить'));
    await tester.pumpAndSettle();
    expect(find.text('fcc-model'), findsOneWidget);
    expect(client.fccCalls, 2);
    expect(client.providers, isEmpty);
  });

  testWidgets('Сброс и закрытие возвращают разные результаты', (tester) async {
    final client = _Client();
    final results = <String?>[];
    await _open(tester, client, results);
    await tester.tap(find.text('Сбросить выбор'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Открыть'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(results, ['', null]);
    expect(client.providers, [null, null]);
  });
}
