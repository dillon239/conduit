import 'dart:async';

import 'package:conduit/l10n/app_localizations.dart';
import 'package:conduit/shared/widgets/platform_ui/platform_ui.dart';
import 'package:conduit/shared/widgets/markdown/renderer/block_renderer.dart';
import 'package:conduit/shared/widgets/markdown/renderer/conduit_markdown_widget.dart';
import 'package:material_ui/material_ui.dart';

/// Keep the rich renderer away from unusually large single answers.
const largeResponseLimit = 128 * 1024;
const largeResponsePageSize = 8 * 1024;

bool needsLargeResponseView(String content) =>
    content.length > largeResponseLimit;

int largeResponsePageCount(String content) =>
    content.isEmpty ? 1 : (content.length - 1) ~/ largeResponsePageSize + 1;

int _pageBoundary(String content, int page) {
  final offset = page * largeResponsePageSize;
  if (offset >= content.length) return content.length;
  // Never split a UTF-16 surrogate pair between adjacent pages.
  final unit = content.codeUnitAt(offset);
  return offset > 0 && unit >= 0xdc00 && unit <= 0xdfff
      ? offset - 1
      : offset;
}

String largeResponsePage(String content, int page) => content.substring(
  _pageBoundary(content, page),
  _pageBoundary(content, page + 1),
);

// Project canonical tool activity before paging. Keep the original message
// intact for replay and copying; never display serialized tool attributes.
final _activityOpen = RegExp(
  r'^<details type="(tool_calls|reasoning|code_interpreter|openai_builtin_tool)"(?:[ \t]|>)',
);
final _activityName = RegExp(r' name="([A-Za-z0-9_.:-]{1,100})"');
final _activityDone = RegExp(r' done="true"(?:[ \t]|>)');
final _activityClose = RegExp(r'</details>[ \t]*$');
final _activityFence = RegExp(r'^ {0,3}(\x60{3,}|~{3,})');

String largeResponseDisplayText(String content) {
  if (!content.contains('<details')) return content;
  final lines = <String>[];
  String? fence;
  var inActivity = false;
  for (final line in content.split('\n')) {
    if (inActivity) {
      if (_activityClose.hasMatch(line)) inActivity = false;
      continue;
    }
    final delimiter = _activityFence.firstMatch(line)?.group(1);
    if (fence != null) {
      lines.add(line);
      if (delimiter != null &&
          delimiter[0] == fence[0] &&
          delimiter.length >= fence.length &&
          line.trim() == delimiter) {
        fence = null;
      }
      continue;
    }
    if (delimiter != null) {
      fence = delimiter;
      lines.add(line);
      continue;
    }
    final activity = _activityOpen.firstMatch(line);
    if (activity == null) {
      lines.add(line);
      continue;
    }
    final type = activity.group(1);
    final done = _activityDone.hasMatch(line);
    final name = _activityName.firstMatch(line)?.group(1);
    final label = switch (type) {
      'tool_calls' => 'Tool: ' + (name ?? 'unnamed tool'),
      'reasoning' => 'Reasoning',
      'code_interpreter' => 'Code execution',
      _ => 'Built-in tool',
    };
    lines.add(label + (done ? ' (completed)' : ' (in progress)'));
    inActivity = !_activityClose.hasMatch(line);
  }
  return lines.join('\n');
}

/// Split the projected transcript at paragraph boundaries when possible.
/// An oversized paragraph or code block keeps a bounded plain-text fallback,
/// rather than passing a partial Markdown structure to the rich renderer.
class LargeResponseDisplayPage {
  const LargeResponseDisplayPage(this.text, {required this.rich});
  final String text;
  final bool rich;
}

List<LargeResponseDisplayPage> largeResponseDisplayPages(String content) {
  final pages = <LargeResponseDisplayPage>[];
  final buffer = StringBuffer();
  void flush() {
    if (buffer.isEmpty) return;
    pages.add(LargeResponseDisplayPage(buffer.toString(), rich: true));
    buffer.clear();
  }

  // Keep paragraphs together and never split a fenced code block between
  // rich pages. A block bigger than the limit uses bounded literal pages.
  final blocks = <String>[];
  final block = StringBuffer();
  String? fence;
  for (final line in content.split('\n')) {
    if (block.isNotEmpty) block.write('\n');
    block.write(line);
    final delimiter = _activityFence.firstMatch(line)?.group(1);
    if (fence != null) {
      if (delimiter != null &&
          delimiter[0] == fence[0] &&
          delimiter.length >= fence.length &&
          line.trim() == delimiter) {
        fence = null;
      }
    } else if (delimiter != null) {
      fence = delimiter;
    }
    if (fence == null && line.trim().isEmpty) {
      blocks.add(block.toString());
      block.clear();
    }
  }
  if (block.isNotEmpty) blocks.add(block.toString());

  for (final text in blocks) {
    if (text.length > largeResponsePageSize) {
      flush();
      for (var page = 0; page < largeResponsePageCount(text); page++) {
        pages.add(LargeResponseDisplayPage(
          largeResponsePage(text, page),
          rich: false,
        ));
      }
      continue;
    }
    if (buffer.length + text.length + 2 > largeResponsePageSize) flush();
    if (buffer.isNotEmpty) buffer.write('\n');
    buffer.write(text);
  }
  flush();
  return pages.isEmpty
      ? const [LargeResponseDisplayPage('', rich: false)]
      : pages;
}

/// Presentation only: the canonical message and its tool output remain intact.
class LargeResponseView extends StatefulWidget {
  const LargeResponseView({
    super.key,
    required this.content,
    required this.isStreaming,
  });

  final String content;
  final bool isStreaming;

  @override
  State<LargeResponseView> createState() => _LargeResponseViewState();
}

class _LargeResponseViewState extends State<LargeResponseView> {
  late String _snapshot = widget.content;
  late List<LargeResponseDisplayPage> _pages = _projectPages(_snapshot);

  List<LargeResponseDisplayPage> _projectPages(String content) {
    final display = largeResponseDisplayText(content);
    // Preserve existing bounded paging for enormous unstructured text.
    if (!display.contains('\n') && display.length > largeResponsePageSize) {
      return List.generate(
        largeResponsePageCount(display),
        (page) => LargeResponseDisplayPage(
          largeResponsePage(display, page), rich: false,
        ),
      );
    }
    return largeResponseDisplayPages(display);
  }

  void _updateSnapshot() {
    _snapshot = widget.content;
    _pages = _projectPages(_snapshot);
  }

  int? _selectedPage;
  Timer? _refresh;

  @override
  void didUpdateWidget(covariant LargeResponseView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.isStreaming) {
      _refresh?.cancel();
      _refresh = null;
      _updateSnapshot();
    } else if (_snapshot != widget.content) {
      _refresh ??= Timer(const Duration(milliseconds: 500), () {
        _refresh = null;
        if (mounted) setState(_updateSnapshot);
      });
    }
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final count = _pages.length;
    final last = count - 1;
    final page = (_selectedPage ?? last).clamp(0, last).toInt();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.largeResponseSafeMode),
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            AdaptiveButton(
              label: l10n.largeResponseFirstPage,
              enabled: page > 0,
              onPressed: () => setState(() => _selectedPage = 0),
              size: AdaptiveButtonSize.small,
            ),
            AdaptiveButton(
              label: l10n.previousLabel,
              enabled: page > 0,
              onPressed: () => setState(() => _selectedPage = page - 1),
              size: AdaptiveButtonSize.small,
            ),
            Text('${page + 1} / $count'),
            AdaptiveButton(
              label: l10n.nextLabel,
              enabled: page < last,
              onPressed: () => setState(
                () => _selectedPage = page + 1 == last ? null : page + 1,
              ),
              size: AdaptiveButtonSize.small,
            ),
            AdaptiveButton(
              label: l10n.largeResponseLatestPage,
              enabled: _selectedPage != null && page < last,
              onPressed: () => setState(() => _selectedPage = null),
              size: AdaptiveButtonSize.small,
            ),
          ],
        ),
        if (_pages[page].rich)
          ConduitMarkdownWidget(
            key: ValueKey(page),
            data: _pages[page].text,
            heavyBlockPolicy: MarkdownHeavyBlockPolicy.defer,
          )
        else
          SelectableText(_pages[page].text),
      ],
    );
  }
}
