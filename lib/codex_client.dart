import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'agent_descriptions.dart';
import 'approvals.dart';
import 'skill_descriptions.dart';

export 'approvals.dart';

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
  final byCloudflareIp =
      await _dohIpv4(Uri.parse('https://1.1.1.1/dns-query?name=$name&type=A'),
          acceptBadCert: true);
  if (byCloudflareIp != null) return byCloudflareIp;
  final byGoogleIp =
      await _dohIpv4(Uri.parse('https://8.8.8.8/resolve?name=$name&type=A'),
          acceptBadCert: true);
  if (byGoogleIp != null) return byGoogleIp;
  // Последний рубеж: классический UDP-DNS запрос на публичные резолверы.
  return _resolveViaUdpDns(host);
}

/// Разбор A-записей из DNS-ответа. Возвращает первый IPv4 или null.
String? parseDnsAAnswers(List<int> data, int queryId) {
  try {
    if (data.length < 12) return null;
    final id = (data[0] << 8) | data[1];
    if (id != queryId) return null;
    final qdCount = (data[4] << 8) | data[5];
    final anCount = (data[6] << 8) | data[7];
    var offset = 12;
    int skipName(int start) {
      var i = start;
      while (i < data.length) {
        final len = data[i];
        if (len == 0) return i + 1;
        if (len & 0xc0 == 0xc0) return i + 2;
        i += len + 1;
      }
      return data.length;
    }

    for (var q = 0; q < qdCount; q++) {
      offset = skipName(offset) + 4;
    }
    for (var a = 0; a < anCount; a++) {
      offset = skipName(offset);
      if (offset + 12 > data.length) return null;
      final type = (data[offset] << 8) | data[offset + 1];
      final rdLen = (data[offset + 8] << 8) | data[offset + 9];
      offset += 10;
      if (type == 1 && rdLen == 4 && offset + 4 <= data.length) {
        return '${data[offset]}.${data[offset + 1]}'
            '.${data[offset + 2]}.${data[offset + 3]}';
      }
      offset += rdLen;
    }
    return null;
  } catch (_) {
    return null;
  }
}

Future<String?> _udpDnsQuery(String server, String host) async {
  final socket =
      await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0)
          .timeout(const Duration(seconds: 5));
  final completer = Completer<String?>();
  Timer? timer;
  try {
    final id = math.Random.secure().nextInt(65536);
    final packet = <int>[
      (id >> 8) & 0xff,
      id & 0xff,
      0x01, 0x00, // RD
      0x00, 0x01, // QDCOUNT
      0x00, 0x00,
      0x00, 0x00,
      0x00, 0x00,
    ];
    for (final label in host.split('.')) {
      final bytes = utf8.encode(label);
      packet.add(bytes.length);
      packet.addAll(bytes);
    }
    packet.addAll(const <int>[0x00, 0x00, 0x01, 0x00, 0x01]);
    final sub = socket.listen((event) {
      if (event == RawSocketEvent.read) {
        final datagram = socket.receive();
        if (datagram != null && !completer.isCompleted) {
          completer.complete(parseDnsAAnswers(datagram.data, id));
        }
      }
    });
    timer = Timer(const Duration(seconds: 4), () {
      if (!completer.isCompleted) completer.complete(null);
    });
    socket.send(packet, InternetAddress(server), 53);
    final result = await completer.future;
    await sub.cancel();
    return result;
  } finally {
    timer?.cancel();
    socket.close();
  }
}

Future<String?> _resolveViaUdpDns(String host) async {
  for (final server in const <String>['1.1.1.1', '8.8.8.8', '9.9.9.9']) {
    try {
      final ip = await _udpDnsQuery(server, host);
      if (ip != null) return ip;
    } catch (_) {
      // Пробуем следующий резолвер.
    }
  }
  return null;
}

/// Маскированный клиентский кадр WebSocket (RFC 6455).
List<int> encodeWsFrame(int opcode, List<int> payload, List<int> maskKey) {
  final out = <int>[0x80 | opcode];
  final len = payload.length;
  if (len < 126) {
    out.add(0x80 | len);
  } else if (len <= 0xffff) {
    out.add(0x80 | 126);
    out.add((len >> 8) & 0xff);
    out.add(len & 0xff);
  } else {
    out.add(0x80 | 127);
    for (var shift = 56; shift >= 0; shift -= 8) {
      out.add((len >> shift) & 0xff);
    }
  }
  out.addAll(maskKey);
  final frame = Uint8List(out.length + len)..setAll(0, out);
  for (var index = 0; index < len; index++) {
    frame[out.length + index] = payload[index] ^ maskKey[index % 4];
  }
  return frame;
}

/// Транспорт текстовых сообщений поверх WebSocket.
abstract class WsTransport {
  Stream<String> get stream;
  void add(String data);
  Future<void> close();
}

class _SocketWebSocketTransport implements WsTransport {
  final WebSocket _ws;
  _SocketWebSocketTransport(this._ws) {
    // Мобильная сеть рвётся молча: без ping обрыв не заметить.
    _ws.pingInterval = const Duration(seconds: 20);
  }
  @override
  Stream<String> get stream => _ws.map((d) => d.toString());
  @override
  void add(String data) => _ws.add(data);
  @override
  Future<void> close() => _ws.close();
}

/// Ручной WebSocket поверх уже установленного сокета: нужен fallback-режиму,
/// где TCP/TLS идут на IP, а SNI и Host остаются доменом.
class _ManualWsTransport implements WsTransport {
  final Socket _socket;
  final _controller = StreamController<String>.broadcast();
  StreamSubscription<List<int>>? _sub;
  final _buf = <int>[];
  final _fragment = <int>[];
  var _handshaked = false;
  var _closed = false;
  var _alive = true;
  Timer? _keepAlive;
  Completer<void>? _handshakeCompleter;

  _ManualWsTransport(this._socket);

  static Future<_ManualWsTransport> connect({
    required String ip,
    required int port,
    required String host,
    required String path,
    required Map<String, String> headers,
    required bool secure,
  }) async {
    const timeout = Duration(seconds: 20);
    Socket socket;
    if (secure) {
      final raw = await Socket.connect(ip, port, timeout: timeout);
      try {
        socket = await SecureSocket.secure(raw,
                host: host, supportedProtocols: const <String>['http/1.1'])
            .timeout(timeout);
      } catch (_) {
        raw.destroy();
        rethrow;
      }
    } else {
      socket = await Socket.connect(ip, port, timeout: timeout);
    }
    final transport = _ManualWsTransport(socket);
    transport._handshakeCompleter = Completer<void>();
    transport._sub = socket.listen(
      transport._onBytes,
      onError: (_) => transport._onSocketClosed(),
      onDone: transport._onSocketClosed,
    );
    final keyBytes =
        List<int>.generate(16, (_) => math.Random.secure().nextInt(256));
    final hostHeader =
        (port == 80 || port == 443) ? host : '$host:$port';
    final lines = <String>[
      'GET $path HTTP/1.1',
      'Host: $hostHeader',
      'Upgrade: websocket',
      'Connection: Upgrade',
      'Sec-WebSocket-Key: ${base64Encode(keyBytes)}',
      'Sec-WebSocket-Version: 13',
      for (final e in headers.entries) '${e.key}: ${e.value}',
      '',
      '',
    ];
    socket.add(ascii.encode(lines.join('\r\n')));
    try {
      await transport._handshakeCompleter!.future.timeout(timeout);
    } catch (_) {
      socket.destroy();
      rethrow;
    }
    transport._keepAlive =
        Timer.periodic(const Duration(seconds: 20), (_) => transport._ping());
    return transport;
  }

  void _ping() {
    if (!_alive) {
      _socket.destroy();
      _onSocketClosed();
      return;
    }
    _alive = false;
    try {
      _sendFrame(0x9, const <int>[]);
    } catch (_) {
      _onSocketClosed();
    }
  }

  @override
  Stream<String> get stream => _controller.stream;

  @override
  void add(String data) {
    if (_closed) return;
    try {
      _sendFrame(0x1, utf8.encode(data));
    } catch (_) {
      _onSocketClosed();
    }
  }

  void _sendFrame(int opcode, List<int> payload) {
    final mask =
        List<int>.generate(4, (_) => math.Random.secure().nextInt(256));
    _socket.add(encodeWsFrame(opcode, payload, mask));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _keepAlive?.cancel();
    try {
      _sendFrame(0x8, const <int>[]);
    } catch (_) {}
    await _sub?.cancel();
    _socket.destroy();
    if (!_controller.isClosed) await _controller.close();
  }

  void _onSocketClosed() {
    final completer = _handshakeCompleter;
    if (!_closed && completer != null && !completer.isCompleted) {
      completer.completeError(
          const SocketException('Соединение закрыто до WebSocket handshake'));
    }
    _closed = true;
    _keepAlive?.cancel();
    if (!_controller.isClosed) _controller.close();
  }

  int _findHeaderEnd() {
    for (var i = 0; i + 3 < _buf.length; i++) {
      if (_buf[i] == 0x0d &&
          _buf[i + 1] == 0x0a &&
          _buf[i + 2] == 0x0d &&
          _buf[i + 3] == 0x0a) {
        return i;
      }
    }
    return -1;
  }

  void _onBytes(List<int> chunk) {
    _alive = true;
    _buf.addAll(chunk);
    if (!_handshaked) {
      final headerEnd = _findHeaderEnd();
      if (headerEnd < 0) return;
      final headerText = ascii.decode(_buf.sublist(0, headerEnd));
      _buf.removeRange(0, headerEnd + 4);
      _handshaked = true;
      final completer = _handshakeCompleter;
      if (!headerText.startsWith('HTTP/1.1 101') &&
          !headerText.startsWith('HTTP/1.0 101')) {
        final firstLine = headerText.split('\r\n').first;
        _socket.destroy();
        if (completer != null && !completer.isCompleted) {
          completer.completeError(
              SocketException('WebSocket handshake отклонён: $firstLine'));
        }
        return;
      }
      if (completer != null && !completer.isCompleted) {
        completer.complete();
      }
    }
    while (_tryParseFrame()) {}
  }

  bool _tryParseFrame() {
    if (_buf.length < 2) return false;
    final fin = _buf[0] & 0x80 != 0;
    final opcode = _buf[0] & 0x0f;
    final masked = _buf[1] & 0x80 != 0;
    var len = _buf[1] & 0x7f;
    var offset = 2;
    if (len == 126) {
      if (_buf.length < 4) return false;
      len = (_buf[2] << 8) | _buf[3];
      offset = 4;
    } else if (len == 127) {
      if (_buf.length < 10) return false;
      len = 0;
      for (var i = 0; i < 8; i++) {
        len = (len << 8) | _buf[2 + i];
      }
      offset = 10;
    }
    List<int>? mask;
    if (masked) {
      if (_buf.length < offset + 4) return false;
      mask = _buf.sublist(offset, offset + 4);
      offset += 4;
    }
    if (_buf.length < offset + len) return false;
    final payload = _buf.sublist(offset, offset + len);
    _buf.removeRange(0, offset + len);
    if (mask != null) {
      for (var i = 0; i < payload.length; i++) {
        payload[i] ^= mask[i % 4];
      }
    }
    switch (opcode) {
      case 0x8:
        _socket.destroy();
        _onSocketClosed();
        break;
      case 0x9:
        try {
          _sendFrame(0xA, payload);
        } catch (_) {
          _onSocketClosed();
        }
        break;
      case 0x1:
      case 0x2:
      case 0x0:
        _fragment.addAll(payload);
        if (fin) {
          final text = utf8.decode(_fragment, allowMalformed: true);
          _fragment.clear();
          if (!_controller.isClosed) _controller.add(text);
        }
        break;
      default:
        break;
    }
    return true;
  }
}

/// Подключение с fallback: если системный DNS не дал адрес, резолвим домен
/// через DoH и коннектимся на IP, сохраняя SNI/проверку сертификата домена.
/// Порт для ws/wss URL. Uri.port для схемы без явного порта и так даёт
/// значение по умолчанию, но не надеемся на это: 0 у Socket.connect —
/// заведомо битый адрес.
int wsPort(Uri uri) {
  final p = uri.port;
  if (p > 0) return p;
  return uri.scheme == 'wss' ? 443 : 80;
}

Future<WsTransport> _webSocketConnect(
    String url, Map<String, String> headers) async {
  Object? firstError;
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final ws = await WebSocket.connect(url, headers: headers, customClient: http)
        .timeout(const Duration(seconds: 20));
    return _SocketWebSocketTransport(ws);
  } on SocketException catch (e) {
    firstError = e;
  } on TimeoutException {
    firstError = const SocketException('Сервер не ответил за 20 секунд');
  } finally {
    // После upgrade сокет уже отделён от HttpClient.
    http.close(force: true);
  }
  final Uri uri;
  try {
    uri = Uri.parse(url);
  } catch (_) {
    throw firstError;
  }
  if (uri.host.isEmpty) {
    throw firstError;
  }
  final path = '${uri.path.isEmpty ? '/' : uri.path}'
      '${uri.hasQuery ? '?${uri.query}' : ''}';

  Future<WsTransport> manual(String ip) => _ManualWsTransport.connect(
        ip: ip,
        port: wsPort(uri),
        host: uri.host,
        path: path,
        headers: headers,
        secure: uri.scheme == 'wss',
      );

  final errors = <String>[];
  // Этап 1: IP, вшитый при сборке. Не требует от телефона никакого DNS.
  if (isUsableBakedIp(_bakedServerIp)) {
    try {
      return await manual(_bakedServerIp);
    } catch (e) {
      errors.add('вшитый IP: $e');
    }
  }
  // Этап 2: резолв через DoH/UDP-DNS.
  final ip = await resolveHostViaDoh(uri.host)
      .timeout(const Duration(seconds: 12), onTimeout: () => null);
  if (ip != null && ip != _bakedServerIp) {
    try {
      return await manual(ip);
    } catch (e) {
      errors.add('IP по DNS: $e');
    }
  }
  if (errors.isEmpty) {
    throw SocketException(
        'Не удалось подключиться к ${uri.host}: $firstError');
  }
  throw SocketException(
      'Не удалось подключиться ни по вшитому адресу, '
      'ни по адресу из DNS (порт ${wsPort(uri)}): ${errors.join('; ')}; '
      'первая попытка: $firstError');
}

/// IP сервера, вшитый при сборке (GitHub secret → --dart-define).
/// Это последний рубеж, когда на телефоне не работает никакой DNS:
/// ни системный, ни DoH, ни UDP. В исходниках адреса нет.
const _bakedServerIp = String.fromEnvironment('SERVER_IP');

bool isUsableBakedIp(String value) {
  if (value.isEmpty) return false;
  final addr = InternetAddress.tryParse(value);
  return addr != null && addr.type == InternetAddressType.IPv4;
}

/// Минимальный клиент протокола Codex app-server поверх WebSocket.
class CodexClient {
  CodexClient({this.appVersion = 'unknown'});

  final String appVersion;

  final _threadModels = <String, String>{};

  String? threadModel(String threadId) => _threadModels[threadId];

  void _confirmModel(String id, Map<String, dynamic> result, String? expected) {
    final actual = result['model'];
    if (expected != null && actual != expected) {
      throw CodexRpcException('Сервер не подтвердил модель $expected. Отправка отключена.');
    }
    if (actual is String && actual.trim().isNotEmpty) _threadModels[id] = actual;
  }

  WsTransport? _ws;
  int _session = 0;
  int _nextId = 0;
  final _pending = <Object, Completer<Map<String, dynamic>>>{};
  final _approvals = <Object, ApprovalRequest>{};
  String? _automaticThread;

  bool automaticFor(String threadId) => _automaticThread == threadId;

  void stopAutomatic() {
    _automaticThread = null;
    _approvalsChanged.add(null);
  }
  final _fileChanges = <String, dynamic>{};
  final _notif = StreamController<Map<String, dynamic>>.broadcast();
  final _approvalsChanged = StreamController<void>.broadcast();
  final _done = StreamController<void>.broadcast();

  /// Уведомления сервера (стриминг текста, item/turn события и т.д.).
  Stream<Map<String, dynamic>> get notifications => _notif.stream;

  /// Запросы сервера, на которые ещё не ответили, в порядке поступления.
  List<ApprovalRequest> get pendingApprovals => _approvals.values.toList();

  /// Список [pendingApprovals] изменился.
  Stream<void> get approvalsChanged => _approvalsChanged.stream;

  /// Соединение оборвалось (не из-за вызова [close]).
  Stream<void> get onDone => _done.stream;

  bool get connected => _ws != null;

  Future<void> connect(String url, String token) async {
    final closing = close();
    final session = _session;
    await closing;
    if (session != _session) {
      throw const CodexRpcException('Подключение отменено');
    }
    final ws = await _webSocketConnect(url, <String, String>{
      'Authorization': 'Bearer $token',
    });
    if (session != _session) {
      unawaited(ws.close());
      throw const CodexRpcException('Подключение отменено');
    }
    _ws = ws;
    void lost() {
      // Закрытие старого сокета не должно ронять новое соединение.
      if (!identical(_ws, ws)) return;
      _reset();
      _done.add(null);
    }

    ws.stream.listen((raw) {
      if (identical(_ws, ws)) handleMessage(raw);
    }, onError: (_) => lost(), onDone: lost);
    try {
      await request(
        'initialize',
        <String, dynamic>{
          'clientInfo': <String, dynamic>{
            'name': 'ai-locman-mobile',
            'title': 'AI Лоцман',
            'version': appVersion,
          },
          'capabilities': <String, dynamic>{'experimentalApi': true},
        },
        timeout: const Duration(seconds: 20),
      );
      send(<String, dynamic>{'method': 'initialized'});
    } catch (_) {
      if (identical(_ws, ws)) await close();
      rethrow;
    }
  }

  /// Разбор одного входящего сообщения.
  void handleMessage(String raw) {
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    final msg = Map<String, dynamic>.from(decoded);
    final params = msg['params'] is Map
        ? Map<String, dynamic>.from(msg['params'] as Map)
        : <String, dynamic>{};
    switch (classifyMessage(msg)) {
      case RpcKind.response:
        final completer = _pending.remove(msg['id']);
        if (completer == null || completer.isCompleted) return;
        final error = msg['error'];
        if (error != null) {
          completer.completeError(CodexRpcException(
            'Ошибка сервера: ${error is Map ? error['message'] : error}',
          ));
        } else {
          final result = msg['result'];
          completer.complete(
            result is Map
                ? Map<String, dynamic>.from(result)
                : <String, dynamic>{},
          );
        }
      case RpcKind.notification:
        _track(msg['method'].toString(), params);
        _notif.add(msg);
      case RpcKind.serverRequest:
        _onServerRequest(
            msg['id'] as Object, msg['method'].toString(), params);
    }
  }

  void _track(String method, Map<String, dynamic> params) {
    if (method == 'serverRequest/resolved') {
      if (_approvals.remove(params['requestId']) != null) {
        _approvalsChanged.add(null);
      }
      return;
    }
    // Запрос на правку файлов содержит только itemId, сами правки приходят
    // раньше в item/started: запоминаем их для окна подтверждения.
    final item = params['item'];
    if (item is! Map || item['type'] != 'fileChange') return;
    final itemId = item['id'].toString();
    if (method == 'item/started') _fileChanges[itemId] = item['changes'];
    if (method == 'item/completed') _fileChanges.remove(itemId);
  }

  void _onServerRequest(
      Object id, String method, Map<String, dynamic> params) {
    final changes = _fileChanges[params['itemId']];
    final req = ApprovalRequest(id, method, <String, dynamic>{
      ...params,
      if (changes != null) 'changes': changes,
    });
    if (req.kind == ApprovalKind.unsupported) {
      // Без ответа ход Codex завис бы в ожидании.
      send(<String, dynamic>{
        'id': id,
        'error': <String, dynamic>{
          'code': -32601,
          'message': 'Не поддерживается мобильным клиентом: $method',
        },
      });
      return;
    }
    _approvals[id] = req;
    if (req.canAutomate && req.threadId == _automaticThread) {
      answerApproval(req, ApprovalDecision.accept);
      return;
    }
    _approvalsChanged.add(null);
  }

  void _reset() {
    if (_automaticThread != null) stopAutomatic();
    _ws = null;
    final pending = _pending.values.toList();
    _pending.clear();
    for (final c in pending) {
      if (!c.isCompleted) {
        c.completeError(const CodexRpcException('Соединение закрыто'));
      }
    }
    _fileChanges.clear();
    if (_approvals.isNotEmpty) {
      _approvals.clear();
      _approvalsChanged.add(null);
    }
  }

  /// Отправка сырого JSON-RPC сообщения.
  void send(Map<String, dynamic> message) {
    _ws?.add(jsonEncode(<String, dynamic>{'jsonrpc': '2.0', ...message}));
  }

  Future<Map<String, dynamic>> request(
    String method,
    Map<String, dynamic> params, {
    Duration timeout = const Duration(seconds: 120),
  }) {
    final ws = _ws;
    if (ws == null) {
      return Future<Map<String, dynamic>>.error(
        const CodexRpcException('Нет соединения с сервером'),
      );
    }
    final id = ++_nextId;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    try {
      ws.add(encodeRequest(id, method, params));
    } catch (error, stack) {
      _pending.remove(id);
      return Future<Map<String, dynamic>>.error(error, stack);
    }
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _pending.remove(id);
        throw CodexRpcException('Сервер не ответил на $method за ${timeout.inSeconds} с');
      },
    );
  }

  /// Ответ на запрос сервера.
  void answerApproval(
    ApprovalRequest req,
    ApprovalDecision decision, {
    Map<String, String> answers = const <String, String>{},
    bool automatic = false,
  }) {
    // Запрос уже решён в другом месте или относится к старому соединению.
    if (!identical(_approvals[req.id], req)) return;
    if (automatic && decision == ApprovalDecision.accept && req.canAutomate) {
      _automaticThread = req.threadId;
      for (final pending in pendingApprovals) {
        if (pending != req && pending.threadId == _automaticThread && pending.canAutomate) {
          answerApproval(pending, ApprovalDecision.accept);
        }
      }
    }
    _approvals.remove(req.id);
    send(<String, dynamic>{
      'id': req.id,
      'result': req.buildResult(decision, answers: answers),
    });
    _approvalsChanged.add(null);
  }

  // --- Высокоуровневые операции ---

  Future<bool> needsProviderSetup() async {
    final result = await request('account/read', {'refreshToken': false},
        timeout: const Duration(seconds: 10));
    return result['requiresOpenaiAuth'] == true && result['account'] == null;
  }

  Future<List<Map<String, dynamic>>> _listPages(
      String method, Map<String, dynamic> params, String key) async {
    final rows = <String, Map<String, dynamic>>{};
    final cursors = <String>{};
    String? cursor;
    final session = _session;
    do {
      final result = await request(method, {
        ...params,
        if (cursor != null) 'cursor': cursor,
      });
      if (session != _session) {
        throw const CodexRpcException('Соединение изменилось');
      }
      final data = result['data'];
      if (data is! List) {
        throw const CodexRpcException('Сервер не вернул список');
      }
      for (final row in data.whereType<Map>()) {
        final id = row[key];
        if (id is String && id.trim().isNotEmpty) {
          rows.putIfAbsent(id, () => Map<String, dynamic>.from(row));
        }
      }
      final next = result['nextCursor'];
      if (next == null || next == '') break;
      if (next is! String || !cursors.add(next)) {
        throw const CodexRpcException('Ошибка перехода к следующей странице');
      }
      cursor = next;
    } while (true);
    return rows.values.toList();
  }

  Future<List<Map<String, dynamic>>> listThreads({int limit = 30}) =>
      _listPages('thread/list', {
        'limit': limit,
        'modelProviders': <String>[], // Пустой список явно включает всех провайдеров.
        'sortKey': 'updated_at',
      }, 'id');

  Future<List<Map<String, dynamic>>> listFccModels() async {
    final result = await request('fs/readFile', const {
      'path': '/root/ai-locman-mobile/run/fcc-models.json',
    }, timeout: const Duration(seconds: 10));
    final raw = result['dataBase64'];
    if (raw is! String || raw.length > 6000000) {
      throw const CodexRpcException('Не удалось прочитать каталог FCC');
    }
    final data = jsonDecode(utf8.decode(base64Decode(raw)));
    if (data is! Map<String, dynamic> || data.isEmpty) {
      throw const CodexRpcException('Нет данных FCC');
    }
    return [
      for (final entry in data.entries)
        if (entry.key.isNotEmpty && entry.value is String)
          {'model': entry.key, 'displayName': entry.value},
    ];
  }

  Future<List<String>> listProviders() async {
    final result = await request('modelProvider/list', {},
        timeout: const Duration(seconds: 10));
    final rows = result['data'];
    if (rows is! List) return [];
    return rows.whereType<Map>().map((r) => r['id']).whereType<String>()
        .where((id) => id.trim().isNotEmpty).toSet().toList();
  }

  Future<List<Map<String, dynamic>>> listModels({String? provider}) =>
      _listPages('model/list', {
        'includeHidden': false,
        if (provider != null) 'modelProvider': provider,
      }, 'model');

  Future<String> forkThread(String threadId, String provider, {String? model}) async {
    final res = await request('thread/fork', {
      'threadId': threadId,
      'modelProvider': provider,
      if (model != null) 'model': model,
      'excludeTurns': true,
    });
    final thread = res['thread'];
    if (res['modelProvider'] != provider || thread is! Map ||
        thread['id'] is! String || thread['id'] == threadId || thread['id'] == '') {
      throw const CodexRpcException('Сервер не подтвердил копию и провайдера');
    }
    _confirmModel(thread['id'] as String, res, model);
    return thread['id'] as String;
  }

  Future<String> startThread(String cwd, {String? model, String? provider}) async {
    // thread/start берёт те же поля, что и у работающего телеграм-бота (Hermes):
    // cwd + опциональные developerInstructions/modelProvider/model + personality.
    // approvalPolicy/approvalsReviewer/sandbox не шлём: sandbox — строка enum
    // ('read-only' | 'workspace-write' | 'danger-full-access'), а не объект {'type': ...},
    // иначе сервер возвращает -32600 «unknown variant 'type'».
    final res = await request('thread/start', <String, dynamic>{
      'cwd': cwd,
      'personality': 'none',
      if (provider != null) 'modelProvider': provider,
      if (model != null) 'model': model,
    });
    final thread = res['thread'];
    if (provider != null && res['modelProvider'] != provider) {
      throw const CodexRpcException('Сервер не подтвердил провайдера');
    }
    if (thread is Map && thread['id'] is String) {
      _confirmModel(thread['id'] as String, res, model);
      return thread['id'] as String;
    }
    throw const CodexRpcException('Сервер не вернул id потока');
  }

  Future<void> resumeThread(String threadId, {String? provider, String? model}) async {
    final expected = threadModel(threadId) ?? model;
    final result = await request('thread/resume', <String, dynamic>{
      'excludeTurns': true,
      'threadId': threadId,
      if (expected != null) 'model': expected,
      if (provider != null) 'modelProvider': provider,
    });
    if (provider != null && result['modelProvider'] != provider) {
      throw const CodexRpcException('Провайдер изменился. Отправка отключена.');
    }
    _confirmModel(threadId, result, expected);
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

  Future<List<Capability>> capabilities(String cwd, {required bool agents}) async {
    final result = await request(agents ? 'fs/readDirectory' : 'skills/list',
        agents ? {'path': Capability.directory} : {'cwds': [cwd], 'forceReload': true},
        timeout: const Duration(seconds: 15));
    final data = result[agents ? 'entries' : 'data'];
    if (data is! List) throw const CodexRpcException('Нет каталога');
    final choices = <Capability>[];
    for (final entry in data.whereType<Map>()) {
      if (agents) {
        final file = entry['fileName'];
        if (entry['isFile'] == true && file is String &&
            RegExp(r'^[a-zA-Z0-9_-]+\.(md|toml)$').hasMatch(file) && file != 'README.md') {
          choices.add(Capability(file.split('.').first,
              '${Capability.directory}/$file',
              file.endsWith('.toml') ? 'Роль Codex' : 'Профиль для делегирования', true));
        }
      } else {
        final skills = entry['skills'];
        if (skills is! List) continue;
        for (final skill in skills.whereType<Map>()) {
          final name = skill['name'];
          final path = skill['path'];
          if (skill['enabled'] == true && name is String && path is String) {
            choices.add(Capability(name, path, skill['description']?.toString() ?? '', false));
          }
        }
      }
    }
    return choices..sort((left, right) => left.name.compareTo(right.name));
  }

  /// Запускает ход и возвращает его id. По [clientMessageId] чат узнаёт своё
  /// сообщение, когда сервер пришлёт его обратно.
  Future<String?> startTurn(
      String threadId, String text, String clientMessageId,
      {List<Capability> choices = const [], String? imageUrl, String? model}) async {
    final selected = model ?? threadModel(threadId);
    final res = await request('turn/start', <String, dynamic>{
      'threadId': threadId,
      'clientUserMessageId': clientMessageId,
      if (selected != null) 'model': selected,
      'approvalPolicy': 'on-request',
      'approvalsReviewer': 'user',
      'input': <Map<String, dynamic>>[
        if (text.isNotEmpty) {'type': 'text', 'text': text},
        if (imageUrl != null) {'type': 'image', 'url': imageUrl},
        for (final choice in choices)
          if (!choice.agent)
            {'type': 'skill', 'name': choice.name, 'path': choice.path},
      ],
    });
    if (model != null) _threadModels[threadId] = model;
    final turn = res['turn'];
    return turn is Map ? turn['id']?.toString() : null;
  }

  Future<void> interruptTurn(String threadId, String turnId) async {
    await request('turn/interrupt', <String, dynamic>{
      'threadId': threadId,
      'turnId': turnId,
    });
  }

  /// Закрывает соединение по инициативе приложения, [onDone] не срабатывает.
  Future<void> close() async {
    _session++;
    final ws = _ws;
    _reset();
    // Не ждём: на мёртвой сети закрытие сокета может тянуться секундами.
    if (ws != null) unawaited(ws.close().catchError((_) {}));
  }
}

class Capability {
  static const directory = '/root/.codex/agents';
  final String name;
  final String path;
  final String description;
  final bool agent;

  const Capability(this.name, this.path, this.description, this.agent);

  String get descriptionRu {
    final catalog = agent ? agentDescriptions : skillDescriptions;
    return catalog[name] ?? (description.trim().isEmpty
        ? 'Описание пока не добавлено.' : description);
  }

  String get instruction {
    if (!agent) return 'Примени навык \$$name.';
    final role = path.endsWith('.toml') ? 'с ролью $name' : 'по профилю $path';
    return 'Делегируй часть задачи отдельному агенту $role. Если это невозможно, сообщи об этом.';
  }
}
