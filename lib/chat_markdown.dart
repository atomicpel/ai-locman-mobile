part of 'main.dart';

const _gitApprovalHint = 'Если для запрошенной Git-операции нужны запись или сеть, запроси '
    'подтверждение конкретной команды через exec_command с '
    'sandbox_permissions=require_escalated. При отказе остановись.';

class _ChatMarkdown extends StatelessWidget {
  final String text;
  const _ChatMarkdown(this.text);

  static final _markup = RegExp(r'[*_`#\[<>~|]|https?://|^\s*(?:[-+]|\d+\.)\s', multiLine: true);

  static String preview(String text) {
    if (!_markup.hasMatch(text)) return text;
    final document = md.Document(extensionSet: md.ExtensionSet.gitHubFlavored, encodeHtml: false);
    return document.parseLines(text.split('\n')).map((node) => node.textContent).join('\n');
  }

  static Future<void> _open(BuildContext context, String? href) async {
    final uri = Uri.tryParse(href ?? '');
    if (uri != null && (uri.isScheme('https') || uri.isScheme('http')) &&
        uri.host.isNotEmpty && uri.userInfo.isEmpty) {
      try {
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
      } on Exception {
        if (!context.mounted) return;
      }
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось открыть ссылку в браузере')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    const body = TextStyle(color: _ink, fontSize: 16, height: 1.45);
    if (!_markup.hasMatch(text)) return SelectableText(text, style: body);
    return SelectionArea(child: MarkdownBody(
      data: text,
      softLineBreak: true,
      extensionSet: md.ExtensionSet.gitHubFlavored,
      onTapLink: (label, href, title) => unawaited(_open(context, href)),
      imageBuilder: (uri, title, alt) => Text(alt ?? title ?? 'Изображение'),
      styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
        p: body,
        a: const TextStyle(color: _accent, decoration: TextDecoration.underline),
        strong: const TextStyle(fontWeight: FontWeight.w700),
        code: const TextStyle(fontFamily: 'monospace', fontSize: 14, color: _ink, backgroundColor: _panelWarm),
        codeblockDecoration: BoxDecoration(color: _panelWarm, borderRadius: BorderRadius.circular(10)),
        blockquoteDecoration: const BoxDecoration(border: Border(left: BorderSide(color: _accent, width: 3))),
      ),
    ));
  }
}
