// 验证新会话主/备用开场的正文正则只执行一次，来源索引和各候选变量可持久恢复。
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/chat_resources/domain/models/regex_rule_options.dart';
import 'package:nyx/features/chat_resources/domain/models/resource_catalog_snapshot.dart';
import 'package:nyx/features/chat_resources/domain/services/character_regex.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_matcher.dart';
import 'package:nyx/features/chat_resources/domain/services/regex_pattern.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/stories/data/services/chat_session_mapper.dart';
import 'package:nyx/features/stories/domain/models/chat_message_record.dart';
import 'package:nyx/features/stories/domain/models/chat_session.dart';
import 'package:nyx/features/stories/domain/services/chat_opening_origin.dart';
import 'package:nyx/features/stories/data/services/chat_opening_preparation.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_display_text.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/inline_regex_matcher.dart';
import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/memory_resource_catalog_repository.dart';
import '../../../../support/chat_session_storage_fixture.dart';

const _card = CharacterCard(
  id: 'greeting-card',
  name: 'Greeting',
  description: '',
  tags: [],
  openingMessage: 'A0',
  alternateGreetings: ['A1'],
  hasEmbeddedScripts: true,
);
RegexRule _rule(
  int index,
  String pattern,
  String replacement, {
  RegexScope scope = RegexScope.message,
}) => RegexRule(
  id: characterRegexRuleId(_card.id, index)!,
  name: 'Rule $index',
  pattern: pattern,
  replacement: replacement,
  scope: scope,
  scriptType: RegexScriptType.scoped,
  placements: const [RegexPlacement.aiOutput],
  revision: 1,
);
List<RegexRule> _rules() => [
  _rule(0, '/A/g', 'B'),
  _rule(1, '/B(\\d)/g', r'<p>$1</p>'),
  _rule(2, '/p/g', 'article', scope: RegexScope.display),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('new main and alternate greetings run ordered message rules then display separately', () async {
    final f = await _fixture();
    await f.model.newSession(_card);
    final session = f.model.currentSession!;
    final stream = session.messageStream;
    expect(session.character.openingMessage, 'A0');
    expect(session.character.alternateGreetings, ['A1']);
    expect(stream.opening!.swipes, ['<p>0</p>', '<p>1</p>']);
    expect(session.opening, '<p>0</p>');
    expect(session.openingIndex, 0);
    expect(session.previewOpening(1), '<p>1</p>');
    expect(ChatOpeningOrigin.resolve(stream, _card), isNotNull);
    final display = ChatDisplayText(
      resources: f.resources,
      matcher: InlineRegexMatcher(),
    );
    addTearDown(display.dispose);
    display.show(
      chatDisplayLines(
        sessionId: session.id,
        opening: session.openingText,
        turns: [],
      ),
      ruleIds: session.resources.regexRuleIds,
      macros: () => session.macros,
    );
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(
      display.of(ChatDisplayText.openingKey(session.id), session.openingText),
      '<article>0</article>',
    );
    expect(session.opening, '<p>0</p>');
    expect(f.model.selectOpening(f.model.captureSettings()!, 1), isTrue);
    expect(session.opening, '<p>1</p>');
    expect(session.openingIndex, 1);
    expect(session.messageStream.opening!.swipeId, 1);
    await f.model.flush();
    expect(
      ChatSessionMapper.encode(f.sessions.records[session.id]!)['version'],
      ChatSessionMapper.currentVersion,
    );
  });

  test('reload does not reprocess stored greetings and candidate variables stay aligned', () async {
    final f = await _fixture();
    await f.model.newSession(_card);
    final session = f.model.currentSession!;
    final stream = session.messageStream;
    final old = stream.opening!;
    final record = ChatMessageRecord(
      id: old.id,
      role: old.role,
      name: old.name,
      hidden: old.hidden,
      mes: old.mes,
      createdAt: old.createdAt,
      swipes: old.swipes,
      variables: const [
        {'slot': 0},
        {'slot': 1},
      ],
      swipeInfo: const [
        {'x': 0},
        {'x': 1},
      ],
      extra: old.extra,
    );
    session.replaceMessageStream(stream.copyWith(messages: [record]));
    expect(f.model.selectOpening(f.model.captureSettings()!, 1), isTrue);
    await f.model.flush();
    final loaded = ChatSession.fromSnapshot(
      ChatSessionMapper.decode(
        ChatSessionMapper.encodeBytes(f.sessions.records[session.id]!),
        fileId: session.id,
      ),
    );
    expect(loaded.openingIndex, 1);
    expect(loaded.previewOpening(0), '<p>0</p>');
    expect(loaded.messageStream.opening!.selectedVariables, {'slot': 1});
    expect(loaded.selectOpening(0), isTrue);
    expect(loaded.messageStream.opening!.selectedVariables, {'slot': 0});
    expect(loaded.messageStream.opening!.swipeInfo, [
      {'x': 0},
      {'x': 1},
    ]);
    f.resources.catalog = ResourceCatalogSnapshot(
      regexRules: [_rule(0, '/p/g', 'BROKEN')],
    );
    final reloaded = ChatViewModel(
      connections: MemoryModelConnectionRepository(),
      generation: f.generation,
      sessions: f.sessions,
      resources: f.resources,
      regexMatcher: InlineRegexMatcher(),
    );
    addTearDown(reloaded.dispose);
    final reads = f.resources.loads;
    await reloaded.ready;
    reloaded.openSession(session.id);
    expect(reloaded.currentSession!.openingIndex, 1);
    expect(reloaded.opening, '<p>1</p>');
    expect(f.resources.loads, reads);
  });

  test('legacy empty-rule sessions remain untouched when reopened', () async {
    final sessions = MemoryChatSessionRepository();
    sessions.records['session-legacy'] = storageSnapshot(
      id: 'session-legacy',
      character: _card,
      opening: 'A0',
      turns: [],
    );
    final f = await _fixture(sessions: sessions);
    f.model.openSession('session-legacy');
    expect(f.model.currentSession!.resources.regexRuleIds, isEmpty);
    expect(f.model.currentSession!.opening, 'A0');
    expect(f.model.currentSession!.openingIndex, 0);
    expect(
      f.model.currentSession!.messageStream.chatMetadata.containsKey(
        ChatOpeningOrigin.metadataKey,
      ),
      isFalse,
    );
    expect(f.model.selectOpening(f.model.captureSettings()!, 1), isTrue);
    expect(f.model.currentSession!.opening, 'A1');
    expect(f.resources.loads, 0);
  });

  test(
    'origin validator rejects malformed, mismatched, and overbound mappings',
    () async {
      final session = ChatSession(
        _card,
        id: 'session-origin',
        now: DateTime.utc(2026),
      );
      await prepareChatOpening(
        session: session,
        rules: _rules(),
        matcher: InlineRegexMatcher(),
      );
      final stream = session.messageStream;
      final valid =
          stream.chatMetadata[ChatOpeningOrigin.metadataKey]!
              as Map<String, Object?>;
      for (final origin in [
        {...valid, 'version': 2},
        {...valid, 'unknown': true},
        {...valid, 'messageId': 'msg-other'},
        {...valid, 'characterId': 'other'},
        {
          ...valid,
          'sources': ['A0'],
        },
        {
          ...valid,
          'sources': ['A0', 'forged'],
        },
        {...valid, 'sources': List.filled(17, 'A0')},
      ]) {
        expect(
          ChatOpeningOrigin.resolve(
            stream.copyWith(
              chatMetadata: {
                ...stream.chatMetadata,
                ChatOpeningOrigin.metadataKey: origin,
              },
            ),
            _card,
          ),
          isNull,
        );
      }
      final legacy = stream.copyWith(
        chatMetadata: {'variables': <String, Object?>{}},
      );
      expect(ChatOpeningOrigin.resolve(legacy, _card), isNull);
      await expectLater(
        prepareChatOpening(
          session: session,
          rules: _rules(),
          matcher: InlineRegexMatcher(),
        ),
        throwsStateError,
      );
    },
  );

  test(
    'identical processed greetings still save a changed candidate index',
    () async {
      final f = await _fixture(rules: [_rule(0, '/A\\d/g', 'same')]);
      await f.model.newSession(_card);
      final session = f.model.currentSession!;
      final revision = session.revision;
      expect(f.model.selectOpening(f.model.captureSettings()!, 1), isTrue);
      expect(session.opening, 'same');
      expect(session.openingIndex, 1);
      expect(session.revision, revision + 1);
      await f.model.flush();
      expect(f.sessions.records[session.id]!.messageStream.opening!.swipeId, 1);
    },
  );

  test(
    'second greeting matcher failure publishes nothing and preserves the draft',
    () async {
      for (final hasCurrentSession in [false, true]) {
        final matcher = _FailOnAlternateMatcher();
        final f = await _fixture(matcher: matcher);
        if (hasCurrentSession) {
          await f.model.newSession(
            const CharacterCard(
              id: 'prior-greeting',
              name: 'Prior',
              description: '',
              tags: [],
              openingMessage: 'Original greeting',
            ),
          );
        }
        f.model.setDraft('原有未发送草稿');
        await f.model.flush();
        final original = f.model.currentSession;
        final saved = Map.of(f.sessions.records);
        final saves = f.sessions.saveAttempts;
        final writes = f.sessions.writes.length;
        final revision = original?.revision;
        final draftRevision = original?.draftRevision;

        await f.model.newSession(_card);

        // The main greeting completed both rules before the alternate failed.
        expect(matcher.subjects, ['A0', 'B0', 'A1']);
        expect(f.model.characterSelectionError, isNotNull);
        expect(f.model.currentSession, same(original));
        expect(f.model.sessions, hasLength(hasCurrentSession ? 1 : 0));
        expect(f.model.draft, '原有未发送草稿');
        expect(original?.revision, revision);
        expect(original?.draftRevision, draftRevision);
        expect(
          original?.opening,
          hasCurrentSession ? 'Original greeting' : null,
        );
        expect(f.sessions.records, saved);
        expect(f.sessions.saveAttempts, saves);
        expect(f.sessions.writes, hasLength(writes));
        await f.model.flush();
        expect(f.sessions.records, saved);
        expect(f.sessions.saveAttempts, saves);
      }
    },
  );

  test(
    'superseded greeting preparation cannot publish a late session',
    () async {
      final matcher = _GatedMatcher();
      final f = await _fixture(matcher: matcher);
      final pending = f.model.newSession(_card);
      await matcher.entered.future;
      const other = CharacterCard(
        id: 'other-greeting',
        name: 'Other',
        description: '',
        tags: [],
        openingMessage: 'Unchanged',
      );
      await f.model.newSession(other);
      final current = f.model.currentSession!;
      matcher.release.complete();
      await pending;
      expect(f.model.currentSession, same(current));
      expect(f.model.sessions, hasLength(1));
      expect(f.model.characterSelectionError, isNull);
      await f.model.flush();
      expect(f.sessions.records.values.single.character.id, other.id);
    },
  );

  test(
    'too many candidate greetings fail before publishing partial state',
    () async {
      final f = await _fixture();
      const prior = CharacterCard(
        id: 'before',
        name: 'Before',
        description: '',
        tags: [],
        openingMessage: 'old',
      );
      await f.model.newSession(prior);
      final before = f.model.currentSession;
      await f.model.newSession(
        CharacterCard(
          id: _card.id,
          name: _card.name,
          description: '',
          tags: [],
          openingMessage: 'A0',
          alternateGreetings: List.generate(16, (index) => 'A${index + 1}'),
          hasEmbeddedScripts: true,
        ),
      );
      expect(f.model.currentSession, same(before));
      expect(f.model.characterSelectionError, isNotNull);
      expect(f.model.sessions, hasLength(1));
    },
  );
}

Future<
  ({
    ChatViewModel model,
    MemoryChatSessionRepository sessions,
    MemoryResourceCatalogRepository resources,
    MemoryChatGenerationRepository generation,
  })
>
_fixture({
  MemoryChatSessionRepository? sessions,
  List<RegexRule>? rules,
  RegexMatcher? matcher,
}) async {
  final storage = sessions ?? MemoryChatSessionRepository();
  final resources = MemoryResourceCatalogRepository(
    ResourceCatalogSnapshot(regexRules: (rules ?? _rules()).reversed.toList()),
  );
  final generation = MemoryChatGenerationRepository();
  final model = ChatViewModel(
    connections: MemoryModelConnectionRepository(),
    generation: generation,
    sessions: storage,
    resources: resources,
    regexMatcher: matcher ?? InlineRegexMatcher(),
  );
  await model.ready;
  addTearDown(() async {
    await model.flush();
    model.dispose();
    await generation.dispose();
  });
  return (
    model: model,
    sessions: storage,
    resources: resources,
    generation: generation,
  );
}

final class _GatedMatcher extends InlineRegexMatcher {
  final entered = Completer<void>();
  final release = Completer<void>();
  @override
  Future<List<List<RegexHit>>> find(
    RegexPattern pattern,
    List<String> texts,
  ) async {
    if (!entered.isCompleted) entered.complete();
    await release.future;
    return super.find(pattern, texts);
  }
}

final class _FailOnAlternateMatcher extends InlineRegexMatcher {
  final subjects = <String>[];

  @override
  Future<List<List<RegexHit>>> find(
    RegexPattern pattern,
    List<String> texts,
  ) async {
    subjects.addAll(texts);
    if (texts.contains('A1')) {
      throw const RegexFailure(RegexFailureKind.timeout);
    }
    return super.find(pattern, texts);
  }
}
