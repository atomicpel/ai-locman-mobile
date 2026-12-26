import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'codex_client.dart';

class ServerMetrics extends StatefulWidget {
  final CodexClient client;
  final ValueChanged<String>? onSummary;
  const ServerMetrics(this.client, {super.key, this.onSummary});

  @override
  State<ServerMetrics> createState() => _ServerMetricsState();
}

class _ServerMetricsState extends State<ServerMetrics> {
  Timer? _timer;
  ({int total, int idle})? _previous;
  final _history = <({double? cpu, double? ram})>[];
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

  ({String text, double? percent})? _usage(String data, String prefix, String available) {
    int? read(String field) {
      final match = RegExp('^$field:\\s+(\\d+)', multiLine: true).firstMatch(data);
      return int.tryParse(match?[1] ?? '');
    }
    final total = read('${prefix}Total');
    final free = read('$prefix$available');
    if (total == 0 && prefix == 'Swap') return (text: 'Отключён', percent: null);
    if (total == null || total <= 0 || free == null || free > total) return null;
    final used = total - free;
    final percent = 100.0 * used / total;
    return (text: '${(used / 1024).round()} из ${(total / 1024).round()} МиБ (${percent.round()}%)',
        percent: percent);
  }

  Future<void> _refresh() async {
    final files = await Future.wait(['stat', 'meminfo', 'uptime', 'loadavg'].map(_sample));
    if (!mounted) return;
    final spaces = RegExp(r'\s+');
    double? busy;
    try {
      final fields = files[0].split('\n').first.split(spaces);
      final ticks = fields.skip(1).take(8).map(int.parse).toList();
      if (fields.first != 'cpu' || ticks.length < 5 || ticks.any((tick) => tick < 0)) {
        throw const FormatException();
      }
      final current = (total: ticks.reduce((sum, value) => sum + value), idle: ticks[3] + ticks[4]);
      final last = _previous;
      if (last != null) {
        final elapsed = current.total - last.total;
        final idle = current.idle - last.idle;
        if (elapsed > 0 && idle >= 0 && idle <= elapsed) {
          busy = 100.0 * (elapsed - idle) / elapsed;
        }
      }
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
    final memory = _usage(files[1], 'Mem', 'Available');
    final ram = memory?.percent;
    setState(() {
      _history.add((cpu: busy, ram: ram));
      if (_history.length > _Graph.capacity) _history.removeAt(0);
      _memory = memory?.text;
      _swap = _usage(files[1], 'Swap', 'Free')?.text;
      _uptime = uptime == null ? null : '${uptime.inDays} д ${uptime.inHours % 24} ч ${uptime.inMinutes % 60} мин';
      _load = load.length == 3 ? load.map((value) => value.toStringAsFixed(2)).join(' / ') : null;
      _failed = _previous == null && _memory == null && _swap == null && _uptime == null && _load == null;
    });
    _timer = Timer(Duration(seconds: !_failed && _cpu == null ? 1 : 5), _refresh);
    if (busy != null || ram != null) {
      String percent(double? value) => value == null ? '—' : '${value.round()}%';
      widget.onSummary?.call('CPU ${percent(busy)} · RAM ${percent(ram)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return const ListTile(title: Text('Метрики недоступны'),
          subtitle: Text('Проверьте доступ сервера к /proc. Повтор через 5 секунд.'));
    }
    return Card(child: Column(children: [
      ListTile(leading: const Icon(Icons.memory), title: const Text('Загрузка CPU'),
          subtitle: Text(_cpu ?? 'Измеряю…')),
      _Graph('CPU', _history.map((sample) => sample.cpu).toList()),
      ListTile(leading: const Icon(Icons.storage), title: const Text('Оперативная память'),
          subtitle: Text(_memory ?? '—')),
      _Graph('RAM', _history.map((sample) => sample.ram).toList()),
      ListTile(leading: const Icon(Icons.swap_horiz), title: const Text('Подкачка (swap)'),
          subtitle: Text(_swap ?? '—')),
      ListTile(leading: const Icon(Icons.timeline), title: const Text('Нагрузка за 1 / 5 / 15 мин'),
          subtitle: Text(_load ?? '—')),
      ListTile(leading: const Icon(Icons.timer_outlined), title: const Text('Время работы'),
          subtitle: Text(_uptime ?? '—')),
    ]));
  }
}

class _Graph extends StatelessWidget {
  static const capacity = 30;
  final String name;
  final List<double?> samples;
  const _Graph(this.name, this.samples);

  @override
  Widget build(BuildContext context) {
    final values = samples.whereType<double>().toList()..sort();
    if (values.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      image: true,
      label: 'История $name: измерений ${values.length}, минимум ${values.first.round()}%, '
          'максимум ${values.last.round()}%, пропусков ${samples.length - values.length}',
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: 56, end: 16, bottom: 8),
        child: ColoredBox(
          color: colors.surface,
          child: CustomPaint(size: const Size(double.infinity, 32),
              painter: _Sparkline(samples, colors.primary)),
        ),
      ),
    );
  }
}

class _Sparkline extends CustomPainter {
  final List<double?> samples;
  final Color color;
  const _Sparkline(this.samples, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 4 || size.height <= 4) return;
    final paint = Paint()..color = color..strokeWidth = 2;
    final step = (size.width - 4) / (_Graph.capacity - 1);
    Offset? previous;
    for (var index = 0; index < samples.length; index++) {
      final value = samples[index];
      if (value == null) {
        previous = null;
        continue;
      }
      final point = Offset(size.width - 2 - (samples.length - index - 1) * step,
          2 + (size.height - 4) * (1 - value / 100));
      if (previous != null) canvas.drawLine(previous, point, paint);
      canvas.drawCircle(point, 1.5, paint);
      previous = point;
    }
  }

  @override
  bool shouldRepaint(_Sparkline oldDelegate) =>
      oldDelegate.samples != samples || oldDelegate.color != color;
}
