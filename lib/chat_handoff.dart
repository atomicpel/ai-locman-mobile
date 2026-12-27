import 'chat_log.dart';

final _blocks = RegExp(
  r'```[\s\S]*?(?:```|$)|-----BEGIN [^-]*PRIVATE KEY-----[\s\S]*?(?:-----END [^-]*PRIVATE KEY-----|$)',
);
final _sensitive = RegExp(
  r'''(?:token|secret|password|passwd|api[ _-]?key|authorization|cookie|пароль|токен|секрет|ключ)["']?\s*(?:[:=]|\s)[^\r\n]*'''
  r'|\b(?:bearer\s+|sk-|gh[pousr]_|github_pat_|glpat-|eyJ|data:|https?://[^/\s]+@)\S+'
  r'|[0-9]{6,}:[\w-]{20,}|\S{80,}',
  caseSensitive: false,
);
final _selection = RegExp(r'^\s*Выбор: (навык|агент|инструмент) .*$', multiLine: true);
final _pending = RegExp(
  r'остал(?:ось|ись)|оста[её]тся|не завершено|не удалось|не проверен|не исправлен|следующи[ей] шаг|нужно ещ[её]|предстоит|незаверш[её]нное:|todo:|\[ \]|❌',
  caseSensitive: false,
);
final _bullet = RegExp(r'^(?:[-*•—]|\d+[.)])\s+');

String _clean(String text) => text
    .replaceAll(_blocks, ' ')
    .replaceAll(_sensitive, '[скрыто]')
    .replaceAll(_selection, '')
    .trim();

String _short(String text, [int limit = 720]) {
  final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (line.length <= limit) return line;
  final points = line.runes.toList();
  if (points.length <= limit) return line;
  final tail = limit ~/ 3;
  return '${String.fromCharCodes(points.take(limit - tail))} … ${String.fromCharCodes(points.skip(points.length - tail))}';
}

Iterable<String> _tasks(String text) sync* {
  var inList = false;
  for (final raw in text.split('\n')) {
    final line = raw.trim().replaceAll('**', '');
    if (line.isEmpty) continue;
    if (_pending.hasMatch(line)) {
      inList = line.endsWith(':') || line.startsWith('❌');
    } else if (!inList || !_bullet.hasMatch(line)) {
      inList = false;
      continue;
    }
    yield _short(line, 260);
  }
}

String buildHandoff(List<ChatEntry> entries) {
  String? goal;
  final requests = <String>[];
  final results = <String>[];
  final tasks = <String>{};
  final agents = <String, String>{};
  var answer = '';
  var status = '';

  void finishReply() {
    if (answer.isEmpty) return;
    for (final task in _tasks(answer)) {
      tasks.remove(task);
      tasks.add(task);
      if (tasks.length > 10) tasks.remove(tasks.first);
    }
    results.add(_short(answer));
    if (results.length > 3) results.removeAt(0);
    answer = '';
  }

  for (final entry in entries) {
    if (entry.kind == EntryKind.user) {
      final request = _short(_clean(entry.display), goal == null ? 1400 : 600);
      if (request.isEmpty) continue;
      finishReply();
      if (goal == null) {
        goal = request;
      } else {
        requests.add(request);
        if (requests.length > 3) requests.removeAt(0);
      }
      status = 'На последний запрос пока нет ответа.';
    } else if (entry.kind == EntryKind.assistant) {
      final text = _clean(entry.text);
      if (text.isEmpty) continue;
      answer = text;
      status = '';
    } else if (entry.kind == EntryKind.agent) {
      agents.addAll(entry.agentStates);
    } else if (entry.kind == EntryKind.error) {
      status = 'Последний запрос завершился ошибкой.';
      if (entry.text.contains('403') || entry.text.startsWith('Провайдер запретил') ||
          entry.text.startsWith('Провайдер не разрешает')) {
        status += ' Провайдер отказал в доступе.';
      }
    } else if (entry.kind == EntryKind.system && entry.itemId.startsWith('stop:')) {
      status = 'Последний запрос прерван.';
    }
  }
  finishReply();
  if (goal == null && results.isEmpty && status.isEmpty) return '';

  final counts = <String, int>{};
  for (final state in agents.values) {
    counts.update(state, (count) => count + 1, ifAbsent: () => 1);
  }

  return [
    'Исходная цель: ${goal ?? 'не указана'}',
    'Последние запросы:',
    if (requests.isEmpty) '— Дополнительных запросов нет.',
    for (final request in requests) '— $request',
    'Результаты:',
    if (results.isEmpty) '— Пока нет.',
    for (final result in results) '— $result',
    if (counts.isNotEmpty)
      'Агенты: ${counts.entries.map((item) => '${item.key}: ${item.value}').join(', ')}',
    if (status.isNotEmpty) status,
    if (tasks.isNotEmpty)
      'Незавершённое (проверьте актуальность):\n— ${tasks.join('\n— ')}'
    else if (status.isEmpty)
      'Явных открытых задач не найдено. Сверьте результат с целью.',
  ].join('\n');
}
