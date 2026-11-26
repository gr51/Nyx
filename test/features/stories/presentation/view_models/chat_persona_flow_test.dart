// 验证会话人设引用、发送和重新生成前刷新，以及不可读时拒绝请求。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/library/domain/models/character_card.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_provider.dart';
import 'package:nyx/features/model_settings/domain/models/model_reference.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/stories/domain/models/chat_failure.dart';
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/presentation/view_models/chat_view_model.dart';

import '../../../../support/memory_chat_generation_repository.dart';
import '../../../../support/memory_chat_session_repository.dart';
import '../../../../support/memory_model_connection_repository.dart';
import '../../../../support/memory_persona_repository.dart';

const _card = CharacterCard(
  id: 'persona-card',
  name: '青禾',
  description: '{{char}}在等{{user}}。',
  tags: [],
  openingMessage: '{{user}}，你来了。',
);
const _traveler = Persona(id: 'traveler', name: '旅人', description: '背着旧相机。');
const _scholar = Persona(
  id: 'scholar',
  name: '学者',
  description: '{{user}}习惯追问。',
  placement: PersonaPlacement.atDepth,
  depth: 1,
);

Future<void> _tick() async {
  for (var index = 0; index < 5; index++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late MemoryModelConnectionRepository connections;
  late MemoryChatGenerationRepository transport;
  late MemoryChatSessionRepository storage;
  late MemoryPersonaRepository personas;
  late ChatViewModel model;

  ChatViewModel open({CharacterCard? character}) => ChatViewModel(
    connections: connections,
    generation: transport,
    sessions: storage,
    personas: personas,
    initialCharacter: character,
  );

  Future<List<(ChatMessageRole, String)>> request(String text) async {
    expect(model.send(text), isTrue);
    await _tick();
    final call = transport.calls.last;
    call
      ..text('回复')
      ..finish();
    await _tick();
    return [
      for (final message in call.messages) (message.role, message.content),
    ];
  }

  setUp(() async {
    connections = MemoryModelConnectionRepository()
      ..configuration = ModelConfiguration(
        providers: [
          ModelProvider(
            id: 'provider-a',
            name: '合成',
            baseUrl: 'https://example.invalid/v1',
            apiKey: 'synthetic-resource-test-key',
            modelIds: const ['model-a'],
          ),
        ],
        currentTarget: const DirectModelTarget(
          ModelReference(providerId: 'provider-a', modelId: 'model-a'),
        ),
      );
    transport = MemoryChatGenerationRepository();
    storage = MemoryChatSessionRepository();
    personas = MemoryPersonaRepository(
      PersonaLibrary(
        personas: const [_traveler, _scholar],
        defaultPersonaId: 'traveler',
      ),
    );
    model = open(character: _card);
    await model.ready;
    await model.flush();
  });
  tearDown(() async {
    model.dispose();
    await model.flush();
    await transport.dispose();
  });

  test('a new conversation speaks as the default persona', () async {
    expect(model.persona, _traveler);
    expect(model.currentSession!.personaId, isNull);
    expect(model.opening, '旅人，你来了。');

    final messages = await request('你好');

    expect(messages.first, (
      ChatMessageRole.system,
      '扮演 青禾，与 旅人 对话。只写 青禾 的回复，不要替 旅人 行动或发言。'
          '\n背着旧相机。\n青禾在等旅人。',
    ));
    expect(messages.sublist(1), [
      (ChatMessageRole.system, '[开始新的对话]'),
      (ChatMessageRole.assistant, '旅人，你来了。'),
      (ChatMessageRole.user, '你好'),
    ]);
  });

  test('a conversation can choose its own persona without touching the '
      'library or other conversations', () async {
    final first = model.sessionId!;
    expect(model.setPersona(model.captureSettings()!, 'scholar'), isTrue);
    expect(model.persona, _scholar);
    expect(model.opening, '学者，你来了。');

    final messages = await request('你好');
    expect(messages, [
      (
        ChatMessageRole.system,
        '扮演 青禾，与 学者 对话。只写 青禾 的回复，不要替 学者 行动或发言。'
            '\n青禾在等学者。',
      ),
      (ChatMessageRole.system, '[开始新的对话]'),
      (ChatMessageRole.assistant, '学者，你来了。'),
      // Depth 1: right above the prompt being answered.
      (ChatMessageRole.system, '学者习惯追问。'),
      (ChatMessageRole.user, '你好'),
    ]);

    model.newSession();
    expect(model.currentSession!.personaId, isNull);
    expect(model.persona, _traveler);
    model.openSession(first);
    expect(model.persona, _scholar);
    expect(personas.saves, 0);

    expect(model.setPersona(model.captureSettings()!, null), isTrue);
    expect(model.persona, _traveler);
  });

  test('the choice survives a cold start as a reference', () async {
    final id = model.sessionId!;
    model.setPersona(model.captureSettings()!, 'scholar');
    await model.flush();
    expect(storage.records[id]!.personaId, 'scholar');
    // The persona is renamed while the app is closed.
    const renamed = Persona(id: 'scholar', name: '博士');
    personas.library = personas.library.withPersona(renamed);

    final cold = open();
    await cold.ready;
    cold.openSession(id);
    expect(cold.persona, renamed);
    expect(cold.opening, '博士，你来了。');
    cold.dispose();
    await cold.flush();
  });

  test(
    'a deleted choice falls back to the default, then to no persona',
    () async {
      model.setPersona(model.captureSettings()!, 'scholar');
      personas.library = personas.library.without('scholar');
      await model.refreshPersonas();
      expect(model.persona, _traveler);
      // The reference is kept: nothing was chosen instead.
      expect(model.currentSession!.personaId, 'scholar');

      personas.library = personas.library.without('traveler');
      await model.refreshPersonas();
      expect(model.persona, isNull);
      expect(model.opening, 'User，你来了。');
    },
  );

  test('sending uses the personas as they are now', () async {
    personas.library = personas.library.withPersona(
      const Persona(id: 'traveler', name: '归人', description: '刚回到镇上。'),
    );
    final loads = personas.loads;

    final messages = await request('你好');

    expect(personas.loads, loads + 1);
    expect(messages.first.$2, endsWith('刚回到镇上。\n青禾在等归人。'));
    expect(model.persona!.name, '归人');
  });

  test('regeneration refreshes the persona but keeps the saved question and draft', () async {
    await request('原问题');
    model.setDraft('下一轮草稿');
    personas.library = personas.library.withPersona(
      const Persona(id: 'traveler', name: '归人', description: '刚回到镇上。'),
    );
    expect(model.regenerateLast(), isTrue);
    await _tick();
    final call = transport.calls.last;
    expect(call.messages.first.content, endsWith('刚回到镇上。\n青禾在等归人。'));
    expect(call.messages.last.content, '原问题');
    expect(model.draft, '下一轮草稿');
    expect(model.turns.single.replies, hasLength(2));
    model.stop();
  });

  test(
    'unreadable personas stop the send instead of sending as User',
    () async {
      personas.loadFailure = PersonaIssue.corrupt;

      model.setDraft('你好');
      expect(model.send(model.draft), isTrue);
      await _tick();

      expect(transport.calls, isEmpty);
      expect(model.failure, ChatFailureKind.personaUnavailable);
      // Nothing was accepted: no turn is left behind and the text is back.
      expect(model.turns, isEmpty);
      expect(model.draft, '你好');
      expect(model.personasUnavailable, isTrue);
      // What was read before is still shown.
      expect(model.persona, _traveler);

      personas.loadFailure = null;
      await model.refreshPersonas();
      expect(model.personasUnavailable, isFalse);
    },
  );

  test('unreadable personas at start do not hide the conversations', () async {
    await model.flush();
    personas.loadFailure = PersonaIssue.load;

    final cold = open();
    await cold.ready;

    expect(cold.loadFailed, isFalse);
    expect(cold.sessions, isNotEmpty);
    expect(cold.personasUnavailable, isTrue);
    expect(cold.persona, isNull);
    cold.dispose();
    await cold.flush();
  });

  test('a stale token or a running reply cannot change the persona', () async {
    final token = model.captureSettings()!;
    model.newSession();
    model.openSession(token.sessionId);
    expect(model.setPersona(token, 'scholar'), isFalse);
    expect(model.persona, _traveler);

    expect(model.send('你好'), isTrue);
    await _tick();
    expect(model.setPersona(model.captureSettings()!, 'scholar'), isFalse);
    expect(model.persona, _traveler);
    transport.calls.last
      ..text('回复')
      ..finish();
    await _tick();
  });

  test('without a persona repository every conversation has none', () async {
    final plain = ChatViewModel(
      connections: connections,
      generation: transport,
      sessions: MemoryChatSessionRepository(),
      initialCharacter: _card,
    );
    await plain.ready;

    expect(plain.persona, isNull);
    expect(plain.personasUnavailable, isFalse);
    expect(plain.opening, 'User，你来了。');
    plain.dispose();
    await plain.flush();
  });
}
