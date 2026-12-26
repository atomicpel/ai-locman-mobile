import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_locman_mobile/image_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _pixel = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=');

Widget _app(Uint8List bytes) => MaterialApp(
    home: Scaffold(body: Center(child: ImagePreview(bytes))));

void main() {
  testWidgets('Миниатюра открывает один просмотр даже при двойном нажатии',
      (tester) async {
    await tester.pumpWidget(_app(_pixel));
    final preview = find.byType(ImagePreview);
    expect(tester.getSize(preview), const Size.square(64));
    expect(find.bySemanticsLabel('Открыть изображение'), findsOneWidget);
    await tester.tap(preview);
    await tester.tap(preview);
    await tester.pumpAndSettle();
    final viewer = find.byType(InteractiveViewer);
    expect(tester.getSize(viewer), tester.getSize(find.byType(Scaffold)));
    final controller =
        tester.widget<InteractiveViewer>(viewer).transformationController!;
    await tester.tap(find.byTooltip('Увеличить'));
    await tester.pump();
    expect(controller.value.getMaxScaleOnAxis(), greaterThan(1));
    await tester.tap(find.byTooltip('Уменьшить'));
    await tester.pump();
    expect(controller.value.getMaxScaleOnAxis(), 1);
    await tester.tap(find.byTooltip('Закрыть'));
    await tester.pumpAndSettle();
    expect(viewer, findsNothing);
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(viewer, findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(viewer, findsNothing);
  });

  testWidgets('Пустое изображение показывает ошибку и позволяет закрыть просмотр',
      (tester) async {
    await tester.pumpWidget(_app(Uint8List(0)));
    expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
    await tester.tap(find.byType(ImagePreview));
    await tester.pumpAndSettle();
    expect(find.text('Не удалось загрузить изображение'), findsOneWidget);
    await tester.tap(find.byTooltip('Закрыть'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
  });
}
