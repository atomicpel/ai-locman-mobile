part of 'main.dart';

const _gitApprovalHint = 'Если для запрошенной Git-операции нужны запись или сеть, запроси '
    'подтверждение конкретной команды через exec_command с '
    'sandbox_permissions=require_escalated. При отказе остановись.';

class _AnswerLinks extends StatelessWidget {
  final String text;
  const _AnswerLinks(this.text);

  @override
  Widget build(BuildContext context) {
    if (!text.contains('://')) return const SizedBox.shrink();
    final links = <String>{};
    void collect(md.Node node) {
      if (node is! md.Element) return;
      if (node.tag == 'a') {
        final url = node.attributes['href'];
        final uri = Uri.tryParse(url ?? '');
        if (url != null && uri != null && _ChatMarkdown.webLink(uri)) links.add(url);
      }
      node.children?.forEach(collect);
    }

    md.Document(extensionSet: md.ExtensionSet.gitHubFlavored, encodeHtml: false)
        .parseLines(text.split('\n')).forEach(collect);
    if (links.isEmpty) return const SizedBox.shrink();
    return TextButton.icon(
      icon: const Icon(Icons.link),
      label: Text('Ссылки · ${links.length}'),
      onPressed: () => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (sheet) => SafeArea(child: ListView(
          shrinkWrap: true,
          children: [
            for (final link in links)
              ListTile(
                title: Text(Uri.parse(link).host),
                subtitle: Text(link, maxLines: 3, overflow: TextOverflow.ellipsis),
                trailing: const Icon(Icons.open_in_new),
                onTap: () {
                  Navigator.pop(sheet);
                  unawaited(_ChatMarkdown._open(context, link));
                },
              ),
          ],
        )),
      ),
    );
  }
}

class _ChatMarkdown extends StatelessWidget {
  final String text;
  const _ChatMarkdown(this.text);

  static final _markup = RegExp(r'[*_`#\[<>~|]|https?://|^\s*(?:[-+]|\d+\.)\s', multiLine: true);

  static String preview(String text) {
    if (!_markup.hasMatch(text)) return text;
    final document = md.Document(extensionSet: md.ExtensionSet.gitHubFlavored, encodeHtml: false);
    return document.parseLines(text.split('\n')).map((node) => node.textContent).join('\n');
  }

  static bool webLink(Uri uri) => (uri.isScheme('https') || uri.isScheme('http')) &&
      uri.host.isNotEmpty && uri.userInfo.isEmpty;

  static Future<void> _open(BuildContext context, String? href) async {
    final uri = Uri.tryParse(href ?? '');
    if (uri != null && webLink(uri)) {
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
    const body = TextStyle(color: _ink, fontSize: 17, height: 1.5);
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
