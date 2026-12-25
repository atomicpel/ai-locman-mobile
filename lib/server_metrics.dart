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
  String? _swap;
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

  Future<String> _sample(String name) async {
    try {
      return await _read(name);
    } on Exception {
      return '';
    }
  }

  String? _usage(String data, String prefix, String available) {
    int? read(String field) {
      final match = RegExp('^$field:\\s+(\\d+)', multiLine: true).firstMatch(data);
      return int.tryParse(match?[1] ?? '');
    }
    final total = read('${prefix}Total');
    final free = read('$prefix$available');
    if (total == 0 && prefix == 'Swap') return 'Отключён';
    if (total == null || total <= 0 || free == null || free > total) return null;
    final used = total - free;
    return '${(used / 1024).round()} из ${(total / 1024).round()} МиБ (${(100 * used / total).round()}%)';
  }

  Future<void> _refresh() async {
    final files = await Future.wait(['stat', 'meminfo', 'uptime', 'loadavg'].map(_sample));
    if (!mounted) return;
    final spaces = RegExp(r'\s+');
    try {
      final ticks = files[0].split('\n').first.split(spaces).skip(1).take(8).map(int.parse).toList();
      if (ticks.length < 5) throw const FormatException();
      final current = (total: ticks.reduce((sum, value) => sum + value), idle: ticks[3] + ticks[4]);
      final last = _previous;
      final elapsed = current.total - (last?.total ?? 0);
      final busy = last == null || elapsed <= 0 ? null
          : (100 * (1 - (current.idle - last.idle) / elapsed)).clamp(0, 100);
      _previous = current;
      _cpu = last == null ? null : busy == null ? '—' : '${busy.round()}%';
    } on FormatException {
      _previous = null;
      _cpu = '—';
    }
    final seconds = double.tryParse(files[2].split(spaces).first);
    final uptime = seconds != null && seconds.isFinite && seconds >= 0
        ? Duration(seconds: seconds.floor()) : null;
    final load = files[3].split(spaces).take(3).map(double.tryParse)
        .whereType<double>().where((value) => value.isFinite && value >= 0).toList();
    setState(() {
      _memory = _usage(files[1], 'Mem', 'Available');
      _swap = _usage(files[1], 'Swap', 'Free');
      _uptime = uptime == null ? null : '${uptime.inDays} д ${uptime.inHours % 24} ч ${uptime.inMinutes % 60} мин';
      _load = load.length == 3 ? load.map((value) => value.toStringAsFixed(2)).join(' / ') : null;
      _failed = _previous == null && _memory == null && _swap == null && _uptime == null && _load == null;
    });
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
      ListTile(leading: const Icon(Icons.swap_horiz), title: const Text('Подкачка (swap)'),
          subtitle: Text(_swap ?? '—')),
      ListTile(leading: const Icon(Icons.timeline), title: const Text('Нагрузка за 1 / 5 / 15 мин'),
          subtitle: Text(_load ?? '—')),
      ListTile(leading: const Icon(Icons.timer_outlined), title: const Text('Время работы'),
          subtitle: Text(_uptime ?? '—')),
    ]));
  }
}
