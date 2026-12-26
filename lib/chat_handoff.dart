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
  r'(?:осталось|не завершено|не удалось|следующий шаг|нужно ещё|todo:)[^\n]*',
  caseSensitive: false,
);
final _agentKeywords = ['завершено', 'ошибка', 'прервано'];

String _clean(String text) => text
    .replaceAll(_blocks, ' ')
    .replaceAll(_sensitive, '[скрыто]')
    .replaceAll(_selection, '')
    .trim();

String _short(String text) {
  final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (line.length <= 220) return line;
  return '${String.fromCharCodes(line.runes.take(220))}…';
}

String buildHandoff(List<ChatEntry> entries) {
  String? goal;
  final requests = <String>[];
  final results = <String>[];
  var answer = '';
  var status = '';

  void finishReply() {
    if (answer.isEmpty) return;
    results.add(_short(answer));
    if (results.length > 3) results.removeAt(0);
    answer = '';
  }

  for (final entry in entries) {
    if (entry.kind == EntryKind.user) {
      final request = _short(_clean(entry.text));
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
      status = _short(_pending.firstMatch(text)?.group(0) ?? '');
    } else if (entry.kind == EntryKind.error) {
      status = 'Последний запрос завершился ошибкой.';
    } else if (entry.kind == EntryKind.system && entry.itemId.startsWith('stop:')) {
      status = 'Последний запрос прерван.';
    }
  }
  finishReply();
  if (goal == null && results.isEmpty && status.isEmpty) return '';

  final agentNote = _agentKeywords.fold('', (prev, key) =>
      prev + (status.toLowerCase().contains(key) ? ' · Агент: $key' : ''));

  return [
    'Исходная цель: ${goal ?? 'не указана'}',
    'Последние запросы:',
    if (requests.isEmpty) '— Дополнительных запросов нет.',
    for (final request in requests) '— $request',
    'Результаты:',
    if (results.isEmpty) '— Пока нет.',
    for (final result in results) '— $result',
    'Незавершённое: ${status.isEmpty ? 'не указано' : status}',
    'Информация об агенте:${_agentStatusNote(status)}',
  ].join('\n');
}
