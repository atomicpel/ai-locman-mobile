import 'package:ai_locman_mobile/codex_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('авторазрешения ограничены чатом и соединением, вопросы остаются ручными', () async {
    final client = CodexClient();
    void ask(int id, String thread, [String method = 'item/commandExecution/requestApproval']) {
      client.handleMessage(encodeRequest(id, method, {'threadId': thread}));
    }
    ask(1, 'first');
    client.answerApproval(client.pendingApprovals.single, ApprovalDecision.accept, automatic: true);
    ask(2, 'first');
    ask(3, 'second');
    ask(4, 'first', 'item/tool/requestUserInput');
    ask(5, 'first', 'item/fileChange/requestApproval');
    ask(6, 'first', 'mcpServer/elicitation/request');
    expect(client.pendingApprovals.map((request) => request.id), [3, 4, 6]);
    await client.close();
    expect(client.automaticFor('first'), isFalse);
    ask(7, 'first');
    expect(client.pendingApprovals.single.id, 7);
  });

  test('classify response/notification/serverRequest', () {
    expect(
      classifyMessage(<String, dynamic>{'id': 1, 'result': <String, dynamic>{}}),
      RpcKind.response,
    );
    expect(
      classifyMessage(<String, dynamic>{'method': 'turn/started'}),
      RpcKind.notification,
    );
    expect(
      classifyMessage(<String, dynamic>{
        'id': 7,
        'method': 'item/commandExecution/requestApproval',
      }),
      RpcKind.serverRequest,
    );
  });

  test('encodeRequest builds json-rpc', () {
    final encoded = encodeRequest(3, 'turn/start', <String, dynamic>{'threadId': 't1'});
    expect(encoded, contains('"method":"turn/start"'));
    expect(encoded, contains('"id":3'));
  });

  test('pickIpv4FromDohJson extracts first A record', () {
    expect(
      pickIpv4FromDohJson(<String, dynamic>{
        'Answer': <dynamic>[
          <String, dynamic>{'type': 1, 'data': '203.0.113.10'},
          <String, dynamic>{'type': 28, 'data': '2001:db8::1'},
        ],
      }),
      '203.0.113.10',
    );
    expect(pickIpv4FromDohJson(<String, dynamic>{}), isNull);
    expect(
      pickIpv4FromDohJson(<String, dynamic>{
        'Answer': <dynamic>[
          <String, dynamic>{'type': 28, 'data': '2001:db8::1'},
        ],
      }),
      isNull,
    );
  });

  test('encodeWsFrame masks payload and sets fin+opcode', () {
    final frame = encodeWsFrame(1, 'hi'.codeUnits, <int>[1, 2, 3, 4]);
    expect(frame[0], 0x81);
    expect(frame[1], 0x80 | 2);
    expect(frame.sublist(2, 6), <int>[1, 2, 3, 4]);
    final unmasked = <int>[
      for (var i = 0; i < 2; i++) frame[6 + i] ^ frame[2 + (i % 4)],
    ];
    expect(unmasked, 'hi'.codeUnits);
  });

  test('parseDnsAAnswers reads A record with compression pointer', () {
    final packet = <int>[
      0x12, 0x34, // id
      0x81, 0x80, // flags
      0x00, 0x01, // QDCOUNT
      0x00, 0x01, // ANCOUNT
      0x00, 0x00, 0x00, 0x00,
      7, ...'example'.codeUnits, 3, ...'com'.codeUnits, 0,
      0x00, 0x01, 0x00, 0x01, // QTYPE/QCLASS
      0xc0, 0x0c, // answer name pointer
      0x00, 0x01, 0x00, 0x01, // TYPE A, CLASS IN
      0x00, 0x00, 0x01, 0x2c, // TTL
      0x00, 0x04, // RDLENGTH
      203, 0, 113, 7,
    ];
    expect(parseDnsAAnswers(packet, 0x1234), '203.0.113.7');
    expect(parseDnsAAnswers(packet, 0x9999), isNull);
    expect(parseDnsAAnswers(<int>[1, 2, 3], 0x1234), isNull);
  });

  test('isUsableBakedIp accepts only IPv4 literals', () {
    expect(isUsableBakedIp('203.0.113.7'), isTrue);
    expect(isUsableBakedIp(''), isFalse);
    expect(isUsableBakedIp('not-an-ip'), isFalse);
    expect(isUsableBakedIp('2001:db8::1'), isFalse);
  });

  test('wsPort defaults and explicit port', () {
    expect(wsPort(Uri.parse('wss://chat.example.com')), 443);
    expect(wsPort(Uri.parse('ws://chat.example.com')), 80);
    expect(wsPort(Uri.parse('wss://chat.example.com:8443')), 8443);
    expect(wsPort(Uri.parse('wss://chat.example.com:0')), 443);
  });
}
