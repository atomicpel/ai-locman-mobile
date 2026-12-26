import 'package:ai_locman_mobile/project_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _show(
  WidgetTester tester,
  List<Map<String, dynamic>> threads, {
  ValueChanged<Map<String, dynamic>>? onOpen,
}) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            builder: (_) => ProjectList(
              threads: threads,
              onOpen: onOpen ?? (_) {},
            ),
          ),
          child: const Text('Открыть'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('Открыть'));
  await tester.pumpAndSettle();
}

void main() {
  final threads = <Map<String, dynamic>>[
    {'cwd': '/work/app', 'name': 'Сборка', 'preview': 'Проверка APK'},
    {'cwd': '/work/app', 'preview': 'Макет'},
    {'cwd': '/other/app', 'name': 'Архив'},
  ];

  testWidgets('Groups by full path and opens the original chat without pop',
      (tester) async {
    final opened = <Map<String, dynamic>>[];
    await _show(tester, threads, onOpen: opened.add);
    expect(find.text('app'), findsNWidgets(2));
    expect(find.text('Сборка'), findsNothing);
    await tester.tap(find.text('/work/app'));
    await tester.pumpAndSettle();
    expect(find.text('Макет'), findsOneWidget);
    expect(find.text('Архив'), findsNothing);
    await tester.tap(find.text('Сборка'));
    await tester.pumpAndSettle();
    expect(opened.single, same(threads.first));
    expect(find.byType(ProjectList), findsOneWidget);
    await tester.tap(find.text('/work/app'));
    await tester.pumpAndSettle();
    expect(find.text('Макет'), findsNothing);
  });

  testWidgets('Search reveals matching folders, names and previews',
      (tester) async {
    await _show(tester, threads);
    Future<void> search(String query) async {
      await tester.enterText(find.byType(TextField), query);
      await tester.pumpAndSettle();
    }

    await search(' WORK ');
    expect(find.text('Макет'), findsOneWidget);
    expect(find.text('Сборка'), findsOneWidget);
    expect(find.text('/other/app'), findsNothing);
    await search('apk');
    expect(find.text('Сборка'), findsOneWidget);
    expect(find.text('Макет'), findsNothing);
    await search('архив');
    expect(find.text('Архив'), findsOneWidget);
    await search('xyz');
    expect(find.text('Ничего не найдено'), findsOneWidget);
    await search('');
    expect(find.text('app'), findsNWidgets(2));
    expect(find.text('Архив'), findsNothing);
  });

  testWidgets('Empty history has its own message', (tester) async {
    await _show(tester, []);
    expect(find.text('История пуста'), findsOneWidget);
  });

  testWidgets('Missing folder and title remain accessible', (tester) async {
    await _show(tester, [{'cwd': null}]);
    await tester.tap(find.text('Без папки'));
    await tester.pumpAndSettle();
    expect(find.text('Чат без названия'), findsOneWidget);
  });

  testWidgets('Long paths fit a narrow sheet above the keyboard', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    final path = '/work/${List.filled(100, 'folder').join()}';
    await _show(tester, [{'cwd': path, 'name': 'Чат'}]);
    await tester.enterText(find.byType(TextField), 'work');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.text('Чат')).dy, lessThanOrEqualTo(340));
    expect(tester.takeException(), isNull);
  });
}
