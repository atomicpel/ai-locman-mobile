import 'dart:async';

import 'package:flutter/foundation.dart';

import 'codex_client.dart';

enum LinkStatus { offline, online, reconnecting }

/// Держит соединение: после обрыва переподключается с растущей паузой.
class ConnectionKeeper extends ChangeNotifier {
  final CodexClient client;
  final List<Duration> delays;

  LinkStatus status = LinkStatus.offline;

  /// Растёт при каждом успешном подключении: экраны по нему понимают,
  /// что данные надо перечитать.
  int generation = 0;
  String? lastError;

  late final StreamSubscription<void> _sub;
  String _url = '';
  String _token = '';
  int _run = 0;
  Completer<void>? _wake;
  bool _disposed = false;

  ConnectionKeeper(
    this.client, {
    this.delays = const <Duration>[
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 5),
      Duration(seconds: 10),
      Duration(seconds: 30),
    ],
  }) {
    _sub = client.onDone.listen((_) => _onLost());
  }

  bool get online => status == LinkStatus.online;

  Future<void> connect(String url, String token) async {
    _url = url;
    _token = token;
    final run = ++_run;
    await client.connect(url, token);
    if (run == _run) _setOnline();
  }

  Future<void> disconnect() async {
    _run++;
    status = LinkStatus.offline;
    retryNow();
    await client.close();
    _notify();
  }

  /// Не ждать паузу до следующей попытки.
  void retryNow() {
    final wake = _wake;
    if (wake != null && !wake.isCompleted) wake.complete();
  }

  void _onLost() {
    if (!online || client.connected) return;
    status = LinkStatus.reconnecting;
    _notify();
    unawaited(_reconnect(++_run));
  }

  Future<void> _reconnect(int run) async {
    for (var attempt = 0; run == _run; attempt++) {
      final wake = _wake = Completer<void>();
      final timer = Timer(
        delays[attempt < delays.length ? attempt : delays.length - 1],
        () {
          if (!wake.isCompleted) wake.complete();
        },
      );
      await wake.future;
      timer.cancel();
      if (run != _run) return;
      try {
        await client.connect(_url, _token);
        if (run != _run) return;
        if (!client.connected) continue;
        _setOnline();
        return;
      } catch (e) {
        if (run != _run) return;
        lastError = e.toString();
        _notify();
      }
    }
  }

  void _setOnline() {
    status = LinkStatus.online;
    generation++;
    lastError = null;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _run++;
    retryNow();
    unawaited(_sub.cancel());
    super.dispose();
  }
}
