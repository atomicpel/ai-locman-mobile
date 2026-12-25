import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'codex_client.dart';

class ServerMetrics extends StatefulWidget {
  final CodexClient client;
  const ServerMetrics(this.client, {super.key});

  @override
  State<ServerMetrics> createState() => _ServerMetricsState();
}

class _ServerMetricsState extends State<ServerMetrics> {
  Timer? _timer;
  ({int total, int idle})? _previous;
  String? _cpu;
  String? _memory;
  String? _uptime;
  String? _load;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<String> _read(String name) async {
    final result = await widget.client.request('fs/readFile', {'path': '/proc/$name'},
        timeout: const Duration(seconds: 5));
    final data = result['dataBase64'];
    if (data is! String || data.length > 2000000) throw const FormatException();
    return utf8.decode(base64Decode(data)).trim();
  }

  Future<void> _refresh() async {
    try {
      final files = await Future.wait(['stat', 'meminfo', 'uptime', 'loadavg'].map(_read));
      if (!mounted) return;
      final spaces = RegExp(r'\s+');
      final ticks = files[0].split('\n').first.split(spaces).skip(1).take(8).map(int.parse).toList();
      if (ticks.length < 5) throw const FormatException();
      final current = (total: ticks.reduce((sum, value) => sum + value), idle: ticks[3] + ticks[4]);
      final last = _previous;
      final elapsed = current.total - (last?.total ?? 0);
      final busy = last == null || elapsed <= 0 ? null
          : (100 * (1 - (current.idle - last.idle) / elapsed)).clamp(0, 100);
      int memory(String field) {
        final match = RegExp('^$field:\\s+(\\d+)', multiLine: true).firstMatch(files[1]);
        if (match == null) throw const FormatException();
        return int.parse(match[1]!);
      }
      final total = memory('MemTotal');
      final used = total - memory('MemAvailable');
      final seconds = double.parse(files[2].split(spaces).first);
      if (!seconds.isFinite || total <= 0 || used < 0 || used > total) throw const FormatException();
      final uptime = Duration(seconds: seconds.floor());
      final load = files[3].split(spaces).take(3).map(double.parse).toList();
      if (load.length != 3) throw const FormatException();
      setState(() {
        _failed = false;
        _previous = current;
        _cpu = busy == null ? null : '${busy.round()}%';
        _memory = '${(used / 1024).round()} из ${(total / 1024).round()} МиБ (${(100 * used / total).round()}%)';
        _uptime = '${uptime.inDays} д ${uptime.inHours % 24} ч ${uptime.inMinutes % 60} мин';
        _load = load.map((value) => value.toStringAsFixed(2)).join(' / ');
      });
    } on Exception {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _previous = null;
      });
    }
    _timer = Timer(Duration(seconds: !_failed && _cpu == null ? 1 : 5), _refresh);
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return const ListTile(title: Text('Метрики недоступны'),
          subtitle: Text('Проверьте доступ сервера к /proc. Повтор через 5 секунд.'));
    }
    return Card(child: Column(children: [
      ListTile(leading: const Icon(Icons.memory), title: const Text('Загрузка CPU'),
          trailing: Text(_cpu ?? 'Измеряю…')),
      ListTile(leading: const Icon(Icons.storage), title: const Text('Оперативная память'),
          subtitle: Text(_memory ?? '—')),
      ListTile(leading: const Icon(Icons.timeline), title: const Text('Нагрузка за 1 / 5 / 15 мин'),
          subtitle: Text(_load ?? '—')),
      ListTile(leading: const Icon(Icons.timer_outlined), title: const Text('Время работы'),
          subtitle: Text(_uptime ?? '—')),
    ]));
  }
}
