import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Классификация входящего JSON-RPC-сообщения app-server.
enum RpcKind { response, notification, serverRequest }

RpcKind classifyMessage(Map<String, dynamic> msg) {
  final hasMethod = msg['method'] != null;
  final hasId = msg['id'] != null;
  if (hasMethod && hasId) return RpcKind.serverRequest;
  if (hasMethod) return RpcKind.notification;
  return RpcKind.response;
}

String encodeRequest(int id, String method, Map<String, dynamic> params) {
  return jsonEncode(<String, dynamic>{
    'jsonrpc': '2.0',
    'id': id,
    'method': method,
    'params': params,
  });
}

/// Запрос от сервера к клиенту (подтверждение команды/файлов и т.п.).
class ApprovalRequest {
  final dynamic id;
  final String method;
  final Map<String, dynamic> params;
  const ApprovalRequest(this.id, this.method, this.params);

  /// Короткое человекочитаемое описание для диалога подтверждения.
  String describe() {
    final cmd = params['command'];
    if (cmd is List) return cmd.join(' ');
    if (cmd is String) return cmd;
    final reason = params['reason'];
    if (reason is String && reason.isNotEmpty) return reason;
    final changes = params['changes'];
    if (changes is List && changes.isNotEmpty) {
      return 'Изменения файлов: ${changes.length}';
    }
    return method;
  }
}

class CodexRpcException implements Exception {
  final String message;
  const CodexRpcException(this.message);
  @override
  String toString() => message;
}

/// Первый IPv4-адрес из JSON-ответа DNS-over-HTTPS (Cloudflare/Google).
String? pickIpv4FromDohJson(Map<String, dynamic> json) {
  final answer = json['Answer'];
  if (answer is! List) return null;
  for (final entry in answer) {
    if (entry is! Map) continue;
    if (entry['type'] != 1) continue;
    final data = entry['data']?.toString() ?? '';
    final addr = InternetAddress.tryParse(data);
    if (addr != null && addr.type == InternetAddressType.IPv4) return data;
  }
  return null;
}

Future<String?> _dohIpv4(Uri url, {bool acceptBadCert = false}) async {
  final client = HttpClient();
  if (acceptBadCert) {
    client.badCertificateCallback = (cert, host, port) => true;
  }
  try {
    final req =
        await client.getUrl(url).timeout(const Duration(seconds: 10));
    req.headers.set(HttpHeaders.acceptHeader, 'application/dns-json');
    final resp =
        await req.close().timeout(const Duration(seconds: 10));
    if (resp.statusCode != 200) {
      await resp.drain<void>();
      return null;
    }
    final body = await resp.transform(utf8.decoder).join();
    final decoded = jsonDecode(body);
    return decoded is Map
        ? pickIpv4FromDohJson(Map<String, dynamic>.from(decoded))
        : null;
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// Резолв A-записи через публичный DNS-over-HTTPS — в обход системного
/// резолвера телефона, который для отдельных доменов может не отдавать IPv4.
Future<String?> resolveHostViaDoh(String host) async {
  final name = Uri.encodeQueryComponent(host);
  final byCloudflare = await _dohIpv4(
      Uri.parse('https://cloudflare-dns.com/dns-query?name=$name&type=A'));
  if (byCloudflare != null) return byCloudflare;
  final byGoogle = await _dohIpv4(
      Uri.parse('https://dns.google/resolve?name=$name&type=A'));
  if (byGoogle != null) return byGoogle;
  // Прямой IP: публичные данные DNS, сертификат здесь не важен.
  return _dohIpv4(Uri.parse('https://1.1.1.1/dns-query?name=$name&type=A'),
      acceptBadCert: true);
}

/// Подключение с fallback: если системный DNS не дал адрес, резолвим домен
/// через DoH и коннектимся на IP, сохраняя SNI/проверку сертификата домена.
Future<WebSocket> _webSocketConnect(
    String url, Map<String, String> headers) async {
  SocketException? firstError;
  try {
    return await WebSocket.connect(url, headers: headers)
        .timeout(const Duration(seconds: 20));
  } on SocketException catch (e) {
    firstError = e;
  }
  final uri = Uri.tryParse(url);
  if (uri == null ||
      uri.host.isEmpty ||
      InternetAddress.tryParse(uri.host) != null) {
    throw firstError!;
  }
  final ip = await resolveHostViaDoh(uri.host);
  if (ip == null) throw firstError!;
  final httpClient = HttpClient();
  httpClient.connectionFactory = (reqUri, proxyHost, proxyPort) async {
    final Socket socket = reqUri.scheme == 'https'
        ? await SecureSocket.connect(ip, reqUri.port, host: reqUri.host)
        : await Socket.connect(ip, reqUri.port);
    return HttpClientConnection(socket, reqUri.host);
  };
  try {
    return await WebSocket.connect(url,
            headers: headers, customClient: httpClient)
        .timeout(const Duration(seconds: 20));
  } finally {
    httpClient.close();
  }
}

/// Минимальный клиент протокола Codex app-server поверх WebSocket.
class CodexClient {
  WebSocket? _ws;
  int _nextId = 0;
  final _pending = <Object, Completer<Map<String, dynamic>>>{};
  final _notif = StreamController<Map<String, dynamic>>.broadcast();
  final _approvals = StreamController<ApprovalRequest>.broadcast();
  final _done = StreamController<void>.broadcast();

  /// Уведомления сервера (стриминг текста, item/turn события и т.д.).
  Stream<Map<String, dynamic>> get notifications => _notif.stream;

  /// Запросы сервера, требующие решения пользователя (апрувы).
  Stream<ApprovalRequest> get approvals => _approvals.stream;

  /// Соединение закрылось.
  Stream<void> get onDone => _done.stream;

  bool get connected => _ws != null;

  Future<void> connect(String url, String token) async {
    await close();
    final ws = await _webSocketConnect(url, <String, String>{
      'Authorization': 'Bearer $token',
    });
    _ws = ws;
    ws.listen(
      (data) => _onData(data.toString()),
      onError: (_) => _onClosed(),
      onDone: _onClosed,
    );
    await request('initialize', <String, dynamic>{
      'clientInfo': <String, dynamic>{
        'name': 'ai-locman-mobile',
        'title': 'AI Лоцман',
        'version': '1.0.0',
      },
      'capabilities': <String, dynamic>{'experimentalApi': true},
    });
  }

  void _onData(String raw) {
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    final msg = Map<String, dynamic>.from(decoded);
    switch (classifyMessage(msg)) {
      case RpcKind.response:
        final completer = _pending.remove(msg['id']);
        if (completer == null || completer.isCompleted) return;
        if (msg['error'] != null) {
          completer.completeError(
            CodexRpcException('Ошибка сервера: ${msg['error']}'),
          );
        } else {
          final result = msg['result'];
          completer.complete(
            result is Map ? Map<String, dynamic>.from(result) : <String, dynamic>{},
          );
        }
      case RpcKind.notification:
        if (!_notif.isClosed) _notif.add(msg);
      case RpcKind.serverRequest:
        if (!_approvals.isClosed) {
          _approvals.add(ApprovalRequest(
            msg['id'],
            msg['method'].toString(),
            msg['params'] is Map
                ? Map<String, dynamic>.from(msg['params'] as Map)
                : <String, dynamic>{},
          ));
        }
    }
  }

  void _onClosed() {
    for (final c in _pending.values) {
      if (!c.isCompleted) {
        c.completeError(const CodexRpcException('Соединение закрыто'));
      }
    }
    _pending.clear();
    _ws = null;
    if (!_done.isClosed) _done.add(null);
  }

  Future<Map<String, dynamic>> request(
    String method,
    Map<String, dynamic> params,
  ) {
    final ws = _ws;
    if (ws == null) {
      return Future<Map<String, dynamic>>.error(
        const CodexRpcException('Нет соединения с сервером'),
      );
    }
    final id = ++_nextId;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    ws.add(encodeRequest(id, method, params));
    return completer.future.timeout(
      const Duration(seconds: 120),
      onTimeout: () {
        _pending.remove(id);
        throw const CodexRpcException('Таймаут запроса к серверу');
      },
    );
  }

  void reply(dynamic id, Map<String, dynamic> result) {
    _ws?.add(jsonEncode(<String, dynamic>{
      'jsonrpc': '2.0',
      'id': id,
      'result': result,
    }));
  }

  /// Ответ на запрос сервера. decision: accept | acceptForSession | decline
  void answerApproval(ApprovalRequest req, String decision) {
    reply(req.id, <String, dynamic>{'decision': decision});
  }

  // --- Высокоуровневые операции ---

  Future<List<Map<String, dynamic>>> listThreads({int limit = 30}) async {
    final res = await request('thread/list', <String, dynamic>{'limit': limit});
    final data = res['data'];
    if (data is! List) return <Map<String, dynamic>>[];
    return data
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<String> startThread(String cwd) async {
    final res = await request('thread/start', <String, dynamic>{
      'cwd': cwd,
      'approvalPolicy': 'on-request',
      'approvalsReviewer': 'user',
      'sandbox': <String, dynamic>{'type': 'workspaceWrite'},
    });
    final thread = res['thread'];
    if (thread is Map && thread['id'] is String) {
      return thread['id'] as String;
    }
    throw const CodexRpcException('Сервер не вернул id потока');
  }

  Future<void> resumeThread(String threadId) async {
    await request('thread/resume', <String, dynamic>{
      'threadId': threadId,
      'approvalPolicy': 'on-request',
      'approvalsReviewer': 'user',
    });
  }

  /// Поток целиком, включая ходы (для экрана истории).
  Future<Map<String, dynamic>> readThread(String threadId) async {
    final res = await request('thread/read', <String, dynamic>{
      'threadId': threadId,
      'includeTurns': true,
    });
    final thread = res['thread'];
    if (thread is Map) return Map<String, dynamic>.from(thread);
    return <String, dynamic>{};
  }

  Future<void> startTurn(String threadId, String text) async {
    await request('turn/start', <String, dynamic>{
      'threadId': threadId,
      'input': <Map<String, dynamic>>[
        <String, dynamic>{'type': 'text', 'text': text},
      ],
    });
  }

  Future<void> interruptTurn(String threadId, String turnId) async {
    await request('turn/interrupt', <String, dynamic>{
      'threadId': threadId,
      'turnId': turnId,
    });
  }

  Future<void> close() async {
    final ws = _ws;
    _ws = null;
    await ws?.close();
  }
}
