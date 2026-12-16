import 'package:conduit/features/chat/widgets/large_response_view.dart';
import 'package:conduit/l10n/app_localizations.dart';
import 'package:conduit/l10n/conduit_localizations.dart';
import 'package:conduit/shared/theme/app_theme.dart';
import 'package:conduit/shared/theme/tweakcn_themes.dart';
import 'package:conduit/shared/widgets/markdown/renderer/details_group_widget.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('large tool transcripts are paged without dropping any content', () {
    final content = List.filled(
      700,
      '<details type="tool_calls" done="true">${'x' * 11200}</details>\n',
    ).join();
    expect(content.length, greaterThan(7800000));
    expect(needsLargeResponseView(content), isTrue);
    final pages = List.generate(
      largeResponsePageCount(content),
      (page) => largeResponsePage(content, page),
    );
    expect(pages.every((page) => page.length <= largeResponsePageSize + 1),
        isTrue);
    expect(pages.join(), content);
    expect(needsLargeResponseView('x' * largeResponseLimit), isFalse);
  });

  test('safe mode projects large agent tool calls before paging', () {
    final payload = 'x' * 8000;
    final raw = List.generate(
      116,
      (i) => '<details type="tool_calls" done="true" name="write_file" '
          'arguments="&quot;$payload&quot;">\n'
          '<summary>Tool Executed</summary>\n</details>\nProgress $i',
    ).join('\n\n') + '\n\nLabPulse completed.';
    expect(needsLargeResponseView(raw), isTrue);
    final display = largeResponseDisplayText(raw);
    expect(display, contains('Tool: write_file (completed)'));
    expect(display, contains('Progress 115'));
    expect(display, endsWith('LabPulse completed.'));
    expect(display, isNot(contains('<details')));
    expect(display, isNot(contains('&quot;')));
    expect(largeResponsePageCount(display), 1);
  });

  test('safe mode preserves fenced examples and hides unfinished activity', () {
    const example = '~~~html\n<details type="tool_calls">\n</details>\n~~~';
    expect(largeResponseDisplayText(example), example);
    const partial = 'Progress\n<details type="tool_calls" done="false" '
        'name="run_command" arguments="unfinished';
    expect(largeResponseDisplayText(partial),
        'Progress\nTool: run_command (in progress)');
  });

  test('page boundaries preserve surrogate pairs and empty content', () {
    final content = '${'x' * (largeResponsePageSize - 1)}😀tail';
    expect(largeResponsePage(content, 0), 'x' * (largeResponsePageSize - 1));
    expect(largeResponsePage(content, 1), '😀tail');
    expect(largeResponsePageCount(''), 1);
    expect(largeResponsePage('', 0), '');
  });

  testWidgets('large tool groups mount only the selected page', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(TweakcnThemes.t3Chat),
        localizationsDelegates: conduitLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: MarkdownDetailsGroup(
              items: List.generate(
                700,
                (i) => MarkdownDetailsGroupItem(
                  type: 'tool_calls',
                  name: 'lookup',
                  childBuilder: (_) => Text('tool-$i'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('tool-699'), findsOneWidget);
    expect(find.text('tool-0'), findsNothing);
    await tester.tap(find.text('First'));
    await tester.pump();
    expect(find.text('tool-0'), findsOneWidget);
    expect(find.text('tool-24'), findsNothing);
    expect(find.text('tool-699'), findsNothing);
    await tester.tap(find.text('Latest'));
    await tester.pump();
    expect(find.text('tool-699'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pages stay bounded, streaming refreshes are coalesced',
      (tester) async {
    final prefix = 'x' * largeResponsePageSize;
    Future<void> show(String content, {bool streaming = true}) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(TweakcnThemes.t3Chat),
          localizationsDelegates: conduitLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: LargeResponseView(
                content: content,
                isStreaming: streaming,
              ),
            ),
          ),
        ),
      );
    }

    await show('${prefix}old');
    expect(find.text('old'), findsOneWidget);
    await show('${prefix}new');
    expect(find.text('old'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('new'), findsOneWidget);
    await show('${prefix}final', streaming: false);
    expect(find.text('final'), findsOneWidget);
    await tester.tap(find.text('Prev'));
    await tester.pump();
    expect(find.text(prefix), findsOneWidget);
    // Return to the latest page without tapping below a long text block.
    await tester.tap(find.text('Latest'));
    await tester.pump();
    expect(find.text('final'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
