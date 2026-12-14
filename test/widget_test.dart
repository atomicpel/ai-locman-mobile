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
}
