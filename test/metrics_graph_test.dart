import 'dart:convert';

import 'package:ai_locman_mobile/codex_client.dart';
import 'package:ai_locman_mobile/server_metrics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _MetricsClient extends CodexClient {
  String stat = 'cpu 10 0 0 90 0';
  String memory = 'MemTotal: 100 kB\nMemAvailable: 25 kB';
  int reads = 0;

  @override
  Future<Map<String, dynamic>> request(String method, Map<String, dynamic> params,
      {Duration timeout = const Duration(seconds: 120)}) async {
    expect(method, 'fs/readFile');
    reads++;
    final data = switch (params['path']) {
      '/proc/stat' => stat,
      '/proc/meminfo' => memory,
      '/proc/uptime' => '100 50',
      '/proc/loadavg' => '1 2 3',
      _ => throw StateError('Unexpected file'),
    };
    return {'dataBase64': base64Encode(utf8.encode(data))};
  }
}

Future<void> _poll(WidgetTester tester, [int seconds = 5]) async {
  await tester.pump(Duration(seconds: seconds));
  await tester.pump();
}

void main() {
  testWidgets('Прогрев, пропуски и настоящий ноль без лишних запросов', (tester) async {
    final client = _MetricsClient();
    final summaries = <String>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: ServerMetrics(client, onSummary: summaries.add),
    )));
    await tester.pump();
    expect(summaries, ['CPU — · RAM 75%']);
    expect(find.bySemanticsLabel(RegExp('История CPU')), findsNothing);

    client.stat = 'cpu 35 0 0 165 0';
    await _poll(tester, 1);
    expect(summaries.last, 'CPU 25% · RAM 75%');
    client.memory = 'MemTotal: 100 kB';
    await _poll(tester);
    expect(summaries, hasLength(2));
    expect(find.bySemanticsLabel('История CPU: измерений 1, минимум 25%, максимум 25%, пропусков 2'),
        findsOneWidget);
    expect(find.bySemanticsLabel('История RAM: измерений 2, минимум 75%, максимум 75%, пропусков 1'),
        findsOneWidget);

    client.stat = 'cpu 35 0 0 265 0';
    await _poll(tester);
    expect(summaries.last, 'CPU 0% · RAM —');
    expect(client.reads, 16);
    await tester.pumpWidget(const SizedBox.shrink());
    await _poll(tester);
    expect(client.reads, 16);
  });

  testWidgets('Остаются только последние 30 опросов, callback необязателен', (tester) async {
    final client = _MetricsClient();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ServerMetrics(client))));
    await tester.pump();
    client.memory = 'MemTotal: 100 kB\nMemAvailable: 60 kB';
    for (var sample = 1; sample <= 30; sample++) {
      client.stat = 'cpu ${10 + sample} 0 0 ${90 + sample} 0';
      await _poll(tester, sample == 1 ? 1 : 5);
    }
    expect(find.bySemanticsLabel('История RAM: измерений 30, минимум 40%, максимум 40%, пропусков 0'),
        findsOneWidget);
    expect(find.bySemanticsLabel('История CPU: измерений 30, минимум 50%, максимум 50%, пропусков 0'),
        findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
