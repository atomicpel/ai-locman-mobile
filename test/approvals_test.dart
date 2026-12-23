import 'package:ai_locman_mobile/approvals.dart';
import 'package:flutter_test/flutter_test.dart';

ApprovalRequest req(String method, Map<String, dynamic> params) =>
    ApprovalRequest(1, method, params);

void main() {
  test('command: описание и решения', () {
    final r = req('item/commandExecution/requestApproval',
        <String, dynamic>{'command': 'ls -la', 'cwd': '/root'});
    expect(r.describe(), 'ls -la\nПапка: /root');
    expect(r.buildResult(ApprovalDecision.accept), {'decision': 'accept'});
    expect(r.buildResult(ApprovalDecision.acceptForSession),
        {'decision': 'acceptForSession'});
    expect(r.buildResult(ApprovalDecision.decline), {'decision': 'decline'});
  });

  test('permissions: разрешение возвращает запрошенные права', () {
    final r = req('item/permissions/requestApproval', <String, dynamic>{
      'permissions': <String, dynamic>{
        'network': <String, dynamic>{'enabled': true},
        'fileSystem': null,
      },
    });
    expect(r.describe(), contains('Доступ к сети'));
    expect(r.buildResult(ApprovalDecision.accept), {
      'permissions': {
        'network': {'enabled': true},
      },
      'scope': 'turn',
    });
    expect(r.buildResult(ApprovalDecision.acceptForSession)['scope'],
        'session');
    expect(r.buildResult(ApprovalDecision.decline),
        {'permissions': <String, dynamic>{}, 'scope': 'turn'});
  });

  test('fileChange: видно, какие файлы и что меняется', () {
    final r = req('item/fileChange/requestApproval', <String, dynamic>{
      'changes': <dynamic>[
        <String, dynamic>{'path': '/root/a.txt', 'diff': '+новая строка'},
      ],
    });
    expect(r.describe(), '/root/a.txt\n+новая строка');
  });

  test('вопрос пользователю: ответы по id', () {
    final r = req('item/tool/requestUserInput', <String, dynamic>{});
    expect(
      r.buildResult(ApprovalDecision.accept, answers: {'q1': 'да'}),
      {
        'answers': {
          'q1': {
            'answers': ['да'],
          },
        },
      },
    );
    expect(r.buildResult(ApprovalDecision.decline, answers: {'q1': 'да'}),
        {'answers': <String, dynamic>{}});
  });

  test('elicitation: форму с полями принять нельзя', () {
    Map<String, dynamic> params(Map<String, dynamic> properties) => {
          'mode': 'form',
          'serverName': 's',
          'message': 'm',
          'requestedSchema': {'type': 'object', 'properties': properties},
        };
    final form = req('mcpServer/elicitation/request',
        params(<String, dynamic>{'name': <String, dynamic>{}}));
    expect(form.canAccept, isFalse);
    expect(form.buildResult(ApprovalDecision.accept)['action'], 'decline');
    final confirm = req(
        'mcpServer/elicitation/request', params(<String, dynamic>{}));
    expect(confirm.buildResult(ApprovalDecision.accept)['action'], 'accept');
  });
}
