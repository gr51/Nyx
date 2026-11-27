// 验证会话选用的显示正则改写对话页上的文字，保存的消息不变，工坊里改规则后页面随之更新。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/app/theme/app_theme.dart';
import 'package:nyx/app/theme/nyx_theme.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/library/data/repositories/built_in_characters.dart';
import 'package:nyx/features/stories/presentation/pages/chat_page.dart';
import 'package:nyx/features/stories/presentation/widgets/current_session_drawer.dart';
import 'package:nyx/features/stories/presentation/widgets/in_chat_search_bar.dart';

import '../../../../support/inline_regex_matcher.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/memory_resource_catalog_repository.dart';

final _rule = RegexRule(
  id: 'ticket',
  name: '换票',
  revision: 1,
  pattern: '/船票/g',
  replacement: '车票',
  placements: const [RegexPlacement.aiOutput],
  scope: RegexScope.display,
);

void main() {
  testWidgets('a display rule chosen for the session rewrites what is shown', (
    tester,
  ) async {
    final sessions = MemoryChatSessionRepository();
    final resources = MemoryResourceCatalogRepository(
      ResourceCatalogSnapshot(revision: 1, regexRules: [_rule]),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNyxTheme(NyxTheme.paperInk),
        home: ChatPage(
          initialCharacter: builtInCharacters.single,
          connectionRepository: MemoryModelConnectionRepository(),
          generationRepository: MemoryChatGenerationRepository(),
          sessionRepository: sessions,
          resourceRepository: resources,
          regexMatcher: InlineRegexMatcher(),
          onOpenHistory: () {},
          onOpenSessionContext: () {},
          onOpenCharacters: () async => null,
          onOpenStudio: () {},
          onOpenComposerActions: () {},
          onOpenImport: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final opening = builtInCharacters.single.openingMessage;
    final firstLine = opening
        .split('\n')
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty);
    expect(find.textContaining(firstLine), findsOneWidget);

    await tester.tap(find.byTooltip('打开当前会话侧栏'));
    await tester.pumpAndSettle();
    final drawerScrollable = find.descendant(
      of: find.byType(CurrentSessionDrawer),
      matching: find.byType(Scrollable),
    );
    final more = find.byKey(const Key('current-session-more-resources'));
    await tester.scrollUntilVisible(more, 170, scrollable: drawerScrollable);
    await tester.tap(more);
    await tester.pumpAndSettle();
    final tile = find.widgetWithText(ListTile, '正则');
    await tester.scrollUntilVisible(
      tile,
      170,
      scrollable: drawerScrollable,
    );
    // Clear of the edge it was scrolled in from.
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat-resource-ticket')));
    await tester.tap(find.byKey(const Key('chat-resource-confirm')));
    await tester.pumpAndSettle();

    expect(sessions.records.values.single.resources.regexRuleIds, ['ticket']);
    expect(find.textContaining(firstLine), findsNothing);
    expect(
      find.textContaining(firstLine.replaceAll('船票', '车票')),
      findsOneWidget,
    );
    // Only what is shown changed.
    expect(sessions.records.values.single.opening, opening);

    await resources.update(
      resources.catalog.regexRules.single.copyWith(replacement: '机票'),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining(firstLine.replaceAll('船票', '机票')),
      findsOneWidget,
    );

    final saves = sessions.saveAttempts;
    final snapshot = sessions.records.values.single;
    await tester.tap(find.byTooltip('打开当前会话侧栏'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, '会话内搜索'));
    await tester.pumpAndSettle();
    final search = find.descendant(
      of: find.byType(InChatSearchBar),
      matching: find.byType(TextField),
    );
    await tester.enterText(search, '机票');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('1/1'), findsOneWidget);
    expect(
      find.text(opening.replaceAll('船票', '机票'), findRichText: true),
      findsOneWidget,
    );
    await tester.enterText(search, '船票');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.text('无匹配'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭搜索'));
    await tester.pumpAndSettle();
    expect(sessions.saveAttempts, saves);
    expect(sessions.records.values.single, same(snapshot));
    expect(snapshot.opening, opening);
  });
}
