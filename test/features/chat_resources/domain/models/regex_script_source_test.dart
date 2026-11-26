// 验证正则来源元数据、完整目标与旧编辑投影的不可变性和复制语义。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_script_source.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/resource_drafts.dart';

const _source = RegexScriptSource(
  document: '{"findRegex":"secret","placement":[3,6]}',
  fallbackName: '备用名',
);

RegexRule _rule() => RegexRule(
  id: 'r',
  name: '规则',
  revision: 2,
  pattern: '/a/g',
  replacement: 'b',
  scriptPlacements: const [
    RegexScriptPlacement.slashCommand,
    RegexScriptPlacement.aiOutput,
    RegexScriptPlacement.reasoning,
    RegexScriptPlacement.userInput,
  ],
  scriptType: RegexScriptType.preset,
  scriptSource: _source,
);

void main() {
  test('legacy placement edits preserve export-only slots', () {
    final original = _rule();
    expect(original.placements, [RegexPlacement.aiOutput, RegexPlacement.userInput]);
    expect(original.copyWith(placements: []).scriptPlacements, [
      RegexScriptPlacement.slashCommand,
      RegexScriptPlacement.reasoning,
    ]);
    expect(original.copyWith(placements: [RegexPlacement.worldInfo]).scriptPlacements, [
      RegexScriptPlacement.slashCommand,
      RegexScriptPlacement.worldInfo,
      RegexScriptPlacement.reasoning,
    ]);
    expect(original.copyWith(placements: RegexPlacement.values).scriptPlacements, [
      RegexScriptPlacement.slashCommand,
      RegexScriptPlacement.userInput,
      RegexScriptPlacement.reasoning,
      RegexScriptPlacement.aiOutput,
      RegexScriptPlacement.worldInfo,
    ]);
    expect(original.copyWith(scriptPlacements: []).scriptPlacements, isEmpty);
    expect(original.scriptPlacements.length, 4);
  });

  test('targets are copied and both target lists are immutable', () {
    final targets = [RegexScriptPlacement.userInput];
    final rule = _rule().copyWith(scriptPlacements: targets);
    targets.clear();
    expect(rule.placements, [RegexPlacement.userInput]);
    expect(() => rule.placements.clear(), throwsUnsupportedError);
    expect(() => rule.scriptPlacements.clear(), throwsUnsupportedError);
  });

  test('metadata participates in identity and supports explicit removal', () {
    final original = _rule();
    final copy = original.copyWith();
    expect(copy, original);
    expect(copy.hashCode, original.hashCode);
    expect(copy.scriptSource, _source);
    expect(original.withRevision(3).scriptSource, _source);
    expect(original.copyWith(scriptSource: () => null).scriptSource, isNull);
    expect(original.copyWith(scriptType: RegexScriptType.scoped), isNot(original));
    expect(original.copyWith(scriptPlacements: []), isNot(original));
    expect(original.copyWith(scriptSource: () => null), isNot(original));
    const same = RegexScriptSource(
      document: '{"findRegex":"secret","placement":[3,6]}',
      fallbackName: '备用名',
    );
    expect(_source, same);
    expect(_source.hashCode, same.hashCode);
    expect(_source.toString(), 'RegexScriptSource(<redacted>)');
  });

  test('duplicates retain metadata while getting a disabled draft identity', () {
    final original = _rule();
    final duplicate = duplicateResourceDraft(original) as RegexRule;
    expect(duplicate.id, isNot(original.id));
    expect(duplicate.revision, 0);
    expect(duplicate.enabled, isFalse);
    expect(duplicate.canExecute, isFalse);
    expect(duplicate.name, '规则 副本');
    expect(duplicate.scriptPlacements, original.scriptPlacements);
    expect(duplicate.scriptType, original.scriptType);
    expect(duplicate.scriptSource, original.scriptSource);
  });
}
