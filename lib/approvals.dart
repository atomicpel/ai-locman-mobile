/// Запросы app-server, на которые должен ответить пользователь.
/// Чистый Dart без Flutter: описание запроса и сборка ответа по схеме.
enum ApprovalKind {
  command,
  fileChange,
  permissions,
  userInput,
  elicitation,
  legacy,
  unsupported,
}

enum ApprovalDecision { accept, acceptForSession, decline }

class ApprovalRequest {
  final dynamic id;
  final String method;
  final Map<String, dynamic> params;
  const ApprovalRequest(this.id, this.method, this.params);

  ApprovalKind get kind {
    switch (method) {
      case 'item/commandExecution/requestApproval':
        return ApprovalKind.command;
      case 'item/fileChange/requestApproval':
        return ApprovalKind.fileChange;
      case 'item/permissions/requestApproval':
        return ApprovalKind.permissions;
      case 'item/tool/requestUserInput':
        return ApprovalKind.userInput;
      case 'mcpServer/elicitation/request':
        return ApprovalKind.elicitation;
      case 'execCommandApproval':
      case 'applyPatchApproval':
        return ApprovalKind.legacy;
      default:
        return ApprovalKind.unsupported;
    }
  }

  String? get threadId =>
      (params['threadId'] ?? params['conversationId'])?.toString();

  List<Map<String, dynamic>> get questions => _maps(params['questions']);

  /// Форму с полями приложение заполнить не умеет: её можно только отклонить.
  bool get canAccept {
    if (kind != ApprovalKind.elicitation) return true;
    if (params['mode'] == 'url') return true;
    final schema = params['requestedSchema'];
    if (schema is! Map) return false;
    final properties = schema['properties'];
    return properties == null || (properties is Map && properties.isEmpty);
  }

  bool get canAutomate => allowsSession && (threadId?.trim().isNotEmpty ?? false) &&
      (params['availableDecisions'] == null ||
          (params['availableDecisions'] is List && params['availableDecisions'].contains('accept')));

  bool get allowsSession =>
      kind == ApprovalKind.command ||
      kind == ApprovalKind.fileChange ||
      kind == ApprovalKind.permissions ||
      kind == ApprovalKind.legacy;

  /// Что именно просят разрешить.
  String describe() {
    final lines = <String>[];
    final cmd = params['command'];
    if (cmd is List) lines.add(cmd.join(' '));
    if (cmd is String && cmd.isNotEmpty) lines.add(cmd);

    final network = params['networkApprovalContext'];
    if (network is Map) {
      lines.add('Доступ к сети: ${network['protocol']}://${network['host']}');
    }
    for (final change in _maps(params['changes'])) {
      lines.add(change['path'].toString());
      final diff = change['diff'];
      if (diff is String && diff.trim().isNotEmpty) lines.add(diff.trimRight());
    }
    final legacyChanges = params['fileChanges'];
    if (legacyChanges is Map) {
      lines.addAll(legacyChanges.keys.map((path) => path.toString()));
    }
    if (params['grantRoot'] is String) {
      lines.add('Запись в папку: ${params['grantRoot']}');
    }
    if (kind == ApprovalKind.permissions) {
      lines.addAll(_describePermissions(params['permissions']));
    }
    if (kind == ApprovalKind.elicitation) {
      lines.add('${params['serverName']}: ${params['message']}');
      if (params['url'] is String) lines.add(params['url'] as String);
      if (!canAccept) {
        lines.add('Нужно заполнить форму, в приложении это не поддерживается.');
      }
    }
    final reason = params['reason'];
    if (reason is String && reason.isNotEmpty) lines.add(reason);
    final cwd = params['cwd'];
    if (cwd is String && cwd.isNotEmpty) lines.add('Папка: $cwd');

    if (lines.isNotEmpty) return lines.join('\n');
    return kind == ApprovalKind.fileChange ? 'Изменение файлов' : method;
  }

  /// Тело ответа. [answers] нужны только для вопросов пользователю.
  Map<String, dynamic> buildResult(
    ApprovalDecision decision, {
    Map<String, String> answers = const <String, String>{},
  }) {
    final accepted = decision != ApprovalDecision.decline && canAccept;
    final forSession = decision == ApprovalDecision.acceptForSession;
    switch (kind) {
      case ApprovalKind.permissions:
        return <String, dynamic>{
          'permissions': accepted
              ? _withoutNulls(params['permissions'])
              : <String, dynamic>{},
          'scope': accepted && forSession ? 'session' : 'turn',
        };
      case ApprovalKind.userInput:
        return <String, dynamic>{
          'answers': <String, dynamic>{
            if (accepted)
              for (final e in answers.entries)
                e.key: <String, dynamic>{
                  'answers': <String>[e.value],
                },
          },
        };
      case ApprovalKind.elicitation:
        return <String, dynamic>{
          'action': accepted ? 'accept' : 'decline',
          'content': accepted && params['mode'] != 'url'
              ? <String, dynamic>{}
              : null,
          '_meta': null,
        };
      case ApprovalKind.legacy:
        return <String, dynamic>{
          'decision': !accepted
              ? <String, dynamic>{
                  'denied': <String, dynamic>{
                    'rejection': 'Отклонено пользователем',
                  },
                }
              : forSession
                  ? 'approved_for_session'
                  : 'approved',
        };
      case ApprovalKind.command:
      case ApprovalKind.fileChange:
      case ApprovalKind.unsupported:
        return <String, dynamic>{'decision': decision.name};
    }
  }
}

List<Map<String, dynamic>> _maps(dynamic value) => value is List
    ? value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
    : <Map<String, dynamic>>[];

Map<String, dynamic> _withoutNulls(dynamic value) => <String, dynamic>{
      if (value is Map)
        for (final e in value.entries)
          if (e.value != null) e.key.toString(): e.value,
    };

List<String> _describePermissions(dynamic permissions) {
  if (permissions is! Map) return const <String>[];
  final lines = <String>[];
  final network = permissions['network'];
  if (network is Map && network['enabled'] == true) lines.add('Доступ к сети');
  final fs = permissions['fileSystem'];
  if (fs is Map) {
    final entries = _maps(fs['entries']);
    for (final entry in entries) {
      final path = entry['path'];
      final target = path is Map
          ? (path['path'] ?? path['pattern'] ?? path['value'])
          : path;
      lines.add('Файлы (${entry['access']}): $target');
    }
    if (entries.isEmpty) {
      for (final path in (fs['read'] as List? ?? const <dynamic>[])) {
        lines.add('Чтение: $path');
      }
      for (final path in (fs['write'] as List? ?? const <dynamic>[])) {
        lines.add('Запись: $path');
      }
    }
  }
  return lines;
}
