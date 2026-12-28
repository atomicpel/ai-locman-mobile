import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ai_locman_mobile/codex_client.dart';
import 'package:ai_locman_mobile/connection_keeper.dart';
import 'package:flutter_test/flutter_test.dart';

/// Настоящий локальный WebSocket-сервер, отвечающий на любой запрос.
class FakeServer {
  final HttpServer http;
  final sockets = <WebSocket>[];
  final received = <Map<String, dynamic>>[];
  FakeServer._(this.http);

  static Future<FakeServer> start() async {
    final server =
        FakeServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    server.http.listen((request) async {
      final ws = await WebSocketTransformer.upgrade(request);
      server.sockets.add(ws);
      ws.listen((data) {
        final msg = jsonDecode(data as String) as Map<String, dynamic>;
        server.received.add(msg);
        if (msg['method'] != null && msg['id'] != null) {
          ws.add(jsonEncode({'id': msg['id'], 'result': <String, dynamic>{}}));
        }
      });
    });
    return server;
  }

  String get url => 'ws://127.0.0.1:${http.port}';
}

Future<void> until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('условие не наступило');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late FakeServer server;
  late CodexClient client;
  late ConnectionKeeper keeper;

  setUp(() async {
    server = await FakeServer.start();
    client = CodexClient(appVersion: '2.1.0-test');
    keeper = ConnectionKeeper(client,
        delays: const [Duration(milliseconds: 20)]);
    await keeper.connect(server.url, 'token');
  });

  tearDown(() async {
    keeper.dispose();
    await client.close();
    await server.http.close(force: true);
  });


  test('при подключении сервер получает версию приложения', () {
    final initialize = server.received.singleWhere(
        (message) => message['method'] == 'initialize');
    expect(initialize['params']['clientInfo']['version'], '2.1.0-test');
  });

  test('отмена до открытия сокета не оставляет соединение', () async {
    final pending = client.connect(server.url, 'token');
    final cancelled = expectLater(pending, throwsA(isA<CodexRpcException>()));
    await keeper.disconnect();
    await cancelled;
    expect(client.connected, isFalse);
    expect(server.sockets, hasLength(1));
  });

  test('после обрыва переподключается сам', () async {
    expect(keeper.online, isTrue);
    await server.sockets.first.close();
    await until(() => keeper.generation == 2);
    expect(keeper.online, isTrue);
    expect(client.connected, isTrue);
  });

  test('после отключения пользователем не переподключается', () async {
    await keeper.disconnect();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(keeper.status, LinkStatus.offline);
    expect(server.sockets, hasLength(1));
  });

  test('запрос ждёт решения и получает ответ', () async {
    server.sockets.first.add(jsonEncode({
      'id': 0,
      'method': 'item/commandExecution/requestApproval',
      'params': {'threadId': 't', 'command': 'ls'},
    }));
    await until(() => client.pendingApprovals.isNotEmpty);
    final req = client.pendingApprovals.single;
    client.answerApproval(req, ApprovalDecision.accept);
    client.answerApproval(req, ApprovalDecision.decline);
    await until(() => server.received.any((m) => m['id'] == 0));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(server.received.where((m) => m['id'] == 0).map((m) => m['result']), [
      {'decision': 'accept'},
    ]);
    expect(client.pendingApprovals, isEmpty);
  });

  test('неизвестный запрос сервера сразу получает ошибку', () async {
    server.sockets.first.add(jsonEncode(
        {'id': 'x', 'method': 'item/tool/call', 'params': <String, dynamic>{}}));
    await until(() => server.received.any((m) => m['id'] == 'x'));
    expect(server.received.last['error'], isNotNull);
    expect(client.pendingApprovals, isEmpty);
  });
}
