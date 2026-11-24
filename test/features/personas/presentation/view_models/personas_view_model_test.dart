// 验证人设页面状态：首个人设自动成为默认、失败保留原状与忙碌门禁。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/domain/models/persona_limits.dart';
import 'package:nyx/features/personas/domain/repositories/persona_repository.dart';
import 'package:nyx/features/personas/presentation/view_models/personas_view_model.dart';

import '../../../../support/memory_persona_repository.dart';

const _traveler = Persona(id: 'traveler', name: '旅人');
const _scholar = Persona(id: 'scholar', name: '学者');

void main() {
  late MemoryPersonaRepository repository;
  late PersonasViewModel model;

  setUp(() {
    repository = MemoryPersonaRepository();
    model = PersonasViewModel(repository);
  });
  tearDown(() => model.dispose());

  test('nothing can change before the library has been read', () async {
    expect(model.library, isNull);
    expect(model.canAdd, isFalse);
    expect(await model.save(_traveler), isFalse);
    expect(repository.saves, 0);
  });

  test('the first persona becomes the default, later ones do not', () async {
    await model.load();

    expect(await model.save(_traveler), isTrue);
    expect(model.library!.defaultPersona, _traveler);
    expect(await model.save(_scholar), isTrue);
    expect(model.library!.personas, [_traveler, _scholar]);
    expect(model.library!.defaultPersona, _traveler);
    expect(repository.library.revision, 2);
  });

  test('editing keeps the place in the list and the default', () async {
    repository.library = PersonaLibrary(
      personas: const [_traveler, _scholar],
      defaultPersonaId: 'scholar',
    );
    await model.load();
    const renamed = Persona(id: 'traveler', name: '归人');

    await model.save(renamed);

    expect(model.library!.personas, [renamed, _scholar]);
    expect(model.library!.defaultPersonaId, 'scholar');
  });

  test(
    'the default can be moved, cleared, and is cleared by deletion',
    () async {
      repository.library = PersonaLibrary(
        personas: const [_traveler, _scholar],
        defaultPersonaId: 'traveler',
      );
      await model.load();

      await model.setDefault('scholar');
      expect(model.library!.defaultPersona, _scholar);
      await model.setDefault(null);
      expect(model.library!.defaultPersona, isNull);
      await model.setDefault('traveler');
      await model.delete('traveler');
      expect(model.library!.personas, [_scholar]);
      expect(model.library!.defaultPersonaId, isNull);
    },
  );

  test('a failed save reports why and keeps the last good library', () async {
    await model.load();
    await model.save(_traveler);
    repository.saveFailure = PersonaIssue.conflict;

    expect(await model.save(_scholar), isFalse);
    expect(model.failure, PersonaIssue.conflict);
    expect(model.library!.personas, [_traveler]);
    expect(model.busy, isFalse);

    model.acknowledgeFailure();
    expect(model.failure, isNull);
    repository.saveFailure = null;
    expect(await model.save(_scholar), isTrue);
    expect(model.failure, isNull);
  });

  test('a failed first read stays visible until a read succeeds', () async {
    repository.loadFailure = PersonaIssue.corrupt;

    expect(await model.load(), isFalse);
    expect(model.failure, PersonaIssue.corrupt);
    expect(model.library, isNull);
    // There is nothing to fall back on, so the notice must not be dismissed.
    model.acknowledgeFailure();
    expect(model.failure, PersonaIssue.corrupt);

    repository.loadFailure = null;
    expect(await model.load(), isTrue);
    expect(model.failure, isNull);
    expect(model.library, isNotNull);
  });

  test('a second operation is refused while one is running', () async {
    await model.load();
    final first = model.save(_traveler);

    expect(model.busy, isTrue);
    expect(model.canAdd, isFalse);
    expect(await model.save(_scholar), isFalse);
    expect(await first, isTrue);
    expect(model.library!.personas, [_traveler]);
  });

  test('adding stops at the limit', () async {
    repository.library = PersonaLibrary(
      personas: [
        for (var index = 0; index < PersonaLimits.personas; index++)
          Persona(id: 'p$index', name: '人设 $index'),
      ],
    );
    await model.load();

    expect(model.canAdd, isFalse);
    await model.delete('p0');
    expect(model.canAdd, isTrue);
  });

  test('a result that arrives after dispose is dropped quietly', () async {
    final late = PersonasViewModel(repository);
    final pending = late.load();
    late.dispose();

    expect(await pending, isTrue);
    expect(late.library, isNull);
  });

  test('every issue has a message that tells the user what to do', () {
    final messages = {
      for (final issue in PersonaIssue.values) personaIssueMessage(issue),
    };

    expect(messages, hasLength(PersonaIssue.values.length));
    expect(messages.every((message) => message.endsWith('。')), isTrue);
  });
}
