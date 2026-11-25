// 验证编辑时正则的开关、阶段、角色、顺序、无深度限制及错误隔离。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/macro_context.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rewriter.dart';
import 'package:nyx/features/stories/domain/models/chat_message_part.dart';
import 'package:nyx/features/stories/domain/services/chat_message_editor.dart';

import '../../../../support/inline_regex_matcher.dart';
import '../../../../support/memory_resource_catalog_repository.dart';

RegexRule _rule(String id, String pattern, String replacement) => RegexRule(
  id: id,
  name: id,
  pattern: pattern,
  replacement: replacement,
  placements: const [RegexPlacement.userInput, RegexPlacement.aiOutput],
  runOnEdit: true,
);

void main() {
  final macros = MacroContext(charName: 'Synthetic', userName: 'Writer');
  late MemoryResourceCatalogRepository resources;
  late InlineRegexMatcher matcher;

  setUp(() {
    resources = MemoryResourceCatalogRepository();
    matcher = InlineRegexMatcher();
  });

  Future<String> edit(
    List<String> ids, {
    ChatMessagePart part = ChatMessagePart.assistant,
  }) => rewriteChatMessageEdit(
    text: 'seed',
    part: part,
    ruleIds: ids,
    resources: resources,
    matcher: matcher,
    macros: macros,
  );

  test(
    'only enabled selected message rules with runOnEdit run in selection order',
    () async {
      resources.catalog = ResourceCatalogSnapshot(
        regexRules: [
          _rule('second', 'middle', 'final {{char}}'),
          _rule('first', 'seed', 'middle'),
          _rule('unselected', 'final', 'unselected'),
          _rule('off', 'final', 'off').copyWith(runOnEdit: false),
          _rule('disabled', 'final', 'disabled').copyWith(enabled: false),
          _rule(
            'display',
            'final',
            'display',
          ).copyWith(scope: RegexScope.display),
          _rule('prompt', 'final', 'prompt').copyWith(scope: RegexScope.prompt),
          _rule(
            'both',
            'final',
            'both',
          ).copyWith(scope: RegexScope.displayAndPrompt),
        ],
      );
      expect(
        await edit([
          'first',
          'second',
          'off',
          'disabled',
          'display',
          'prompt',
          'both',
        ]),
        'final Synthetic',
      );
      expect(await edit(['second', 'first']), 'middle');
    },
  );

  test(
    'user placement differs from opening and assistant; edits have no depth',
    () async {
      resources.catalog = ResourceCatalogSnapshot(
        regexRules: [
          _rule(
            'user',
            'seed',
            'question',
          ).copyWith(placements: [RegexPlacement.userInput]),
          _rule('reply', 'seed', 'answer').copyWith(
            placements: [RegexPlacement.aiOutput],
            minDepth: () => 10,
            maxDepth: () => 12,
          ),
        ],
      );
      expect(
        await edit(['user', 'reply'], part: ChatMessagePart.user),
        'question',
      );
      expect(await edit(['user', 'reply']), 'answer');
      expect(
        await edit(['user', 'reply'], part: ChatMessagePart.opening),
        'answer',
      );
      expect(
        await RegexRewriter(matcher).rewriteOne(
          'seed',
          [resources.catalog.regexRules.last],
          stage: RegexStage.message,
          placement: RegexPlacement.aiOutput,
          depth: 0,
          isEdit: true,
        ),
        'seed',
      );
    },
  );

  test(
    'runOnEdit false still runs on ordinary message/display/prompt paths',
    () async {
      final rewriter = RegexRewriter(matcher);
      for (final (scope, stage) in [
        (RegexScope.message, RegexStage.message),
        (RegexScope.display, RegexStage.display),
        (RegexScope.prompt, RegexStage.prompt),
      ]) {
        final rule = _rule(
          'rule',
          'seed',
          'changed',
        ).copyWith(scope: scope, runOnEdit: false);
        expect(
          await rewriter.rewriteOne(
            'seed',
            [rule],
            stage: stage,
            placement: RegexPlacement.aiOutput,
          ),
          'changed',
        );
        expect(
          await rewriter.rewriteOne(
            'seed',
            [rule],
            stage: stage,
            placement: RegexPlacement.aiOutput,
            isEdit: true,
          ),
          'seed',
        );
      }
    },
  );

  test(
    'missing, unreadable and invalid rules fail rather than partially rewrite',
    () async {
      expect(edit(['missing']), throwsA(isA<Exception>()));
      resources.failLoad = true;
      await expectLater(edit(['missing']), throwsA(isA<Exception>()));
      resources.failLoad = false;
      resources.catalog = ResourceCatalogSnapshot(
        regexRules: [
          _rule('first', 'seed', 'middle'),
          _rule('bad', '/[/', 'broken'),
        ],
      );
      await expectLater(edit(['first', 'bad']), throwsA(isA<RegexFailure>()));
    },
  );

  test(
    'no rules need neither repository nor matcher; applicable rules do',
    () async {
      Future<String> withoutMatcher(
        List<String> ids, {
        bool repository = true,
      }) => rewriteChatMessageEdit(
        text: 'seed',
        part: ChatMessagePart.user,
        ruleIds: ids,
        resources: repository ? resources : null,
        matcher: null,
        macros: macros,
      );
      expect(await withoutMatcher([], repository: false), 'seed');
      resources.catalog = ResourceCatalogSnapshot(
        regexRules: [
          _rule('rule', 'seed', 'changed').copyWith(runOnEdit: false),
        ],
      );
      expect(await withoutMatcher(['rule']), 'seed');
      await expectLater(
        withoutMatcher(['rule'], repository: false),
        throwsA(isA<Exception>()),
      );
      resources.catalog = ResourceCatalogSnapshot(
        regexRules: [_rule('rule', 'seed', 'changed')],
      );
      await expectLater(withoutMatcher(['rule']), throwsA(isA<RegexFailure>()));
    },
  );
}
