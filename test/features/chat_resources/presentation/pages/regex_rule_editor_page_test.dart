// 验证正则编辑页：必填与表达式校验、作用文本与范围、进阶设置、示例试用、保存失败与离开确认。
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_rules.dart';
import 'package:nyx/features/chat_resources/presentation/pages/regex_rule_editor_page.dart';
import 'package:nyx/features/chat_resources/presentation/widgets/regex_rule_preview.dart';

import '../../../../support/inline_regex_matcher.dart';
import '../../../../support/pushed_page.dart';

const _name = Key('regex-name');
const _pattern = Key('regex-pattern');
const _replacement = Key('regex-replacement');
const _advanced = Key('regex-advanced');
const _minDepth = Key('regex-min-depth');
const _maxDepth = Key('regex-max-depth');
const _trim = Key('regex-trim');
const _sample = Key('regex-sample');
const _result = Key('regex-preview-result');
const _note = Key('regex-preview-note');

final _think = RegexRule(
  id: 'think',
  name: '去掉思考',
  revision: 3,
  pattern: '/<think>.*?</think>/gs',
  replacement: '',
  placements: const [RegexPlacement.aiOutput],
);

Future<List<RegexRule>> _open(
  WidgetTester tester, {
  RegexRule? rule,
  String? failure,
  RegexMatcher? matcher,
}) async {
  final saved = <RegexRule>[];
  await openPushedPage<void>(
    tester,
    (_) => RegexRuleEditorPage(
      rule: rule,
      matcher: matcher,
      onSave: (value) async {
        saved.add(value);
        return failure;
      },
    ),
    height: 2400,
  );
  return saved;
}

Future<void> _save(WidgetTester tester) => pressBarButton(tester, '保存');

Future<void> _chip(WidgetTester tester, RegexPlacement placement) async {
  await tester.tap(find.byKey(Key('regex-placement-${placement.name}')));
  await tester.pump();
}

/// Lets typing rest long enough for the sample to be tried.
Future<void> _rest(WidgetTester tester) async {
  await tester.pump(RegexRulePreview.pause);
  await tester.pumpAndSettle();
}

String _text(Key key) =>
    (find.byKey(key).evaluate().single.widget as dynamic).data as String;

void main() {
  testWidgets('a new rule needs a name and an expression that compiles', (
    tester,
  ) async {
    final saved = await _open(tester);

    expect(find.text('新建正则'), findsOneWidget);
    // No matcher, no trial.
    expect(find.byKey(_sample), findsNothing);
    await _save(tester);
    expect(find.text('请填写名称'), findsOneWidget);
    expect(find.text('请填写查找式'), findsOneWidget);

    await tester.enterText(find.byKey(_name), ' 换称呼 ');
    await tester.enterText(find.byKey(_pattern), '/(/g');
    await _save(tester);
    expect(find.text('不是有效的正则表达式'), findsOneWidget);
    // A flag this engine cannot honour is not passed over in silence.
    await tester.enterText(find.byKey(_pattern), '/cat/gy');
    await _save(tester);
    expect(find.text('Nyx 不支持正则标志：y'), findsOneWidget);
    expect(saved, isEmpty);

    await tester.enterText(find.byKey(_pattern), '/cat/gi');
    await tester.enterText(find.byKey(_replacement), 'dog');
    await _save(tester);

    expect(find.byType(RegexRuleEditorPage), findsNothing);
    final rule = saved.single;
    expect(ResourceCatalogLimits.validId(rule.id), isTrue);
    expect(
      rule,
      newRegexRule(rule.id)
          .copyWith(name: '换称呼', pattern: '/cat/gi', replacement: 'dog'),
    );
    expect(checkRegexRule(rule), isNull);
  });

  testWidgets('a rule says whose text it reads and what it rewrites', (
    tester,
  ) async {
    final saved = await _open(tester, rule: _think);

    expect(find.text('编辑正则'), findsOneWidget);
    await _chip(tester, RegexPlacement.aiOutput);
    await _save(tester);
    expect(find.text('至少选择一项'), findsOneWidget);
    expect(saved, isEmpty);

    // Kept in the order they are listed, however they were tapped.
    await _chip(tester, RegexPlacement.worldInfo);
    await _chip(tester, RegexPlacement.userInput);
    expect(find.text('至少选择一项'), findsNothing);
    await chooseOption(tester, const Key('regex-scope'), '仅发送');
    await tester.tap(find.byKey(const Key('regex-enabled')));
    await tester.pump();
    await _save(tester);

    expect(
      saved.single,
      _think.copyWith(
        placements: const [RegexPlacement.userInput, RegexPlacement.worldInfo],
        scope: RegexScope.prompt,
        enabled: false,
      ),
    );
  });

  testWidgets('advanced settings stay folded until asked for', (tester) async {
    final saved = await _open(tester, rule: _think);

    expect(find.byKey(_minDepth), findsNothing);
    await tester.tap(find.byKey(_advanced));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(_minDepth), '3');
    await tester.enterText(find.byKey(_maxDepth), '1');
    await _save(tester);
    expect(find.text('最小深度不能大于最大深度。'), findsOneWidget);
    expect(saved, isEmpty);

    await tester.enterText(find.byKey(_maxDepth), '8');
    // One per line; blank lines and repeats are dropped, spaces kept.
    await tester.enterText(find.byKey(_trim), '"\n\n 「\n"');
    await chooseOption(tester, const Key('regex-macros'), '换成取值并按原文匹配');
    await _save(tester);

    expect(
      saved.single,
      _think.copyWith(
        minDepth: () => 3,
        maxDepth: () => 8,
        trimStrings: const ['"', ' 「'],
        macroMode: RegexMacroMode.escaped,
      ),
    );
  });

  testWidgets('a rule that uses advanced settings opens with them shown', (
    tester,
  ) async {
    final saved = await _open(
      tester,
      rule: _think.copyWith(
        maxDepth: () => 2,
        // Only a conversation can tell what a pattern with macros becomes.
        pattern: '/({{char}}/g',
        macroMode: RegexMacroMode.raw,
      ),
    );

    expect(find.byKey(_maxDepth), findsOneWidget);
    // Emptied, the rule reaches every message again.
    await tester.enterText(find.byKey(_maxDepth), '');
    await _save(tester);

    expect(saved.single.maxDepth, isNull);
    expect(saved.single.pattern, '/({{char}}/g');
  });

  testWidgets('manual edit policy is opt-in and saved', (tester) async {
    final saved = await _open(tester, rule: _think);
    await tester.tap(find.byKey(_advanced));
    await tester.pumpAndSettle();

    final toggle = find.byKey(const Key('regex-run-on-edit'));
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pump();
    await _save(tester);

    expect(saved.single.runOnEdit, isTrue);
  });

  testWidgets('an existing edit policy opens advanced and can be disabled', (
    tester,
  ) async {
    final saved = await _open(tester, rule: _think.copyWith(runOnEdit: true));
    final toggle = find.byKey(const Key('regex-run-on-edit'));
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);

    await tester.tap(toggle);
    await tester.pump();
    await _save(tester);

    expect(saved.single, _think);
  });

  testWidgets('macro patterns still validate unknown and duplicate flags', (
    tester,
  ) async {
    final saved = await _open(
      tester,
      rule: _think.copyWith(
        pattern: '/({{char}}/g',
        macroMode: RegexMacroMode.raw,
      ),
    );
    for (final (pattern, message) in [
      ('/{{char}}/z', '无效的正则标志：z'),
      ('/{{char}}/gg', '正则标志重复：g'),
      ('/{{char}}/gy', 'Nyx 不支持正则标志：y'),
    ]) {
      await tester.enterText(find.byKey(_pattern), pattern);
      await _save(tester);
      expect(find.text(message), findsOneWidget);
      expect(saved, isEmpty);
    }
    await tester.enterText(find.byKey(_pattern), '/({{char}}/g');
    await _save(tester);
    expect(saved.single.pattern, '/({{char}}/g');
  });

  testWidgets(
    'migrated literal mode is visible, preserved and can be changed',
    (tester) async {
      final saved = await _open(
        tester,
        rule: _think.copyWith(
          pattern: '/cat/',
          replacement: r'$1 {{match}}',
          literalReplacement: true,
          runOnEdit: true,
        ),
        matcher: InlineRegexMatcher(),
      );
      final toggle = find.byKey(const Key('regex-literal-replacement'));
      expect(toggle, findsOneWidget);
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      await tester.enterText(find.byKey(_sample), 'cat');
      await _rest(tester);
      expect(_text(_result), r'$1 {{match}}');
      await tester.tap(find.text('手动编辑'));
      await _rest(tester);
      expect(_text(_result), r'$1 {{match}}');
      await tester.tap(toggle);
      await _rest(tester);
      expect(_text(_result), ' cat');
      await _save(tester);
      expect(saved.single.literalReplacement, isFalse);
    },
  );

  testWidgets('the rule is tried on a sample as it is written', (tester) async {
    final matcher = InlineRegexMatcher();
    await _open(
      tester,
      rule: _think.copyWith(
        placements: const [RegexPlacement.userInput],
        scope: RegexScope.prompt,
      ),
      matcher: matcher,
    );

    expect(find.byKey(_result), findsNothing);
    expect(find.byKey(_note), findsNothing);
    await tester.tap(find.text('发送'));
    await tester.enterText(find.byKey(_sample), '<think>想</think>好的。');
    // Not before typing rests.
    await tester.pump(RegexRulePreview.pause ~/ 2);
    expect(find.byKey(_result), findsNothing);
    await _rest(tester);
    expect(_text(_result), '好的。');

    await tester.enterText(find.byKey(_sample), '<think>只有思考</think>');
    await _rest(tester);
    expect(_text(_result), '（空文本）');

    await tester.enterText(find.byKey(_sample), '没有标签');
    await _rest(tester);
    expect(find.byKey(_result), findsNothing);
    expect(_text(_note), '文本未发生变化');

    // Changing the rule tries the same sample again.
    await tester.enterText(find.byKey(_pattern), '/没有/');
    await tester.enterText(find.byKey(_replacement), r'[{{match}}]{{char}}');
    await _rest(tester);
    expect(_text(_result), '[没有]角色标签');

    await tester.enterText(find.byKey(_pattern), '/(/');
    await _rest(tester);
    expect(_text(_note), '不是有效的正则表达式');

    await tester.enterText(find.byKey(_pattern), '/标签/');
    matcher.failure = RegexFailureKind.timeout;
    await _rest(tester);
    expect(_text(_note), '匹配超时或暂不可用，请重试或简化查找式');

    // Nothing to try, nothing to say.
    await tester.enterText(find.byKey(_sample), '');
    await _rest(tester);
    expect(find.byKey(_result), findsNothing);
    expect(find.byKey(_note), findsNothing);
  });

  testWidgets('preview respects normal and manual edit policy', (tester) async {
    final matcher = InlineRegexMatcher();
    await _open(
      tester,
      rule: _think.copyWith(
        placements: const [RegexPlacement.userInput],
        pattern: '/cat/',
        replacement: 'dog',
        scope: RegexScope.message,
      ),
      matcher: matcher,
    );
    await tester.enterText(find.byKey(_sample), 'cat');
    await _rest(tester);
    expect(_text(_result), 'dog');

    await tester.tap(find.text('手动编辑'));
    await _rest(tester);
    expect(_text(_note), '此规则不适用于当前预览条件');

    await tester.tap(find.text('进阶设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('regex-run-on-edit')));
    await tester.pump();
    await _rest(tester);
    expect(_text(_result), 'dog');

    await tester.tap(find.text('正常运行'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('消息'));
    await _rest(tester);
    expect(_text(_result), 'dog');
    await tester.tap(find.byKey(const Key('regex-run-on-edit')));
    await _rest(tester);
    expect(_text(_result), 'dog');
    await tester.tap(find.text('显示'));
    await _rest(tester);
    expect(_text(_note), '此规则不适用于当前预览条件');
  });

  testWidgets('preview honors placement, depth, scope and enabled state', (
    tester,
  ) async {
    final matcher = InlineRegexMatcher();
    await _open(
      tester,
      rule: _think.copyWith(
        pattern: '/cat/',
        replacement: 'dog',
        runOnEdit: true,
        minDepth: () => 2,
        maxDepth: () => 3,
      ),
      matcher: matcher,
    );
    await tester.enterText(find.byKey(_sample), 'cat');
    await _rest(tester);
    expect(_text(_note), '此规则不适用于当前预览条件');
    expect(matcher.asked, isEmpty);

    await tester.enterText(find.byKey(const Key('regex-preview-depth')), '2');
    await _rest(tester);
    expect(_text(_result), 'dog');
    await chooseOption(tester, const Key('regex-preview-placement'), '用户输入');
    await _rest(tester);
    expect(_text(_note), '此规则不适用于当前预览条件');

    await tester.tap(find.text('手动编辑'));
    await _rest(tester);
    expect(find.byKey(const Key('regex-preview-depth')), findsNothing);
    expect(_text(_note), '此规则不适用于当前预览条件');
    await chooseOption(tester, const Key('regex-preview-placement'), '角色回复');
    await _rest(tester);
    expect(_text(_result), 'dog');

    await chooseOption(tester, const Key('regex-scope'), '仅显示');
    await _rest(tester);
    expect(_text(_note), '此规则不适用于当前预览条件');
    await tester.tap(find.text('正常运行'));
    await tester.pump();
    await tester.tap(find.text('显示'));
    await _rest(tester);
    expect(_text(_result), 'dog');
    await tester.tap(find.byKey(const Key('regex-enabled')));
    await _rest(tester);
    expect(_text(_note), '此规则不适用于当前预览条件');
  });

  testWidgets('preview depth neither blocks saving nor changes the draft', (
    tester,
  ) async {
    final saved = await _open(
      tester,
      rule: _think,
      matcher: InlineRegexMatcher(),
    );
    await tester.enterText(find.byKey(const Key('regex-preview-depth')), '');
    await tester.enterText(find.byKey(_sample), 'cat');
    await _rest(tester);
    expect(_text(_note), '请填写有效的预览深度');
    await _save(tester);

    expect(saved.single, _think);
  });

  testWidgets('a failed save keeps the draft next to its reason', (
    tester,
  ) async {
    final saved = await _open(
      tester,
      rule: _think,
      failure: '资源已变更，请保留草稿并重新打开。',
    );

    await tester.enterText(find.byKey(_name), '新名字');
    await _save(tester);

    expect(saved.single.name, '新名字');
    expect(saved.single.revision, 3);
    expect(find.byType(RegexRuleEditorPage), findsOneWidget);
    expect(find.text('资源已变更，请保留草稿并重新打开。'), findsOneWidget);
    expect(find.text('新名字'), findsOneWidget);
  });

  testWidgets('going back asks only when something changed', (tester) async {
    final saved = await _open(
      tester,
      rule: _think,
      matcher: InlineRegexMatcher(),
    );

    // Trying a sample changes nothing about the rule.
    await tester.enterText(find.byKey(_sample), '示例');
    await _rest(tester);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(RegexRuleEditorPage), findsNothing);

    await tester.tap(find.text(pushedPageOpener));
    await tester.pumpAndSettle();
    await _chip(tester, RegexPlacement.userInput);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的修改？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.byType(RegexRuleEditorPage), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃'));
    await tester.pumpAndSettle();
    expect(find.byType(RegexRuleEditorPage), findsNothing);
    expect(saved, isEmpty);
  });
}
