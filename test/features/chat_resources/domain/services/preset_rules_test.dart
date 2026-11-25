// 验证新建预设的标准条目，以及预设结构检查对各类问题的判定。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/features/chat_resources/domain/models/preset_prompt.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_limits.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/preset_rules.dart';

Preset _draft() => newPresetDraft(id: 'preset', name: '预设');

/// The standard draft with the prompt [id] changed.
Preset _with(String id, PresetPrompt Function(PresetPrompt prompt) change) {
  final draft = _draft();
  return draft.copyWith(
    prompts: [
      for (final prompt in draft.prompts)
        prompt.id == id ? change(prompt) : prompt,
    ],
  );
}

Preset _plus(List<PresetPrompt> extra) {
  final draft = _draft();
  return draft.copyWith(prompts: [...draft.prompts, ...extra]);
}

void main() {
  test('a new draft holds every slot once and is sound as it stands', () {
    final draft = _draft();

    expect(draft.prompts.map((prompt) => prompt.slot), PresetSlot.values);
    expect(draft.prompts.every((prompt) => prompt.enabled), isTrue);
    expect(draft.prompts.every((prompt) => prompt.depth == null), isTrue);
    expect(draft.prompts.first.content, contains('{{char}}'));
    expect(draft.newChatPrompt, defaultNewChatPrompt);
    expect(draft.newExampleChatPrompt, defaultNewExampleChatPrompt);
    expect(draft.squashSystemMessages, isTrue);
    expect(draft.sampling.isEmpty, isTrue);
    expect(checkPreset(draft), isNull);
    // The prompts of a preset cannot be changed behind its back.
    expect(draft.prompts.clear, throwsUnsupportedError);
  });

  test('custom prompts may sit in the conversation at any allowed depth', () {
    expect(
      checkPreset(
        _plus(const [
          PresetPrompt(id: 'note', name: '提示', content: '保持简短。', depth: 0),
          PresetPrompt(
            id: 'deep',
            name: '深处',
            depth: PresetPrompt.maxDepth,
            order: PresetPrompt.maxOrder,
          ),
        ]),
      ),
      isNull,
    );
    expect(
      checkPreset(_with('persona', (p) => p.copyWith(depth: () => 2))),
      isNull,
    );
  });

  test('a broken structure is invalid', () {
    final draft = _draft();
    final broken = <String, Preset>{
      'duplicate id': _plus(const [PresetPrompt(id: 'main', name: '重复')]),
      'duplicate slot': _plus(const [
        PresetPrompt(id: 'again', name: '又一个主提示', slot: PresetSlot.main),
      ]),
      'invalid id': _plus(const [PresetPrompt(id: 'has space', name: '提示')]),
      'blank name': _with('main', (p) => p.copyWith(name: ' ')),
      'control character in a name': _with(
        'main',
        (p) => p.copyWith(name: '主\n提示'),
      ),
      'NUL in text': _with('main', (p) => p.copyWith(content: 'a\u0000b')),
      'negative depth': _with('main', (p) => p.copyWith(depth: () => -1)),
      'depth too deep': _with(
        'main',
        (p) => p.copyWith(depth: () => PresetPrompt.maxDepth + 1),
      ),
      'history at a depth': _with('history', (p) => p.copyWith(depth: () => 1)),
      'examples at a depth': _with(
        'examples',
        (p) => p.copyWith(depth: () => 1),
      ),
      'negative order': _with('main', (p) => p.copyWith(order: -1)),
      'order too high': _with(
        'main',
        (p) => p.copyWith(order: PresetPrompt.maxOrder + 1),
      ),
      'history switched off': _with(
        'history',
        (p) => p.copyWith(enabled: false),
      ),
      'no history': draft.copyWith(
        prompts: [
          for (final prompt in draft.prompts)
            if (prompt.slot != PresetSlot.history) prompt,
        ],
      ),
      'NUL in a heading': draft.copyWith(newChatPrompt: 'a\u0000'),
      'sampling out of range': draft.copyWith(
        sampling: const SamplingParameters(temperature: 2.5),
      ),
    };

    for (final MapEntry(key: reason, value: preset) in broken.entries) {
      expect(checkPreset(preset), PresetProblem.invalid, reason: reason);
    }
  });

  test('too many prompts or too much text is too large', () {
    final draft = _draft();
    String text(int length) => ''.padRight(length, '文');
    final atLimit = text(ResourceCatalogLimits.promptContent);

    expect(
      checkPreset(_with('main', (p) => p.copyWith(content: atLimit))),
      isNull,
    );
    expect(
      checkPreset(_with('main', (p) => p.copyWith(content: '$atLimit文'))),
      PresetProblem.tooLarge,
    );
    // Each prompt fits, all of them together do not.
    expect(
      checkPreset(
        _plus([
          for (var index = 0; index < 9; index++)
            PresetPrompt(id: 'long-$index', name: '长文', content: atLimit),
        ]),
      ),
      PresetProblem.tooLarge,
    );
    List<PresetPrompt> many(int count) => [
      for (var index = 0; index < count; index++)
        PresetPrompt(id: 'extra-$index', name: '提示'),
    ];
    final room = ResourceCatalogLimits.prompts - draft.prompts.length;
    expect(checkPreset(_plus(many(room))), isNull);
    expect(checkPreset(_plus(many(room + 1))), PresetProblem.tooLarge);
    expect(
      checkPreset(
        draft.copyWith(
          newExampleChatPrompt: text(ResourceCatalogLimits.presetHeading),
        ),
      ),
      isNull,
    );
    expect(
      checkPreset(
        draft.copyWith(
          newChatPrompt: text(ResourceCatalogLimits.presetHeading + 1),
        ),
      ),
      PresetProblem.tooLarge,
    );
  });

  test('sampling values are checked against what providers accept', () {
    const sound = [
      SamplingParameters(),
      SamplingParameters(
        temperature: 0,
        topP: 1,
        frequencyPenalty: -2,
        presencePenalty: 2,
        maxTokens: 1,
      ),
      SamplingParameters(
        temperature: SamplingParameters.maxTemperature,
        topP: 0,
        maxTokens: SamplingParameters.maxTokensLimit,
      ),
    ];
    const unsound = [
      SamplingParameters(temperature: -0.1),
      SamplingParameters(temperature: double.nan),
      SamplingParameters(topP: 1.01),
      SamplingParameters(frequencyPenalty: 2.01),
      SamplingParameters(presencePenalty: double.infinity),
      SamplingParameters(maxTokens: 0),
      SamplingParameters(maxTokens: SamplingParameters.maxTokensLimit + 1),
    ];

    expect(sound.every((value) => value.isValid), isTrue);
    expect(unsound.any((value) => value.isValid), isFalse);
    expect(sound.first.isEmpty, isTrue);
    expect(sound[1].isEmpty, isFalse);
    expect(sound[1], isNot(sound[2]));
    expect(
      const SamplingParameters(topP: 0.9),
      const SamplingParameters(topP: 0.9),
    );
  });
}
