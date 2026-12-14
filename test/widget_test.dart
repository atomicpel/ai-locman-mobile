import 'package:ai_locman_mobile/codex_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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

  test('approval describe shows command', () {
    final req = ApprovalRequest(1, 'item/commandExecution/requestApproval', <String, dynamic>{
      'command': <String>['ls', '-la'],
    });
    expect(req.describe(), 'ls -la');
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
}
