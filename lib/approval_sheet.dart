part of 'main.dart';

class _ApprovalAnswer {
  final ApprovalDecision decision;
  final Map<String, String> answers;
  final bool automatic;
  const _ApprovalAnswer(this.decision, [this.answers = const {}, this.automatic = false]);
}

/// Нижняя панель: подтверждение действия или вопрос от Codex.
class ApprovalSheet extends StatefulWidget {
  final CodexClient client;
  final ApprovalRequest request;
  const ApprovalSheet({super.key, required this.client, required this.request});

  @override
  State<ApprovalSheet> createState() => _ApprovalSheetState();
}

class _ApprovalSheetState extends State<ApprovalSheet> {
  final _answers = <String, TextEditingController>{};
  late final StreamSubscription<void> _sub;
  late final Timer _armTimer;

  /// Кнопки включаются с задержкой: иначе двойное нажатие на одной панели
  /// могло бы разрешить следующий, ещё не прочитанный запрос.
  bool _armed = false;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    for (final q in widget.request.questions) {
      _answers[q['id'].toString()] = TextEditingController();
    }
    _armTimer = Timer(const Duration(milliseconds: 500), () {
      if (mounted) setState(() => _armed = true);
    });
    _sub = widget.client.approvalsChanged.listen((_) {
      // Запрос решён на другом устройстве или соединение оборвалось.
      if (!widget.client.pendingApprovals.contains(widget.request)) _close();
    });
  }

  @override
  void dispose() {
    _armTimer.cancel();
    unawaited(_sub.cancel());
    for (final c in _answers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _close([_ApprovalAnswer? answer]) {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop(answer);
  }

  void _decide(ApprovalDecision decision) {
    _close(_ApprovalAnswer(decision, <String, String>{
      for (final e in _answers.entries) e.key: e.value.text.trim(),
    }));
  }

  Widget _question(Map<String, dynamic> q) {
    final ctrl = _answers[q['id'].toString()]!;
    final options = q['options'];
    final labels = <String>[
      if (options is List)
        for (final o in options)
          if (o is Map) o['label'].toString(),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(q['question']?.toString() ?? '',
              style: const TextStyle(color: _ink, fontSize: 16)),
          const SizedBox(height: 8),
          if (labels.isNotEmpty)
            Wrap(
              spacing: 8,
              children: [
                for (final label in labels)
                  ChoiceChip(
                    label: Text(label),
                    selected: ctrl.text == label,
                    onSelected: (_) => setState(() => ctrl.text = label),
                  ),
              ],
            ),
          if (labels.isEmpty || q['isOther'] == true)
            TextField(
              controller: ctrl,
              obscureText: q['isSecret'] == true,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(hintText: 'Ваш ответ'),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final req = widget.request;
    final isQuestion = req.kind == ApprovalKind.userInput;
    final complete = _answers.values.every((c) => c.text.trim().isNotEmpty);
    final shape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(999));
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const LocmanMark(size: 18),
                const SizedBox(width: 8),
                Expanded(child: Text(
                  isQuestion ? 'Вопрос от Codex' : 'Подтверждение',
                  style: const TextStyle(
                      fontFamily: _headingFont, fontSize: 22, color: _ink),
                )),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              switch (req.kind) {
                ApprovalKind.userInput => 'Codex ждёт ответа, чтобы продолжить',
                ApprovalKind.permissions =>
                  'Codex запрашивает дополнительные разрешения',
                ApprovalKind.fileChange => 'Codex хочет изменить файлы',
                ApprovalKind.elicitation => 'Запрос от подключённого сервиса',
                _ => 'Codex хочет выполнить действие на сервере',
              },
              style: const TextStyle(color: _muted),
            ),
            const SizedBox(height: 16),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .4),
              child: SingleChildScrollView(
                primary: false,
                child: isQuestion
                    ? Column(children: req.questions.map(_question).toList())
                    : Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: _panelWarm,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: SelectableText(
                          req.describe(),
                          style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 13,
                              color: _ink),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _danger,
                      side: const BorderSide(color: _line),
                      shape: shape,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed:
                        _armed ? () => _decide(ApprovalDecision.decline) : null,
                    child: Text(isQuestion ? 'Пропустить' : 'Запретить'),
                  ),
                ),
                if (req.canAccept) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: _ink,
                        foregroundColor: _white,
                        shape: shape,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: _armed && complete
                          ? () => _decide(ApprovalDecision.accept)
                          : null,
                      child: Text(isQuestion ? 'Ответить' : 'Разрешить'),
                    ),
                  ),
                ],
              ],
            ),
            if (req.allowsSession)
              TextButton(
                onPressed: _armed
                    ? () => _decide(ApprovalDecision.acceptForSession)
                    : null,
                child: const Text('Разрешить до конца сессии',
                    style: TextStyle(color: _ink)),
              ),
            if (req.canAutomate)
              OutlinedButton.icon(
                icon: const Icon(Icons.bolt),
                onPressed: _armed ? () => _close(const _ApprovalAnswer(
                    ApprovalDecision.accept, {}, true)) : null,
                label: const Text('Разрешать автоматически в этом чате до отключения: команды, файлы и права'),
              ),
          ],
          ),
        ),
      ),
    );
  }
}
