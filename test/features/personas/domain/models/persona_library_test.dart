// 验证人设库的引用解析、默认人设维护与不可变边界。
import 'package:flutter_test/flutter_test.dart';
import 'package:nyx/features/personas/domain/models/persona.dart';
import 'package:nyx/features/personas/domain/models/persona_library.dart';
import 'package:nyx/features/personas/domain/models/persona_limits.dart';

const _traveler = Persona(id: 'traveler', name: '旅人');
const _scholar = Persona(id: 'scholar', name: '学者');

void main() {
  test('a conversation resolves its own choice, then the default', () {
    final library = PersonaLibrary(
      personas: const [_traveler, _scholar],
      defaultPersonaId: 'traveler',
    );

    expect(library.resolve('scholar'), _scholar);
    expect(library.resolve(null), _traveler);
    // A choice that has since been deleted falls back to the default.
    expect(library.resolve('deleted'), _traveler);
    expect(PersonaLibrary(personas: const [_traveler]).resolve(null), isNull);
    expect(PersonaLibrary().resolve('traveler'), isNull);
  });

  test('withPersona appends a new persona and replaces one in place', () {
    final library = PersonaLibrary(
      personas: const [_traveler, _scholar],
      defaultPersonaId: 'traveler',
      revision: 3,
    );
    const renamed = Persona(id: 'traveler', name: '归人');
    const added = Persona(id: 'guard', name: '守夜人');

    final next = library.withPersona(renamed).withPersona(added);

    expect(next.personas, [renamed, _scholar, added]);
    expect(next.defaultPersona, renamed);
    expect(next.revision, 3);
    expect(library.personas, [_traveler, _scholar]);
    expect(() => next.personas.add(_traveler), throwsUnsupportedError);
  });

  test('removing the default persona clears the default', () {
    final library = PersonaLibrary(
      personas: const [_traveler, _scholar],
      defaultPersonaId: 'traveler',
    );

    expect(library.without('scholar').defaultPersonaId, 'traveler');
    final next = library.without('traveler');
    expect(next.personas, [_scholar]);
    expect(next.defaultPersonaId, isNull);
    expect(next.withDefault('scholar').defaultPersona, _scholar);
  });

  test('limits reject blank or control-character names and bad depths', () {
    Persona named(String name) => Persona(id: 'p', name: name);

    expect(PersonaLimits.valid(_traveler), isTrue);
    expect(PersonaLimits.valid(named('  ')), isFalse);
    expect(PersonaLimits.valid(named('旅\n人')), isFalse);
    expect(PersonaLimits.valid(named('旅' * PersonaLimits.name)), isTrue);
    expect(PersonaLimits.valid(named('旅' * (PersonaLimits.name + 1))), isFalse);
    expect(PersonaLimits.valid(const Persona(id: '', name: '旅人')), isFalse);
    expect(
      PersonaLimits.valid(const Persona(id: 'has space', name: '旅人')),
      isFalse,
    );
    expect(
      PersonaLimits.valid(const Persona(id: 'p', name: '旅人', depth: -1)),
      isFalse,
    );
    expect(
      PersonaLimits.valid(
        const Persona(id: 'p', name: '旅人', depth: Persona.maxDepth + 1),
      ),
      isFalse,
    );
    expect(
      PersonaLimits.valid(
        const Persona(id: 'p', name: '旅人', description: 'a\u0000b'),
      ),
      isFalse,
    );
  });

  test('a persona never prints what the user wrote about themselves', () {
    const persona = Persona(id: 'p', name: '旅人', description: '私人描述');

    expect('$persona', isNot(contains('旅人')));
    expect('$persona', isNot(contains('私人描述')));
  });
}
